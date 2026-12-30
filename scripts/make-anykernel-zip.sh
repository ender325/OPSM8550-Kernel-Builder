#!/usr/bin/env bash
#
# Create a device-checked AnyKernel3 package plus release provenance files.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/pins.sh
. "${SCRIPT_DIR}/lib/pins.sh"
# shellcheck source=lib/profile-data.sh
. "${SCRIPT_DIR}/lib/profile-data.sh"
# shellcheck source=lib/git-helpers.sh
. "${SCRIPT_DIR}/lib/git-helpers.sh"
# shellcheck source=lib/anykernel-helpers.sh
. "${SCRIPT_DIR}/lib/anykernel-helpers.sh"
# shellcheck source=lib/kpm-image.sh
. "${SCRIPT_DIR}/lib/kpm-image.sh"
# shellcheck source=lib/finasu-manager.sh
. "${SCRIPT_DIR}/lib/finasu-manager.sh"
# shellcheck source=lib/finasu-integration.sh
. "${SCRIPT_DIR}/lib/finasu-integration.sh"
# shellcheck source=lib/build-metadata.sh
. "${SCRIPT_DIR}/lib/build-metadata.sh"

: "${SOC:?}"
: "${PROFILE_ID:?}"
: "${TARGET_NAME:?}"
: "${DEVICE_CODENAMES:?}"
: "${DEVICE_NAMES:?}"
: "${SOURCE_NAME:?}"
: "${KERNEL_BRANCH:?}"
: "${MODULES_BRANCH:?}"
: "${KERNEL_COMMIT:?}"
: "${MODULES_COMMIT:?}"
: "${CLANG_VERSION:?}"
: "${KSU_TYPE:?}"
: "${BUILD_TIMESTAMP:?}"
: "${GITHUB_ENV:?}"
: "${GITHUB_OUTPUT:?}"
: "${ANYKERNEL_REPO:?}"
: "${ANYKERNEL_COMMIT:?}"

parse_ksu_capabilities "$KSU_TYPE"

planned_android="${SUPPORTED_ANDROID_VERSIONS:-}"
infer_android_versions "$KERNEL_BRANCH"
if [[ -z "$SUPPORTED_ANDROID_VERSIONS" || "$SUPPORTED_ANDROID_VERSIONS" != "$planned_android" ]]; then
  echo "::error::Android target '$planned_android' does not match ROM branch '$KERNEL_BRANCH'."
  exit 1
fi
ANDROID_BATCH_BUILD="${ANDROID_BATCH_BUILD:-0}"
android_build_variant "$ANDROID_BATCH_BUILD" "$SUPPORTED_ANDROID_VERSIONS" >/dev/null
KERNEL_MAKE_FLAGS="${KERNEL_MAKE_FLAGS:-}"
ROM_GKI_MODULE_COMPAT="${ROM_GKI_MODULE_COMPAT:-0}"
case "$ROM_GKI_MODULE_COMPAT" in
  0|1) ;;
  *) echo "::error::Invalid ROM GKI module compatibility value: $ROM_GKI_MODULE_COMPAT"; exit 1 ;;
