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

# =============================================================================
# apply_patches.sh —— 把 kernelForCuttlefish-aXX/patches/ 下的源码补丁应用到内核源码树
#
# 用法: apply_patches.sh <内核源码目录> <补丁目录>
# 可重复执行: 已应用的补丁会被识别并跳过。
# =============================================================================
set -euo pipefail

SRC="${1:?用法: $0 <内核源码目录> <补丁目录>}"
PATCH_DIR="${2:?用法: $0 <内核源码目录> <补丁目录>}"

[ -d "$SRC/.git" ] || { echo "!! $SRC 不是 git 仓库, 无法应用补丁"; exit 1; }
[ -d "$PATCH_DIR" ] || { echo "!! 补丁目录不存在: $PATCH_DIR"; exit 1; }

# git -C 会切换工作目录, 补丁路径必须是绝对路径
SRC="$(cd "$SRC" && pwd -P)"
PATCH_DIR="$(cd "$PATCH_DIR" && pwd -P)"

for p in "$PATCH_DIR"/*.patch; do
    [ -e "$p" ] || continue
    if git -C "$SRC" apply --check "$p" 2>/dev/null; then
        git -C "$SRC" apply "$p"
        echo "  已应用 $(basename "$p")"
    elif git -C "$SRC" apply --check -R "$p" 2>/dev/null; then
        echo "  已应用过, 跳过 $(basename "$p")"
    else
        echo "!! 补丁无法应用: $p"
        exit 1
    fi
done
