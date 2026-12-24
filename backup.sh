#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 把 LINE 的 WINEPREFIX 打包成有時間戳的 tar.zst。
# LINE 自動更新後若壞掉，可以用備份還原（還原方法見 README 或 --help）。
#
# 用法：
#   ./backup.sh                 # 備份到 ~/.local/share/line-wine-backups/
#   ./backup.sh /某個/資料夾     # 備份到指定資料夾
set -euo pipefail

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="${LINE_WINE_HOME:-$DATA_HOME/line-wine}"
PREFIX="$INSTALL_DIR/prefix"

die() { printf '✗ %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
    -h|--help)
        cat <<EOF
用法：$0 [輸出資料夾]

把 $PREFIX 打包成 line-prefix-YYYYmmdd-HHMMSS.tar.zst。
預設輸出到 $DATA_HOME/line-wine-backups/（放在安裝目錄外，uninstall.sh 不會刪到）。

還原方式（先關閉 LINE）：
  mv "$PREFIX" "$PREFIX.broken"
  tar -I zstd -xf <備份檔> -C "$INSTALL_DIR"
EOF
        exit 0 ;;
esac

DEST_DIR="${1:-$DATA_HOME/line-wine-backups}"

command -v tar >/dev/null 2>&1  || die "找不到 tar。"
command -v zstd >/dev/null 2>&1 || die "找不到 zstd。請安裝：sudo apt install zstd / sudo dnf install zstd / sudo pacman -S zstd"
[[ -d "$PREFIX" ]] || die "找不到 prefix：$PREFIX（還沒執行 install.sh？）"

# prefix 正在使用時打包，LINE 的資料庫可能不一致：檢查有沒有行程帶著這個 WINEPREFIX
for pid in $(pgrep -u "$(id -u)" || true); do
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
    [[ "${exe##*/}" == wine* ]] || continue   # 只設定了 WINEPREFIX 的其他程式不算
    if grep -qxF "WINEPREFIX=$PREFIX" < <(tr '\0' '\n' 2>/dev/null <"/proc/$pid/environ"); then
        die "LINE（或這個 prefix 的其他 Wine 程式）還在執行。請先完全結束 LINE：line-for-linux quit"
    fi
done

mkdir -p "$DEST_DIR"
ts="$(date +%Y%m%d-%H%M%S)"
out="$DEST_DIR/line-prefix-$ts.tar.zst"

size="$(du -sh "$PREFIX" 2>/dev/null | cut -f1)"
printf '備份 %s（約 %s）→ %s\n' "$PREFIX" "$size" "$out"

# 符號連結（字型、使用者資料夾、dosdevices）照原樣保存，不會把連結目標的內容打包進去
if ! tar -C "$INSTALL_DIR" -I 'zstd -T0 -10' -cf "$out.part" prefix; then
    rm -f "$out.part"
    die "打包失敗。"
fi
mv -f "$out.part" "$out"
printf '✓ 完成：%s（%s）\n' "$out" "$(du -h "$out" | cut -f1)"
printf '還原：關閉 LINE 後執行\n  mv "%s" "%s.broken" && tar -I zstd -xf "%s" -C "%s"\n' \
    "$PREFIX" "$PREFIX" "$out" "$INSTALL_DIR"
