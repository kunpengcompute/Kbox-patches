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
# cvdctl.sh —— Cuttlefish 实例管理（assemble_cvd + VMM，不经 launch_cvd）
#
#   cvdctl.sh start <a14|a15|a16> [--image <镜像zip>] [--host-package <tar.gz>]
#                                [--backend qemu|stratovirt] [额外参数...]
#   cvdctl.sh stop  <实例ID|all>
#   cvdctl.sh list
#
# 设计要点：
#   - 镜像组装与启动拆成两步：assemble_cvd 负责组装，qemu/stratovirt 负责启动；
#   - 可直接输入 AOSP 编译产物：--image 解压镜像 zip 到 <版本目录>/product，
#     --host-package 解压 cvd-host_package.tar.gz 到 <版本目录>；
#   - 全局分配实例号（--instance_nums），CID/端口/tap 按实例号区分，多版本多实例可共存；
#   - 每个实例独立的 --instance_dir/--assembly_dir，stop 时只停这一个实例；
#   - 所有版本启动前自动调用 network/setup_network.sh 配好 tap/DHCP/NAT，
#     客户机就绪后由后台任务关闭 captive portal；
#   - tap 设备等公共准备自动完成；
#   - 实例起来后在 host 侧启动 socket_vsock_proxy，把 guest adbd
#     （vsock CID:5555）暴露成 host 的 TCP 端口（默认 6520+实例号-1），
#     远端机器可直接 adb connect <host>:<port> 后用 scrcpy 投屏。
#
# 版本目录默认 <Kbox-patches 上级目录>/cf/<ver>，与 hosts/、images/ 同级。
# ============================================================
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CF_BASE="${CVD_CF_BASE:-$(cd "$REPO_ROOT/.." && pwd)/cf}"
STATE_DIR="${CVD_STATE_DIR:-/run/cuttlefish/cvdctl}"
NET_SCRIPT="$SCRIPT_DIR/network/setup_network.sh"
MAX_SLOT=99
READY_TIMEOUT="${CVD_READY_TIMEOUT:-180}"
ADB_TCP_BASE="${CVD_ADB_TCP_BASE:-6520}"

