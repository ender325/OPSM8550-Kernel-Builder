#!/usr/bin/env bash
# Add important security fixes that the kernel source does not have yet.
# Sourced, not executed. Run it from the kernel source folder.
_SECURITY_FIXES_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

apply_security_fixes() {
  local patch_dir="${SECURITY_PATCH_DIR:-${_SECURITY_FIXES_LIB_DIR}/../patches/security}/$SOC"
  local source_dir=. patch_file name
  SECURITY_FIXES=""

  [[ -d fs ]] || source_dir=common
  for patch_file in "$patch_dir"/*.patch; do
    [[ -f "$patch_file" ]] || continue
    name="$(basename "$patch_file" .patch)"
    if patch -d "$source_dir" -p1 -F0 -R -f -s --dry-run < "$patch_file" >/dev/null 2>&1; then
      echo "[=] $name is already in the source."
    elif patch -d "$source_dir" -p1 -F0 -N -f -s --dry-run < "$patch_file" >/dev/null 2>&1; then
      patch -d "$source_dir" -p1 -F0 -N -f -s --no-backup-if-mismatch < "$patch_file" || return 1
      SECURITY_FIXES+="${SECURITY_FIXES:+ }$name"
      echo "[+] Added $name."
    else
      echo "::warning::$name does not fit this source, so it was left out."
    fi
  done
  export SECURITY_FIXES
  echo "SECURITY_FIXES=$SECURITY_FIXES" >> "$GITHUB_ENV"
}
