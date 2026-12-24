#!/usr/bin/env bash
# Tests for scripts/security_scan.sh and .githooks/pre-push.
#
# Every case runs in a throwaway repository, with fake secrets generated on the
# spot: nothing that looks like a secret is ever written in this repository.
# Needs network on the first run (Trivy and its vulnerability database).
#
# Usage: ./scripts/security_scan_test.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The user's git configuration (signing, hooks, default branch) must not matter
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

FAILURES=0
OUTPUT=""

# ── Helpers ──────────────────────────────────────────────────────────────────────

# Creates a clean repository with the script and the hook, already pushed to a
# local bare remote, and enters it.
new_repo() {
  local dir
  dir="$(mktemp -d "$WORK/repo.XXXX")"
  git init -q --bare "$dir/remote.git"
  git init -q -b main "$dir/clone"
  cd "$dir/clone" || exit 1
  mkdir -p scripts .githooks "$ROOT/.tools"
  cp "$ROOT/scripts/security_scan.sh" scripts/
  cp "$ROOT/.githooks/pre-push" .githooks/
  # Shared with the real repository, to download Trivy only once
  ln -s "$ROOT/.tools" .tools
  printf '/.tools\nandroid/key.properties\n**/*.jks\n' > .gitignore
  write_lock path 1.9.0
  git add . && git commit -qm "base"
  git remote add origin "$dir/remote.git"
  git push -q origin main
  git config core.hooksPath .githooks
}

# Writes a pubspec.lock with a single package: write_lock <name> <version>
write_lock() {
  cat > pubspec.lock <<LOCK
packages:
  $1:
    dependency: "direct main"
    description:
      name: $1
      sha256: "0000000000000000000000000000000000000000000000000000000000000000"
      url: "https://pub.dev"
    source: hosted
    version: "$2"
sdks:
  dart: ">=3.0.0 <4.0.0"
LOCK
}

# Prints a random string with the format of a GitHub token
fake_token() {
  printf 'ghp_%s' "$(head -c 400 /dev/urandom | base64 -w0 | tr -dc 'A-Za-z0-9' | head -c 36)"
}

# Commits everything except the files ignored by git: commit_all <message>
commit_all() { git add -A && git commit -qm "$1"; }

# expect <pass|fail> <text the output must contain, or ""> <name> <command...>
expect() {
  local want="$1" text="$2" name="$3" got=pass
  shift 3
  OUTPUT="$("$@" 2>&1)" || got=fail
  if [[ "$got" == "$want" && "$OUTPUT" == *"$text"* ]]; then
    echo "ok    $name"
  else
    echo "FAIL  $name (expected $want with '$text', got $got)"
    printf '%s\n' "$OUTPUT" | sed 's/^/      | /'
    FAILURES=$((FAILURES + 1))
  fi
}

SCAN=./scripts/security_scan.sh

# ── Full scan ────────────────────────────────────────────────────────────────────

new_repo
expect pass "" "clean repository" "$SCAN"

mkdir -p android/app
echo "storePassword=x" > android/key.properties
echo x > android/app/release.jks
expect pass "" "ignored signing files" "$SCAN"

for file in key.properties upload.jks "my upload.keystore" RELEASE.JKS release.p12 release.pfx; do
  new_repo
  echo x > "$file" && git add -f "$file"
  expect fail "$file" "tracked signing file: $file" "$SCAN"
done

# Trivy skips all these by default, except the first and the last
for file in config.txt test/data.txt README.md dev/a.txt lib/vendor/a.txt a/locale/a.txt usr/share/a.txt "with space.txt"; do
  new_repo
  mkdir -p "$(dirname "$file")"
  token="$(fake_token)"
  echo "token = $token" > "$file"
  expect fail "$file" "secret in a new file: $file" "$SCAN"
  if [[ "$OUTPUT" == *"$token"* ]]; then
    echo "FAIL  the secret is printed in clear text"
    FAILURES=$((FAILURES + 1))
  fi
done

new_repo
openssl genrsa 2048 2> /dev/null > server.pem
expect fail "server.pem" "private key" "$SCAN"

new_repo
echo x > gone.txt && git add gone.txt && rm gone.txt
expect pass "" "tracked file deleted from disk" "$SCAN"

# Settings from outside the script must not turn the checks off
new_repo
echo "token = $(fake_token)" > a.txt
echo github-pat > .trivyignore
expect fail "a.txt" "secret with a .trivyignore" "$SCAN"
rm .trivyignore
printf 'scan:\n  skip-files: ["**/a.txt"]\n' > trivy.yaml
expect fail "a.txt" "secret with a trivy.yaml" "$SCAN"
rm trivy.yaml
expect fail "a.txt" "secret with TRIVY_SEVERITY set" env TRIVY_SEVERITY=LOW "$SCAN"

