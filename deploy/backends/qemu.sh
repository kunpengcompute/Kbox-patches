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
# 后端：qemu（assemble_cvd + 直接启动 qemu）
#
# launch_cvd 实际只做两件事：组装镜像（assemble_cvd）和拉起 VMM/宿主机进程
# （run_cvd）。这里把两步拆开，只调用 assemble_cvd 组装，随后直接拉起
# qemu，不经过 launch_cvd/run_cvd。是否额外启动 socket_vsock_proxy 由
# cvdctl.sh 的 --launch-mode 决定，与本脚本无关。
#
# 由 cvdctl.sh 调用，不要单独执行。输入环境变量：
#   CVD_DIR       版本目录（含 bin/ etc/）
#   CVD_VER       a14|a15|a16
#   CVD_SLOT      实例号 N（CID=N+2，tap 后缀 0N）
#   CVD_ROOT      本实例根目录（内含 cuttlefish/ cuttlefish_assembly/）
#   CVD_IMAGE_DIR 镜像目录（内含 boot.img/super.img 等）
#   CVD_CPUS      可选，默认 4
#   CVD_MEM_MB    可选，默认 8192
#   CVD_WIDTH/CVD_HEIGHT/CVD_DPI/CVD_REFRESH 可选，显示规格，默认 720/1280/320/30
# 位置参数：透传给 assemble_cvd 的额外参数。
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

# 显示规格与 stratovirt 后端保持一致：统一走 noop 显示枚举路径，宽高/密度/刷新率
# 通过 androidboot.lcd_* 传给 guest 的 HWC3 findNoOpDisplays（ro.boot.lcd_*）。
DISPLAY_BOOTCONFIG="androidboot.hardware.hwcomposer.display_finder_mode=noop"
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.lcd_width=$CVD_WIDTH"
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.lcd_height=$CVD_HEIGHT"
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.lcd_density=$CVD_DPI"
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.lcd_refresh_hz=$CVD_REFRESH"
# 每实例静态网络：由实例号（CID=实例号+2）预先分配，固定不变。
# guest 侧 Connectivity 读取 ro.boot.eth1_static_*，把 eth1 以静态方式交给
# IpClient/NetworkAgent，host 不再需要 dnsmasq 提供 DHCP/DNS。
NET_OCTET=$((97 + CVD_SLOT))
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.eth1_static_ip=192.168.$NET_OCTET.100/24"
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.eth1_static_gw=192.168.$NET_OCTET.1"
DISPLAY_BOOTCONFIG="$DISPLAY_BOOTCONFIG androidboot.eth1_static_dns=223.5.5.5,114.114.114.114"
args+=(--extra_bootconfig_args="$DISPLAY_BOOTCONFIG")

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

# 2. 直接拉起 qemu，host 上只保留 VMM。
INST="$CVD_ROOT/cuttlefish/instances/cvd-$CVD_SLOT"
CID=$((CVD_SLOT + 2))
SUFFIX=$(printf '%02d' "$CVD_SLOT")
mkdir -p "$INST/internal"
case "$CVD_VER" in
    a14) NPORTS=10 ;;
    *)   NPORTS=31 ;;
esac

if [ "$CVD_VER" = "a14" ]; then
    QEMU=/usr/bin/qemu-system-aarch64
    DISK0="$INST/overlay.img"
    DISK1="$INST/persistent_composite.img"
    DISK2="$INST/sdcard.img"
else
    QEMU="$CVD_DIR/bin/aarch64-linux-gnu/qemu/qemu-system-aarch64"
    DISK0="$INST/overlay.img"
    DISK1="$INST/persistent_composite_overlay.img"
    DISK2="$INST/sdcard_overlay.img"
fi
[ -x "$QEMU" ] || {
    echo "错误：找不到 qemu（$QEMU）" >&2
    exit 1
}
for f in "$DISK0" "$DISK1" "$DISK2"; do
    [ -f "$f" ] || {
        echo "错误：缺少磁盘 $f" >&2
        exit 1
    }