esac
KSU_COMMIT="${KSU_COMMIT:-}"
KSU_REPO="${KSU_REPO:-}"
KSU_REF="${KSU_REF:-}"
KSU_UAPI_VERSION="${KSU_UAPI_VERSION:-}"
KSU_UAPI_PATCH_SHA256="${KSU_UAPI_PATCH_SHA256:-}"
SUSFS_REF="${SUSFS_REF:-}"
SUSFS_COMMIT="${SUSFS_COMMIT:-}"
SUSFS_VERSION="${SUSFS_VERSION:-}"
NOMOUNT_REF="${NOMOUNT_REF:-}"
NOMOUNT_REPO="${NOMOUNT_REPO:-}"
NOMOUNT_COMMIT="${NOMOUNT_COMMIT:-}"
NOMOUNT_VERSION="${NOMOUNT_VERSION:-}"
ZEROMOUNT_REPO="${ZEROMOUNT_REPO:-}"
ZEROMOUNT_COMMIT="${ZEROMOUNT_COMMIT:-}"
ZEROMOUNT_GKI_TAG="${ZEROMOUNT_GKI_TAG:-}"
ZEROMOUNT_PATCH_SHA256="${ZEROMOUNT_PATCH_SHA256:-}"
GITHUB_SERVER_URL="${GITHUB_SERVER_URL:-https://github.com}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-local/OPSM8550-Kernel-Builder}"
GITHUB_RUN_ID="${GITHUB_RUN_ID:-local}"
GITHUB_SHA="${GITHUB_SHA:-local}"
MAGISK_TOOLS_VERSION="${MAGISK_TOOLS_VERSION:-$MAGISK_PIN_VERSION}"
MAGISK_APK_URL="${MAGISK_APK_URL:-$MAGISK_PIN_APK_URL}"
MAGISK_APK_SHA256="${MAGISK_APK_SHA256:-$MAGISK_PIN_APK_SHA256}"
MAGISKBOOT_ARM64_SHA256="${MAGISKBOOT_ARM64_SHA256:-$MAGISK_PIN_MAGISKBOOT_ARM64_SHA256}"
MAGISK_BUSYBOX_ARM64_SHA256="${MAGISK_BUSYBOX_ARM64_SHA256:-$MAGISK_PIN_BUSYBOX_ARM64_SHA256}"
MAGISK_APK_PATH="${MAGISK_APK_PATH:-}"

# Keep the name short. Commits, settings and dates are in build-info.json.
BUILD_LABEL="${BUILD_LABEL:-local}"
ZIP_NAME="$(package_name "$TARGET_NAME" "$PROFILE_ID" "${ROM_RELEASE:-}" "$SUPPORTED_ANDROID_VERSIONS" "$KSU_TYPE" "$BUILD_LABEL")"
ASSET_DIR="${GITHUB_WORKSPACE:-$(pwd)}/release-assets"
KPM_ENABLED=false
FINASU_HOOK_BACKEND=""
if [[ "$ROOT_FLAVOR" == finasu ]]; then
  FINASU_HOOK_BACKEND=tracepoint
  [[ "$ENABLE_SUSFS" != 1 ]] || FINASU_HOOK_BACKEND=susfs-inline
  if [[ "$KSU_COMMIT" != "$FINASU_COMMIT" ]]; then
    echo "::error::FinaSU packaging requires the paired $FINASU_RELEASE source commit."
    exit 1
  fi
  verify_finasu_manager_binary "${SOC}/out/arch/arm64/boot/Image" "${SOC}/finasu-manager-proof.txt"
  verify_finasu_preinit_binary "$SOC" "${SOC}/finasu-preinit-proof.txt" "${SOC}/out/arch/arm64/boot/Image"
fi
if [[ "$ENABLE_KPM" == 1 ]]; then
  KPM_ENABLED=true
  verify_kpm_image_patch "${SOC}/out/arch/arm64/boot/Image" "${SOC}/kpm-image-proof.txt"
fi

{
  echo "ZIP_NAME=$ZIP_NAME"
  echo "RELEASE_ASSET_DIR=$ASSET_DIR"
} >> "$GITHUB_ENV"
{
  echo "zip_name=$ZIP_NAME"
  echo "asset_dir=$ASSET_DIR"
} >> "$GITHUB_OUTPUT"

if [[ -d AnyKernel3/.git ]]; then
  echo "[+] Reusing cached AnyKernel3 checkout."
  sanitize_cached_anykernel_checkout AnyKernel3
  if [[ "$(git -C AnyKernel3 rev-parse HEAD 2>/dev/null || true)" != "$ANYKERNEL_COMMIT" ]]; then
    (
      cd AnyKernel3
      git remote set-url origin "$ANYKERNEL_REPO"
      git_fetch_retry . --depth=1 --no-tags origin "$ANYKERNEL_COMMIT"
      git checkout -q --force --detach FETCH_HEAD
      git reset --hard -q "$ANYKERNEL_COMMIT"
      git clean -qfdx
    )
  fi
else
  git_checkout_pinned_commit "$ANYKERNEL_REPO" "$ANYKERNEL_COMMIT" AnyKernel3 "AnyKernel3"
fi

