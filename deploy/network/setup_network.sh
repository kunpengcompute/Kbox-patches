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

# Cuttlefish host 侧网络配置（config_server / modem_simulator 已裁剪后的唯一公网通路）
#   适用于 a14/a15/a16：tap 地址 + firewalld trusted + dnsmasq(DHCP/DNS) + ip_forward + MASQUERADE
# 实例的 tap 名/CID/子网全部从实例配置或 --instance/--cid 推导，不写死 01。
#
# 用法：
#   sudo ./setup_network.sh                 # 自动识别最近的实例并配置，顺带关闭 captive portal
#   sudo ./setup_network.sh --instance 2    # 指定实例号（tap=cvd-etap-02，子网 192.168.99.0/24）
#   sudo ./setup_network.sh --cid 5         # 配置完后用指定 CID 处理 adb/captive portal
#   sudo ./setup_network.sh --status        # 查看当前配置
#   sudo ./setup_network.sh --down          # 撤销本脚本做的配置
# 可选：--config <cuttlefish_config.json>、--uplink <网卡>、--skip-device、--persist
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
STATE_DIR=/run/cvd-net
ACTION=up
CONFIG=""
IDX=""
CID=""
TAP=""
UPLINK=""
BASE_OCTET=97          # 实例 1 -> 192.168.98.0/24，实例 2 -> 192.168.99.0/24
DNS1=223.5.5.5
DNS2=114.114.114.114
SKIP_DEVICE=0
PERSIST=0
USER_IDX=0
USER_CID=0

