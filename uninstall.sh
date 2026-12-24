#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 移除 LINE on Wine：.desktop、圖示、啟動腳本、Wine，以及（確認後）prefix。
#
# 用法：
#   ./uninstall.sh            # 互動式，刪除 prefix 前會再確認
#   ./uninstall.sh --keep-prefix   # 保留 prefix（聊天紀錄、登入狀態）
#   ./uninstall.sh --purge         # 不詢問，結束 LINE 並全部刪除（套件移除時不會執行）
set -euo pipefail

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="${LINE_WINE_HOME:-$DATA_HOME/line-wine}"
APPS_DIR="$DATA_HOME/applications"
DESKTOP_FILE="$APPS_DIR/line-wine.desktop"
[[ -f "$DESKTOP_FILE" ]] || DESKTOP_FILE="$APPS_DIR/line.desktop"   # 1.0.1 以前的檔名
PREFIX="$INSTALL_DIR/prefix"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die()  { printf '✗ %s\n' "$*" >&2; exit 1; }
ok()   { printf '✓ %s\n' "$*"; }
info() { printf '  %s\n' "$*"; }

keep_prefix=0
purge=0
case "${1:-}" in
    --keep-prefix) keep_prefix=1 ;;
    --purge) purge=1 ;;
    -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    "") ;;
    *) die "不認得的參數：$1" ;;
esac

# 安全檢查：只處理看起來是本工具建立的目錄
if [[ -e "$INSTALL_DIR" ]]; then
    [[ "$INSTALL_DIR" == "$HOME"/* && "$INSTALL_DIR" != "$HOME" ]] \
        || die "安裝目錄 $INSTALL_DIR 不在家目錄底下，為了安全拒絕刪除。"
    [[ -e "$INSTALL_DIR/line.sh" || -d "$INSTALL_DIR/wine" || -d "$PREFIX" || -d "$INSTALL_DIR/.state" ]] \
        || die "$INSTALL_DIR 看起來不是 line-wine 的安裝目錄，拒絕刪除。"
fi

# 非互動式又沒有 --keep-prefix：一開始就停下，不要刪到一半
if [[ -d "$PREFIX" ]] && (( ! keep_prefix && ! purge )) && [[ ! -t 0 ]]; then
    die "不是互動式終端機，無法確認是否刪除 prefix。請在終端機執行，或加 --keep-prefix。"
fi

# --purge：直接結束 LINE 和陰影工具（舊版的陰影工具會被誤認成還在執行的 LINE）
if (( purge )); then
    pkill -u "$(id -u)" -f 'line-wine/hide-shadow\.py' 2>/dev/null || true
    if [[ -x "$INSTALL_DIR/wine/bin/wineserver" ]]; then
        WINEPREFIX="$PREFIX" timeout 15 "$INSTALL_DIR/wine/bin/wineserver" -k 2>/dev/null || true
        sleep 2
    fi
fi

# LINE 還在跑就先停下
for pid in $(pgrep -u "$(id -u)" || true); do
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
    [[ "${exe##*/}" == wine* ]] || continue   # 只設定了 WINEPREFIX 的其他程式不算
    if grep -qxF "WINEPREFIX=$PREFIX" < <(tr '\0' '\n' 2>/dev/null <"/proc/$pid/environ"); then
        die "LINE 還在執行。請先完全結束 LINE 再移除：line-for-linux quit"
    fi
done

# 移掉放在 LINE 資料夾裡的假 explorer.exe（保留 prefix 時也要清，否則 Open folder 會一直走它）
if [[ -d "$PREFIX/drive_c/users" ]]; then
    while IFS= read -r shim; do
        if [[ "$(head -c 9 "$shim" 2>/dev/null)" == '#!/bin/sh' ]]; then
            rm -f "$shim"
        fi
    done < <(find "$PREFIX/drive_c/users" -type f -name explorer.exe 2>/dev/null)
fi

# 先停掉陰影修正小工具（若在跑）並清掉它的鎖檔
pkill -u "$(id -u)" -f 'hide-shadow\.py' 2>/dev/null || true
rm -f "${XDG_RUNTIME_DIR:-/tmp}/line-hide-shadow-$(id -u).lock"

rm -f "$DATA_HOME"/icons/hicolor/scalable/status/line-wine-{,unread-,offline-}symbolic.svg

# 1. 選單項目，以及 LINE 的「開機時自動啟動」建立的項目
autostart="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/line-wine.desktop"
if grep -qxF 'X-LineWine-Autostart=true' "$autostart" 2>/dev/null; then
    rm -f "$autostart"
    ok "已移除 $autostart"
fi
if [[ -f "$DESKTOP_FILE" ]] && grep -qF "$INSTALL_DIR/" "$DESKTOP_FILE"; then
    rm -f "$DESKTOP_FILE"
    ok "已移除 $DESKTOP_FILE"
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" 2>/dev/null || true
    fi
elif [[ -f "$DESKTOP_FILE" ]]; then
    info "$DESKTOP_FILE 不是本工具建立的，保留不動。"
fi

if [[ ! -d "$INSTALL_DIR" ]]; then
    ok "找不到 $INSTALL_DIR，沒有其他東西要移除。"
    exit 0
fi

# 2. 除了 prefix 以外的東西：Wine、啟動腳本、圖示、快取
shopt -s nullglob dotglob
for path in "$INSTALL_DIR"/{wine,wine-portal,line.sh,sign-dlls.sh,hide-shadow.py,font-placeholder.py,explorer-shim.sh,tray.py,__pycache__,bin,locale,psapi.dll,cert,line.png,cache,install.log,.state,.wine.extracting} \
            "$INSTALL_DIR"/wine-portal.old-* "$INSTALL_DIR"/wine.old-*; do
    if [[ -e "$path" || -L "$path" ]]; then
        rm -rf "$path"
        ok "已移除 $path"
    fi
done
shopt -u nullglob dotglob

# 3. prefix（聊天資料都在這裡）
if [[ -d "$PREFIX" ]]; then
    if (( keep_prefix )); then
        info "保留 prefix：$PREFIX"
    elif (( purge )); then
        rm -rf "${PREFIX:?}"
        ok "已刪除 prefix"
    else
        printf '\n⚠ 接下來要刪除 LINE 的 prefix：%s\n' "$PREFIX"
        printf '  裡面有 LINE 的本機聊天紀錄、登入狀態與設定，刪除後無法復原。\n'
        printf '  建議先備份：%s/backup.sh\n\n' "$SCRIPT_DIR"
        read -r -p "  確定要刪除 prefix 嗎？請輸入 yes 確認：" ans
        if [[ "$ans" == "yes" ]]; then
            rm -rf "${PREFIX:?}"
            ok "已刪除 prefix"
        else
            info "沒有輸入 yes，保留 prefix：$PREFIX"
        fi
    fi
fi

# 4. 安裝目錄若已清空就一併移除
if rmdir "$INSTALL_DIR" 2>/dev/null; then
    ok "已移除 $INSTALL_DIR"
fi

printf '\n移除完成。\n'
if [[ -d "$HOME/.wine_line_fix_cert" ]]; then
    info "另外：第三方 fix_line_wine.sh 曾在 $HOME/.wine_line_fix_cert 留下憑證與私鑰，"
    info "      那不是本工具建立的，如不再需要請自行刪除。"
fi
if [[ -d "$DATA_HOME/line-wine-backups" ]]; then
    info "備份檔保留在 $DATA_HOME/line-wine-backups（未刪除）。"
fi
