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
# 后端：stratovirt（openEuler 包，实测版本 2.6.0）
#
# qemu 之外的第二条启动路径：先用 assemble_cvd 只做镜像组装
# （launch_cvd 会同时拉起 qemu，所以这里不能直接用），再把
# 磁盘转成 raw 后用 stratovirt 直接启动。是否额外启动 socket_vsock_proxy
# 由 cvdctl.sh 的 --launch-mode 决定，与本脚本无关。
#
# 由 cvdctl.sh 调用，不要单独执行。输入环境变量：
#   CVD_DIR    版本目录（含 bin/ etc/ product/）
#   CVD_VER    a14|a15|a16
#   CVD_SLOT   实例号 N（CID=N+2，tap 后缀 0N）
#   CVD_ROOT      本实例根目录（内含 cuttlefish/）
#   CVD_IMAGE_DIR 镜像目录（内含 boot.img/super.img 等）
#   CVD_CPUS   可选，默认 4
#   CVD_MEM_MB 可选，默认 8192
#   CVD_WIDTH/CVD_HEIGHT/CVD_DPI/CVD_REFRESH 可选，显示规格，默认 720/1280/320/30
#   CVD_STRATOVIRT_BIN 可选，stratovirt 可执行文件，默认 /usr/bin/stratovirt
# 位置参数：透传给 assemble_cvd 的额外参数。
#
# StratoVirt 2.6.0 与 qemu 的差异（实测）：
#   - -drive 只支持 raw，不支持 qcow2（无 format/aio 参数），需先转换；
#   - 无 -uuid/-rtc/-boot/-msg/-L/-vnc，-machine 只接受类型；
#   - virtio-gpu-pci 必须显式添加，否则 Android 的 graphics allocator
#     起不来；-smp 的 cores/threads 可用；
#   - PCIe 主机桥是 7fc0000000.pcie（qemu 是 4010000000.pcie），
#     assemble 时必须用 --extra_bootconfig_args 覆盖 androidboot.boot_devices，
#     否则 first-stage init 找不到 /dev/block/by-name/super。
# ============================================================
set -eu

: "${CVD_DIR:?}" "${CVD_VER:?}" "${CVD_SLOT:?}" "${CVD_ROOT:?}"
CPUS="${CVD_CPUS:-4}"
MEM_MB="${CVD_MEM_MB:-8192}"
# 显示规格：guest 的 HWC3 noop 显示路径读取 androidboot.lcd_*，未设置或非法时
# 回落到 720x1280@30 / 320dpi。由 cvdctl.sh 的 --width/--height/--dpi/--refresh 覆盖。
CVD_WIDTH="${CVD_WIDTH:-720}"
CVD_HEIGHT="${CVD_HEIGHT:-1280}"
CVD_DPI="${CVD_DPI:-320}"
CVD_REFRESH="${CVD_REFRESH:-30}"
IMAGE_DIR="${CVD_IMAGE_DIR:-$CVD_DIR/product}"
STRATOVIRT="${CVD_STRATOVIRT_BIN:-/usr/bin/stratovirt}"
BOOTLOADER="$CVD_DIR/etc/bootloader_aarch64/bootloader.stratovirt"
CONFIG="$CVD_ROOT/cuttlefish/assembly/cuttlefish_config.json"
CONFIG_LINK="$CVD_DIR/.cuttlefish_config.json"
INST="$CVD_ROOT/cuttlefish/instances/cvd-$CVD_SLOT"
RAW="$CVD_ROOT/stratovirt"
CID=$((CVD_SLOT + 2))
SUFFIX=$(printf '%02d' "$CVD_SLOT")

[ -x "$STRATOVIRT" ] || {
    echo "错误：找不到 stratovirt（$STRATOVIRT），可用 CVD_STRATOVIRT_BIN 指定" >&2
    exit 1
}
[ -f "$BOOTLOADER" ] || {
    echo "错误：缺少 $BOOTLOADER" >&2
    exit 1
}
QEMU_IMG=$(command -v qemu-img || true)
[ -n "$QEMU_IMG" ] || {
    echo "错误：找不到 qemu-img（用于把 qcow2 转成 stratovirt 需要的 raw）" >&2
    exit 1
}

# 1. 组装镜像（与 qemu 后端使用同一套磁盘布局，只是不启动 VMM）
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
    --system_image_dir="$IMAGE_DIR"
)
if [ "$CVD_VER" != "a14" ]; then
    args+=(
        --enable_host_nfc=false
        --enable_host_uwb=false
        --netsim_bt=false
        --netsim_uwb=false
        --enable_modem_simulator=false
        --enable_wifi=false
    )
fi

