#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 第二階段（選做）：編譯一份套用 Wine MR !10060 的 Wine，讓 comdlg32 的
# GetOpenFileName / GetSaveFileName / IFileDialog 改用 xdg-desktop-portal 的
# FileChooser（也就是 GNOME 原生的檔案選擇器）。
#
# 注意：
#   • MR !10060 是 Draft，而且已被關閉（未合併），作者表示 patch 由 LLM 產生。
#   • 它是在 Wine 11.2 上寫的；實測（2026-12）前 3 個 commit 可以乾淨地套到 wine-11.23，
#     第 4 個只是測試檔（dlls/comdlg32/tests），不需要，腳本會略過它；第 5 個（SHBrowseForFolder）也能套。
#     所以預設用 wine-<WINE_VERSION> 這個 tag（和 install.sh 的版本一致）編譯，
#     產出的是「Wine 11.23 + patch」。套到其他版本不保證。
#   • LINE（Qt）若不是透過標準對話框 API 開檔，這個 patch 不會有作用。
#
# 用法：
#   ./build-wine-portal.sh                  # 下載原始碼、套 patch、編譯、測試
#   ./build-wine-portal.sh --base wine-11.22 # 套在其他 tag（不保證能套）
#   ./build-wine-portal.sh --test-only      # 只用 notepad 測試已編好的版本
set -euo pipefail
set -E

MR_ID=10060
WINE_GIT="https://gitlab.winehq.org/wine/wine.git"
MR_API="https://gitlab.winehq.org/api/v4/projects/wine%2Fwine/merge_requests/${MR_ID}"
MR_PATCH_URL="https://gitlab.winehq.org/wine/wine/-/merge_requests/${MR_ID}.patch"
# 預設用和 install.sh 同一個 Wine 版本的 tag（WINE_VERSION 取自 install.sh，抓不到就用 11.23）
DEFAULT_BASE="wine-$(sed -n 's/^WINE_VERSION="\(.*\)"$/\1/p' "$(dirname "${BASH_SOURCE[0]}")/install.sh" 2>/dev/null | head -n1)"
[[ "$DEFAULT_BASE" != "wine-" ]] || DEFAULT_BASE="wine-11.23"

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="${LINE_WINE_HOME:-$DATA_HOME/line-wine}"
OUT_DIR="$INSTALL_DIR/wine-portal"
WORK_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/line-wine/wine-portal-build"
SRC_DIR="$WORK_DIR/src"
BUILD_DIR="$WORK_DIR/build"
STAGE_DIR="$WORK_DIR/stage"
TEST_PREFIX="$WORK_DIR/test-prefix"   # 測試用，不碰 LINE 的 prefix