die() { echo "错误：$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
用法：
  cvdctl.sh start <a14|a15|a16> [--image <镜像zip>] [--host-package <tar.gz>]
                                [--backend qemu|stratovirt] [额外参数...]
  cvdctl.sh stop  <实例ID|all>
  cvdctl.sh list

示例：
  sudo deploy/cvdctl.sh start a14               # 自动取 hosts/a14.tar.gz 与 images/a14/*.zip
  sudo deploy/cvdctl.sh start a15 --cpus=8      # 附加参数透传给 assemble_cvd
  sudo deploy/cvdctl.sh start a16 --backend stratovirt
  sudo deploy/cvdctl.sh list
  sudo deploy/cvdctl.sh stop a14-1
  sudo deploy/cvdctl.sh stop all

启动选项：
  --image <zip>          AOSP 镜像包，默认 <cf 上级>/images/<ver>/*.zip
  --image-dir <dir>      直接指定已解压镜像目录（内含 boot.img）
  --host-package <tar.gz> cvd-host_package，默认 <cf 上级>/hosts/<ver>.tar.gz
  --force-image          强制重新解压镜像包
  --backend qemu|stratovirt

环境变量（都有默认值，通常无需显式设置）：
  CVD_CF_BASE   版本目录父目录，默认 <Kbox-patches 上级>/cf
  CVD_BACKEND   默认后端，默认 qemu
  CVD_IMAGE_DIR 已解压镜像目录，默认 <版本目录>/product
  CVD_CPUS      CPU 数，默认 4
  CVD_MEM_MB    内存 MB，默认 8192
  CVD_STRATOVIRT_BIN stratovirt 可执行文件，默认 /usr/bin/stratovirt
  CVD_ADB_TCP_BASE host 侧 adb TCP 代理起始端口，默认 6520
                 （实例号 N 用 6520+N-1：1 -> 6520、2 -> 6521）
EOF
}

[ $# -ge 1 ] || { usage; exit 2; }
CMD="$1"; shift

require_root() {
    [ "$(id -u)" -eq 0 ] || die "需要 root 运行（网络配置与 KVM 设备）"
}

ensure_state() {
    mkdir -p "$STATE_DIR" || die "无法创建 $STATE_DIR"
}

# 读取某个实例的状态文件；不存在返回 1
load_state() {
    [ -f "$STATE_DIR/$1.env" ] || return 1
    # shellcheck disable=SC1090
    . "$STATE_DIR/$1.env"
}

slot_in_use() {
    # 本脚本登记的实例，或宿主机上已在运行的裸 launch_cvd/stratovirt（guest-cid 即实例号+2）
    grep -qsx "SLOT=$1" "$STATE_DIR"/*.env && return 0
    pgrep -f "guest-cid=$(( $1 + 2 ))(,| |$)" >/dev/null 2>&1 && return 0
    return 1
}

alloc_slot() {
    local s
    for s in $(seq 1 "$MAX_SLOT"); do
        slot_in_use "$s" || { echo "$s"; return 0; }
    done
    die "没有空闲实例号（上限 $MAX_SLOT）"
}

next_id() {
    local ver="$1" n=1
    while [ -f "$STATE_DIR/$ver-$n.env" ]; do
        n=$((n + 1))
    done
    echo "$ver-$n"
}

# 回收某实例号占用的网络资源（DHCP/NAT 与三条 tap）
teardown_slot_net() {
    local ver="$1" slot="$2" p t
    if [ -x "$NET_SCRIPT" ]; then
        "$NET_SCRIPT" --instance "$slot" --down >/dev/null 2>&1 || true
    fi
    for p in wtap mtap etap; do
        t=$(printf 'cvd-%s-%02d' "$p" "$slot")
        ip link delete "$t" >/dev/null 2>&1 || true
    done
}

read_cid() {
    local config="$1" slot="$2" cid=""
    if [ -f "$config" ] && command -v python3 >/dev/null 2>&1; then
        cid=$(python3 - "$config" "$slot" <<'PY' 2>/dev/null
import json, sys
d = json.load(open(sys.argv[1]))
print(d["instances"][sys.argv[2]].get("vsock_guest_cid", ""))
PY
)
    fi
    [ -n "$cid" ] || cid=$((slot + 2))
    echo "$cid"
}

# host 侧 socket_vsock_proxy：TCP 0.0.0.0:<port> -> vsock <cid>:5555（guest adbd）。
# 作用是让不能直接用 vsock 的远端（比如 Windows）也能 adb connect <host>:<port>，
# 之后 scrcpy 的视频隧道就走本地 adb server，能正常投屏。
# 成功时把代理进程 pid 打到 stdout；找不到二进制或启动失败时输出为空。
start_adb_proxy() {
    local dir="$1" config="$2" cid="$3" port="$4" log="$5" label="$6" inst="$7"
    local bin="$dir/bin/socket_vsock_proxy"
    if [ ! -x "$bin" ]; then
        echo "  警告：找不到 $bin，跳过 adb TCP 代理" >&2
        return 0
    fi
    (
        cd "$dir" || exit 1
        # CUTTLEFISH_INSTANCE 必须与实例号一致：代理会按该实例拼接
        # instances/cvd-<N>/logs/launcher.log，缺省为 1 时非 1 号实例会启动失败
        exec nohup env HOME="$dir" CUTTLEFISH_INSTANCE="$inst" \
            CUTTLEFISH_CONFIG_FILE="$config" \
            "$bin" -server_type=tcp -server_tcp_port="$port" \
            -client_type=vsock -client_vsock_id="$cid" \
            -client_vsock_port=5555 -label="$label"
    ) >> "$log" 2>&1 < /dev/null &
    echo $!
}

# ---------- start 子步骤 ----------
# do_start 中声明的局部变量对这些函数直接可见（bash 动态作用域），
# 子步骤各自给共享变量赋值，避免层层传参。

# 解析版本与启动选项，其余参数透传给 assemble_cvd。
# 写入：ver / backend / backend_sh / image_zip / image_dir / host_pkg /
#       force_image / passthru
parse_start_args() {
    [ $# -ge 1 ] || { usage; exit 2; }
    ver="$1"; shift
    case "$ver" in
        a14|a15|a16) ;;
        *) die "不支持的版本：$ver（可选 a14/a15/a16）" ;;
    esac
    while [ $# -gt 0 ]; do
        case "$1" in
            --backend)
                [ $# -ge 2 ] || die "--backend 需要参数（qemu|stratovirt）"
                backend="$2"; shift 2 ;;
            --backend=*) backend="${1#--backend=}"; shift ;;
            --image)
                [ $# -ge 2 ] || die "--image 需要镜像 zip 路径"
                image_zip="$2"; shift 2 ;;
            --image=*) image_zip="${1#--image=}"; shift ;;
            --image-dir)
                [ $# -ge 2 ] || die "--image-dir 需要目录"
                image_dir="$2"; shift 2 ;;
            --image-dir=*) image_dir="${1#--image-dir=}"; shift ;;
            --host-package)
                [ $# -ge 2 ] || die "--host-package 需要 tar.gz 路径"
                host_pkg="$2"; shift 2 ;;
            --host-package=*) host_pkg="${1#--host-package=}"; shift ;;
            --force-image) force_image=1; shift ;;
            --cpus)
                [ $# -ge 2 ] || die "--cpus 需要数值"
                export CVD_CPUS="$2"; shift 2 ;;
            --cpus=*) export CVD_CPUS="${1#--cpus=}"; shift ;;
            --memory_mb)
                [ $# -ge 2 ] || die "--memory_mb 需要数值"
                export CVD_MEM_MB="$2"; shift 2 ;;
            --memory_mb=*) export CVD_MEM_MB="${1#--memory_mb=}"; shift ;;
            *) passthru+=("$1"); shift ;;
        esac
    done
    case "$backend" in
        qemu|stratovirt) ;;
        *) die "不支持的后端：$backend（可选 qemu/stratovirt）" ;;
    esac
    backend_sh="$SCRIPT_DIR/backends/$backend.sh"
    [ -x "$backend_sh" ] || die "找不到后端脚本 $backend_sh"
}

# 版本目录；未显式指定时取 <cf 上级>/hosts 与 images 下的默认产物
resolve_artifacts() {
    dir="$CF_BASE/$ver"
    mkdir -p "$dir" || die "无法创建 $dir"
    local art_base
    art_base="$(dirname "$CF_BASE")"
    if [ -z "$host_pkg" ] && [ ! -x "$dir/bin/assemble_cvd" ] && \
       [ -f "$art_base/hosts/$ver.tar.gz" ]; then
        host_pkg="$art_base/hosts/$ver.tar.gz"
    fi
    if [ -z "$image_zip" ] && [ -z "$image_dir" ] && \
       [ ! -f "$dir/product/boot.img" ]; then
        local f
        for f in "$art_base/images/$ver"/*.zip; do
            [ -f "$f" ] && { image_zip="$f"; break; }
        done
    fi
}

# 1. host 包：解压出 assemble_cvd / run_cvd 等运行组件
prepare_host_package() {
    if [ -n "$host_pkg" ]; then
        [ -f "$host_pkg" ] || die "找不到 host 包：$host_pkg"
        command -v tar >/dev/null 2>&1 || die "未找到 tar"
        echo "[cvdctl] 解压 host 包到 $dir ..."
        tar xzf "$host_pkg" -C "$dir" || die "解压 host 包失败"
    fi
    [ -x "$dir/bin/assemble_cvd" ] || die "找不到 $dir/bin/assemble_cvd（可用 --host-package 指定 cvd-host_package.tar.gz）"
    if [ "$backend" = "qemu" ]; then
        [ -x "$dir/bin/run_cvd" ] || die "找不到 $dir/bin/run_cvd（可用 --host-package 指定 cvd-host_package.tar.gz）"
    fi
}

# 2. 镜像：解压 AOSP 镜像 zip；未给出时自动识别已有目录
prepare_images() {
    if [ -n "$image_zip" ]; then
        [ -f "$image_zip" ] || die "找不到镜像包：$image_zip"
        command -v unzip >/dev/null 2>&1 || die "未找到 unzip"
        if [ "$force_image" = "1" ] || [ ! -f "$dir/product/boot.img" ]; then
            echo "[cvdctl] 解压镜像包到 $dir/product ..."
            rm -rf "$dir/product"
            mkdir -p "$dir/product"
            unzip -q -o "$image_zip" -d "$dir/product" || die "解压镜像包失败"
        fi
        image_dir="$dir/product"
    fi
    if [ -z "$image_dir" ]; then
        if [ -n "${CVD_IMAGE_DIR:-}" ]; then
            image_dir="$CVD_IMAGE_DIR"
        elif [ -f "$dir/product/boot.img" ]; then
            image_dir="$dir/product"
        elif [ -f "$dir/boot.img" ]; then
            image_dir="$dir"
        else
            die "找不到镜像：$dir/product/boot.img 不存在（可用 --image 或 --image-dir 指定）"
        fi
    fi
    [ -f "$image_dir/boot.img" ] || die "$image_dir 下没有 boot.img"
}

# 3. 分配全局唯一实例号、实例 ID 与实例目录
allocate_instance() {
    ensure_state
    slot=$(alloc_slot)
    id=$(next_id "$ver")
    root="$dir/runs/$id"
    config="$root/cuttlefish/assembly/cuttlefish_config.json"
    tap=$(printf 'cvd-etap-%02d' "$slot")
}

# 4. tap 与网络：qemu 不会自动创建 tap；DHCP/NAT 必须在 guest 启动前就绪
prepare_network() {
    local p t
    for p in wtap mtap etap; do
        t=$(printf 'cvd-%s-%02d' "$p" "$slot")
        if ! ip link show "$t" >/dev/null 2>&1; then
            ip tuntap add dev "$t" mode tap || die "创建 tap $t 失败"
        fi
        ip link set "$t" up || die "启用 tap $t 失败"
    done
    [ -x "$NET_SCRIPT" ] || die "找不到 $NET_SCRIPT"
    "$NET_SCRIPT" --instance "$slot" || die "网络配置失败"
}

# 5. 后台执行后端脚本：后端内部先 assemble_cvd 组装镜像，再 exec VMM
launch_backend() {
    rm -rf "$root"
    mkdir -p "$root"
    echo "[cvdctl] 启动 $ver 实例 $id（实例号 $slot，后端 $backend，镜像 $image_dir）..."
    # CUTTLEFISH_CONFIG_FILE 指向本实例尚不存在的配置，避免读到同一 HOME 下
    # 其他实例（或裸 launch_cvd）留下的全局 .cuttlefish_config.json
    export CVD_DIR="$dir" CVD_VER="$ver" CVD_SLOT="$slot" CVD_ROOT="$root"
    export CVD_IMAGE_DIR="$image_dir"
    [ -n "${CVD_CPUS:-}" ] && export CVD_CPUS
    [ -n "${CVD_MEM_MB:-}" ] && export CVD_MEM_MB
    [ -n "${CVD_STRATOVIRT_BIN:-}" ] && export CVD_STRATOVIRT_BIN
    (
        cd "$dir" || exit 1
        exec env -u CUTTLEFISH_INSTANCE HOME="$dir" CUTTLEFISH_CONFIG_FILE="$config" \
            "$backend_sh" ${passthru[@]+"${passthru[@]}"}
    ) > "$root/launch.log" 2>&1 < /dev/null &
    launcher_pid=$!
}

# 6. 等待实例就绪：配置已生成，且 VMM 进程（guest-cid=N+2）已出现
wait_instance_ready() {
    # qemu 的 guest-cid=N 是独立参数，stratovirt 的 guest-cid=N,bus=... 带逗号
    local cid_pat="guest-cid=$((slot + 2))(,| |\$)"
    local waited=0
    while :; do
        if [ -f "$config" ] && pgrep -f "$cid_pat" >/dev/null 2>&1; then
            return 0
        fi
        if ! kill -0 "$launcher_pid" 2>/dev/null; then
            echo "------ launch.log 末尾 ------"
            tail -n 20 "$root/launch.log"
            teardown_slot_net "$ver" "$slot"
            rm -rf "$root"
            die "$backend 后端启动失败"
        fi
        if [ "$waited" -ge "$READY_TIMEOUT" ]; then
            kill "$launcher_pid" 2>/dev/null || true
            pkill -f "$cid_pat" 2>/dev/null || true
            echo "------ launch.log 末尾 ------"
            tail -n 20 "$root/launch.log"
            teardown_slot_net "$ver" "$slot"
            rm -rf "$root"
            die "启动超时（${READY_TIMEOUT}s 内实例未就绪，可用 CVD_READY_TIMEOUT 调大）"
        fi
        sleep 2
        waited=$((waited + 2))
    done
}

# 7. host 侧 adb TCP 代理：远端（Windows）用 adb connect <host>:<port> 接入
start_adb_tcp_proxy() {
    cid=$(read_cid "$config" "$slot")
    adb_port=$((ADB_TCP_BASE + slot - 1))
    proxy_pid=$(start_adb_proxy "$dir" "$config" "$cid" "$adb_port" \
        "$root/adb-proxy.log" "adb-$id" "$slot")
    if [ -n "$proxy_pid" ]; then
        sleep 1
        if ! kill -0 "$proxy_pid" 2>/dev/null; then
            echo "  警告：socket_vsock_proxy 启动失败，见 $root/adb-proxy.log" >&2
            proxy_pid=""
            adb_port=""
        fi
    fi
    if [ -n "$adb_port" ] && command -v firewall-cmd >/dev/null 2>&1 && \
       firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd -q --add-port="$adb_port/tcp" >/dev/null 2>&1 || true
    fi
}

# 8. 记录实例状态，供 list / stop 使用
write_state() {
    {
        echo "ID=$id"
        echo "VER=$ver"
        echo "SLOT=$slot"
        echo "ROOT=$root"
        echo "CONFIG=$config"
        echo "CID=$cid"
        echo "DIR=$dir"
        echo "BACKEND=$backend"
        echo "ADB_TCP_PORT=$adb_port"
        echo "ADB_PROXY_PID=$proxy_pid"
        echo "CAPTIVE_PID=$captive_pid"
    } > "$STATE_DIR/$id.env"
}

# 9. 所有版本：客户机就绪后关闭 captive portal。start 不阻塞，后台等待 boot_completed
finalize_network() {
    captive_pid=""
    if ! command -v adb >/dev/null 2>&1; then
        echo "[cvdctl] 未找到 adb，跳过 captive portal 设置" >> "$root/captive.log"
        return 0
    fi
    (
        local i
        for i in $(seq 1 60); do
            adb connect "vsock:$cid:5555" >/dev/null 2>&1 || true
            if [ "$(adb -s "vsock:$cid:5555" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
                "$NET_SCRIPT" --instance "$slot" --config "$config"
                exit 0
            fi
            sleep 5
        done
        echo "[cvdctl] 等待客户机就绪超时，未关闭 captive portal"
    ) >> "$root/captive.log" 2>&1 < /dev/null &
    captive_pid=$!
}

# 10. 输出启动结果与后续操作提示
print_start_summary() {
    echo "[cvdctl] 已拉起：$id（后端 $backend，客户机仍在后台启动，通常 1~3 分钟）"
    echo "  镜像目录: $image_dir"
    echo "  实例目录: $root/cuttlefish/instances/cvd-$slot"
    echo "  adb    : adb connect vsock:$cid:5555（host 本地）"
    if [ -n "$adb_port" ]; then
        echo "  adb TCP: adb connect <host-ip>:$adb_port（socket_vsock_proxy，远端可直连）"
    else
        echo "  adb TCP: 未启动（见 $root/adb-proxy.log）"
    fi
    echo "  就绪判断: adb -s vsock:$cid:5555 shell getprop sys.boot_completed"
    echo "  网络   : tap $tap，子网 192.168.$((97 + slot)).0/24"
    echo "  日志   : $root/launch.log"
}

# ---------- start ----------
do_start() {
    # 启动上下文：子步骤通过动态作用域直接读写这些变量
    local ver backend backend_sh
    local image_zip="" image_dir="" host_pkg="" force_image=0
    local -a passthru=()
    local dir slot id root config tap launcher_pid cid adb_port proxy_pid captive_pid
    backend="${CVD_BACKEND:-qemu}"

    parse_start_args "$@"
    require_root
    resolve_artifacts
    prepare_host_package
    prepare_images
    allocate_instance
    prepare_network
    launch_backend
    wait_instance_ready
    start_adb_tcp_proxy
    finalize_network
    write_state
    print_start_summary
}

# ---------- stop ----------
# 只返回本实例的 VMM 进程。按可执行文件过滤，避免 pkill -f <ROOT> 把命令行
# 恰好包含实例目录的 shell / tail / 编辑器等无关进程一起杀掉。
vmm_pids_of_root() {
    local p exe
    for p in $(pgrep -f "$ROOT" 2>/dev/null); do
        exe=$(readlink -f "/proc/$p/exe" 2>/dev/null) || continue
        case "$exe" in
            */qemu-system-*|*/stratovirt) echo "$p" ;;
        esac
    done
}