# Trivy itself reports no error in these cases
new_repo
rm pubspec.lock
expect fail "pubspec.lock" "missing pubspec.lock" "$SCAN"
new_repo
sed -i '1i <<<<<<< HEAD' pubspec.lock
expect fail "pubspec.lock" "pubspec.lock with a merge conflict" "$SCAN"

new_repo
write_lock archive 3.3.0
expect fail "CVE-2023-39137" "HIGH vulnerability" "$SCAN"

cat > .trivyignore.yaml <<'IGNORE'
vulnerabilities:
  - id: CVE-2023-39137
    statement: test
    expired_at: 2999-01-01
  - id: CVE-2023-39139
    statement: test
    expired_at: 2999-01-01
IGNORE
expect pass "" "vulnerabilities in .trivyignore.yaml" "$SCAN"
sed -i 's/2999/2020/' .trivyignore.yaml
expect fail "CVE-2023-39137" "expired exceptions" "$SCAN"

new_repo
write_lock http 0.13.0
expect pass "CVE-2020-35669" "MEDIUM vulnerability is only printed" "$SCAN"

new_repo
write_lock archive 3.3.0
echo "token = $(fake_token)" > config.txt
expect fail "CVE-2023-39137" "a secret does not hide the vulnerabilities" "$SCAN"

# ── Pre-push hook ────────────────────────────────────────────────────────────────

new_repo
echo a > a.txt && commit_all "clean"
expect pass "" "push of a clean commit" git push origin main
expect pass "" "push with nothing new" git push origin main
git tag -a v1.0.0 -m v1.0.0
expect pass "" "push of a tag" git push origin v1.0.0
git switch -qc other && echo b > b.txt && commit_all "other"
expect pass "" "push of a new branch" git push origin other
expect pass "" "deletion of a remote branch" git push origin --delete other

new_repo
echo "token = $(fake_token)" > "with space.txt" && commit_all "add"
rm "with space.txt" && commit_all "remove"
expect fail "with space.txt" "push of a secret removed by a later commit" git push origin main
expect fail "with space.txt" "push of a tag on those commits" git push origin HEAD:refs/tags/v1
expect pass "" "push with --no-verify" git push --no-verify origin main

new_repo
echo x > upload.keystore && commit_all "add"
expect fail "upload.keystore" "push of a signing file" git push origin main

# The secret exists only in the merge commit, not in its parents
new_repo
git switch -qc side && echo s > s.txt && commit_all "side"
git switch -q main && echo m > m.txt && commit_all "main"
git merge -q --no-commit side > /dev/null
echo "token = $(fake_token)" > merged.txt && commit_all "merge"
expect fail "merged.txt" "push of a secret added by a merge commit" git push origin main

new_repo
echo "token = $(fake_token)" > fixture.txt && commit_all "fixture"
cat > .trivyignore.yaml <<'IGNORE'
secrets:
  - id: github-pat
    paths: ["**/fixture.txt"]
    statement: test
    expired_at: 2999-01-01
IGNORE
commit_all "exception"
expect pass "" "secret in .trivyignore.yaml, full scan" "$SCAN"
expect pass "" "secret in .trivyignore.yaml, push" git push origin main

new_repo
mkdir many && for i in $(seq 3000); do echo "$i" > "many/a_rather_long_file_name_to_fill_the_command_line_$i.txt"; done
echo "token = $(fake_token)" > many/zz.txt && commit_all "many files"
expect fail "many/zz.txt" "push with many files" git push origin main

# ── Download of Trivy ────────────────────────────────────────────────────────────

# Fake curl: writes a file that is not the pinned archive
new_repo
rm .tools && mkdir "$WORK/bin"
cat > "$WORK/bin/curl" <<'CURL'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do [[ "$1" == -o ]] && echo tampered > "$2"; shift; done
CURL
chmod +x "$WORK/bin/curl"
expect fail "checksum" "archive with a wrong checksum" env PATH="$WORK/bin:$PATH" "$SCAN"
expect pass "" "nothing left behind" test -z "$(find .tools -type f 2> /dev/null)"

printf '#!/usr/bin/env bash\nexit 22\n' > "$WORK/bin/curl"
echo a > a.txt && commit_all "clean"
expect fail "--no-verify" "push when Trivy cannot be downloaded" env PATH="$WORK/bin:$PATH" git push origin main

printf '#!/usr/bin/env bash\necho Darwin arm64\n' > "$WORK/bin/uname"
chmod +x "$WORK/bin/uname"
expect fail "Linux x86_64" "unsupported platform" env PATH="$WORK/bin:$PATH" "$SCAN"

# ── Result ───────────────────────────────────────────────────────────────────────

echo ""
if [[ $FAILURES -gt 0 ]]; then
  echo "$FAILURES test(s) failed."
  exit 1
fi
echo "All tests passed."