done

qemu_args=(
    -name "guest=cvd-$CVD_SLOT,debug-threads=on"
    -machine virt,accel=kvm,gic-version=3,usb=off,dump-guest-core=off
    -cpu host
    -smp "$CPUS,cores=$CPUS,threads=1"
    -m "${MEM_MB}M"
    -no-user-config
    -nodefaults
    -no-shutdown
    -rtc base=utc
    -boot strict=on
    -display none
    -device virtio-gpu-pci,id=gpu0,xres="$CVD_WIDTH",yres="$CVD_HEIGHT"
)

# a15/a16：一个多端口 virtio-serial 控制器；a14：每个 hvc 独立控制器。
if [ "$CVD_VER" = "a14" ]; then
    for i in $(seq 0 $((NPORTS - 1))); do
        qemu_args+=(
            -chardev "null,id=hvc$i"
            -device "virtio-serial-pci-non-transitional,max_ports=1,id=virtio-serial$i"
            -device "virtconsole,bus=virtio-serial$i.0,chardev=hvc$i"
        )
    done
else
    qemu_args+=(
        -device "virtio-serial-pci-non-transitional,max_ports=$NPORTS,id=virtio-serial"
    )
    for i in $(seq 0 $((NPORTS - 1))); do
        qemu_args+=(
            -chardev "null,id=hvc$i"
            -device "virtconsole,bus=virtio-serial.0,chardev=hvc$i"
        )
    done
fi

if [ "$CVD_VER" = "a14" ]; then
    DISK_FORMATS=(qcow2 raw raw)
else
    DISK_FORMATS=(qcow2 qcow2 qcow2)
fi

qemu_args+=(
    -drive "file=$DISK0,if=none,id=drive0,aio=threads,format=${DISK_FORMATS[0]}"
    -device virtio-blk-pci-non-transitional,drive=drive0,id=virtio-disk0,bootindex=1
    -drive "file=$DISK1,if=none,id=drive1,aio=threads,format=${DISK_FORMATS[1]}"
    -device virtio-blk-pci-non-transitional,drive=drive1,id=virtio-disk1
    -drive "file=$DISK2,if=none,id=drive2,aio=threads,format=${DISK_FORMATS[2]}"
    -device virtio-blk-pci-non-transitional,drive=drive2,id=virtio-disk2
    -device "vhost-vsock-pci-non-transitional,guest-cid=$CID"
    -netdev "tap,id=hostnet0,ifname=cvd-mtap-$SUFFIX,script=no,downscript=no"
    -device virtio-net-pci-non-transitional,netdev=hostnet0,id=net0,mac=00:1a:11:e0:cf:00
    -netdev "tap,id=hostnet1,ifname=cvd-etap-$SUFFIX,script=no,downscript=no"
    -device virtio-net-pci-non-transitional,netdev=hostnet1,id=net1,mac=00:1a:11:e1:cf:00
)
if [ "$CVD_VER" = "a14" ]; then
    qemu_args+=(
        -netdev "tap,id=hostnet2,ifname=cvd-wtap-$SUFFIX,script=no,downscript=no"
        -device virtio-net-pci-non-transitional,netdev=hostnet2,id=net2,mac=00:1a:11:e2:cf:00
    )
fi
qemu_args+=(
    -object rng-random,id=objrng0,filename=/dev/urandom
    -device virtio-rng-pci-non-transitional,rng=objrng0,id=rng0,max-bytes=1024,period=2000
)
if [ "$CVD_VER" != "a14" ]; then
    qemu_args+=(-L "$CVD_DIR/usr/share/qemu/aarch64-linux-gnu")
fi
qemu_args+=(-bios "$CVD_DIR/etc/bootloader_aarch64/bootloader.qemu")

exec "$QEMU" "${qemu_args[@]}"
