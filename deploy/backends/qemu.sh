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

# ============================================================
# 后端：qemu（assemble_cvd + run_cvd，不经 launch_cvd）
#
# launch_cvd 实际只做两件事：组装镜像（assemble_cvd）和拉起 VMM/宿主机进程
# （run_cvd）。这里把两步拆开显式执行，镜像目录由 cvdctl.sh 准备好
# （支持直接从 AOSP 镜像 zip 解压）。
#
# 由 cvdctl.sh 调用，不要单独执行。输入环境变量：
#   CVD_DIR       版本目录（含 bin/ etc/）
#   CVD_VER       a14|a15|a16
#   CVD_SLOT      实例号 N（CID=N+2，tap 后缀 0N）
#   CVD_ROOT      本实例根目录（内含 cuttlefish/ cuttlefish_assembly/）
#   CVD_IMAGE_DIR 镜像目录（内含 boot.img/super.img 等）
#   CVD_CPUS      可选，默认 4
#   CVD_MEM_MB    可选，默认 8192
# 位置参数：透传给 assemble_cvd 的额外参数。
# ============================================================
set -eu

: "${CVD_DIR:?}" "${CVD_VER:?}" "${CVD_SLOT:?}" "${CVD_ROOT:?}"
CPUS="${CVD_CPUS:-4}"
MEM_MB="${CVD_MEM_MB:-8192}"
IMAGE_DIR="${CVD_IMAGE_DIR:-$CVD_DIR/product}"
CONFIG="$CVD_ROOT/cuttlefish/assembly/cuttlefish_config.json"
CONFIG_LINK="$CVD_DIR/.cuttlefish_config.json"

# qemu 需要 QEMU 版 bootloader
cp "$CVD_DIR/etc/bootloader_aarch64/bootloader.qemu" "$IMAGE_DIR/bootloader"

args=(
    --resume=false
    --cpus="$CPUS"
    --memory_mb="$MEM_MB"
    --gpu_mode=guest_swiftshader
    --vm_manager=qemu_cli
    --start_webrtc=false
    --adb_mode=native_vsock
    --run_adb_connector=false
    --proxy_fastboot=false
    --start_gnss_proxy=false
    --enable_host_bluetooth=false
    --instance_nums="$CVD_SLOT"
    --instance_dir="$CVD_ROOT/cuttlefish"
    --assembly_dir="$CVD_ROOT/cuttlefish_assembly"
    --system_image_dir="$IMAGE_DIR"
)
if [ "$CVD_VER" != "a14" ]; then
    args+=(
        --enable_host_nfc=false
        --enable_host_uwb=false
        --netsim_bt=false
        --netsim_uwb=false
        --enable_wifi=false
        --enable_modem_simulator=false
    )
fi

cd "$CVD_DIR" || exit 1

# 1. 组装镜像。host 包里的 assemble_cvd/unpack_bootimg 是 bionic 二进制，
#    缺少 ANDROID_* 时会 abort（launch_cvd 内部会自己设置这三项）。
#    CUTTLEFISH_CONFIG_FILE 指向本实例尚不存在的配置，避免读到同一 HOME 下
#    其他实例（或裸 launch_cvd）留下的全局 .cuttlefish_config.json。
#    CUTTLEFISH_INSTANCE 必须等于实例号：assemble_cvd 除写 assembly 配置外，
#    还会给默认实例写一份 legacy 配置，默认实例号取 CUTTLEFISH_INSTANCE（否则为 1），
#    实例号不是 1 时会因 instances/cvd-1 不存在而报 "Unable to write to file"。
#    同一版本目录下多个实例共用 HOME，启动前先删掉全局配置软链，否则第二个实例
#    会因 symlink 已存在而失败。
rm -f "$CONFIG_LINK"
env CUTTLEFISH_INSTANCE="$CVD_SLOT" HOME="$CVD_DIR" CUTTLEFISH_CONFIG_FILE="$CONFIG" \
    ANDROID_TZDATA_ROOT="$CVD_DIR" ANDROID_DATA="$CVD_DIR" ANDROID_ROOT="$CVD_DIR" \
    "$CVD_DIR/bin/assemble_cvd" "${args[@]}" ${1+"$@"} || exit 1

[ -f "$CONFIG" ] || {
    echo "错误：assemble_cvd 未生成 $CONFIG" >&2
    exit 1
}

# 2. 拉起宿主机进程与 qemu。run_cvd 从上面生成的配置读取实例参数，
#    前台运行，由 cvdctl.sh 放到后台。
exec env CUTTLEFISH_INSTANCE="$CVD_SLOT" HOME="$CVD_DIR" CUTTLEFISH_CONFIG_FILE="$CONFIG" \
    ANDROID_TZDATA_ROOT="$CVD_DIR" ANDROID_DATA="$CVD_DIR" ANDROID_ROOT="$CVD_DIR" \
    "$CVD_DIR/bin/run_cvd" --system_image_dir="$IMAGE_DIR"
