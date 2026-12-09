#!/bin/bash
# Copyright 2026 Huawei Technologies Co., Ltd.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Build cuttlefish for arm64 target with patches applied.
#
# Usage:
#   ./build_cf.sh <AOSP_ROOT> [ANDROID_VERSION] [TARGET] [TARGET_TYPE] [--damon] [--trim-host-processes=true|false]
#
#   AOSP_ROOT       : (required) absolute path to AOSP source tree
#   ANDROID_VERSION : (optional) target Android version: a14|a15|a16, default: a14
#   TARGET          : (optional) lunch target override, auto-detected by version
#   TARGET_TYPE     : (optional) build variant: user|userdebug|eng, default: eng
#   --damon         : (optional) build DAMON kernel and replace prebuilt kernel/modules
#   --trim-host-processes=true|false
#                   : (optional) trim host processes or not. default: false (keep them)
#                     a14   -> config_server + modem_simulator
#                     a15/16-> secure_env
#                     a14 的 secure_env 裁剪是后续 patch 的前提，始终应用，不受该开关影响
#                     true : 应用当前全部补丁（最新状态）
#                     false: 按白名单只应用 afc2be3 基线实际生效的补丁，并叠加 PR #510，
#                            AOSP 源码回到该基线叠加后的状态；之后新增的补丁默认不应用
#                            （仅影响 AOSP 补丁集，host 脚本与文档不受影响）
#
# Examples:
#   ./build_cf.sh /home/user/aosp
#   ./build_cf.sh /home/user/aosp a16
#   ./build_cf.sh /home/user/aosp a14 aosp_cf_arm64_only_phone eng

set -euo pipefail

# ── DAMON / trim-host-processes 选项解析 ───────────────
DAMON_MODE=false
TRIM_HOST_PROCESSES=""    # empty: use version default below
ARGS=()
for arg in "$@"; do
    case "$arg" in
        --damon)
            DAMON_MODE=true ;;
        --trim-host-processes=true|--trim-host-processes=false)
            TRIM_HOST_PROCESSES="${arg#*=}" ;;
        --trim-host-processes*)
            echo "ERROR: invalid '$arg', use --trim-host-processes=true or --trim-host-processes=false."
            exit 1 ;;
        *)
            ARGS+=("$arg") ;;
    esac
done
set -- ${ARGS[@]+"${ARGS[@]}"}

# ── arguments ──────────────────────────────────────────────
AOSP_ROOT="${1:?Usage: $0 <AOSP_ROOT> [ANDROID_VERSION] [TARGET] [TARGET_TYPE]}"
ANDROID_VERSION="${2:-a14}"

if [ ! -d "$AOSP_ROOT" ]; then
    echo "ERROR: AOSP_ROOT '$AOSP_ROOT' does not exist."
    exit 1
fi
AOSP_ROOT="$(cd "$AOSP_ROOT" && pwd -P)"

# ── version-specific defaults ──────────────────────────────
case "$ANDROID_VERSION" in
    a14)
        UBOOT_REV="b3cc1cd24d1b30b8965bbe71bae97fec319fc526"
        UBOOT_CLANG_VERSION="clang-r487747c"
        DEFAULT_TARGET="aosp_cf_arm64_only_phone"
        TARGET="${3:-$DEFAULT_TARGET}"
        TARGET_TYPE="${4:-eng}"
        # a14 does not need secure_env; that trim is mandatory for later a14 patches.
        # config_server / modem_simulator are kept by default (formal solution).
        TRIM_HOST_PROCESSES="${TRIM_HOST_PROCESSES:-false}"
        ;;
    a15)
        UBOOT_REV="1ed8f8bde33ebbe2d12ccec4d882810bdbd3c3dd"
        UBOOT_CLANG_VERSION="clang-r530567"
        DEFAULT_TARGET="aosp_cf_arm64_only_phone"
        TARGET="${3:-$DEFAULT_TARGET}"
        TARGET_TYPE="${4:-eng}"
        # a15 keeps secure_env by default (keymaster/gatekeeper/oemlock/keymint FIFOs)
        TRIM_HOST_PROCESSES="${TRIM_HOST_PROCESSES:-false}"
        ;;
    a16)
        UBOOT_REV="7b79f5b573949b55c0c794ee971a57849ad6ec1c"
        UBOOT_CLANG_VERSION="clang-r563880c"
        DEFAULT_TARGET="aosp_cf_arm64_only_phone"
        TARGET="${3:-$DEFAULT_TARGET}"
        TARGET_TYPE="${4:-eng}"
        # a16 keeps secure_env by default (keymaster/gatekeeper/oemlock/keymint FIFOs)
        TRIM_HOST_PROCESSES="${TRIM_HOST_PROCESSES:-false}"
        ;;
    *)
        echo "ERROR: Unsupported ANDROID_VERSION '$ANDROID_VERSION'. Use 'a14', 'a15' or 'a16'."
        exit 1
        ;;
