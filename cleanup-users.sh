#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 套件移除時（apt remove／dnf remove／pacman -R）由套件管理員以 root 呼叫：
# 清掉每個使用者家目錄裡的 LINE、Wine、聊天資料與選單項目。備份（line-wine-backups）會保留。
#
# root 不直接刪除家目錄裡的東西：一律切換成該使用者的身分執行 uninstall.sh --purge，
# 這樣就算家目錄裡有惡意的符號連結，也碰不到別人的檔案。任何失敗都不會擋住套件移除。
set -u
cd / || exit 0
dir="$(dirname "$(readlink -f "$0")")"
[ "$(id -u)" = 0 ] || { echo "cleanup-users.sh 只能由套件管理員執行；自己移除請用 line-for-linux uninstall" >&2; exit 1; }

getent passwd | while IFS=: read -r user _ uid _ _ home _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 60000 ] || continue
    [ -d "$home/.local/share/line-wine" ] || [ -f "$home/.local/share/applications/line-wine.desktop" ] || continue
    echo "line-for-linux: 清除使用者 $user 的 LINE…"
    runuser -u "$user" -- env -i HOME="$home" USER="$user" LANG=C.UTF-8 PATH=/usr/sbin:/usr/bin:/sbin:/bin \
        bash "$dir/uninstall.sh" --purge </dev/null \
        || echo "line-for-linux: 沒有清除乾淨，請手動刪除 $home/.local/share/line-wine" >&2
done
exit 0