CURRENT_STEP="初始化"
if [[ -t 1 ]]; then
    C_BLUE=$'\e[1;34m'; C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'; C_RED=$'\e[1;31m'; C_OFF=$'\e[0m'
else
    C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
fi
step() { CURRENT_STEP="$1"; printf '\n%s==> %s%s\n' "$C_BLUE" "$1" "$C_OFF"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '    %s✓ %s%s\n' "$C_GREEN" "$*" "$C_OFF"; }
warn() { printf '    %s⚠ %s%s\n' "$C_YELLOW" "$*" "$C_OFF" >&2; }
die()  { printf '\n%s✗ [%s] %s%s\n' "$C_RED" "$CURRENT_STEP" "$*" "$C_OFF" >&2; exit 1; }
trap 'printf "\n%s✗ 步驟「%s」失敗（第 %s 行）：%s%s\n" "$C_RED" "$CURRENT_STEP" "$LINENO" "$BASH_COMMAND" "$C_OFF" >&2' ERR

BASE=""
TEST_ONLY=0
while (( $# )); do
    case "$1" in
        --base) [[ $# -ge 2 ]] || die "--base 需要一個參數"; BASE="$2"; shift 2 ;;
        --base=*) BASE="${1#*=}"; shift ;;
        --test-only) TEST_ONLY=1; shift ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "不認得的參數：$1" ;;
    esac
done
(( EUID != 0 )) || die "請不要用 root 執行。"

# ---------------------------------------------------------------------------
check_build_deps() {
    step "檢查編譯工具"
    local -a miss=()
    local c
    for c in git make gcc flex bison pkg-config x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc curl; do
        command -v "$c" >/dev/null 2>&1 || miss+=("$c")
    done
    local pc
    for pc in dbus-1 x11 xext xrandr xi xcursor xcomposite xfixes freetype2 fontconfig gnutls; do
        pkg-config --exists "$pc" 2>/dev/null || miss+=("pkg-config:$pc")
    done
    if (( ${#miss[@]} )); then
        warn "缺少：${miss[*]}"
        cat >&2 <<'EOF'

    請自行安裝編譯相依套件（本腳本不會使用 sudo），例如：

      Debian / Ubuntu：
        sudo apt install git make gcc flex bison pkg-config gcc-mingw-w64 \
          libdbus-1-dev libx11-dev libxext-dev libxrandr-dev libxi-dev libxcursor-dev \
          libxcomposite-dev libxfixes-dev libfreetype-dev libfontconfig-dev libgnutls28-dev

      Fedora：
        sudo dnf install git make gcc flex bison pkgconf mingw64-gcc mingw32-gcc \
          dbus-devel libX11-devel libXext-devel libXrandr-devel libXi-devel libXcursor-devel \
          libXcomposite-devel libXfixes-devel freetype-devel fontconfig-devel gnutls-devel

      Arch Linux：
        sudo pacman -S --needed git base-devel flex bison mingw-w64-gcc \
          dbus libx11 libxext libxrandr libxi libxcursor libxcomposite libxfixes \
          freetype2 fontconfig gnutls

    這裡編的是 WoW64 版本（--enable-archs=i386,x86_64），不需要 32 位元的開發套件。
EOF
        die "編譯相依套件不足。"
    fi
    ok "編譯工具齊全"
}

resolve_base() {
    step "確認 MR !${MR_ID} 的狀態與要套用的 Wine 版本"
    local json state
    if json="$(curl -fsSL --connect-timeout 20 "$MR_API" 2>/dev/null)"; then
        state="$(grep -oE '"state":"[^"]+"' <<<"$json" | head -n1 | cut -d'"' -f4)"
        info "MR 狀態：${state:-未知}（Draft，未合併進 Wine）"
    else
        warn "無法查詢 GitLab API（不影響編譯）"
    fi
    BASE="${BASE:-$DEFAULT_BASE}"
    info "要套用的 Wine 版本：$BASE"
}

fetch_source() {
    step "下載 Wine 原始碼與 patch"
    mkdir -p "$WORK_DIR"
    local stamp="$WORK_DIR/.source-ref"
    if [[ -d "$SRC_DIR/.git" && -f "$stamp" && "$(cat "$stamp")" == "$BASE+mr$MR_ID" ]]; then
        ok "原始碼已下載並套好 patch（$BASE），跳過"
        return 0
    fi
    rm -rf "$SRC_DIR" "$BUILD_DIR" "$STAGE_DIR"
    mkdir -p "$SRC_DIR"
    git -C "$SRC_DIR" init -q
    git -C "$SRC_DIR" remote add origin "$WINE_GIT"
    local ref="$BASE"
    [[ "$BASE" =~ ^[0-9a-f]{40}$ ]] || ref="refs/tags/$BASE"
    info "git fetch --depth 1 $ref（約數百 MB，請稍候）"
    git -C "$SRC_DIR" fetch -q --depth 1 origin "$ref" || die "抓不到 Wine 原始碼 $ref。"
    git -C "$SRC_DIR" checkout -q --detach FETCH_HEAD
    ok "原始碼：$(git -C "$SRC_DIR" log --oneline -1)"

    curl -fsSL --connect-timeout 20 -o "$WORK_DIR/mr${MR_ID}.patch" "$MR_PATCH_URL" \
        || die "下載 patch 失敗：$MR_PATCH_URL"
    info "patch 含 $(grep -c '^From [0-9a-f]\{40\} ' "$WORK_DIR/mr${MR_ID}.patch") 個 commit"

    if ! git -C "$SRC_DIR" -c user.name=line-wine -c user.email=line-wine@localhost \
            am -q --3way --exclude='dlls/comdlg32/tests/*' "$WORK_DIR/mr${MR_ID}.patch"; then
        local conflicts
        conflicts="$(git -C "$SRC_DIR" diff --name-only --diff-filter=U | tr '\n' ' ')"
        git -C "$SRC_DIR" am --abort || true
        rm -f "$stamp"
        die "patch 無法套用到 $BASE（衝突檔案：${conflicts:-未知}）。可以試試其他 --base。"
    fi
    printf '%s\n' "$BASE+mr$MR_ID" >"$stamp"
    ok "patch 套用成功"
}

build_wine() {
    step "編譯（WoW64：--enable-archs=i386,x86_64）"
    local stamp="$WORK_DIR/.source-ref" built="$OUT_DIR/.line-wine-version"
    if [[ -x "$OUT_DIR/bin/wine" && -f "$built" && "$(cat "$built")" == "$(cat "$stamp")" ]]; then
        ok "已編譯並安裝到 $OUT_DIR，跳過"
        return 0
    fi
    mkdir -p "$BUILD_DIR"
    if [[ ! -f "$BUILD_DIR/Makefile" ]]; then
        (cd "$BUILD_DIR" && "$SRC_DIR/configure" --prefix="$STAGE_DIR" \
            --enable-archs=i386,x86_64 --disable-tests --without-oss) \
            || die "configure 失敗，請看上方訊息缺哪個函式庫（$BUILD_DIR/config.log）。"
    fi
    if ! grep -q 'SONAME_LIBDBUS_1' "$BUILD_DIR/include/config.h" 2>/dev/null; then
        warn "configure 沒有偵測到 libdbus，portal 功能會在執行時找不到 dbus。請確認已安裝 libdbus 開發套件。"
    fi
    info "make -j$(nproc)（第一次大約 20–60 分鐘）"
    make -C "$BUILD_DIR" -j"$(nproc)" >"$WORK_DIR/build.log" 2>&1 \
        || { tail -n 30 "$WORK_DIR/build.log" >&2; die "編譯失敗，完整紀錄：$WORK_DIR/build.log"; }
    rm -rf "$STAGE_DIR"
    make -C "$BUILD_DIR" install >>"$WORK_DIR/build.log" 2>&1 || die "make install 失敗，見 $WORK_DIR/build.log"

    # 原子地換上新版本（如果有舊的 wine-portal，先改名保留）
    mkdir -p "$INSTALL_DIR"
    cp "$stamp" "$STAGE_DIR/.line-wine-version"
    if [[ -e "$OUT_DIR" ]]; then
        mv "$OUT_DIR" "$OUT_DIR.old-$(date +%Y%m%d-%H%M%S)"
    fi
    mv "$STAGE_DIR" "$OUT_DIR"
    ok "完成：$OUT_DIR（$("$OUT_DIR/bin/wine" --version)）"
}

portal_available() {
    command -v gdbus >/dev/null 2>&1 || return 1
    gdbus call --session --dest org.freedesktop.portal.Desktop \
        --object-path /org/freedesktop/portal/desktop \
        --method org.freedesktop.DBus.Properties.Get \
        org.freedesktop.portal.FileChooser version >/dev/null 2>&1
}

test_notepad() {
    step "用 Wine 內建 notepad 測試檔案對話框"
    [[ -x "$OUT_DIR/bin/wine" ]] || die "找不到 $OUT_DIR/bin/wine，請先完整執行本腳本。"
    if portal_available; then
        ok "xdg-desktop-portal 的 FileChooser 介面可用"
    else
        warn "D-Bus 上找不到 org.freedesktop.portal.FileChooser，原生對話框不會出現。"
        warn "請確認已安裝 xdg-desktop-portal 與 xdg-desktop-portal-gnome。"
    fi
    info "測試用 prefix：$TEST_PREFIX（不會動到 LINE 的 prefix）"
    info "notepad 開啟後請按 Ctrl+O（開啟）和 Ctrl+Shift+S（另存新檔），"
    info "看看跳出的是不是 GNOME 原生的檔案選擇器。看完關掉 notepad。"
    if [[ ! -t 0 ]]; then
        warn "不是互動式終端機，略過測試。"
        return 0
    fi
    read -r -p "    按 Enter 啟動 notepad…" _
    env -u WAYLAND_DISPLAY WINEPREFIX="$TEST_PREFIX" WINEDEBUG="${WINEDEBUG:--all}" \
        WINEDLLOVERRIDES="winemenubuilder.exe=d;mscoree=;mshtml=" \
        WINE_FORCE_PORTAL=1 "$OUT_DIR/bin/wine" notepad || true
    env WINEPREFIX="$TEST_PREFIX" "$OUT_DIR/bin/wineserver" -w || true
    local ans
    read -r -p "    剛剛出現的是 GNOME 原生檔案選擇器嗎？[y/N] " ans
    if [[ "$ans" =~ ^[Yy] ]]; then
        ok "portal 檔案對話框正常運作"
        print_next_steps
    else
        warn "沒有出現原生對話框。可以用下面的指令看 log 找原因："
        info "  WINEPREFIX=\"$TEST_PREFIX\" WINE_FORCE_PORTAL=1 WINEDEBUG=+comdlg32,+commdlg \"$OUT_DIR/bin/wine\" notepad"
    fi
}

print_next_steps() {
    cat <<EOF

    讓 LINE 改用這份 Wine：
      1. 先備份：./backup.sh
      2. 編輯 $INSTALL_DIR/line.sh，把
             WINE_DIR="\${LINE_WINE_DIR:-\$INSTALL_DIR/wine}"
         改成
             WINE_DIR="\${LINE_WINE_DIR:-\$INSTALL_DIR/wine-portal}"
         （或暫時試用：LINE_WINE_DIR="$OUT_DIR" "$INSTALL_DIR/line.sh"）
      3. 第一次用新版 Wine 啟動時，prefix 會被自動升級（wineboot -u），
         system32 裡的 DLL 會被換掉，所以要重新執行一次 fix_line_wine.sh。
         升級後就不建議再切回 9.x（降版不受支援，請用備份還原）。
      4. 預設策略是 auto；若 LINE 沒有出現原生對話框，可以改成 always：
             WINEPREFIX="$INSTALL_DIR/prefix" "$OUT_DIR/bin/wine" reg add \\
               'HKCU\\Software\\Wine\\X11 Driver' /v FileDialogPortal /d always /f
         （也可以在 winecfg 新增的下拉選單設定），或在 line.sh 加 export WINE_FORCE_PORTAL=1

EOF
}

# ---------------------------------------------------------------------------
if (( TEST_ONLY )); then
    test_notepad
    exit 0
fi
check_build_deps
resolve_base
fetch_source
build_wine
test_notepad