test "$(git -C AnyKernel3 rev-parse HEAD)" = "$ANYKERNEL_COMMIT"

ANYKERNEL_STAGE="$(mktemp -d "${RUNNER_TEMP:-/tmp}/anykernel-stage.XXXXXX")"
trap 'rm -rf "$ANYKERNEL_STAGE"' EXIT
tar -C AnyKernel3 --exclude=.git --exclude=.github -cf - . | tar -C "$ANYKERNEL_STAGE" -xf -

ANYKERNEL_SCRIPT="${ANYKERNEL_STAGE}/anykernel.sh"
ANYKERNEL_UPDATE_BINARY="${ANYKERNEL_STAGE}/META-INF/com/google/android/update-binary"
ANYKERNEL_TEMPLATE="${SCRIPT_DIR}/templates/anykernel.sh"
ANYKERNEL_BUSYBOX_ABI="arm"
ANYKERNEL_BUSYBOX_SHA256=""
ARM64_TOOLSET_REQUIRED=false
install_anykernel_template "$ANYKERNEL_TEMPLATE" "$ANYKERNEL_SCRIPT"
configure_anykernel_properties \
  "$ANYKERNEL_SCRIPT" \
  "OnePlus Kernel (${KSU_TYPE}) for ${TARGET_NAME}" \
  "$DEVICE_NAMES" \
  "$SUPPORTED_ANDROID_VERSIONS"
install_android_check "$ANYKERNEL_UPDATE_BINARY" "$SCRIPT_DIR/templates/check-android.sh" "$ANYKERNEL_STAGE/tools"
set_anykernel_flasher_developer "$ANYKERNEL_UPDATE_BINARY"
add_anykernel_devicecheck_diagnostics "$ANYKERNEL_UPDATE_BINARY"
patch_anykernel_app_flash_staging "$ANYKERNEL_UPDATE_BINARY"
patch_anykernel_slot_detection \
  "$ANYKERNEL_UPDATE_BINARY" \
  "${ANYKERNEL_STAGE}/tools/ak3-core.sh" \
  "${SCRIPT_DIR}/templates/detect-slot.sh"

if [[ "$KPM_ENABLED" == true || "$SOC" == sm8650 ]]; then
  MAGISK_BUSYBOX_DESTINATION="${ANYKERNEL_STAGE}/tools/busybox"
  if [[ "$KPM_ENABLED" == true ]]; then
    KSU_CHECKOUT_NAME="$(basename "${KSU_REPO%.git}")"
    KSU_ARM64_BUSYBOX="${SOC}/${KSU_CHECKOUT_NAME}/userspace/ksud/bin/aarch64/busybox"
    if [[ -e "$KSU_ARM64_BUSYBOX" ]]; then
      install_anykernel_arm64_busybox "$KSU_ARM64_BUSYBOX" "$MAGISK_BUSYBOX_DESTINATION"
      MAGISK_BUSYBOX_DESTINATION=""
    else
      echo "[+] SukiSU checkout does not bundle arm64 BusyBox. Using verified Magisk v${MAGISK_TOOLS_VERSION} BusyBox."
    fi
  fi

  install_anykernel_arm64_magiskboot \
    "$MAGISK_APK_URL" \
    "$MAGISK_APK_SHA256" \
    "$MAGISKBOOT_ARM64_SHA256" \
    "${ANYKERNEL_STAGE}/tools/magiskboot" \
    "$MAGISK_APK_PATH" \
    "$MAGISK_BUSYBOX_DESTINATION" \
    "$MAGISK_BUSYBOX_ARM64_SHA256"
  prepare_anykernel_arm64_toolset "${ANYKERNEL_STAGE}/tools"
  ANYKERNEL_BUSYBOX_ABI="arm64"
  ARM64_TOOLSET_REQUIRED=true
fi
ANYKERNEL_BUSYBOX_SHA256="$(sha256sum "${ANYKERNEL_STAGE}/tools/busybox" | awk '{print $1}')"
ANYKERNEL_MAGISKBOOT_SHA256="$(sha256sum "${ANYKERNEL_STAGE}/tools/magiskboot" | awk '{print $1}')"
add_anykernel_preflight_diagnostics \
  "$ANYKERNEL_UPDATE_BINARY" \
  "$ANYKERNEL_BUSYBOX_ABI" \
  "$ARM64_TOOLSET_REQUIRED"