stop_one() {
    local id="$1"
    case "$id" in
        *[!A-Za-z0-9_-]*) die "非法实例ID：$id" ;;
    esac
    if ! load_state "$id"; then
        die "没有该实例：$id"
    fi

    echo "[cvdctl] 停止 $id ..."
    # 先停 host 侧 adb TCP 代理与 captive portal 等待进程，避免残留
    if [ -n "${ADB_PROXY_PID:-}" ]; then
        kill "$ADB_PROXY_PID" 2>/dev/null || true
    fi
    if [ -n "${CAPTIVE_PID:-}" ] && [ -r "/proc/$CAPTIVE_PID/cmdline" ] && \
       tr '\0' ' ' < "/proc/$CAPTIVE_PID/cmdline" 2>/dev/null | grep -q 'cvdctl'; then
        kill "$CAPTIVE_PID" 2>/dev/null || true
    fi
    if [ -n "${ADB_TCP_PORT:-}" ]; then
        pkill -f "socket_vsock_proxy .*-server_tcp_port=$ADB_TCP_PORT( |\$)" \
            2>/dev/null || true
        if command -v firewall-cmd >/dev/null 2>&1 && \
           firewall-cmd --state >/dev/null 2>&1; then
            firewall-cmd -q --remove-port="$ADB_TCP_PORT/tcp" >/dev/null 2>&1 || true
        fi
    fi
    if [ -f "$CONFIG" ]; then
        (
            cd "$DIR" || exit 1
            env HOME="$DIR" CUTTLEFISH_CONFIG_FILE="$CONFIG" ./bin/stop_cvd
        ) >/dev/null 2>&1 || echo "  警告：stop_cvd 返回非零（可能已停止）"
    else
        # 配置还没生成时（例如启动过程中就 stop），按实例号兜底杀进程
        pkill -f "guest-cid=$((SLOT + 2))(,| |\$)" 2>/dev/null || true
    fi

    # 等 qemu/stratovirt 真正退出，再删实例目录
    local i=0 p
    while [ "$i" -lt 15 ]; do
        [ -z "$(vmm_pids_of_root)" ] && break
        sleep 1
        i=$((i + 1))
    done
    for p in $(vmm_pids_of_root); do
        kill -9 "$p" 2>/dev/null || true
    done

    teardown_slot_net "$VER" "$SLOT"

    rm -rf "$ROOT"
    rm -f "$STATE_DIR/$id.env"
    echo "[cvdctl] 已删除：$id"
}

