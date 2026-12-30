#!/usr/bin/env bash
# A version label is required even when two Android branches share one commit.
android_build_variant() {
  case "$1" in
    0) ;;
    1)
      case "$2" in
        16|17) printf 'A%s\n' "$2" ;;
        *) echo '::error::Android batch builds require Android version 16 or 17.' >&2; return 1 ;;
      esac
      ;;
    *) echo "::error::Invalid Android batch flag: $1" >&2; return 1 ;;
  esac
}

# r6 is published release 6, t6 is a test build. GitHub counts the runs.
build_label() {
  local letter=t
  if [[ "$1" == 'Full build and publish release' ]]; then letter=r; fi
  if [[ -n "$2" ]]; then echo "$letter$2"; else echo local; fi
}

# Short package name, for example OP12-crDroid-12.14-FinaSU-r6
package_name() {
  local target="$1" profile="$2" rom_release="$3" android="$4" root="$5" label="$6"
  local device rom version
  device="${target/#OnePlus /OP}"
  case "$profile" in
    *-crdroid) rom=crDroid ;;
    *-lineage) rom=LineageOS ;;
    *-lunarisos) rom=LunarisOS ;;
    *-resurrected-remix) rom=ResurrectedRemix ;;
    *-official) rom=OnePlusOfficial ;;
    *) rom="${profile##*-}" ;;
  esac
  version="A$android"
  if [[ -n "$rom_release" ]]; then version="$(cut -d- -f2 <<< "$rom_release")"; fi
  root="${root%%-with*}"
  if [[ "$root" == None ]]; then root=NoRoot; fi
  echo "${device// /}-$rom-$version-$root-$label"
}

# ccache --print-stats reports machine-readable counters across ccache 4.x.
summarize_ccache() {
  awk '
    $1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" { hits += $2 }
    $1 == "cache_miss" { misses = $2 }
    $1 == "cache_size_kibibyte" { size = $2; have_size = 1 }
    END {
      total = hits + misses
      if (total) printf "- ccache hit rate: %.1f%% (%d/%d cacheable calls)\n", 100*hits/total, hits, total
      if (have_size) printf "- ccache size: %.1f MiB\n", size/1024
    }'
}