rm -rf "$ASSET_DIR"
mkdir -p "$ASSET_DIR"

RUN_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
if [[ "$GITHUB_RUN_ID" == local ]]; then RUN_URL=local; fi
performance="$(python3 "$SCRIPT_DIR/kernel_tuning.py" package "$SOC/out/.config" "$ANYKERNEL_STAGE")"
jq -n \
  --argjson performance "$performance" \
  --arg profile_id "$PROFILE_ID" \
  --arg target "$TARGET_NAME" \
  --arg device_codenames "$DEVICE_CODENAMES" \
  --arg accepted_device_ids "$DEVICE_NAMES" \
  --arg android_versions "$SUPPORTED_ANDROID_VERSIONS" \
  --argjson android_batch_build "$([[ "$ANDROID_BATCH_BUILD" == 1 ]] && echo true || echo false)" \
  --arg soc "$SOC" \
  --arg source "$SOURCE_NAME" \
  --arg branch "$KERNEL_BRANCH" \
  --arg modules_branch "$MODULES_BRANCH" \
  --arg kernel_commit "$KERNEL_COMMIT" \
  --arg modules_commit "$MODULES_COMMIT" \
  --arg rom_release "${ROM_RELEASE:-}" \
  --arg clang "$CLANG_VERSION" \
  --arg kernel_make_flags "$KERNEL_MAKE_FLAGS" \
  --argjson rom_gki_module_compat "$([[ "$ROM_GKI_MODULE_COMPAT" == 1 ]] && echo true || echo false)" \
  --arg root_solution "$KSU_TYPE" \
  --argjson kpm_enabled "$KPM_ENABLED" \
  --arg kpm_patch_version "$([[ "$KPM_ENABLED" == true ]] && echo "$KPM_PATCH_VERSION" || true)" \
  --arg kpm_tools_sha256 "$([[ "$KPM_ENABLED" == true ]] && echo "$KPM_TOOLS_SHA256" || true)" \
  --arg kpm_payload_commit "$([[ "$KPM_ENABLED" == true ]] && echo "$KPM_PAYLOAD_COMMIT" || true)" \
  --arg kpm_payload_sha256 "$([[ "$KPM_ENABLED" == true ]] && echo "$KPM_PAYLOAD_SHA256" || true)" \
  --arg ksu_repo "$KSU_REPO" \
  --arg ksu_ref "$KSU_REF" \
  --arg ksu_commit "$KSU_COMMIT" \
  --arg ksu_uapi_version "$KSU_UAPI_VERSION" \
  --arg ksu_uapi_patch_sha256 "$KSU_UAPI_PATCH_SHA256" \
  --arg manager_certificate_sha256 "$([[ "$ROOT_FLAVOR" == finasu ]] && echo "$FINASU_MANAGER_CERT_SHA256" || true)" \
  --arg manager_release "$([[ "$ROOT_FLAVOR" == finasu ]] && echo "$FINASU_RELEASE" || true)" \
  --arg manager_apk_url "$([[ "$ROOT_FLAVOR" == finasu ]] && echo "$FINASU_MANAGER_URL" || true)" \
  --arg manager_apk_sha256 "$([[ "$ROOT_FLAVOR" == finasu ]] && echo "$FINASU_MANAGER_APK_SHA256" || true)" \
  --arg finasu_compat_patch_sha256 "$([[ "$ROOT_FLAVOR" == finasu ]] && sha256sum "${SCRIPT_DIR}/patches/finasu-netisolate-stack.patch" | awk '{print $1}' || true)" \
  --arg finasu_hook_backend "$FINASU_HOOK_BACKEND" \
  --arg susfs_ref "$SUSFS_REF" \
  --arg susfs_commit "$SUSFS_COMMIT" \
  --arg susfs_version "$SUSFS_VERSION" \
  --arg security_fixes "${SECURITY_FIXES:-}" \
  --arg nomount_ref "$NOMOUNT_REF" \
  --arg nomount_repo "$NOMOUNT_REPO" \
  --arg nomount_commit "$NOMOUNT_COMMIT" \
  --arg nomount_version "$NOMOUNT_VERSION" \
  --arg zeromount_repo "$ZEROMOUNT_REPO" \
  --arg zeromount_commit "$ZEROMOUNT_COMMIT" \
  --arg zeromount_gki_tag "$ZEROMOUNT_GKI_TAG" \
  --arg zeromount_patch_sha256 "$ZEROMOUNT_PATCH_SHA256" \
  --arg anykernel_commit "$ANYKERNEL_COMMIT" \
  --arg anykernel_busybox_abi "$ANYKERNEL_BUSYBOX_ABI" \
  --arg anykernel_busybox_sha256 "$ANYKERNEL_BUSYBOX_SHA256" \
  --arg anykernel_magiskboot_version "$MAGISK_TOOLS_VERSION" \
  --arg anykernel_magiskboot_sha256 "$ANYKERNEL_MAGISKBOOT_SHA256" \
  --arg builder_commit "$GITHUB_SHA" \
  --arg run_url "$RUN_URL" \
  --arg built_at "$BUILD_TIMESTAMP" \
  --arg build_label "$BUILD_LABEL" \
  --arg package_name "$ZIP_NAME" \
  '{
    profile_id: $profile_id,
    performance: $performance,
    target: $target,
    device_codenames: ($device_codenames | split(" ")),
    accepted_device_ids: ($accepted_device_ids | split(" ")),
    supported_android_versions: $android_versions,
    android_batch_build: $android_batch_build,
    soc: $soc,
    source: $source,
    branch: $branch,
    modules_branch: $modules_branch,
    kernel_commit: $kernel_commit,
    modules_commit: $modules_commit,
    rom_release: $rom_release,
    clang: $clang,
    device_kernel_make_flags: ($kernel_make_flags | split(" ") | map(select(length > 0))),
    rom_gki_module_compat: $rom_gki_module_compat,
    root_solution: $root_solution,
    kpm_enabled: $kpm_enabled,
    kpm_patch_version: $kpm_patch_version,
    kpm_tools_sha256: $kpm_tools_sha256,
    kpm_payload_commit: $kpm_payload_commit,
    kpm_payload_sha256: $kpm_payload_sha256,
    kernelsu_repository: $ksu_repo,
    kernelsu_ref: $ksu_ref,
    kernelsu_commit: $ksu_commit,
    kernelsu_uapi_version: $ksu_uapi_version,
    kernelsu_uapi_patch_sha256: $ksu_uapi_patch_sha256,
    manager_certificate_sha256: $manager_certificate_sha256,
    manager_reference_release: $manager_release,
    manager_apk_url: $manager_apk_url,
    manager_apk_sha256: $manager_apk_sha256,
    finasu_compat_patch_sha256: $finasu_compat_patch_sha256,
    finasu_hook_backend: $finasu_hook_backend,
    susfs_ref: $susfs_ref,
    susfs_commit: $susfs_commit,
    susfs_version: $susfs_version,
    security_fixes: ($security_fixes | split(" ") | map(select(length > 0))),
    nomount_ref: $nomount_ref,
    nomount_repository: $nomount_repo,
    nomount_commit: $nomount_commit,
    nomount_version: $nomount_version,
    zeromount_patch_repository: $zeromount_repo,
    zeromount_patch_commit: $zeromount_commit,
    zeromount_gki_tag: $zeromount_gki_tag,
    zeromount_patch_sha256: $zeromount_patch_sha256,
    anykernel_commit: $anykernel_commit,
    anykernel_busybox_abi: $anykernel_busybox_abi,
    anykernel_busybox_sha256: $anykernel_busybox_sha256,
    anykernel_magiskboot_version: $anykernel_magiskboot_version,
    anykernel_magiskboot_sha256: $anykernel_magiskboot_sha256,
    builder_commit: $builder_commit,
    workflow_run: $run_url,
    built_at_utc: $built_at,
    build_label: $build_label,
    package_name: $package_name
  }' > "$ASSET_DIR/build-info.json"

