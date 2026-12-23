#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 用 Docker 在各發行版的全新容器裡做完整測試。
# 用法：tests/docker-test.sh [映像...]    結果（紀錄、截圖、套件）放在 $OUT（預設 build/docker-test）
# 環境變數 PKGS：放有已建好套件的資料夾，直接測這些套件。
# 環境變數 CACHE：放有 wine-*.tar.xz 與 LineInst-full.exe 的資料夾，可省去重複下載。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${OUT:-$PWD/build/docker-test}"
images=("$@")
(( ${#images[@]} )) || images=(ubuntu:26.04 ubuntu:24.04 debian:13 fedora:latest opensuse/tumbleweed archlinux:latest)
mkdir -p "$OUT"
cache=()
[[ -z "${CACHE:-}" ]] || cache=(-v "$CACHE:/cache:ro")
[[ -z "${PKGS:-}" ]] || cache+=(-v "$PKGS:/pkgs:ro")
run() { docker run --rm --cpus 4 --shm-size 512m -e TEST_LANG="${TEST_LANG:-}" -v "$PWD:/src:ro" -v "$OUT:/out" "${cache[@]}" "$1" bash /src/tests/in-container.sh; }
# 聊天圖片修正：repo 裡的 DLL 必須和原始碼編出來的完全相同；測試程式給容器用
psapi/build.sh "$OUT/psapi" >/dev/null
cmp psapi/psapi.dll "$OUT/psapi/psapi.dll" || { echo "FAIL  psapi/psapi.dll 不是由目前的原始碼編出來的，請執行 psapi/build.sh"; exit 1; }
pids=()
for i in "${images[@]}"; do run "$i" & pids+=("$!"); done
rc=0
for p in "${pids[@]}"; do wait "$p" || rc=1; done
exit "$rc"
