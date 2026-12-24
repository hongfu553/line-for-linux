#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# shellcheck disable=SC1091,SC2034,SC2086,SC2329,SC2317
# 在全新的發行版容器裡完整測試：建置 → 安裝套件 → 使用者安裝 LINE → 啟動 → doctor → 備份 → 移除 → 重裝。
# 由 docker-test.sh 呼叫。/src 原始碼（唯讀）、/out 輸出、/cache 已下載的檔案（可無）、
# /pkgs 已建好的套件（有的話就測它們，不再自己建置）。
set -uo pipefail
. /etc/os-release
name="${ID}-${VERSION_ID:-rolling}"
fails=0
t() { local d=$1; shift; if "$@" >>"/out/$name.log" 2>&1; then echo "PASS  $name  $d"; else echo "FAIL  $name  $d"; fails=$((fails + 1)); fi; }
sh_() { bash -o pipefail -c "$1"; }
as_user() { su tester -c "export HOME=/home/tester LANG=${TEST_LANG:-zh_TW.UTF-8}; $1"; }
export -f as_user
get_pkg() {   # deb|rpm|arch
    if [ -d /pkgs ]; then cp /pkgs/*."${1/arch/pkg.tar.zst}" $pkg/; else t "建置 $1" bash /src/tests/build-package.sh "$1" $pkg; fi
}
pkg=/tmp/pkg; mkdir -p $pkg; : >"/out/$name.log"

case "$ID" in
    ubuntu|debian)
        export DEBIAN_FRONTEND=noninteractive
        t "更新套件清單" apt-get update
        [ -d /pkgs ] || t "安裝建置工具" apt-get install -y --no-install-recommends make gzip desktop-file-utils
        get_pkg deb
        t "apt 安裝套件" sh_ "apt-get install -y --no-install-recommends $pkg/*.deb"
        install="apt-get install -y --no-install-recommends"; remove="apt-get remove -y line-for-linux"
        extra="apt-get install -y --no-install-recommends xvfb x11-utils xdotool ffmpeg dbus-daemon libgl1 libgl1-mesa-dri zstd fonts-noto-cjk fonts-noto-color-emoji" ;;
    fedora)
        [ -d /pkgs ] || t "安裝建置工具" dnf install -y rpm-build make desktop-file-utils
        get_pkg rpm
        t "dnf 安裝套件" sh_ "dnf install -y --setopt=install_weak_deps=False $pkg/*.rpm"
        install="dnf install -y --setopt=install_weak_deps=False"; remove="dnf remove -y line-for-linux"
        extra="dnf install -y --setopt=install_weak_deps=False xorg-x11-server-Xvfb xwininfo xdotool ffmpeg-free dbus-daemon mesa-dri-drivers mesa-libGL mesa-libEGL zstd google-noto-sans-cjk-fonts" ;;
    opensuse*)
        [ -d /pkgs ] || t "安裝建置工具" zypper -n install --no-recommends rpm-build make gzip tar
        get_pkg rpm
        t "zypper 安裝套件" sh_ "zypper -n install --no-recommends --allow-unsigned-rpm $pkg/*.rpm"
        install="zypper -n install --no-recommends --allow-unsigned-rpm"; remove="zypper -n remove line-for-linux"
        extra="zypper -n install --no-recommends xorg-x11-server-Xvfb xwininfo xdotool ffmpeg dbus-1-daemon Mesa-dri Mesa-libGL1 Mesa-libEGL1 zstd google-noto-sans-tc-fonts" ;;
    arch)
        [ -d /pkgs ] || t "安裝建置工具" pacman -Syu --noconfirm --needed base-devel
        get_pkg arch
        t "pacman 安裝套件" sh_ "pacman -Sy >/dev/null; pacman -U --noconfirm $pkg/*.pkg.tar.zst"
        install="pacman -U --noconfirm"; remove="pacman -R --noconfirm line-for-linux"
        extra="pacman -S --noconfirm --needed xorg-server-xvfb xorg-xwininfo xdotool ffmpeg dbus mesa zstd noto-fonts-cjk" ;;
esac
mkdir -p "/out/packages"; cp $pkg/* /out/packages/ 2>/dev/null

id tester >/dev/null 2>&1 || useradd -m -s /bin/bash tester
D=/home/tester/.local/share/line-wine
t "指令與別名" sh_ "as_user 'line-for-linux version' && [ \"\$(as_user 'line-wine version')\" = \"\$(as_user 'line-for-linux version')\" ]"
if [ -d /cache ]; then as_user "mkdir -p $D/cache && cp /cache/* $D/cache/"; fi
t "未同意條款時拒絕安裝" sh_ "! as_user 'line-for-linux install </dev/null'"
t "靜默安裝 LINE" as_user "timeout 500 line-for-linux install --accept-terms </dev/null"
[ -f $D/install.log ] && cp $D/install.log "/out/$name.install.log"
t "Wine 版本：$(cat $D/wine/.line-wine-version 2>/dev/null)" test -x $D/wine/bin/wine
t "選單項目與圖示" sh_ "grep -q '^Exec=line-for-linux run' /home/tester/.local/share/applications/line-wine.desktop && [ -s $D/line.png ]"
t "重複安裝不出錯" as_user "timeout 200 line-for-linux install </dev/null"
t "英文與日文訊息" sh_ "as_user 'XDG_DATA_HOME=/tmp/l1 LANG=ja_JP.UTF-8 line-for-linux help' | grep 使い方 && as_user 'XDG_DATA_HOME=/tmp/l1 LANG=en_US.UTF-8 line-for-linux help' | grep Usage"

t "安裝測試用虛擬螢幕" $extra
# 模擬 1.1.1 留下的選單項目：啟動時要自動更新
desktop=/home/tester/.local/share/applications/line-wine.desktop
sed -i '/^TryExec=/d' $desktop; echo 1.1.1 >$D/.state/pkg-version
cat >/tmp/launch.sh <<'IN'
export HOME=/home/tester LANG=C.UTF-8 DISPLAY=:7
Xvfb :7 -screen 0 1280x800x24 >/dev/null 2>&1 & sleep 3
line-for-linux run >/tmp/run.log 2>&1 &
for i in $(seq 45); do
    w=$(xwininfo -root -tree 2>/dev/null | grep '"line.exe"' | grep -E ' 6[0-9]{2}x4[0-9]{2}' | grep -oE '0x[0-9a-f]+' | head -1)
    [ -n "$w" ] && break; sleep 1
done
sleep 6
ffmpeg -loglevel error -y -f x11grab -video_size 1280x800 -i :7 -frames:v 1 /tmp/shot.png
pgrep -f 'LINE\.exe run' >/dev/null && [ -n "$w" ]; r=$?
[ -n "$w" ] || { WINEPREFIX=$HOME/.local/share/line-wine/prefix $HOME/.local/share/line-wine/wine/bin/wineserver -k; pkill Xvfb; exit 1; }
# 把視窗關到系統匣再開一次：視窗要回來，而且不會出現第二個 LINE
click_close() { xdotool mousemove $1 $2 sleep .3 click 1; sleep 3; }
eval "$(xwininfo -id "$w" | awk '/Absolute.*X/{print "wx="$NF} /Absolute.*Y/{print "wy="$NF} /Width/{print "ww="$NF}')"
click_close $((wx + ww - 15)) $((wy + 15))
line_window() { for i in $(xwininfo -root -tree | grep '"LINE": ("line.exe"' | awk '{print $1}'); do xwininfo -id "$i" | grep -q IsViewable && return 0; done; return 1; }
line_window && echo "視窗沒有關掉" >>/tmp/run.log && hid=0 || hid=1
before=$(pgrep -f 'LINE\.exe run')
timeout 30 line-for-linux run >/dev/null 2>&1
for i in $(seq 20); do sleep 1; [ "$(pgrep -f 'LINE\.exe run')" = "$before" ] && line_window && break; done
[ "$(pgrep -f 'LINE\.exe run')" = "$before" ] && [ "$hid" = 1 ] && line_window && touch /tmp/second.ok
# 標記檔清理：只刪真正的標記檔
dl=$HOME/Downloads; printf x >"$dl/a.jpg"; printf '[ZoneTransfer]\r\nZoneId=3\r\n' >"$dl/a.jpg:Zone.Identifier"; printf 'note' >"$dl/b:Zone.Identifier"
sleep 12; [ -e "$dl/a.jpg" ] && [ -e "$dl/b:Zone.Identifier" ] && [ ! -e "$dl/a.jpg:Zone.Identifier" ] && touch /tmp/marker.ok
# 鎖定螢幕會讓系統匣消失再出現；之後點圖示仍要能叫出視窗
hide_line() { w=$(xwininfo -root -tree | grep '"LINE": ("line.exe"' | awk '{print $1}' | while read -r i; do xwininfo -id "$i" | grep -q IsViewable && echo "$i"; done | head -1)
    eval "$(xwininfo -id "$w" | awk '/Absolute.*X/{print "wx="$NF} /Absolute.*Y/{print "wy="$NF} /Width/{print "ww="$NF}')"; click_close $((wx + ww - 15)) $((wy + 15)); ! line_window; }
tray() { python3 /src/tests/fake-tray.py & tray_pid=$!; sleep 1; }
tray; sleep 3; kill $tray_pid; sleep 2; tray; sleep 6
hide_line && xdotool mousemove 612 12 sleep .3 click --repeat 2 --delay 60 1 && sleep 3 && line_window && touch /tmp/lock.ok
kill $tray_pid
# line:// 連結交給已在執行的 LINE；LINE 卡住時使用者同意後要能重新啟動；quit 要完全結束
before=$(pgrep -f 'LINE\.exe run'); timeout 30 line-for-linux run 'line://nv/chat' </dev/null >/dev/null 2>&1; sleep 2
for i in $(seq 30); do [ "$(pgrep -f 'LINE\.exe run')" = "$before" ] && touch /tmp/link.ok && break; sleep 1; done   # 轉交用的行程幾秒後會結束
mkdir -p /tmp/yes; printf '#!/bin/sh\nexit 0\n' >/tmp/yes/zenity; chmod 755 /tmp/yes/zenity
kill -STOP $before; PATH=/tmp/yes:$PATH line-for-linux run </dev/null >/dev/null 2>&1 &
for i in $(seq 60); do sleep 1; now=$(pgrep -f 'LINE\.exe run' | head -1); [ -n "$now" ] && [ "$now" != "$before" ] && line_window && touch /tmp/hung.ok && break; done
line-for-linux quit; sleep 1
ps -eo stat=,args= | grep -v '^Z' | grep -q '[L]INE\.exe run' || touch /tmp/quit.ok
# 桌面縮放 200% 時 LINE 也要放大
xprop -root -f RESOURCE_MANAGER 8s -set RESOURCE_MANAGER 'Xft.dpi:	192'
line-for-linux run >/dev/null 2>&1 & for i in $(seq 45); do sleep 1; line_window && break; done; sleep 2
xwininfo -root -tree | grep '"LINE": ("line.exe"' | grep -qE ' 1[0-9]{3}x[0-9]{3}' && touch /tmp/dpi.ok
line-for-linux quit
sleep 2; pkill -f hide-shadow; pkill Xvfb; exit $r
IN
t "啟動 LINE 並出現登入視窗" su tester -c "bash /tmp/launch.sh"
t "縮到系統匣後再開一次會叫出視窗" test -e /tmp/second.ok
t "清理下載資料夾的標記檔" test -e /tmp/marker.ok
t "鎖定再解鎖後，系統匣圖示仍可點" test -e /tmp/lock.ok
t "line:// 連結交給執行中的 LINE" test -e /tmp/link.ok
t "LINE 卡住時可以重新啟動" test -e /tmp/hung.ok
t "quit 完全結束 LINE" test -e /tmp/quit.ok
t "跟隨桌面縮放" test -e /tmp/dpi.ok
# 桌面支援時，圖示和選單由桌面繪製；上面的測試沒有 D-Bus，走的是 Wine 的圖示
cat >/tmp/native.sh <<'IN'
export HOME=/home/tester LANG=C.UTF-8 DISPLAY=:7 XDG_RUNTIME_DIR=/tmp/runtime
mkdir -p -m 700 $XDG_RUNTIME_DIR; eval "$(dbus-daemon --session --fork --print-address=1 | sed 's/^/export DBUS_SESSION_BUS_ADDRESS="/;s/$/"/')"
Xvfb :7 -screen 0 1280x800x24 >/dev/null 2>&1 & sleep 3
desktop() { python3 /src/tests/fake-desktop.py "$1" /tmp/owner "${@:2}"; }
line_windows() { for i in $(xwininfo -root -tree | grep '"LINE": ("line.exe"' | awk '{print $1}'); do xwininfo -id "$i" | grep -q IsViewable && echo "$i"; done; }
wine_icon() { xwininfo -root -tree | grep -q '"explorer.exe")  20x20'; }
until_ok() { local n=$1; shift; for i in $(seq "$n"); do "$@" && return 0; sleep 1; done; return 1; }
opened() { [ -n "$(line_windows)" ]; }; closed() { [ -z "$(line_windows)" ]; }; more() { [ "$(line_windows | wc -l)" -gt 1 ]; }
gone() { ! ps -eo stat=,args= | grep -v '^Z' | grep -q '[L]INE\.exe run'; }
python3 /src/tests/fake-tray.py & desktop serve & sleep 1
line-for-linux run >/dev/null 2>&1 & until_ok 60 opened; sleep 6
desktop show && ! wine_icon && desktop show | grep -q "'Active'" && desktop show | grep -q 'line-wine-offline-symbolic' && touch /tmp/native.ok
line-for-linux doctor | grep '系統匣圖示' && touch /tmp/native-doctor.ok
w=$(line_windows | head -1); eval "$(xwininfo -id "$w" | awk '/Absolute.*X/{print "wx="$NF} /Absolute.*Y/{print "wy="$NF} /Width/{print "ww="$NF}')"
xdotool mousemove $((wx + ww - 15)) $((wy + 15)) sleep .3 click 1; until_ok 10 closed && desktop activate && until_ok 10 opened && touch /tmp/native-open.ok
desktop click 6; until_ok 10 more && touch /tmp/native-menu.ok
pkill -9 -f hide-shadow.py; until_ok 30 wine_icon && touch /tmp/native-fallback.ok
line-for-linux quit; sleep 1; line-for-linux run >/dev/null 2>&1 & until_ok 60 opened; sleep 6
desktop click 10; until_ok 20 gone && touch /tmp/native-quit.ok
line-for-linux quit; pkill -f hide-shadow; pkill -f fake-; pkill Xvfb; pkill -f 'dbus-daemon --session'; true
IN
su tester -c "bash /tmp/native.sh" >>"/out/$name.log" 2>&1
t "原生的系統匣圖示與選單" test -e /tmp/native.ok
t "doctor 看得出使用哪種圖示" test -e /tmp/native-doctor.ok
t "雙擊原生圖示叫出視窗" test -e /tmp/native-open.ok
t "從原生選單執行 LINE 的功能" test -e /tmp/native-menu.ok
t "小工具停止時換回 Wine 的圖示" test -e /tmp/native-fallback.ok
t "從原生選單結束 LINE" test -e /tmp/native-quit.ok
wine_user() { as_user "cd /home/tester && PATH=/tmp/open:\$PATH WINEPREFIX=$D/prefix WINEDEBUG=-all WINEDLLOVERRIDES='winemenubuilder.exe=d' timeout 60 $D/wine/bin/wine $1"; }
mkdir -p /tmp/open; printf '#!/bin/sh\necho "$1" >>/tmp/open/log\n' >/tmp/open/xdg-open; chmod 755 /tmp/open/xdg-open; chmod 777 /tmp/open
for e in docx xlsx zip mp4 jpg txt pdf; do echo x >/home/tester/Downloads/t.$e; wine_user "start 'C:\\users\\tester\\Downloads\\t.$e'" >>"/out/$name.log" 2>&1; done; sleep 2
t "從 LINE 開啟各種檔案" sh_ "cat /tmp/open/log; [ \$(sort -u /tmp/open/log | grep -c '^file:///home/tester/Downloads/t\.') = 7 ]"
t "emoji 字型已安裝" test -s $D/prefix/drive_c/windows/Fonts/line-noto-emoji.ttf
t "缺少語言環境時仍使用 UTF-8" sh_ "[ -n \"\$(ls -d $D/locale/*/* 2>/dev/null)\" ] || locale -a | grep -qi 'c.utf'"
as_user "WINEPREFIX=$D/prefix WINEDEBUG=-all $D/wine/bin/wine reg delete 'HKCU\\Software\\LINE Corporation\\LINE' /f; WINEPREFIX=$D/prefix $D/wine/bin/wineserver -w" >>"/out/$name.log" 2>&1
t "doctor 找得出遺失的登錄資料" sh_ "as_user 'line-for-linux doctor' | grep '✗ LINE 的登錄資料遺失'"
as_user "timeout 200 line-for-linux install </dev/null" >>"/out/$name.log" 2>&1 & first=$!; sleep 2
as_user "line-for-linux install </dev/null" >>"/out/$name.log" 2>&1; second=$?; wait $first; first=$?
t "同時安裝兩次只會執行一個" sh_ "[ $first = 0 ] && [ $second = 75 ]"
t "重新安裝會補回登錄資料" grep -qF '[Software\\LINE Corporation\\LINE]' $D/prefix/user.reg
fake_zenity() { mkdir -p /tmp/fake; printf '#!/bin/sh\nexit %s\n' "$1" >/tmp/fake/zenity; chmod 755 /tmp/fake /tmp/fake/zenity; }
gui_install() { as_user "PATH=/tmp/fake:\$PATH timeout 200 line-for-linux install --gui </dev/null"; }
fake_zenity 134; t "進度視窗崩潰時照樣裝完" gui_install
fake_zenity 1; gui_install; gui_rc=$?
t "按取消會停止安裝" sh_ "[ $gui_rc = 1 ] && grep -q '使用者按了取消' $D/install.log"
t "取消後可以繼續完成" as_user "timeout 200 line-for-linux install </dev/null"
t "舊的選單項目啟動時自動更新" grep -qx 'TryExec=line-for-linux' $desktop
photo_fix() { as_user "cp /out/psapi/test-psapi.exe /tmp/test-psapi-\$\$.exe && WINEPREFIX=$D/prefix WINEDEBUG=-all WINEDLLOVERRIDES='winemenubuilder.exe=d$1' timeout 60 $D/wine/bin/wine /tmp/test-psapi-\$\$.exe; r=\$?; WINEPREFIX=$D/prefix $D/wine/bin/wineserver -w; exit \$r"; }
t "聊天圖片修正：LINE 能確認檢視器的身分" photo_fix ";psapi=n,b"
t "沒有修正時同一個測試會失敗" sh_ "! { $(declare -f photo_fix); D=$D; photo_fix ''; }"
t "啟動腳本會載入修正，檢視器停用 dcomp" sh_ "grep -q 'psapi=n,b' $D/line.sh && [ \$(grep -c '^\"dcomp\"=\"\"' $D/prefix/user.reg) = 2 ]"
cp $D/wine/lib/wine/x86_64-windows/psapi.dll $D/prefix/drive_c/windows/system32/psapi.dll
t "修正被 Wine 換掉時 doctor 找得出來" sh_ "as_user 'line-for-linux doctor' | grep '✗ 沒有聊天圖片修正'"
t "重新簽署會補回修正" sh_ "as_user 'line-for-linux sign' && as_user 'line-for-linux doctor' | grep '✓ 聊天圖片修正'"
snapshot() { find $D /home/tester/.local/share/applications -printf '%p %s %T@\n' | sort | sha256sum; }
as_user "timeout 60 line-for-linux doctor" >"/out/$name.doctor.txt" 2>&1; doctor_rc=$?
before=$(snapshot)
as_user "timeout 60 line-for-linux doctor --issue" >"/out/$name.issue.md" 2>&1
t "doctor 結束碼 0，簽章與字型正常" sh_ "[ $doctor_rc = 0 ] && grep -q '✓ system32/crypt32.dll' /out/$name.doctor.txt && grep -q '✓ syswow64/gdiplus.dll' /out/$name.doctor.txt && grep -q '✓ 中日韓字型' /out/$name.doctor.txt && grep -q 'SHA-256 相符' /out/$name.doctor.txt && ! grep -q '✗ [^0-9]' /out/$name.doctor.txt"
t "doctor 不修改檔案" test "$before" = "$(snapshot)"
t "doctor --issue 不含使用者名稱與家目錄" sh_ "head -1 /out/$name.issue.md | grep -q '^### ' && grep -q '簽章' /out/$name.issue.md && ! grep -E 'tester|/home/' /out/$name.issue.md"
t "doctor 英文與日文" sh_ "echo en_US.UTF-8 >$D/.state/lang; as_user 'line-for-linux doctor' | grep '^Signatures' && echo ja_JP.UTF-8 >$D/.state/lang && as_user 'line-for-linux doctor' | grep '^署名'; r=\$?; echo zh_TW.UTF-8 >$D/.state/lang; exit \$r"
t "doctor 未安裝時仍跑完所有項目" sh_ "o=\$(as_user 'LINE_WINE_HOME=/tmp/none LANG=zh_TW.UTF-8 line-for-linux doctor --issue') && [ \$(grep -c '^\*\*' <<<\"\$o\") = 9 ]"
mv $D/prefix/drive_c/windows/system32/crypt32.dll /tmp/c.dll; cp $D/wine/lib/wine/x86_64-windows/crypt32.dll $D/prefix/drive_c/windows/system32/crypt32.dll
t "doctor 找得出沒簽章的 DLL" sh_ "as_user 'line-for-linux doctor' | grep -A1 '✗ system32/crypt32.dll' | grep 'sign --force'"
mv -f /tmp/c.dll $D/prefix/drive_c/windows/system32/crypt32.dll
t "點陣 emoji 字型已有替代字型" sh_ "fc-list -f '%{family[0]}\n' ':outline=false:color=true' | sort -u | while read -r f; do [ -s \"$D/prefix/drive_c/windows/Fonts/line-placeholder-\${f//[^A-Za-z0-9]/_}.ttf\" ] || exit 1; done"
cp /tmp/shot.png "/out/$name.png" 2>/dev/null; cat /tmp/run.log >>"/out/$name.log" 2>/dev/null
t "備份" as_user "line-for-linux backup /home/tester/bk && ls /home/tester/bk/*.tar.zst"
# 移除套件不碰家目錄；要刪除資料只能用 line-for-linux uninstall
kept=$(snapshot)
$remove >"/out/$name.remove.txt" 2>&1; remove_rc=$?
before=$(snapshot)
t "移除套件並印出中英文提示" sh_ "[ $remove_rc = 0 ] && ! command -v line-for-linux && grep -q '聊天資料沒有刪除' /out/$name.remove.txt && grep -q 'chat data were kept' /out/$name.remove.txt && grep -q '~/.local/share/line-wine/' /out/$name.remove.txt"
t "移除套件後資料仍在" sh_ "[ '$before' = '$kept' ] && [ -f $D/prefix/system.reg ] && [ -x $D/wine/bin/wine ] && [ -f $desktop ]"
[ "$ID" != debian ] && [ "$ID" != ubuntu ] || t "purge 後資料仍在" sh_ "apt-get purge -y line-for-linux && [ -f $D/prefix/system.reg ]"
t "重裝套件" sh_ "$install $pkg/*"
t "重裝後 LINE 仍在" sh_ "as_user 'LINE_WINE_NO_SETUP=1 line-for-linux doctor' | grep '✓ LINE [0-9]'"
answer() { printf '%s\n' "$1" | su tester -c "export HOME=/home/tester LANG=C.UTF-8; python3 -c 'import os,pty; raise SystemExit(os.waitstatus_to_exitcode(pty.spawn([\"line-for-linux\", \"uninstall\"])))'"; }
t "uninstall 回答 no" answer no
t "回答 no 後聊天資料仍在" test -f $D/prefix/system.reg
t "uninstall 回答 yes" answer yes
t "回答 yes 後已清乾淨" sh_ "[ ! -e $D ] && [ ! -e $desktop ]"
t "備份仍保留" sh_ "ls /home/tester/bk/*.tar.zst"
echo "DONE  $name  失敗 $fails 項"
exit $((fails > 0))
