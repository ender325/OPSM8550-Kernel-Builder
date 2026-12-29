#!/usr/bin/env bash
# Check that security fixes are added once, skipped when present and never forced.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=test-helpers.sh
. "$SCRIPT_DIR/test-helpers.sh"
# shellcheck source=../lib/security-fixes.sh
. "$SCRIPT_DIR/../lib/security-fixes.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GITHUB_ENV="$work/env" SECURITY_PATCH_DIR="$work/patches" SOC=test
mkdir -p "$work/patches/test" "$work/kernel/fs" "$work/official/common/fs"

printf 'one\ntwo\nthree\n' > "$work/old.c"
printf 'one\nfixed\nthree\n' > "$work/new.c"
diff -u --label a/fs/a.c --label b/fs/a.c "$work/old.c" "$work/new.c" > "$work/patches/test/CVE-1.patch" || true
sed 's/two/something else/; s/fixed/other fix/' "$work/patches/test/CVE-1.patch" > "$work/patches/test/CVE-2.patch"

for source in "$work/kernel" "$work/official"; do
  target="$source/fs/a.c"
  [[ -d "$source/fs" ]] || target="$source/common/fs/a.c"
  cp "$work/old.c" "$target"
  cd "$source"
  apply_security_fixes > "$work/log"
  cmp "$target" "$work/new.c" || fail "security fix was not added"
  assert_eq CVE-1 "$SECURITY_FIXES" "added security fixes"
  grep -Fq '::warning::CVE-2 does not fit' "$work/log" || fail "missing warning for a fix that does not fit"
  apply_security_fixes > "$work/log"
  cmp "$target" "$work/new.c" || fail "security fix was added twice"
  assert_eq "" "$SECURITY_FIXES" "fixes that are already in the source"
done

SOC=other
apply_security_fixes
assert_eq "" "$SECURITY_FIXES" "fixes for another device"
echo "PASS: security fixes"
