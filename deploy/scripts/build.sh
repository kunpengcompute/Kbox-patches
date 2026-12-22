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

# 将同一次 --trim-host-processes=false 构建的 Android 镜像（*.zip）与 Host 工具包
# （*.tar.gz）打包为两个 RPM。裁剪版（true）请使用 deploy/cvdctl.sh 部署。
#   - cvd-android-<ver>-host-v<包版本>.aarch64.rpm
#   - cvd-android-<ver>-images-v<包版本>.aarch64.rpm
#
# 用法：
#   ./build.sh <android14|android15|android16|a14|a15|a16|14|15|16> \
#       --image <镜像zip路径> --host <host压缩包路径> [选项]
#   ./build.sh <版本> --input-dir <产物目录> [选项]
#
# 选项：
#   -i, --image <path>       Android 镜像 zip 文件路径（不限原文件名）
#   -H, --host <path>        Cuttlefish host tar.gz 文件路径（不限原文件名）
#   -d, --input-dir <dir>    产物目录（自动查找镜像 zip 与 cvd-host_package.tar.gz）
#   -o, --output <dir>       输出目录（默认输出到 <workdir>/rpmbuild/RPMS/aarch64/）
#   -w, --workdir <dir>      临时构建目录（默认 deploy/scripts/.build）
#       --keep               构建结束后保留 BUILD/BUILDROOT/SOURCES/SPECS 临时目录
#   -h, --help               显示本帮助信息

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION_RAW=""
IMAGE_ZIP=""
HOST_TGZ=""
INPUT_DIR=""
OUTPUT_DIR=""
WORKDIR="${WORKDIR:-${HERE}/.build}"
KEEP_WORK=0

log() { printf '[cvd-rpm-build] %s\n' "$*"; }
die() { printf '[cvd-rpm-build] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    local usage_end
    usage_end="$(grep -n -m 1 '^set -euo pipefail' "$0" | cut -d: -f1)"
    sed -n "16,$((usage_end - 1))p" "$0" | sed 's/^# \{0,1\}//'
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        -i|--image)
            IMAGE_ZIP="${2:?--image 需要镜像 zip 文件路径}"
            shift 2
            ;;
        -H|--host)
            HOST_TGZ="${2:?--host 需要 host tar.gz 文件路径}"
            shift 2
            ;;
        -d|--input-dir)
            INPUT_DIR="${2:?--input-dir 需要目录路径}"
            shift 2
            ;;
        -o|--output)
            OUTPUT_DIR="${2:?--output 需要输出目录路径}"
            shift 2
            ;;
        -w|--workdir)
            WORKDIR="${2:?--workdir 需要工作目录路径}"
            shift 2
            ;;
        --keep)
            KEEP_WORK=1
            shift
            ;;
        -h|--help)
            usage
            ;;
        -*)
            die "未知参数: $1（执行 $0 --help 查看用法）"
            ;;
        *)
            if [ -z "${VERSION_RAW}" ]; then
                VERSION_RAW="$1"
                shift
            else
                die "多余的位置参数: $1（执行 $0 --help 查看用法）"
            fi
            ;;
    esac
done

[ -n "${VERSION_RAW}" ] || die "请指定 Android 版本（android14|android15|android16 或 a14|a15|a16），执行 $0 --help 查看用法"

case "${VERSION_RAW}" in
    android14|a14|14) VER_NUM="14" ;;
    android15|a15|15) VER_NUM="15" ;;
    android16|a16|16) VER_NUM="16" ;;
    *) die "不支持的版本: ${VERSION_RAW}（仅支持 android14 / android15 / android16）" ;;
esac

VER_DIR="android${VER_NUM}"
SPEC_FILE="${HERE}/${VER_DIR}/cvd-images-and-host-binaries-${VER_NUM}.spec"
[ -f "${SPEC_FILE}" ] || die "未找到 spec 文件: ${SPEC_FILE}"

# ---------------------------------------------------------------- 校验构建依赖
for cmd in rpmbuild rpm unzip tar python3 readlink; do
    command -v "${cmd}" >/dev/null 2>&1 || die "缺少依赖命令: ${cmd}（openEuler 可执行: dnf install -y rpm-build unzip tar python3）"
done

# ---------------------------------------------------------------- 解析输入产物
if [ -n "${INPUT_DIR}" ]; then
    [ -d "${INPUT_DIR}" ] || die "输入目录不存在: ${INPUT_DIR}"
    if [ -z "${HOST_TGZ}" ]; then
        if [ -f "${INPUT_DIR}/cvd-host_package.tar.gz" ]; then
            HOST_TGZ="${INPUT_DIR}/cvd-host_package.tar.gz"
        elif [ -f "${INPUT_DIR}/a${VER_NUM}.tar.gz" ]; then
            HOST_TGZ="${INPUT_DIR}/a${VER_NUM}.tar.gz"
        else
            die "在 ${INPUT_DIR} 中未找到 cvd-host_package.tar.gz（或 a${VER_NUM}.tar.gz），请使用 --host 显式指定"
        fi
    fi
    if [ -z "${IMAGE_ZIP}" ]; then
        if [ -f "${INPUT_DIR}/aosp_cf_arm64_only_phone-img-eng.android-build.zip" ]; then
            IMAGE_ZIP="${INPUT_DIR}/aosp_cf_arm64_only_phone-img-eng.android-build.zip"
        else
            shopt -s nullglob
            matches=("${INPUT_DIR}"/aosp_cf_arm64_only_phone-img-*.zip)
            shopt -u nullglob
            if [ "${#matches[@]}" -eq 1 ]; then
                IMAGE_ZIP="${matches[0]}"
            elif [ "${#matches[@]}" -gt 1 ]; then
                die "在 ${INPUT_DIR} 中匹配到多个镜像 zip，请使用 --image 显式指定"
            else
                die "在 ${INPUT_DIR} 中未找到 aosp_cf_arm64_only_phone-img-*.zip，请使用 --image 显式指定"
            fi
        fi
    fi