usage() {
  sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --config) CONFIG=$2; shift 2 ;;
    --instance) IDX=$2; USER_IDX=1; shift 2 ;;
    --cid) CID=$2; USER_CID=1; shift 2 ;;
    --uplink) UPLINK=$2; shift 2 ;;
    --skip-device) SKIP_DEVICE=1; shift ;;
    --persist) PERSIST=1; shift ;;
    --down|--status) ACTION=${1#--}; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数：$1" >&2; usage >&2; exit 2 ;;
  esac
done

log() { echo "[cvd-net] $*"; }
die() { echo "[cvd-net] 错误：$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "需要 root 权限，请用 sudo 运行"

find_config() {
  local d
  for d in "$SCRIPT_DIR/cuttlefish/instances" "$PWD/cuttlefish/instances" "$HOME/cuttlefish/instances"; do
    [ -d "$d" ] || continue
    ls -t "$d"/*/cuttlefish_config.json 2>/dev/null | head -1 && return 0
  done
  return 0
}

# 从实例配置读取：实例号 / CID / 以太网 tap 名
# 第二参数为期望的实例号；配置里没有该实例时退回第一个实例
read_config() {
  python3 - "$1" "${2:-}" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
inst = d.get("instances") or {}
if not inst:
    print("", "", "")
    sys.exit(0)
want = sys.argv[2] if len(sys.argv) > 2 else ""
idx = want if want in inst else sorted(inst, key=lambda k: int(k))[0]
i = inst[idx]
print(idx, i.get("vsock_guest_cid", ""), i.get("ethernet_tap_name", ""))
EOF
}

[ -n "$CONFIG" ] || CONFIG=$(find_config)
if [ -n "$CONFIG" ] && [ -f "$CONFIG" ]; then
  cfg_idx=""; cfg_cid=""; cfg_tap=""
  read -r cfg_idx cfg_cid cfg_tap < <(read_config "$CONFIG" "$IDX") || true
  [ "$USER_IDX" -eq 1 ] || IDX=${IDX:-$cfg_idx}
  # CID 与 tap 随实例变化，只在与最终实例号一致时采信；--cid 显式指定时优先
  if [ -n "$cfg_idx" ] && [ "$cfg_idx" = "${IDX:-}" ]; then
    [ "$USER_CID" -eq 1 ] || CID=${CID:-$cfg_cid}
    TAP=${TAP:-$cfg_tap}
  fi
fi
IDX=${IDX:-1}
[ -n "$TAP" ] || TAP=$(printf 'cvd-etap-%02d' "$IDX")

SUBNET_OCTET=$((BASE_OCTET + IDX))
GW="192.168.${SUBNET_OCTET}.1"
SUBNET="192.168.${SUBNET_OCTET}.0/24"
DHCP_RANGE="192.168.${SUBNET_OCTET}.100,192.168.${SUBNET_OCTET}.199"
STATE_FILE="$STATE_DIR/$TAP.env"
PID_FILE="/tmp/dnsmasq-$TAP.pid"
LEASE_FILE="/tmp/dnsmasq-$TAP.leases"

iptables_ensure() {
  local table=$1; shift
  local opt=$1; shift
  local rule=("$@")
  iptables -t "$table" -C "${rule[@]}" 2>/dev/null || iptables -t "$table" "$opt" "${rule[@]}"
}

iptables_remove() {
  local table=$1; shift
  iptables -t "$table" -D "$@" 2>/dev/null || true
}

device_setup() {
  [ "$SKIP_DEVICE" -eq 1 ] && { log "已跳过 adb/captive portal 设置"; return 0; }
  [ -n "$CID" ] || { log "未取得 CID，跳过 adb/captive portal 设置（可稍后用 --cid 指定）"; return 0; }
  command -v adb >/dev/null 2>&1 || { log "未找到 adb，跳过 captive portal 设置"; return 0; }

  adb connect "vsock:$CID:5555" >/dev/null 2>&1 || true
  if [ "$(adb -s "vsock:$CID:5555" get-state 2>/dev/null || true)" = "device" ]; then
    adb -s "vsock:$CID:5555" shell settings put global captive_portal_mode 0 >/dev/null 2>&1 || true
    log "captive portal 校验已关闭（vsock:$CID:5555）"
  else
    log "实例尚未就绪，启动后执行：adb connect vsock:$CID:5555 且 settings put global captive_portal_mode 0"
  fi
}

do_up() {
  command -v dnsmasq >/dev/null 2>&1 || die "缺少 dnsmasq"
  command -v iptables >/dev/null 2>&1 || die "缺少 iptables"

  ip link show "$TAP" >/dev/null 2>&1 || ip tuntap add dev "$TAP" mode tap
  ip link set "$TAP" up
  ip addr replace "$GW/24" dev "$TAP"

  # firewalld 默认 public 区会丢弃 DHCP/转发，必须放到 trusted
  if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
    firewall-cmd --zone=trusted --add-interface="$TAP" >/dev/null 2>&1 || true
    if [ "$PERSIST" -eq 1 ]; then
      firewall-cmd --permanent --zone=trusted --add-interface="$TAP" >/dev/null 2>&1 || true
    fi
    log "firewalld：$TAP -> trusted"
  fi

  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    kill "$(cat "$PID_FILE")" 2>/dev/null || true
    sleep 1
  fi
  # dnsmasq 会降权到 dnsmasq 用户，遗留的 root 属主租约/pid 文件会导致写入失败
  rm -f "$PID_FILE" "$LEASE_FILE"
  dnsmasq --conf-file= \
    --listen-address="$GW" --bind-interfaces \
    --no-resolv --server="$DNS1" --server="$DNS2" \
    --dhcp-range="$DHCP_RANGE,255.255.255.0,12h" \
    --dhcp-option=3,"$GW" \
    --dhcp-option=6,"$GW" \
    --dhcp-leasefile="$LEASE_FILE" \
    --pid-file="$PID_FILE" \
    --log-dhcp

  [ -n "$UPLINK" ] || UPLINK=$(ip route show default | awk '{print $5; exit}')
  [ -n "$UPLINK" ] || die "未找到默认上行网卡，可用 --uplink 指定"
  sysctl -q -w net.ipv4.ip_forward=1

  iptables_ensure nat -A POSTROUTING -s "$SUBNET" -o "$UPLINK" -j MASQUERADE
  iptables_ensure filter -I FORWARD -s "$SUBNET" -j ACCEPT
  iptables_ensure filter -I FORWARD -d "$SUBNET" -j ACCEPT

  mkdir -p "$STATE_DIR"
  cat > "$STATE_FILE" <<EOF
TAP=$TAP
IDX=$IDX
CID=$CID
GW=$GW
SUBNET=$SUBNET
UPLINK=$UPLINK
PID_FILE=$PID_FILE
LEASE_FILE=$LEASE_FILE
EOF

  log "实例 cvd-$IDX${CID:+（CID $CID）}  tap $TAP  gateway $GW  子网 $SUBNET  上行 $UPLINK"
  log "dnsmasq pid $(cat "$PID_FILE")，租约 $LEASE_FILE"
  log "guest 侧应为 eth1：192.168.${SUBNET_OCTET}.100-199，默认网关/DNS $GW"
  device_setup
}

do_down() {
  local tap=$TAP idx=$IDX cid=$CID gw=$GW subnet=$SUBNET uplink=$UPLINK pid_file=$PID_FILE
  if [ -f "$STATE_FILE" ]; then
    # shellcheck disable=SC1090
    . "$STATE_FILE"
    tap=$TAP; idx=$IDX; cid=$CID; gw=$GW; subnet=$SUBNET; uplink=$UPLINK; pid_file=$PID_FILE
  fi
  [ -f "$pid_file" ] && { kill "$(cat "$pid_file")" 2>/dev/null || true; rm -f "$pid_file"; log "已停止 dnsmasq"; }
  iptables_remove nat POSTROUTING -s "$subnet" -o "$uplink" -j MASQUERADE
  iptables_remove filter FORWARD -s "$subnet" -j ACCEPT
  iptables_remove filter FORWARD -d "$subnet" -j ACCEPT
  firewall-cmd --zone=trusted --remove-interface="$tap" >/dev/null 2>&1 || true
  ip addr del "$gw/24" dev "$tap" 2>/dev/null || true
  rm -f "$STATE_FILE"
  log "已清理 $tap（$subnet）"
}

do_status() {
  if [ -f "$STATE_FILE" ]; then
    # shellcheck disable=SC1090
    . "$STATE_FILE"
    log "实例 cvd-$IDX${CID:+（CID $CID）}  tap $TAP  gateway $GW  子网 $SUBNET  上行 $UPLINK"
    ip -br addr show "$TAP" 2>/dev/null || log "$TAP 不存在"
    if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
      log "dnsmasq 运行中 pid $(cat "$PID_FILE")"
    else
      log "dnsmasq 未运行"
    fi
    [ -s "$LEASE_FILE" ] && log "租约：$(cat "$LEASE_FILE")" || log "暂无 DHCP 租约"
    if [ -n "$CID" ] && command -v adb >/dev/null 2>&1; then
      adb -s "vsock:$CID:5555" shell dumpsys connectivity 2>/dev/null \
        | grep -E "Active default network" | head -1 || log "adb 未连接 vsock:$CID:5555"
    fi
  else
    log "未找到 $TAP 的配置（$STATE_FILE）"
  fi
}

case "$ACTION" in
  up) do_up ;;
  down) do_down ;;
  status) do_status ;;
esac
