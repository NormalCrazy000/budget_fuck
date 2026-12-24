#!/usr/bin/env bash
# Scans the repository with Trivy: vulnerabilities in the Dart dependencies
# (pubspec.lock) and secrets. Used by CI, by hand and by the pre-push hook.
#
# Usage:
#   ./scripts/security_scan.sh                      # full scan of the working tree
#   ./scripts/security_scan.sh --pre-push <remote>  # secrets in the commits being
#                                                   # pushed (refs on stdin, called by
#                                                   # .githooks/pre-push)
#
# Fails on any secret or signing file, and on HIGH/CRITICAL vulnerabilities.
# Exceptions go in .trivyignore.yaml, with "statement" and "expired_at" (a rule of
# this project: the script does not check that they are there).
# Not scanned: Android/Gradle dependencies, commit and tag messages, and the file
# types skipped by Trivy (binary files, .svg...).

set -euo pipefail

# Trivy reads its options from TRIVY_* too: one set in the caller's shell, such as
# TRIVY_SEVERITY, could turn a check off
for variable in "${!TRIVY_@}"; do unset "$variable"; done

# To update Trivy change both values, picking a release at least two weeks old
# with no published advisory affecting it. The checksum is the one of
# trivy_<version>_Linux-64bit.tar.gz in the GitHub release.
TRIVY_VERSION="0.77.0"
TRIVY_SHA256="c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
TOOLS="$PWD/.tools/trivy"
TRIVY="$TOOLS/$TRIVY_VERSION/trivy"

export TRIVY_CACHE_DIR="$TOOLS/cache"
export TRIVY_DISABLE_TELEMETRY=true
export TRIVY_SKIP_VERSION_CHECK=true

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# Copy of the files to scan, always in a subdirectory: repo/ or <commit>/. Trivy
# skips dev/, proc/ and sys/ at the top level.
FILES="$TMP/files"
mkdir "$FILES"

# ── Functions ────────────────────────────────────────────────────────────────────

# Downloads the pinned Trivy, unless it is already there. The binary is extracted
# only after the checksum of the archive has been verified.
install_trivy() {
  if [[ -x "$TRIVY" ]]; then return; fi
  if [[ "$(uname -sm)" != "Linux x86_64" ]]; then
    echo "Error: this script supports only Linux x86_64." >&2
    exit 1
  fi
  echo "Downloading Trivy ${TRIVY_VERSION}..."
  local archive="$TMP/trivy.tar.gz"
  curl -fsSL --retry 3 -o "$archive" \
    "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
  if ! echo "${TRIVY_SHA256}  ${archive}" | sha256sum --check --status; then
    echo "Error: wrong checksum for the Trivy archive, not using it." >&2
    exit 1
  fi
  tar -xzf "$archive" -C "$TMP" trivy
  mkdir -p "$(dirname "$TRIVY")"
  mv "$TMP/trivy" "$TRIVY"
}

# Copies to $FILES/repo/ the files that belong in the repository: tracked ones and new
# ones not ignored by git, so local signing files and build/ are left out.
copy_working_tree() {
  git ls-files -z --cached --others --exclude-standard > "$TMP/all"
  local file
  while IFS= read -r -d '' file; do
    # Skip tracked files deleted from disk
    if [[ -e "$file" || -L "$file" ]]; then printf '%s\0' "$file"; fi
  done < "$TMP/all" > "$TMP/list"
  mkdir "$FILES/repo"
  tar -c --null --verbatim-files-from -T "$TMP/list" | tar -x -C "$FILES/repo"
}

# Copies to $FILES/<commit>/ the files added or modified by each commit that is
# not on the remote yet. Every commit counts: a secret removed by a later one
# would still be published. Reads the refs from stdin: see "git help hooks".
copy_pushed_commits() {
  local remote="$1" sha commit
  while read -r _ sha _ _; do
    # All zeros: the remote ref is being deleted
    if [[ "$sha" =~ ^0+$ ]]; then continue; fi
    git rev-list "$sha" --not --remotes="$remote" >> "$TMP/commits"
  done
  if [[ ! -s "$TMP/commits" ]]; then return; fi
  sort -u "$TMP/commits" > "$TMP/unique_commits"
  while read -r commit; do
    # -m: list the files of merge commits too, compared with each parent
    git diff-tree -r -m --root --no-commit-id --name-only --diff-filter=d -z "$commit" > "$TMP/list"
    # A temporary index, to export the files without touching the real one
    GIT_INDEX_FILE="$TMP/index" git read-tree "$commit"
    GIT_INDEX_FILE="$TMP/index" git checkout-index -f -z --stdin --prefix="$FILES/$commit/" < "$TMP/list"
  done < "$TMP/unique_commits"
}

# Runs Trivy on $FILES: scan <options...>
# Not from the repository root, where Trivy would load trivy.yaml and .trivyignore:
# .trivyignore.yaml must be the only place for exceptions.
scan() {
  local options=(--quiet)
  if [[ -f .trivyignore.yaml ]]; then options+=(--ignorefile "$PWD/.trivyignore.yaml"); fi
  (cd "$TMP" && "$TRIVY" fs "${options[@]}" "$@" "$FILES")
}

# Trivy does not recognise signing files as secrets: look for them by name.
check_signing_files() {
  local found
  found="$(cd "$FILES" && find . \( -iname key.properties -o -iname '*.jks' \
    -o -iname '*.keystore' -o -iname '*.p12' -o -iname '*.pfx' \) -print)"
  if [[ -n "$found" ]]; then
    printf 'Signing files that must not be published:\n%s\n' "$found"
    return 1
  fi
}

# No --severity here: any secret is a failure. Trivy masks the values it prints.
check_secrets() {
  # Paths that Trivy skips by default
  cat > "$TMP/secret.yaml" <<'YAML'
disable-allow-rules: [tests, examples, markdown, vendor, locale-dir, usr-dirs]
YAML
  scan --scanners secret --secret-config "$TMP/secret.yaml" --exit-code 1
}

# Prints every vulnerability, but fails only for HIGH and CRITICAL ones.
check_vulnerabilities() {
  scan --scanners vuln --include-dev-deps || return 1
  scan --scanners vuln --include-dev-deps --skip-db-update \
    --severity HIGH,CRITICAL --exit-code 1 \
    --format json --list-all-pkgs > "$TMP/vulnerabilities.json" || return 1
  # Trivy gives no error if the file is missing or cannot be parsed
  if ! grep -q '"Target": "repo/pubspec.lock"' "$TMP/vulnerabilities.json"; then
    echo "pubspec.lock is missing or not valid: dependencies not checked."
    return 1
  fi
}

# ── Scan ─────────────────────────────────────────────────────────────────────────

# Run every check even if one fails, to show all the problems at once
failed=()

if [[ "${1:-}" == "--pre-push" ]]; then
  copy_pushed_commits "$2"
  if [[ -z "$(ls -A "$FILES")" ]]; then exit 0; fi
  install_trivy
  check_signing_files || failed+=("signing files")
  check_secrets || failed+=("secrets")
else
  install_trivy
  copy_working_tree
  check_signing_files || failed+=("signing files")
  check_secrets || failed+=("secrets")
  check_vulnerabilities || failed+=("dependencies")
fi

if [[ ${#failed[@]} -gt 0 ]]; then
  echo ""
  printf 'Security scan failed: %s\n' "${failed[@]}" >&2
  exit 1
fi
echo "Security scan passed."