esac

# ── paths ───────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PATCH_ROOT="$SCRIPT_DIR/patchForCuttlefish-$ANDROID_VERSION"
KERNEL_ROOT="${KERNEL_ROOT:-$SCRIPT_DIR/../kernelForCuttlefish}"
KERNEL_VER_DIR="$KERNEL_ROOT/kernelForCuttlefish-$ANDROID_VERSION"
ENVD_BINARY="$SCRIPT_DIR/envd-android-arm64"
CF_DIR="$AOSP_ROOT/device/google/cuttlefish"
ENVD_DEST="$CF_DIR/envd/envd-android-arm64"
UBOOT_SRC="$AOSP_ROOT/u-boot"
UBOOT_OUT="${OUT_DIR:-$AOSP_ROOT/out}/bootloader-stratovirt"
UBOOT_QEMU_OUT="${OUT_DIR:-$AOSP_ROOT/out}/bootloader-qemu"
UBOOT_CROSVM_OUT="${OUT_DIR:-$AOSP_ROOT/out}/bootloader-crosvm"
for uboot_out_var in UBOOT_OUT UBOOT_QEMU_OUT UBOOT_CROSVM_OUT; do
    if [[ "${!uboot_out_var}" != /* ]]; then
        printf -v "$uboot_out_var" '%s' "$AOSP_ROOT/${!uboot_out_var}"
    fi
done
PREBUILTS_BOOTLOADER_DIR="$AOSP_ROOT/device/google/cuttlefish_prebuilts/bootloader"
UBOOT_REPO_URL="${UBOOT_REPO_URL:-https://android.googlesource.com/platform/external/u-boot}"
UBOOT_CLANG_BIN="${UBOOT_CLANG_BIN:-$AOSP_ROOT/prebuilts/clang/host/linux-x86/$UBOOT_CLANG_VERSION/bin}"
JOBS="${JOBS:-$(nproc)}"

prepare_uboot_source() {
    for tool in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump llvm-strip; do
        if [ ! -x "$UBOOT_CLANG_BIN/$tool" ]; then
            echo "ERROR: missing $UBOOT_CLANG_BIN/$tool; set UBOOT_CLANG_BIN to the Clang bin directory."
            return 1
        fi
    done
    for source_file in external/dtc/libfdt/libfdt.h bootable/libbootloader/libxbc/libxbc.c; do
        if [ ! -f "$AOSP_ROOT/$source_file" ]; then
            echo "ERROR: missing AOSP source dependency: $AOSP_ROOT/$source_file"
            return 1
        fi
    done
    if [ ! -e "$UBOOT_SRC/.git" ]; then
        if [ -e "$UBOOT_SRC" ]; then
            echo "ERROR: $UBOOT_SRC exists and is not a Git checkout."
            return 1
        fi
        git init -q "$UBOOT_SRC"
    fi
    if ! git -C "$UBOOT_SRC" rev-parse --verify HEAD >/dev/null 2>&1; then
        echo "  Fetching U-Boot source at $UBOOT_REV ..."
        git -C "$UBOOT_SRC" fetch --depth=1 "$UBOOT_REPO_URL" "$UBOOT_REV"
        git -C "$UBOOT_SRC" checkout -q --detach FETCH_HEAD
    fi
    if [ "$(git -C "$UBOOT_SRC" rev-parse HEAD)" != "$UBOOT_REV" ]; then
        echo "ERROR: $UBOOT_SRC must be at $UBOOT_REV for $ANDROID_VERSION."
        return 1
    fi
}

build_stratovirt_bootloader() (
    export PATH="$UBOOT_CLANG_BIN:$PATH"
    ROOT_DIR="$AOSP_ROOT"
    # Reuse the same configuration as the native U-Boot Bazel target.
    source "$UBOOT_SRC/build.config.stratovirt.aarch64"
    export KCONFIG_CONFIG="$UBOOT_SRC/configs/$DEFCONFIG"
    local defconfig_path="$KCONFIG_CONFIG"
    trap 'rm -f "$defconfig_path"' EXIT
    # Native build configs split command arguments across lines.
    eval "${PRE_DEFCONFIG_CMDS//$'\n'/ }"
    unset KCONFIG_CONFIG

    local make_args=(
        -C "$UBOOT_SRC" O="$UBOOT_OUT" ARCH=arm
        HOSTCC=cc CC=clang CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=llvm-
        LD=ld.lld AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy
        OBJDUMP=llvm-objdump STRIP=llvm-strip
    )
    make "${make_args[@]}" "$DEFCONFIG"
    if ! grep -qx 'CONFIG_STRATOVIRT_MEM_MAP=y' "$UBOOT_OUT/.config" ||
        grep -qx 'CONFIG_CROSVM_MEM_MAP=y' "$UBOOT_OUT/.config"; then
        echo "ERROR: U-Boot configuration did not select the StratoVirt memory map."
        return 1
    fi
    make "${make_args[@]}" -j"$JOBS" u-boot.bin
    install -D -m 644 "$UBOOT_OUT/u-boot.bin" "$CF_DIR/build/bootloader/bootloader.stratovirt"
    install -m 644 "$UBOOT_SRC/Licenses/gpl-2.0.txt" "$CF_DIR/build/bootloader/LICENSE"
)

build_uboot_variant() (
    local build_config="$1"
    local out_dir="$2"
    export PATH="$UBOOT_CLANG_BIN:$PATH"
    ROOT_DIR="$AOSP_ROOT"
    # Reuse the same configuration as the native U-Boot Bazel target.
    source "$UBOOT_SRC/$build_config"
    export KCONFIG_CONFIG="$UBOOT_SRC/configs/$DEFCONFIG"
    local defconfig_path="$KCONFIG_CONFIG"
    trap 'rm -f "$defconfig_path"' EXIT
    # Native build configs split command arguments across lines.
    eval "${PRE_DEFCONFIG_CMDS//$'\n'/ }"
    unset KCONFIG_CONFIG

    local make_args=(
        -C "$UBOOT_SRC" O="$out_dir" ARCH=arm
        HOSTCC=cc CC=clang CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=llvm-
        LD=ld.lld AR=llvm-ar NM=llvm-nm OBJCOPY=llvm-objcopy
        OBJDUMP=llvm-objdump STRIP=llvm-strip
    )
    make "${make_args[@]}" "$DEFCONFIG"
    make "${make_args[@]}" -j"$JOBS" u-boot.bin
)

# Rebuild the qemu/crosvm U-Boot images that used to be patched as prebuilt
# binaries. The oemlock bypass now comes from the u-boot-0002 source patch.
build_prebuilt_bootloaders() {
    if ! grep -q "Cuttlefish can boot without secure_env" \
        "$UBOOT_SRC/boot/android_bootloader_oemlock.c"; then
        echo "ERROR: U-Boot oemlock bypass patch is not applied."
        return 1
    fi

    echo "  Building qemu_aarch64 bootloader..."
    build_uboot_variant build.config.qemu.aarch64 "$UBOOT_QEMU_OUT"
    if ! grep -qx 'CONFIG_ANDROID_BOOTLOADER_OEMLOCK_CONSOLE=y' "$UBOOT_QEMU_OUT/.config"; then
        echo "ERROR: qemu_aarch64 U-Boot does not enable the oemlock console."
        return 1
    fi

    echo "  Building crosvm_aarch64 bootloader..."
    build_uboot_variant build.config.crosvm.aarch64 "$UBOOT_CROSVM_OUT"
    if ! grep -qx 'CONFIG_ANDROID_BOOTLOADER_OEMLOCK_CONSOLE=y' "$UBOOT_CROSVM_OUT/.config"; then
        echo "ERROR: crosvm_aarch64 U-Boot does not enable the oemlock console."
        return 1
    fi

    install -D -m 644 "$UBOOT_QEMU_OUT/u-boot.bin" \
        "$PREBUILTS_BOOTLOADER_DIR/qemu_aarch64/u-boot.bin"
    install -D -m 644 "$UBOOT_CROSVM_OUT/u-boot.bin" \
        "$PREBUILTS_BOOTLOADER_DIR/crosvm_aarch64/u-boot.bin"
    echo "  Installed qemu/crosvm bootloaders into cuttlefish_prebuilts."
}

# ── validate ───────────────────────────────────────────────
if [ ! -d "$PATCH_ROOT" ]; then
    echo "ERROR: patch directory not found: $PATCH_ROOT"
    exit 1
fi

if [ ! -f "$ENVD_BINARY" ]; then
    echo "ERROR: envd binary not found: $ENVD_BINARY"
    exit 1
fi

prepare_uboot_source

echo "============================================"
echo "  Cuttlefish Build Script"
echo "  AOSP root       : $AOSP_ROOT"
echo "  Android version : $ANDROID_VERSION"
echo "  Target          : $TARGET"
echo "  Variant         : $TARGET_TYPE"
echo "  Trim host procs : $TRIM_HOST_PROCESSES"
echo "============================================"

# ── Step 1: apply all patches ──────────────────────────────
echo ""
# ── [0/5] DAMON 内核构建 (仅 --damon 模式) ──────
if $DAMON_MODE; then
    echo "[0/5] Building DAMON kernel for $ANDROID_VERSION..."
    if [ ! -d "$KERNEL_VER_DIR" ]; then
        echo "ERROR: kernel build directory not found: $KERNEL_VER_DIR"
        echo "       set KERNEL_ROOT to the kernelForCuttlefish directory."
        exit 1
    fi
    bash "$KERNEL_VER_DIR/build.sh" "$AOSP_ROOT"
    bash "$KERNEL_VER_DIR/modules.sh" "$AOSP_ROOT"
    echo "[0/5] DAMON kernel build complete."
    echo ""
fi

echo "[1/5] Applying patches from $PATCH_ROOT ..."

# Auto-discover all unique repo directories from patch paths,
# reset each to clean state before applying patches.
# The relative path under PATCH_ROOT maps to $AOSP_ROOT/<relative-dir>
# as the repo root where patch -p1 is applied.
PATCHED_REPOS=$(find "$PATCH_ROOT" -name '*.patch' -type f | sort | while read -r pf; do
    rel="${pf#$PATCH_ROOT/}"
    dirname "$rel"
done | sort -u)

echo "  Resetting patched repos to clean state..."
for repo in $PATCHED_REPOS; do
    repo_dir="$AOSP_ROOT/$repo"
    if [ -d "$repo_dir" ]; then
        echo "    Reset: $repo"
        git -C "$repo_dir" checkout -q HEAD -- . 2>/dev/null || true
        if [ "$repo" = "u-boot" ]; then
            # Android 15/16 ignore /build*, including this patch-added file.
            git -C "$repo_dir" clean -fqx -- build.config.stratovirt.aarch64
        fi
        git -C "$repo_dir" clean -fdq 2>/dev/null || true
    fi
done

# trim=false 时 a15/a16 不重建 qemu/crosvm bootloader；这里把 prebuilts
# 恢复到仓库原始状态，避免上次 trim=true 构建留下的产物污染基线结果。
if [ "$TRIM_HOST_PROCESSES" != "true" ] && [ "$ANDROID_VERSION" != "a14" ]; then
    prebuilts_repo="$AOSP_ROOT/device/google/cuttlefish_prebuilts"
    if [ -d "$prebuilts_repo" ]; then
        echo "    Reset: device/google/cuttlefish_prebuilts"
        git -C "$prebuilts_repo" checkout -q HEAD -- . 2>/dev/null || true
        git -C "$prebuilts_repo" clean -fdq 2>/dev/null || true
    fi
fi

# Apply all patches using git apply from each repo root.
# git apply is required (not patch) because some patches contain binary diffs
# (GIT binary patch) which the traditional patch tool does not support.
#
# --trim-host-processes 同时决定 AOSP 补丁集的形态：
#   true : 应用全部最新补丁（当前状态）
#   false: 只应用下面的基线白名单，回到 afc2be3 基线并叠加 PR #510 的 AOSP 源码状态
#
# trim=false 白名单：afc2be3 基线实际生效的补丁（相对版本补丁根目录），
# 并叠加 PR #510（a15/a16 恢复 host adb）的修改：
# - a15/a16 不再应用 remove-host-adb，改为应用 openscreen 非以太网链路地址补丁。
# 采用白名单后，新增补丁默认不应用，无需再同步维护跳过清单。
# - a14 的 0012 在 trim=true 分支改名为 *-legacy.patch，基线语义不变。
# - a15/a16 的 trim-secure-env 补丁在基线默认不应用，故不在白名单内。
BASELINE_PATCHES=()
case "$ANDROID_VERSION" in
    a14) BASELINE_PATCHES=(
        "art/art-0001-fix-webview-zygote-crash.patch"
        "device/generic/goldfish-opengl/device-generic-goldfish-opengl-0001-sf-init-by-noop.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0001-enable-e2b.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0002-trim-secure-env.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0003-adapt-qemu-audio.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0004-trim-host-processes.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0005-trim-log-monitoring.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0006-trim-process-restarter.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0007-trim-wifi-hwsim.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0008-trim-webrtc.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0009-configurable-adb-guest-port.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0010-fix-modem-client-lifetime.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0011-build-stratovirt-bootloader.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0012-keep-static-eth-running-legacy.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0013-enable-print.patch"
        "frameworks/base/frameworks-base-0001-fix-anr-cpu-tracker-race.patch"
        "hardware/google/camera/hardware-google-camera-0001-inject-img.patch"
        "packages/modules/adb/packages-modules-adb-0001-configurable-adb-tcp-port.patch"
        "u-boot/u-boot-0001-add-stratovirt-arm64-bootloader.patch"
    ) ;;
    a15) BASELINE_PATCHES=(
        "device/google/cuttlefish/device-google-cuttlefish-0001-enable-e2b.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0002-trim-host.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0003-log-monitoring.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0005-configurable-adb-guest-port.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0006-fix-socket-vsock-proxy-started-init.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0007-fix-modem-client-lifetime.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0008-build-stratovirt-bootloader.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0010-keep-static-eth-running.patch"
        "external/openscreen/external-openscreen-0001-handle-non-ethernet-link-addresses.patch"
        "hardware/google/camera/hardware-google-camera-0001-inject-img.patch"
        "packages/modules/adb/packages-modules-adb-0001-configurable-adb-tcp-port.patch"
        "u-boot/u-boot-0001-add-stratovirt-arm64-bootloader.patch"
    ) ;;
    a16) BASELINE_PATCHES=(
        "device/google/cuttlefish/device-google-cuttlefish-0001-enable-e2b.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0002-trim-host.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0003-trim-log-monitoring.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0005-configurable-adb-guest-port.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0006-fix-modem-client-lifetime.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0007-build-stratovirt-bootloader.patch"
        "device/google/cuttlefish/device-google-cuttlefish-0009-keep-static-eth-running.patch"
        "external/openscreen/external-openscreen-0001-handle-non-ethernet-link-addresses.patch"
        "hardware/google/camera/hardware-google-camera-0001-inject-img.patch"
        "packages/modules/adb/packages-modules-adb-0001-configurable-adb-tcp-port.patch"
        "u-boot/u-boot-0001-add-stratovirt-arm64-bootloader.patch"
    ) ;;
esac

# 白名单自检：基线补丁改名/改编号后必须同步更新 BASELINE_PATCHES，避免 trim=false
# 在无感知的情况下少应用补丁。
if [ "$TRIM_HOST_PROCESSES" != "true" ]; then
    for baseline in "${BASELINE_PATCHES[@]}"; do
        if [ ! -f "$PATCH_ROOT/$baseline" ]; then
            echo "ERROR: trim=false 白名单中的补丁不存在: $baseline"
            echo "       若补丁已改名或改编号，请同步更新 build_cf.sh 中的 BASELINE_PATCHES。"
            exit 1
        fi
    done
fi

should_skip_trim_patch() {
    local rel_path="$1" baseline
    if [ "$TRIM_HOST_PROCESSES" = "true" ]; then
        # legacy 补丁仅用于 trim=false 基线
        if [[ "$rel_path" == *legacy* ]]; then
            return 0
        fi
        return 1
    fi
    # trim=false：仅应用基线白名单内的补丁
    for baseline in "${BASELINE_PATCHES[@]}"; do
        [ "$baseline" = "$rel_path" ] && return 1
    done
    return 0
}

echo "  Applying patches..."
find "$PATCH_ROOT" -name '*.patch' -type f | sort | while read -r patch_file; do
    rel_path="${patch_file#$PATCH_ROOT/}"
    repo_subdir="$(dirname "$rel_path")"
    repo_absdir="$AOSP_ROOT/$repo_subdir"
    if should_skip_trim_patch "$rel_path"; then
        echo "    Skipping: $rel_path (--trim-host-processes=$TRIM_HOST_PROCESSES)"
        continue
    fi
    echo "    Patching: $rel_path"
    (cd "$repo_absdir" && git apply -p1 < "$patch_file") || exit 1
done
echo "  All patches applied."

# ── Step 2: copy envd binary ───────────────────────────────
echo ""

# DAMON mode: remove binder.impl=rust (C binder is built into our kernel)
if $DAMON_MODE; then
    BC="$AOSP_ROOT/device/google/cuttlefish/shared/BoardConfig.mk"
    if grep -q "binder.impl=rust" "$BC"; then
        # Remove only the binder.impl=rust token, keep other flags on the same line
        sed -i "s/ binder.impl=rust//; s/^binder.impl=rust //; s/^BOARD_KERNEL_CMDLINE += binder.impl=rust$//" "$BC"
        sed -i "/^BOARD_KERNEL_CMDLINE += *$/d" "$BC"
        echo "  Removed binder.impl=rust (C binder is built-in)"
    fi
fi

echo "[2/5] Copying envd binary..."
mkdir -p "$(dirname "$ENVD_DEST")"
cp "$ENVD_BINARY" "$ENVD_DEST"
chmod 755 "$ENVD_DEST"
echo "  Copied to $ENVD_DEST"

# Clean up stale .orig backup files from previous patch runs.
# (git apply doesn't create .orig files, but old runs with patch may have left them.)
for repo in $PATCHED_REPOS; do
    repo_dir="$AOSP_ROOT/$repo"
    find "$repo_dir" -name '*.orig' -delete 2>/dev/null || true
done

echo "[3/5] Building bootloaders from U-Boot source..."
build_stratovirt_bootloader
if [ "$ANDROID_VERSION" != "a14" ] && [ "$TRIM_HOST_PROCESSES" = "true" ]; then
    build_prebuilt_bootloaders
fi

# ── Step 4: build ──────────────────────────────────────────
echo ""
echo "[4/5] Building target: $TARGET-$TARGET_TYPE ..."

cd "$AOSP_ROOT"

# Remove personal info from build fingerprint
export BUILD_USERNAME=android-build
export BUILD_HOSTNAME=build-host

# envsetup.sh may use unset variables (TOP); relax -u temporarily
set +u
source build/envsetup.sh
if [ "$ANDROID_VERSION" = "a15" ] || [ "$ANDROID_VERSION" = "a16" ]; then
    lunch "${TARGET}-trunk_staging-${TARGET_TYPE}"
else
    lunch "${TARGET}-${TARGET_TYPE}"
fi
set -u

echo "[5/5] Running 'make dist -j${JOBS}' (with ninja proto pipe fix) ..."
# ARM servers have ninja protobuf pipe instability.
# Setting ANDROID_QUIET_BUILD disables the proto status channel entirely.
ANDROID_QUIET_BUILD=true make dist -j"${JOBS}"

# Check that dist packaged this build's firmware, including its exact contents.
HOST_PACKAGE="${DIST_DIR:-${OUT_DIR:-$AOSP_ROOT/out}/dist}/cvd-host_package.tar.gz"
check_packaged_bootloader() {
    local member="$1"
    local built="$2"
    local found
    found="$(tar -tzf "$HOST_PACKAGE" | grep -E "^(\./)?${member}$")" || found=""
    if [ -z "$found" ] || ! tar -xOf "$HOST_PACKAGE" "$found" | cmp -s - "$built"; then
        echo "ERROR: $HOST_PACKAGE does not contain the newly built $member."
        exit 1
    fi
}
check_packaged_bootloader etc/bootloader_aarch64/bootloader.stratovirt "$UBOOT_OUT/u-boot.bin"
if [ "$ANDROID_VERSION" != "a14" ]; then
    check_packaged_bootloader etc/bootloader_aarch64/bootloader.qemu "$UBOOT_QEMU_OUT/u-boot.bin"
    check_packaged_bootloader etc/bootloader_aarch64/bootloader.crosvm "$UBOOT_CROSVM_OUT/u-boot.bin"
fi

echo ""
echo "============================================"
echo "  Build completed."
if $DAMON_MODE; then
    echo "  DAMON kernel enabled."
fi
echo "  Output artifacts: ${DIST_DIR:-${OUT_DIR:-$AOSP_ROOT/out}/dist}"
echo "============================================"