fi

[ -n "${IMAGE_ZIP}" ] || die "请通过 --image 或 --input-dir 指定 Android 镜像 zip 文件"
[ -n "${HOST_TGZ}" ]  || die "请通过 --host 或 --input-dir 指定 Cuttlefish host tar.gz 文件"

check_archive() {
    local label="$1"
    local path="$2"
    [ -f "${path}" ] || die "${label}不存在: ${path}"
    [ -s "${path}" ] || die "${label}为空文件: ${path}"
    if head -n 1 "${path}" 2>/dev/null | grep -q '^version https://git-lfs\.github\.com/spec/v1'; then
        die "${label}是 Git LFS 指针文件而非真实压缩包（请先执行 git lfs pull 或指定编译产物路径）: ${path}"
    fi
}

IMAGE_ZIP="$(readlink -f "${IMAGE_ZIP}")"
HOST_TGZ="$(readlink -f "${HOST_TGZ}")"
check_archive "镜像 zip 包" "${IMAGE_ZIP}"
check_archive "Host tar.gz 包" "${HOST_TGZ}"

# ---------------------------------------------------------------- 准备工作目录
TOPDIR="$(readlink -m "${WORKDIR}")/rpmbuild"
mkdir -p "${TOPDIR}"/{BUILD,BUILDROOT,RPMS/aarch64,SOURCES,SPECS,SRPMS}

cleanup() {
    if [ "${KEEP_WORK}" -eq 0 ]; then
        rm -rf "${TOPDIR}/BUILD" "${TOPDIR}/BUILDROOT" "${TOPDIR}/SOURCES" "${TOPDIR}/SPECS"
    fi
}
trap cleanup EXIT

# 清理本次构建临时目录与当前版本的旧 RPM（保留其他版本产物）
rm -rf "${TOPDIR}/BUILD"/* "${TOPDIR}/BUILDROOT"/* "${TOPDIR}/SOURCES"/* "${TOPDIR}/SPECS"/*
rm -f "${TOPDIR}/RPMS/aarch64/cvd-android-${VER_NUM}-host-"*.rpm \
      "${TOPDIR}/RPMS/aarch64/cvd-android-${VER_NUM}-images-"*.rpm

# 通过软链引入 SOURCES，避免拷贝数 GB 大文件
ln -s "${IMAGE_ZIP}" "${TOPDIR}/SOURCES/aosp_cf_arm64_only_phone-img-eng.android-build.zip"
ln -s "${HOST_TGZ}"  "${TOPDIR}/SOURCES/cvd-host_package.tar.gz"

# ---------------------------------------------------------------- 执行 rpmbuild
RPMBUILD_ARGS=(
    -bb
    --define "_topdir ${TOPDIR}"
)

HOST_ARCH="$(uname -m)"
if [ "${HOST_ARCH}" != "aarch64" ]; then
    log "检测到宿主机架构为 ${HOST_ARCH}，自动启用 --target aarch64 跨架构打包"
    RPMBUILD_ARGS+=(--target aarch64)
fi

log "Android 版本 : ${VER_DIR}"
log "Spec 文件    : ${SPEC_FILE}"
log "镜像包       : ${IMAGE_ZIP}"
log "Host 包      : ${HOST_TGZ}"
log "构建目录     : ${TOPDIR}"

rpmbuild "${RPMBUILD_ARGS[@]}" "${SPEC_FILE}"

# ---------------------------------------------------------------- 校验与输出
HOST_RPM="$(find "${TOPDIR}/RPMS/aarch64" -maxdepth 1 -name "cvd-android-${VER_NUM}-host-*.rpm" | head -n 1)"
IMG_RPM="$(find "${TOPDIR}/RPMS/aarch64" -maxdepth 1 -name "cvd-android-${VER_NUM}-images-*.rpm" | head -n 1)"
[ -n "${HOST_RPM}" ] || die "未找到生成的 host RPM"
[ -n "${IMG_RPM}" ]  || die "未找到生成的 images RPM"

if [ -n "${OUTPUT_DIR}" ]; then
    mkdir -p "${OUTPUT_DIR}"
    OUTPUT_DIR="$(readlink -f "${OUTPUT_DIR}")"
    cp -f "${HOST_RPM}" "${IMG_RPM}" "${OUTPUT_DIR}/"
    HOST_RPM="${OUTPUT_DIR}/$(basename "${HOST_RPM}")"
    IMG_RPM="${OUTPUT_DIR}/$(basename "${IMG_RPM}")"
fi

echo
log "构建完成，生成以下 2 个 RPM 包："
for pkg in "${HOST_RPM}" "${IMG_RPM}"; do
    file_cnt="$(rpm -qlp "${pkg}" | wc -l)"
    size_hr="$(du -h "${pkg}" | awk '{print $1}')"
    log "  - ${pkg} (${size_hr}, ${file_cnt} 个路径)"
done

echo
log "包信息预览："
rpm -qip "${HOST_RPM}" | grep -E '^(Name|Version|Release|Architecture|Summary|License)'
echo "------------------------------------------------------------"
rpm -qip "${IMG_RPM}" | grep -E '^(Name|Version|Release|Architecture|Summary|License)'

echo
log "安装命令示例："
log "  sudo dnf install -y ${HOST_RPM} ${IMG_RPM}"