do_stop() {
    [ $# -ge 1 ] || { usage; exit 2; }
    require_root
    ensure_state
    if [ "$1" = "all" ]; then
        local f id
        for f in "$STATE_DIR"/*.env; do
            [ -f "$f" ] || continue
            id=$(basename "$f" .env)
            stop_one "$id"
        done
        return 0
    fi
    stop_one "$1"
}

# ---------- list ----------
do_list() {
    local f found=0
    printf '%-10s %-5s %-5s %-5s %-6s %-10s %s\n' ID VER SLOT CID ADB BACKEND ROOT
    for f in "$STATE_DIR"/*.env; do
        [ -f "$f" ] || continue
        found=1
        (
            # shellcheck disable=SC1090
            . "$f"
            printf '%-10s %-5s %-5s %-5s %-6s %-10s %s\n' \
                "$ID" "$VER" "$SLOT" "$CID" "${ADB_TCP_PORT:--}" \
                "${BACKEND:-qemu}" "$ROOT"
        )
    done
    [ "$found" = "1" ] || echo "(无运行中的实例)"
}

case "$CMD" in
    start) do_start "$@" ;;
    stop)  do_stop "$@" ;;
    list)  do_list ;;
    -h|--help|help) usage ;;
    *) usage; exit 2 ;;
esac