cd "$CVD_DIR" || exit 1
# host 包里的 assemble_cvd/unpack_bootimg 是 bionic 二进制，缺少 ANDROID_* 时
# unpack_bootimg 会 abort（launch_cvd 内部会自己设置这三项，这里直接调要补上）。
# CUTTLEFISH_INSTANCE 必须等于实例号，否则 assemble_cvd 会给默认实例 cvd-1 写
# legacy 配置，实例号不为 1 时目录不存在而启动失败；共用 HOME 时先清掉全局软链。
# --extra_bootconfig_args 放在最后，保证覆盖 vm_manager 生成的 boot_devices。
# stratovirt 的 virtio-gpu 没有 xres/yres，DRM 模式是 1024x768@60；这里统一
# 强制走 noop 显示枚举路径，并通过 androidboot.lcd_* 传入宽高/密度/刷新率
# （guest 侧 HWC3 findNoOpDisplays 读取 ro.boot.lcd_*，未设置时回落 720x1280@30）。
# a14 也显式指定 noop，避免裁剪掉 config_server 后 guest 继续等待该服务。
EXTRA_BOOTCONFIG_ARGS="androidboot.boot_devices=7fc0000000.pcie"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.hardware.hwcomposer.display_finder_mode=noop"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.lcd_width=$CVD_WIDTH"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.lcd_height=$CVD_HEIGHT"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.lcd_density=$CVD_DPI"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.lcd_refresh_hz=$CVD_REFRESH"
# 每实例静态网络：由实例号（CID=实例号+2）预先分配，固定不变。
# guest 侧 Connectivity 读取 ro.boot.eth1_static_*，把 eth1 以静态方式交给
# IpClient/NetworkAgent，host 不再需要 dnsmasq 提供 DHCP/DNS。
NET_OCTET=$((97 + CVD_SLOT))
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.eth1_static_ip=192.168.$NET_OCTET.100/24"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.eth1_static_gw=192.168.$NET_OCTET.1"
EXTRA_BOOTCONFIG_ARGS="$EXTRA_BOOTCONFIG_ARGS androidboot.eth1_static_dns=223.5.5.5,114.114.114.114"
rm -f "$CONFIG_LINK"
env CUTTLEFISH_INSTANCE="$CVD_SLOT" HOME="$CVD_DIR" CUTTLEFISH_CONFIG_FILE="$CONFIG" \
    ANDROID_TZDATA_ROOT="$CVD_DIR" ANDROID_DATA="$CVD_DIR" ANDROID_ROOT="$CVD_DIR" \
    "$CVD_DIR/bin/assemble_cvd" "${args[@]}" ${1+"$@"} \
    --extra_bootconfig_args="$EXTRA_BOOTCONFIG_ARGS" || exit 1

# 2. 磁盘转 raw（stratovirt 只接受 raw）
# a14: overlay 是 qcow2，persistent/sdcard 是 raw；
# a15/a16: 三个都是 qcow2 overlay。
mkdir -p "$RAW"
cd "$CVD_DIR" || exit 1
to_raw() {
    "$QEMU_IMG" convert -O raw -S 4k "$1" "$2"
}
to_raw "$INST/overlay.img" "$RAW/os.img"
if [ "$CVD_VER" = "a14" ]; then
    cp --sparse=always "$INST/persistent_composite.img" "$RAW/persistent.img"
    cp --sparse=always "$INST/sdcard.img" "$RAW/sdcard.img"
else
    to_raw "$INST/persistent_composite_overlay.img" "$RAW/persistent.img"
    to_raw "$INST/sdcard_overlay.img" "$RAW/sdcard.img"
fi

# 3. stratovirt 启动
sv=(
    -name "cvd-$CVD_SLOT"
    -machine virt
    -accel kvm
    -cpu host
    -m "${MEM_MB}M"
    -smp "$CPUS,cores=$CPUS,threads=1"
    -drive "file=$BOOTLOADER,if=pflash,unit=0,readonly=true"
    -qmp "unix:/tmp/stratovirt-$CVD_SLOT.sock,server,nowait"
    -serial "file,path=$INST/internal/serial-log-file"
    -drive "id=drive0,file=$RAW/os.img"
    -device virtio-blk-pci,id=virtio-disk0,drive=drive0,bus=pcie.0,addr=0x2,bootindex=1
    -drive "id=drive1,file=$RAW/persistent.img"
    -device virtio-blk-pci,id=virtio-disk1,drive=drive1,bus=pcie.0,addr=0x3
    -drive "id=drive2,file=$RAW/sdcard.img"
    -device virtio-blk-pci,id=virtio-disk2,drive=drive2,bus=pcie.0,addr=0x4
    -device "virtio-gpu-pci,id=gpu0,bus=pcie.0,addr=0x10,max-outputs=1"
    -device virtio-serial-pci,id=virtio-serial0,bus=pcie.0,addr=0x11
    -chardev "file,id=hvc0,path=$INST/internal/kernel-log-file"
    -device virtconsole,id=hvc0,chardev=hvc0
)

# hvc0 = kernel console（落盘到 kernel-log-file），其余端口全部 null。
# 裁剪后的 host 包没有 secure_env/config_server 等进程，不会再创建 keymaster/gatekeeper
# 等 FIFO，因此这里不能使用 pipe chardev。
# 端口数量：a14=10；a15/a16 必须给满 31，strativirt 只创建 n 个 virtconsole 时，
# a15/a16 的 bootloader 会去探测 31 个端口，探测到未定义的端口会触发 stratovirt
# 的 "Invalid port id" 并 panic。
case "$CVD_VER" in
    a14) NPORTS=10 ;;
    *)   NPORTS=31 ;;
esac
for i in $(seq 1 $((NPORTS - 1))); do
    sv+=(-chardev "null,id=hvc$i"
         -device "virtconsole,id=hvc$i,chardev=hvc$i")
done

sv+=(
    -device "vhost-vsock-pci,id=vsock0,guest-cid=$CID,bus=pcie.0,addr=0x6"
    -netdev "tap,id=hostnet0,ifname=cvd-mtap-$SUFFIX"
    -device virtio-net-pci,id=net0,netdev=hostnet0,bus=pcie.0,addr=0x8,mac=00:1a:11:e0:cf:00
    -netdev "tap,id=hostnet1,ifname=cvd-etap-$SUFFIX"
    -device virtio-net-pci,id=net1,netdev=hostnet1,bus=pcie.0,addr=0x9,mac=00:1a:11:e1:cf:00
    -object rng-random,id=objrng0,filename=/dev/urandom
    -device "virtio-rng-pci,id=rng0,rng=objrng0,bus=pcie.0,addr=0x5,max-bytes=1024,period=2000"
)

exec "$STRATOVIRT" "${sv[@]}"
