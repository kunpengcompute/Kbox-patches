#!/usr/bin/env bash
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

# 构建 cuttlefish-base RPM。
#
# 源码内容全部内置在 files/ 下，构建过程不需要网络或 docker：
#   - 5 个系统配置：udev / limits / modules-load / NetworkManager / default
#   - capability_query.py（host 包中的 assemble_cvd / run_cvd 硬编码引用）
#
# 用法：
#   ./build-rpm.sh
#   ./build-rpm.sh --version 1.57.15 --release 1.oe2403
#   ./build-rpm.sh --workdir /tmp/cfbuild --keep
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION="${VERSION:-1.55.0}"
RELEASE="${RELEASE:-1.oe2403}"
PKG="cuttlefish-base"
WORKDIR="${WORKDIR:-${HERE}/.build}"
KEEP_WORK=0
SRC_TREE="${HERE}/files"

usage() {
    sed -n '2,15p' "$0"
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        --version)  VERSION="${2:?--version 需要版本号}"; shift 2 ;;
        --release)  RELEASE="${2:?--release 需要值}"; shift 2 ;;
        --workdir)  WORKDIR="${2:?--workdir 需要路径}"; shift 2 ;;
        --keep)     KEEP_WORK=1; shift ;;
        -h|--help)  usage ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

log() { printf '[build-rpm] %s\n' "$*"; }
die() { printf '[build-rpm] ERROR: %s\n' "$*" >&2; exit 1; }

command -v rpmbuild >/dev/null 2>&1 || die "未找到 rpmbuild（openEuler: dnf install rpm-build）"

TOPDIR="${WORKDIR}/rpmbuild"
STAGE_ROOT="${WORKDIR}/staging"
PKG_TREE="${PKG}-${VERSION}"
ROOT="${STAGE_ROOT}/${PKG_TREE}"

rm -rf "${WORKDIR}"
mkdir -p "${STAGE_ROOT}" "${TOPDIR}"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}

# ---------------------------------------------------------------- 组装 staging 根
mkdir -p "${ROOT}/usr/lib/tmpfiles.d" \
         "${ROOT}/usr/lib/cuttlefish-common/bin" \
         "${ROOT}/etc/udev/rules.d" \
         "${ROOT}/etc/security/limits.d" \
         "${ROOT}/etc/modules-load.d" \
         "${ROOT}/etc/NetworkManager/conf.d" \
         "${ROOT}/etc/default"

cp -a "${SRC_TREE}/udev/60-cuttlefish-base.rules"          "${ROOT}/etc/udev/rules.d/"
cp -a "${SRC_TREE}/limits/1_cuttlefish.conf"               "${ROOT}/etc/security/limits.d/"
cp -a "${SRC_TREE}/modules/cuttlefish-common.conf"         "${ROOT}/etc/modules-load.d/"
cp -a "${SRC_TREE}/networkmanager/99-cuttlefish.conf"      "${ROOT}/etc/NetworkManager/conf.d/"
cp -a "${SRC_TREE}/default/cuttlefish-host-resources"      "${ROOT}/etc/default/"
cp -a "${SRC_TREE}/cuttlefish-common/bin/capability_query.py" \
      "${ROOT}/usr/lib/cuttlefish-common/bin/capability_query.py"

# 用 RPM 管理的 tmpfiles 配置替代手工创建的 /etc/tmpfiles.d/cuttlefish.conf
echo 'd /run/cuttlefish 0755 root root -' > "${ROOT}/usr/lib/tmpfiles.d/cuttlefish.conf"

chmod 0644 "${ROOT}/etc/udev/rules.d/60-cuttlefish-base.rules" \
           "${ROOT}/etc/security/limits.d/1_cuttlefish.conf" \
           "${ROOT}/etc/modules-load.d/cuttlefish-common.conf" \
           "${ROOT}/etc/NetworkManager/conf.d/99-cuttlefish.conf" \
           "${ROOT}/etc/default/cuttlefish-host-resources" \
           "${ROOT}/usr/lib/tmpfiles.d/cuttlefish.conf"
chmod 0755 "${ROOT}/usr/lib/cuttlefish-common/bin/capability_query.py"

# 基本校验
FILE_COUNT="$(find "${ROOT}/usr/lib/cuttlefish-common" -type f | wc -l)"
log "cuttlefish-common：${FILE_COUNT} 个文件"
[ "${FILE_COUNT}" -eq 1 ] || die "cuttlefish-common 应只含 capability_query.py"

# ---------------------------------------------------------------- 打包源码并 rpmbuild
log "生成 SOURCES 源码包"
tar -czf "${TOPDIR}/SOURCES/${PKG_TREE}.tar.gz" -C "${STAGE_ROOT}" "${PKG_TREE}"

log "rpmbuild (version=${VERSION}, release=${RELEASE})"
rpmbuild -bb \
    --define "_topdir ${TOPDIR}" \
    --define "cf_version ${VERSION}" \
    --define "cf_release ${RELEASE}" \
    "${HERE}/${PKG}.spec"

RPM_PATH="$(find "${TOPDIR}/RPMS" -name "${PKG}-*.rpm" | head -1)"
[ -n "${RPM_PATH}" ] || die "未生成 RPM"

log "产物: ${RPM_PATH}"
rpm -qip "${RPM_PATH}" | sed -n '1,20p'
echo "------------------------------------------------------------"
rpm -qlp "${RPM_PATH}" | sed -n '1,15p'

if [ "${KEEP_WORK}" -eq 0 ]; then
    rm -rf "${STAGE_ROOT}" "${TOPDIR}/BUILD" "${TOPDIR}/BUILDROOT"
fi

echo
log "完成。安装：sudo dnf install ${RPM_PATH}"