cp "$ASSET_DIR/build-info.json" "${ANYKERNEL_STAGE}/build-info.json"
cp "${SOC}/out/arch/arm64/boot/Image" "${ANYKERNEL_STAGE}/Image"

(
  cd "$ANYKERNEL_STAGE"
  zip -r9 "${ASSET_DIR}/${ZIP_NAME}.zip" . -x .git/\* .github/\*
)
zip -T "$ASSET_DIR/${ZIP_NAME}.zip" >/dev/null

IMAGE_ASSET="Image-${ZIP_NAME}"
cp "${SOC}/out/arch/arm64/boot/Image" "${ASSET_DIR}/${IMAGE_ASSET}"

# Keep the notes short. All commits and hashes are in build-info.json.
{
  echo "## Build profile"
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| **Build** | $BUILD_LABEL |"
  echo "| **Device** | $TARGET_NAME ($DEVICE_CODENAMES) |"
  echo "| **ROM** | ${ROM_RELEASE:-$SOURCE_NAME, branch $KERNEL_BRANCH} |"
  echo "| **Android** | ${SUPPORTED_ANDROID_VERSIONS:-unknown} |"
  if [[ -n "$KSU_COMMIT" ]]; then
    echo "| **Root** | ${KSU_TYPE%%-with*} $KSU_REF (\`${KSU_COMMIT:0:12}\`) |"
  else
    echo "| **Root** | No root changes |"
  fi
  if [[ -n "$SUSFS_VERSION" ]]; then
    echo "| **SUSFS** | v$SUSFS_VERSION |"
  fi
  if [[ -n "$NOMOUNT_VERSION" ]]; then
    if [[ "$ROOT_FLAVOR" == finasu ]]; then
      echo "| **NoMount** | $NOMOUNT_REF |"
    else
      echo "| **NoMount** | v$NOMOUNT_VERSION |"
    fi
  fi
  if [[ -n "$ZEROMOUNT_COMMIT" ]]; then
    echo "| **ZeroMount** | \`${ZEROMOUNT_COMMIT:0:12}\` |"
  fi
  if [[ "$KPM_ENABLED" == true ]]; then
    echo "| **KPM** | $KPM_PATCH_VERSION |"
  fi
  if [[ "$ROOT_FLAVOR" == finasu ]]; then
    echo "| **Manager** | [$FINASU_MANAGER_APK]($FINASU_MANAGER_URL) |"
  fi
  if [[ -n "${SECURITY_FIXES:-}" ]]; then
    echo "| **Security fixes** | ${SECURITY_FIXES// /, } |"
  fi
  if [[ "$(jq -r '.kernel.rcu_lazy // empty' <<< "$performance")" == Enable ]]; then
    echo "| **Lazy RCU** | On |"
  fi
  tuning="$(jq -r '[(.kernel, .runtime) // {} | to_entries[] | select(.key != "rcu_lazy") | "\(.key)=\(.value)"] | join(", ")' <<< "$performance")"
  if [[ -n "$tuning" ]]; then
    echo "| **Tuning** | $tuning |"
  fi
  echo
  echo "**Before flashing**"
  echo
  echo "- Only flash this on the device and ROM version above, and keep a backup of your current boot image."
  echo "- It replaces only the kernel Image; it does not replace the ROM's system_dlkm or vendor_dlkm modules."
  if [[ "$ROOT_FLAVOR" == finasu ]]; then
    echo "- Install the Manager listed above together with this kernel."
  fi
  if [[ "$ENABLE_NOMOUNT" == 1 && "$ROOT_FLAVOR" == finasu ]]; then
    echo "- To use NoMount, select it in the Manager's mounting settings."
  fi
  if [[ "$ROM_GKI_MODULE_COMPAT" == 1 ]]; then
    echo "- This build accepts the ROM's own system modules (needed for Wi-Fi), which reduces kernel module protection."
  fi
} > "$ASSET_DIR/release-notes.md"

(
  cd "$ASSET_DIR"
  sha256sum "${ZIP_NAME}.zip" "$IMAGE_ASSET" build-info.json > SHA256SUMS
)

test -s "$ASSET_DIR/${ZIP_NAME}.zip"
test -s "$ASSET_DIR/$IMAGE_ASSET"
test -s "$ASSET_DIR/SHA256SUMS"
