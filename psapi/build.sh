#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 在 debian:13 容器裡編譯 psapi.dll（和測試程式）。只有修改 psapi.c 的人需要：編好的 psapi.dll 就在 repo 裡，
# 一般建置和安裝都不需要編譯器。輸出是固定的，同樣的原始碼會得到完全相同的檔案。
# 用法：psapi/build.sh [輸出資料夾]    預設直接更新 psapi/psapi.dll；指定資料夾時另外產生 test-psapi.exe
set -euo pipefail
out="${1:-}"
[[ -z "$out" ]] || { mkdir -p "$out"; out="$(readlink -f "$out")"; }   # 先換成絕對路徑，下面會切換資料夾
cd "$(dirname "$0")"
image=line-wine-mingw
docker build -q -t "$image" - >/dev/null <<'IMG'
FROM debian:13
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends gcc-mingw-w64-x86-64-win32
IMG
[[ -n "$out" ]] || out="$PWD"
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/s:ro" -v "$out:/o" "$image" sh -euc '
    cd /s
    x86_64-w64-mingw32-gcc -Os -Wall -Wextra -Werror -ffreestanding -fno-stack-protector -fno-ident \
        -shared -nostdlib -s -Wl,--no-insert-timestamp -Wl,-e,DllMain -o /o/psapi.dll psapi.c psapi.def -lkernel32
    [ "$1" = dll ] || x86_64-w64-mingw32-gcc -Wall -DPSAPI_VERSION=1 -o /o/test-psapi.exe test-psapi.c -lpsapi
' sh "$([[ $# -gt 0 ]] && echo all || echo dll)"
chmod 644 "$out/psapi.dll"
sha256sum "$out/psapi.dll"
