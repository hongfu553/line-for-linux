#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 用自帶的 Wine 把 Windows 版 LINE 安裝成 Linux 桌面應用程式（不需要 Bottles）。
#
# 用法：
#   ./install.sh                         # 自動下載 LINE 安裝程式
#   ./install.sh --installer ~/下載/LineInst.exe
#   ./install.sh --detect-wmclass        # 只重新偵測 WM_CLASS 並更新 .desktop
#
# 可以重複執行：已完成的步驟會自動跳過。
set -euo pipefail
set -E   # 讓 ERR trap 在函式裡也有效

# ---------------------------------------------------------------------------
# 可調整的設定
# ---------------------------------------------------------------------------
# Kron4ek/Wine-Builds 的 release tag（用 GitHub API 確認過 11.23 存在；9.22 無法讓 LINE 26.x 登入後正常運作，
# 因為新版 LINE 需要 Wine 9.22 沒有的 Windows.Management.Deployment 等 API）
WINE_VERSION="11.23"
# 資產名稱：wine-${WINE_VERSION}-${WINE_FLAVOR}.tar.xz
#   amd64        傳統 64+32 位元版本，執行 32 位元程式需要系統的 32 位元函式庫
#   amd64-wow64  不需要 32 位元系統函式庫，但官方標示為實驗性
#   auto         32 位元函式庫齊全就用 amd64，否則自動改用 amd64-wow64（不必另外裝 i386 套件）
WINE_FLAVOR="${LINE_WINE_FLAVOR:-auto}"
WINE_REPO="Kron4ek/Wine-Builds"
# 官方 sha256sums.txt 的值；換 WINE_VERSION 時要一起更新
declare -A WINE_SHA256=(
    [11.23-amd64]=88e3959f69191ac0931f595b80fdbfce5d1cd72c621bddba3e152d66ca8742c0
    [11.23-amd64-wow64]=9f5cda8a0f5f8ca0e08337fd133952ae49f0eddf9f63a6879ccec47cdfcc294d
)
# LINE 官方下載頁（line.me/en/download）目前的 Windows 下載連結（2026-12 確認）
# line.me 下載頁給的 LineInst.exe 只是下載器（有視窗）；真正的安裝程式是 NSIS，支援 /S 靜默安裝。網址由官方的 installer.json 提供。
LINE_INSTALLER_JSON="https://desktop.line-scdn.net/win/bin/real/installer/installer.json"
LINE_FULL_INSTALLER_URL="https://desktop.line-scdn.net/win/bin/real/installer/LineInst.exe"

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="${LINE_WINE_HOME:-$DATA_HOME/line-wine}"
APPS_DIR="$DATA_HOME/applications"
# 和套件的 /usr/share/applications/line-wine.desktop 同名：使用者的會蓋過系統的，選單裡只會有一個 LINE
DESKTOP_FILE="$APPS_DIR/line-wine.desktop"
OLD_DESKTOP_FILE="$APPS_DIR/line.desktop"   # 1.0.1 以前的檔名

WINE_DIR="$INSTALL_DIR/wine"
PREFIX="$INSTALL_DIR/prefix"
CACHE_DIR="$INSTALL_DIR/cache"
STATE_DIR="$INSTALL_DIR/.state"
LAUNCHER="$INSTALL_DIR/line.sh"
SIGNER="$INSTALL_DIR/sign-dlls.sh"
SHADOW_HELPER="$INSTALL_DIR/hide-shadow.py"
ICON="$INSTALL_DIR/line.png"
DEFAULT_WMCLASS="line.exe"
LANG_FILE="$STATE_DIR/lang"   # LINE 介面與安裝訊息的語言，例如 zh_TW.UTF-8

# 語言：已記錄的 > 舊版安裝（固定是中文）> 系統語言
pick_language() {
    if [[ -s "$LANG_FILE" ]]; then
        LINE_LANG="$(head -n1 "$LANG_FILE")"
    elif [[ -f "$LAUNCHER" ]]; then
        LINE_LANG=zh_TW.UTF-8
    else
        LINE_LANG="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
    fi
    [[ "$LINE_LANG" =~ ^[a-z]{2,3}_[A-Z]{2}(\.[A-Za-z0-9-]+)?$ ]] || LINE_LANG=en_US.UTF-8
    case "$LINE_LANG" in
        zh*) UI_LANG=zh; LINE_TERMS_URL="https://terms.line.me/line_terms?lang=zh-Hant" ;;
        ja*) UI_LANG=ja; LINE_TERMS_URL="https://terms.line.me/line_terms?lang=ja" ;;
        *)   UI_LANG=en; LINE_TERMS_URL="https://terms.line.me/line_terms?lang=en" ;;
    esac
}
# L 中文 英文 日文：依介面語言選一個
L() { case "$UI_LANG" in zh) printf '%s' "$1" ;; ja) printf '%s' "$3" ;; *) printf '%s' "$2" ;; esac; }
step_name() {
    case "$1" in
        1)  L "檢查相依套件" "Checking required programs" "必要なプログラムを確認中" ;;
        2)  L "下載 Wine" "Downloading Wine" "Wine をダウンロード中" ;;
        3)  L "建立 Windows 環境" "Creating the Windows environment" "Windows 環境を作成中" ;;
        4)  L "設定字型" "Setting up fonts" "フォントを設定中" ;;
        5)  L "連結你的資料夾" "Linking your folders" "フォルダを接続中" ;;
        6)  L "簽署 Wine 元件" "Signing Wine components" "Wine の部品に署名中" ;;
        7)  L "下載並安裝 LINE" "Downloading and installing LINE" "LINE をダウンロードしてインストール中" ;;
        8)  L "建立啟動腳本" "Creating the launcher" "起動スクリプトを作成中" ;;
        9)  L "抽取圖示" "Extracting the icon" "アイコンを取り出し中" ;;
        10) L "加入應用程式選單" "Adding LINE to the application menu" "アプリ一覧に追加中" ;;
    esac
}
pick_language

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------
# 訊息與錯誤處理
# ---------------------------------------------------------------------------
CURRENT_STEP="初始化"
TOTAL_STEPS=10

if [[ -t 1 ]]; then
    C_BLUE=$'\e[1;34m'; C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'; C_RED=$'\e[1;31m'; C_OFF=$'\e[0m'
else
    C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
fi

# 畫面模式：quiet（預設，只顯示進度，細節寫進 install.log）、gui（zenity 進度視窗）、verbose（顯示全部）
UI=quiet
LOG_FILE="$INSTALL_DIR/install.log"

# 更新 zenity 的進度。視窗自己崩潰時照樣裝完，只有使用者按「取消」才停止。
ZENITY_PID=""
CANCELLED=0
gui_progress() {
    local rc=0
    printf '%s\n' "$@" 2>/dev/null >&3 && return 0
    wait "$ZENITY_PID" 2>/dev/null || rc=$?
    exec 3>/dev/null
    if (( rc == 1 )); then
        CANCELLED=1
        warn "使用者按了取消，停止安裝（重新執行會從中斷的地方繼續）"
        exit 1
    fi
    warn "進度視窗意外關閉（結束碼 $rc），繼續安裝"
}

step() {
    CURRENT_STEP="$1/$TOTAL_STEPS $2"
    printf '\n%s==> [%s/%s] %s%s\n' "$C_BLUE" "$1" "$TOTAL_STEPS" "$2" "$C_OFF"
    case "$UI" in
        quiet) printf '[%2d/%d] %s\n' "$1" "$TOTAL_STEPS" "$(step_name "$1")" >&3 ;;
        gui)   gui_progress "$(( ($1 - 1) * 100 / TOTAL_STEPS + 1 ))" "# $(step_name "$1")" ;;
    esac
}
info() { printf '    %s\n' "$*"; }
ok()   { printf '    %s✓ %s%s\n' "$C_GREEN" "$*" "$C_OFF"; }
skip() { printf '    %s↷ %s（已完成，跳過）%s\n' "$C_GREEN" "$*" "$C_OFF"; }
warn() { printf '    %s⚠ %s%s\n' "$C_YELLOW" "$*" "$C_OFF" >&2; }
die()  { printf '\n%s✗ [%s] %s%s\n' "$C_RED" "$CURRENT_STEP" "$*" "$C_OFF" >&2; exit 1; }

on_err() {
    local code=$? line=$1 cmd=$2
    printf '\n%s✗ 步驟「%s」意外失敗（第 %s 行，結束碼 %s）：%s%s\n' \
        "$C_RED" "$CURRENT_STEP" "$line" "$code" "$cmd" "$C_OFF" >&2
    printf '  修正問題後重新執行 ./install.sh 即可，已完成的步驟會自動跳過。\n' >&2
}
trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR

# 開始把細節導到 log，fd 3 留給進度
start_ui() {
    [[ "$UI" != verbose ]] || return 0
    C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
    if [[ "$UI" == gui ]]; then
        trap : PIPE   # 視窗關閉後寫入會收到 SIGPIPE，不要因此無聲結束（子行程不受影響）
        exec 3> >(exec zenity --progress --title="LINE" --text="$(L "準備中…" "Preparing…" "準備中…")" --width=420 --auto-close 2>/dev/null)
        ZENITY_PID=$!
    else
        exec 3>&1 4>&2
    fi
    exec >"$LOG_FILE" 2>&1
    trap finish_ui EXIT
}

finish_ui() {
    local rc=$?
    (( rc != 0 && ! CANCELLED )) || return 0
    if [[ "$UI" == gui ]]; then
        exec 3>&-
        zenity --error --title="$(L "LINE 安裝失敗" "LINE installation failed" "LINE のインストールに失敗しました")" --width=560 --no-markup \
            --text="$(tail -n 25 "$LOG_FILE")

$(L "完整紀錄：" "Full log: " "ログ全文：")$LOG_FILE" 2>/dev/null || true
    else
        { echo; tail -n 25 "$LOG_FILE"; echo "$(L "完整紀錄：" "Full log: " "ログ全文：")$LOG_FILE"; } >&4
    fi
}

# 安裝 LINE 等於同意它的服務條款；靜默安裝不會顯示條款畫面，所以在一開始問一次。
confirm_terms() {
    if [[ -f "$STATE_DIR/terms-accepted" ]] || find_line_exe >/dev/null; then
        return 0
    fi
    if (( ! ACCEPT_TERMS )); then
        if [[ "$UI" == gui ]]; then
            zenity --question --title="$(L "安裝 LINE" "Install LINE" "LINE のインストール")" --width=440 --no-markup \
                --ok-label="$(L "同意並安裝" "Agree and install" "同意してインストール")" --cancel-label="$(L "取消" "Cancel" "キャンセル")" \
                --text="$(L "第一次使用需要下載並安裝 LINE（約 180 MB，需要幾分鐘）。" \
                    "LINE has to be downloaded and installed first (about 180 MB, a few minutes)." \
                    "初回は LINE のダウンロードとインストールが必要です（約 180 MB、数分）。")

$(L "繼續即表示你同意 LY Corporation 通用服務條款：" "By continuing you agree to the LY Corporation Common Terms of Use:" "続行すると、LINEヤフー共通利用規約に同意したものとみなされます：")
$LINE_TERMS_URL" 2>/dev/null || exit 1
        elif [[ -t 0 ]]; then
            printf '%s\n  %s\n' "$(L "繼續安裝即表示你同意 LY Corporation 通用服務條款：" "By continuing you agree to the LY Corporation Common Terms of Use:" "続行すると、LINEヤフー共通利用規約に同意したものとみなされます：")" "$LINE_TERMS_URL"
            ask_yes_no "$(L "同意並安裝？" "Agree and install?" "同意してインストールしますか？")" || { L "已取消。" "Cancelled." "キャンセルしました。"; echo; exit 1; }
        else
            die "$(L "非互動執行時，請加上 --accept-terms 表示同意 LINE 服務條款" "Not interactive: pass --accept-terms to accept the LINE terms of use" "対話形式ではありません。--accept-terms を付けて LINE の利用規約に同意してください") ($LINE_TERMS_URL)"
        fi
    fi
    date -Iseconds >"$STATE_DIR/terms-accepted"
}

ask_enter() {
    # $1 = 提示文字。沒有終端機可以互動時直接失敗，避免卡住。
    if [[ ! -t 0 ]]; then
        die "這一步需要你在終端機按 Enter 確認，但目前不是互動式執行。請在終端機直接執行 ./install.sh。"
    fi
    read -r -p "    $1" _
}

ask_yes_no() {
    # $1 = 提示文字，預設 No
    local ans
    [[ -t 0 ]] || return 1
    read -r -p "    $1 [y/N] " ans
    [[ "$ans" =~ ^[Yy]([Ee][Ss])?$ ]]
}

usage() {
    cat <<EOF
用法：$0 [選項]

  --accept-terms      同意 LINE 服務條款，全程不詢問（$LINE_TERMS_URL）
  --lang LOCALE       LINE 介面的語言，例如 zh_TW.UTF-8、ja_JP.UTF-8（預設跟隨系統）
  --verbose           顯示完整過程（預設只顯示進度，細節在 install.log）
  --gui               用進度視窗顯示（需要 zenity）
  --installer PATH    使用已下載好的 LINE 安裝檔，不自動下載
  --detect-wmclass    只執行「偵測 WM_CLASS 並更新 .desktop」
  -h, --help          顯示這段說明

環境變數：
  LINE_WINE_HOME      安裝目錄（預設 $DATA_HOME/line-wine）
EOF
}

# ---------------------------------------------------------------------------
# 共用工具
# ---------------------------------------------------------------------------
# 在 LINE 專用 prefix 裡執行 Wine 指令
wine_run() {
    env -u WAYLAND_DISPLAY \
        WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all \
        WINEDLLOVERRIDES="winemenubuilder.exe=d;mscoree=;mshtml=" \
        "$@"
}

download() {
    # download URL 目的檔：先下載到 .part，成功才改名，避免留下半個檔案
    local url=$1 dest=$2
    info "下載 $url"
    if command -v curl >/dev/null 2>&1; then
        local -a prog=(--progress-bar)
        [[ "$UI" == verbose ]] || prog=(-sS)
        curl -fL "${prog[@]}" --retry 3 --connect-timeout 20 -o "$dest.part" "$url" \
            || { rm -f "$dest.part"; return 1; }
    else
        wget -q --show-progress --tries=3 -O "$dest.part" "$url" \
            || { rm -f "$dest.part"; return 1; }
    fi
    mv -f "$dest.part" "$dest"
}

fetch_text() {
    # 把 URL 內容印到 stdout
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 20 "$1"
    else
        wget -qO- "$1"
    fi
}

# 寫檔：內容沒變就不動它（維持冪等、不改 mtime）
write_if_changed() {
    # 回傳 0 = 已寫入，1 = 內容相同沒動。常在 if 裡呼叫（set -e 會失效），所以錯誤一律明確 die。
    local dest=$1 mode=$2 tmp
    tmp="$(mktemp "${dest}.XXXXXX")" || die "無法在 $(dirname "$dest") 建立暫存檔"
    cat >"$tmp" || { rm -f "$tmp"; die "無法寫入 $tmp"; }
    chmod "$mode" "$tmp" || { rm -f "$tmp"; die "無法設定 $tmp 的權限"; }
    if [[ -f "$dest" ]] && cmp -s "$tmp" "$dest"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$dest" || { rm -f "$tmp"; die "無法寫入 $dest"; }
    return 0
}

find_line_exe() {
    # 在 prefix 裡實際搜尋 LINE 執行檔。優先 LineLauncher.exe（LINE 自動更新後路徑不變），
    # 其次 LINE.exe。排除安裝程式的暫存目錄。
    local f name
    [[ -d "$PREFIX/drive_c" ]] || return 1
    for name in LineLauncher.exe LINE.exe; do
        f="$(find "$PREFIX/drive_c" -type f -iname "$name" \
                -not -ipath '*/temp/*' -not -ipath '*/windows/*' 2>/dev/null \
             | awk '{ print length($0) "\t" $0 }' | sort -n | cut -f2- | head -n1)"
        if [[ -n "$f" ]]; then
            printf '%s\n' "$f"
            return 0
        fi
    done
    return 1
}

# ---------------------------------------------------------------------------
# 步驟 1：相依套件
# ---------------------------------------------------------------------------
have_lib32() {
    # $1 = 函式庫檔名，例如 libgnutls.so.30。只接受 32 位元（i386）版本。
    local lib=$1 ldc
    ldc="$(command -v ldconfig || echo /sbin/ldconfig)"
    if [[ -x "$ldc" ]] && grep -qE "^[[:space:]]*${lib//./\\.} \(libc6\) " <<<"$("$ldc" -p 2>/dev/null || true)"; then
        return 0
    fi
    local d
    for d in /usr/lib/i386-linux-gnu /lib/i386-linux-gnu /usr/lib32 /usr/lib; do
        if [[ -e "$d/$lib" ]] && grep -q 'ELF 32-bit' <<<"$(file -L "$d/$lib" 2>/dev/null || true)"; then
            return 0
        fi
    done
    return 1
}

choose_flavor() {
    [[ "$WINE_FLAVOR" == auto ]] || return 0
    local cur=""
    [[ -f "$WINE_DIR/.line-wine-version" ]] && cur="$(cat "$WINE_DIR/.line-wine-version")"
    if [[ "$cur" == *-amd64-wow64 ]]; then
        WINE_FLAVOR=amd64-wow64   # 已經在用就不要來回切換
    elif have_lib32 libgnutls.so.30 && have_lib32 libX11.so.6 && have_lib32 libfreetype.so.6; then
        WINE_FLAVOR=amd64
    else
        WINE_FLAVOR=amd64-wow64
        info "系統沒有 32 位元函式庫，改用不需要它們的 Wine（amd64-wow64）"
    fi
}

# 找出缺少的相依套件，結果放在 missing（名稱）與 apt / dnf / pac（各發行版的套件名）。doctor.sh 也會用。
collect_missing() {
    missing=(); apt=(); dnf=(); pac=()
    local need32=1
    [[ "$WINE_FLAVOR" == *wow64* ]] && need32=0

    add_missing() { missing+=("$1"); apt+=("$2"); dnf+=("$3"); pac+=("$4"); }

    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        add_missing "curl 或 wget" curl curl curl
    fi
    command -v tar >/dev/null 2>&1      || add_missing tar tar tar tar
    command -v xz >/dev/null 2>&1       || add_missing xz xz-utils xz xz
    command -v sha256sum >/dev/null 2>&1 || add_missing sha256sum coreutils coreutils coreutils
    command -v file >/dev/null 2>&1     || add_missing file file file file
    command -v wrestool >/dev/null 2>&1 || add_missing "wrestool (icoutils)" icoutils icoutils icoutils
    command -v icotool >/dev/null 2>&1  || add_missing "icotool (icoutils)" icoutils icoutils icoutils
    command -v xprop >/dev/null 2>&1    || add_missing xprop x11-utils xprop xorg-xprop
    command -v fc-list >/dev/null 2>&1  || add_missing "fc-list (fontconfig)" fontconfig fontconfig fontconfig
    command -v openssl >/dev/null 2>&1  || add_missing openssl openssl openssl openssl
    command -v osslsigncode >/dev/null 2>&1 || command -v sbsign >/dev/null 2>&1 \
        || add_missing "osslsigncode 或 sbsigntools" osslsigncode osslsigncode sbsigntools

    if (( need32 )); then
        # Kron4ek 的 amd64（非 wow64）版本執行 32 位元程式（LINE 安裝程式就是 32 位元）
        # 需要系統的 32 位元函式庫。
        have_lib32 libgnutls.so.30 || add_missing "32 位元 gnutls" "libgnutls30t64:i386" "gnutls.i686" "lib32-gnutls"
        have_lib32 libX11.so.6     || add_missing "32 位元 libX11" "libx11-6:i386" "libX11.i686" "lib32-libx11"
        have_lib32 libfreetype.so.6 || add_missing "32 位元 freetype" "libfreetype6:i386" "freetype.i686" "lib32-freetype2"
    fi
}

check_deps() {
    step 1 "檢查相依套件"
    [[ "$(uname -m)" == x86_64 ]] || die "只支援 x86_64（amd64）電腦，這台是 $(uname -m)。"
    choose_flavor
    collect_missing

    if (( ${#missing[@]} )); then
        warn "缺少以下套件：${missing[*]}"
        local u_apt u_dnf u_pac
        u_apt="$(printf '%s\n' "${apt[@]}" | sort -u | tr '\n' ' ')"
        u_dnf="$(printf '%s\n' "${dnf[@]}" | sort -u | tr '\n' ' ')"
        u_pac="$(printf '%s\n' "${pac[@]}" | sort -u | tr '\n' ' ')"
        local apt_pre="" apt_note=""
        if [[ "$u_apt" == *:i386* ]]; then
            apt_pre="sudo dpkg --add-architecture i386 && sudo apt update"$'\n        '
            apt_note=$'\n        （Ubuntu 22.04 以前的 gnutls 套件名稱是 libgnutls30:i386）'
        fi
        cat >&2 <<EOF

    請依你的發行版自行執行（本腳本不會使用 sudo）：

      Debian / Ubuntu：
        ${apt_pre}sudo apt install ${u_apt}${apt_note}

      Fedora：
        sudo dnf install ${u_dnf}

      Arch Linux（32 位元套件需先在 /etc/pacman.conf 啟用 [multilib]）：
        sudo pacman -S ${u_pac}

    裝好後重新執行 ./install.sh。
EOF
        die "相依套件不足。"
    fi
    ok "相依套件齊全"
    check_session
}

# 分數縮放：monitors.xml 裡有非整數的 <scale>（doctor.sh 也會用）
has_fractional_scale() {
    local mon="${XDG_CONFIG_HOME:-$HOME/.config}/monitors.xml" scales
    [[ -f "$mon" ]] || return 1
    scales="$(grep -oE '<scale>[0-9.]+</scale>' "$mon" || true)"
    [[ -n "$scales" ]] && grep -qvE '<scale>[0-9]+(\.0+)?</scale>' <<<"$scales"
}

# Wayland 工作階段的額外檢查（只提示，不中斷）
check_session() {
    if [[ "${XDG_SESSION_TYPE:-}" != "wayland" ]]; then
        info "目前工作階段：${XDG_SESSION_TYPE:-未知}（非 Wayland，略過 Wayland 檢查）"
        return 0
    fi
    info "偵測到 Wayland 工作階段，LINE 會透過 XWayland 執行"
    [[ -n "${DISPLAY:-}" ]] || warn "DISPLAY 沒有設定，XWayland 似乎沒有在執行；Wine 需要 XWayland。"

    local features=""
    if command -v gsettings >/dev/null 2>&1; then
        features="$(gsettings get org.gnome.mutter experimental-features 2>/dev/null || true)"
    fi
    if has_fractional_scale; then
        if [[ "$features" == *xwayland-native-scaling* ]]; then
            ok "已開啟分數縮放，且已啟用 xwayland-native-scaling"
        else
            warn "偵測到分數縮放（例如 125%/150%），XWayland 程式會被放大而變模糊。擇一處理："
            info "  a) 啟用 xwayland-native-scaling（GNOME 47 以上），之後登出再登入："
            info "     gsettings set org.gnome.mutter experimental-features \"['scale-monitor-framebuffer', 'xwayland-native-scaling']\""
            info "     再用 winecfg 的「顯示」→ 螢幕解析度調 DPI（例如 150% → 144）："
            info "     WINEPREFIX=\"$PREFIX\" \"$WINE_DIR/bin/winecfg\""
            info "  b) 或只在 winecfg 調 DPI，接受稍微模糊的畫面"
        fi
    fi

    # 系統匣：LINE 關閉視窗後會縮到系統匣，GNOME 需要 AppIndicator 擴充才看得到
    if command -v gnome-extensions >/dev/null 2>&1; then
        if grep -qi appindicator <<<"$(gnome-extensions list --enabled 2>/dev/null || true)"; then
            ok "AppIndicator 擴充已啟用（系統匣圖示可用）"
        else
            warn "沒有啟用 AppIndicator 擴充：LINE 縮到系統匣後會找不到圖示。"
            info "  Ubuntu：sudo apt install gnome-shell-extension-appindicator"
            info "  Fedora：sudo dnf install gnome-shell-extension-appindicator"
            info "  Arch：  sudo pacman -S gnome-shell-extension-appindicator"
            info "  裝好後登出再登入，然後：gnome-extensions enable appindicatorsupport@rgcjonas.gmail.com"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 步驟 2：下載 Wine
# ---------------------------------------------------------------------------
# 移除編譯程式才需要的標頭檔與靜態函式庫（約 200 MB），執行 LINE 用不到
trim_wine() {
    rm -rf "${1:?}/include"
    find "$1/lib" -type f -name '*.a' -delete
}

install_wine() {
    step 2 "下載 Wine ${WINE_VERSION}（${WINE_FLAVOR}）"
    local want="${WINE_VERSION}-${WINE_FLAVOR}"
    if [[ -x "$WINE_DIR/bin/wine" && -f "$WINE_DIR/.line-wine-version" ]] \
        && [[ "$(cat "$WINE_DIR/.line-wine-version")" == "$want" ]]; then
        skip "Wine $want 已安裝於 $WINE_DIR"
        trim_wine "$WINE_DIR"
        return 0
    fi
    if [[ -e "$WINE_DIR" ]]; then
        local old_ver=""
        [[ -f "$WINE_DIR/.line-wine-version" ]] && old_ver="$(cat "$WINE_DIR/.line-wine-version")"
        [[ -n "$old_ver" ]] \
            || die "$WINE_DIR 已存在，但不是本腳本安裝的 Wine。請先手動移走它再重新執行。"
        info "升級 Wine：$old_ver → $want（完成後會刪除舊版）"
        rm -rf "$INSTALL_DIR/wine.old-$old_ver"
        mv "$WINE_DIR" "$INSTALL_DIR/wine.old-$old_ver"
    fi

    local asset="wine-${want}.tar.xz"
    local url="https://github.com/${WINE_REPO}/releases/download/${WINE_VERSION}/$asset"
    local expected="${WINE_SHA256[$want]:-}" actual
    [[ -n "$expected" ]] || die "沒有 Wine $want 的 SHA256，請檢查 WINE_VERSION / LINE_WINE_FLAVOR。"

    mkdir -p "$CACHE_DIR"
    local tarball="$CACHE_DIR/$asset"
    if [[ ! -s "$tarball" ]]; then
        download "$url" "$tarball" || die "下載 Wine 失敗：$url"
    else
        info "使用快取：$tarball"
    fi

    actual="$(sha256sum "$tarball" | cut -d' ' -f1)"
    if [[ "$actual" != "$expected" ]]; then
        rm -f "$tarball"
        die "SHA256 不符（預期 $expected，實際 $actual），已刪除下載檔，請重新執行。"
    fi
    ok "SHA256 驗證通過"

    local tmp="$INSTALL_DIR/.wine.extracting"
    rm -rf "$tmp"
    mkdir -p "$tmp"
    info "解壓縮中…"
    tar -xJf "$tarball" -C "$tmp" --strip-components=1 || { rm -rf "$tmp"; die "解壓縮 $tarball 失敗（檔案可能損毀，刪掉它再重試）"; }
    [[ -x "$tmp/bin/wine" ]] || { rm -rf "$tmp"; die "壓縮檔裡沒有 bin/wine，格式和預期不同。"; }
    trim_wine "$tmp"
    printf '%s\n' "$want" >"$tmp/.line-wine-version"
    printf '%s\n' "$actual" >"$tmp/.line-wine-sha256"   # line-for-linux doctor 會拿來比對
    mv "$tmp" "$WINE_DIR"
    ok "Wine 已安裝到 $WINE_DIR（$("$WINE_DIR/bin/wine" --version)）"
}

# 確認 prefix 回報的是 Windows 10（新版 Wine 的預設值，通常不用改）。
# 要看 CurrentMajorVersionNumber：CurrentVersion 在真正的 Windows 10 上也是 6.3，不能用來判斷。
ensure_win10() {
    local cur
    cur="$(wine_run "$WINE_DIR/bin/wine" reg query 'HKLM\Software\Microsoft\Windows NT\CurrentVersion' /v CurrentMajorVersionNumber 2>/dev/null | awk '/REG_DWORD/{print $NF}' | tr -d '\r' || true)"
    if [[ "$cur" == "0xa" ]]; then
        return 0
    fi
    info "讓 Wine 模擬 Windows 10（這是 Windows 版本，不是 Wine 版本）…"
    wine_run "$WINE_DIR/bin/wine" winecfg -v win10 >/dev/null 2>&1 \
        || warn "設定 win10 失敗；若安裝程式無視窗就結束，請手動執行：WINEPREFIX=\"$PREFIX\" \"$WINE_DIR/bin/winecfg\" 調整 Windows 版本。"
    wine_run "$WINE_DIR/bin/wineserver" -w || true
}

create_prefix() {
    step 3 "建立 WINEPREFIX（win64）"
    if [[ -f "$PREFIX/system.reg" && -d "$PREFIX/drive_c/windows/system32" ]]; then
        skip "prefix 已存在：$PREFIX"
        ensure_win10
        return 0
    fi
    if [[ -e "$PREFIX" ]] && [[ -n "$(ls -A "$PREFIX" 2>/dev/null)" ]]; then
        die "$PREFIX 已存在但不完整。若確定不需要，請手動刪除後再執行（若有資料請先 ./backup.sh）。"
    fi
    info "執行 wineboot -i（第一次會花一點時間）…"
    wine_run "$WINE_DIR/bin/wineboot" -i || die "wineboot 失敗。請確認 32 位元函式庫已安裝，並用 WINEDEBUG=err+all 重試看錯誤訊息。"
    wine_run "$WINE_DIR/bin/wineserver" -w || true
    [[ -f "$PREFIX/system.reg" ]] || die "wineboot 執行完了，但 $PREFIX/system.reg 不存在。"
    ensure_win10
    ok "prefix 建立完成"
}

# ---------------------------------------------------------------------------
# 步驟 4：中文字型
# ---------------------------------------------------------------------------
setup_fonts() {
    step 4 "設定中文字型"
    local fonts_dir="$PREFIX/drive_c/windows/Fonts"
    mkdir -p "$fonts_dir"

    # 用 fc-list 找支援繁體中文的字型，Noto Sans CJK 優先，再來是其他 CJK 字型
    local list
    list="$(fc-list ':lang=zh-tw' file family 2>/dev/null || true)"
    if [[ -z "$list" ]]; then
        warn "找不到任何支援中文的字型，中文可能會顯示成方塊。"
        info "  Ubuntu：sudo apt install fonts-noto-cjk"
        info "  Fedora：sudo dnf install google-noto-sans-cjk-fonts"
        info "  Arch：  sudo pacman -S noto-fonts-cjk"
        return 0
    fi

    local -a files=()
    local f name
    while IFS= read -r f; do
        [[ -n "$f" ]] && files+=("$f")
    done < <(grep -iE 'Noto Sans CJK|Noto Serif CJK|Source Han' <<<"$list" | cut -d: -f1 | sort -u)
    if (( ${#files[@]} == 0 )); then
        while IFS= read -r f; do
            [[ -n "$f" ]] && files+=("$f")
        done < <(cut -d: -f1 <<<"$list" | sort -u | head -n 10)
    fi

    local n=0 target
    for f in "${files[@]}"; do
        target="$fonts_dir/$(basename "$f")"
        if [[ -L "$target" && "$(readlink "$target")" == "$f" ]]; then
            continue
        fi
        if [[ -e "$target" && ! -L "$target" ]]; then
            continue   # 不覆蓋使用者自己放進去的真實檔案
        fi
        ln -sfn "$f" "$target"
        n=$((n + 1))
    done
    if (( n )); then ok "新增 $n 個字型連結到 $fonts_dir"; else skip "字型連結"; fi

    # 讓 Windows 常見的中文字型名稱對應到找到的字型
    local family
    local want="Noto Sans CJK TC"
    [[ "$UI_LANG" != ja ]] || want="Noto Sans CJK JP"
    family="$(grep -F "$want" <<<"$list" | head -n1 | cut -d: -f2 | cut -d, -f1 | sed 's/^ *//' || true)"
    [[ -n "$family" ]] || family="$(head -n1 <<<"$list" | cut -d: -f2 | cut -d, -f1 | sed 's/^ *//')"
    if [[ -n "$family" ]] && ! grep -qF "\"Microsoft JhengHei\"=\"$family\"" "$PREFIX/user.reg" 2>/dev/null; then
        local reg="$CACHE_DIR/fonts.reg"
        mkdir -p "$CACHE_DIR"
        {
            printf 'Windows Registry Editor Version 5.00\r\n\r\n'
            printf '[HKEY_CURRENT_USER\\Software\\Wine\\Fonts\\Replacements]\r\n'
            local name
            for name in "Microsoft JhengHei" "Microsoft JhengHei UI" "PMingLiU" "MingLiU" "新細明體" "細明體" \
                        "微軟正黑體" "Microsoft YaHei" "Microsoft YaHei UI" "SimSun" "NSimSun" "SimHei" \
                        "MS Gothic" "MS UI Gothic" "Meiryo" "Meiryo UI" "Yu Gothic" "Yu Gothic UI"; do
                printf '"%s"="%s"\r\n' "$name" "$family"
            done
            printf '\r\n'
        } | iconv -f UTF-8 -t UTF-16LE | { printf '\xff\xfe'; cat; } >"$reg"
        wine_run "$WINE_DIR/bin/wine" regedit /S "$reg" || warn "匯入字型替代設定失敗（不影響安裝）"
        wine_run "$WINE_DIR/bin/wineserver" -w || true
        ok "Windows 中文字型名稱已對應到「$family」"
    fi
}

# ---------------------------------------------------------------------------
# 步驟 5：使用者資料夾連結
# LINE 的「Open folder」要用系統的檔案管理員（GNOME 的 Files）開，而不是 Wine 自己那個陽春的 explorer。
# Wine 預設用 explorer.exe 開資料夾；改成用 winebrowser，它會把 Windows 路徑轉成 file:// 後交給 xdg-open。
setup_folder_open() {
    local key='HKLM\Software\Classes\Folder\shell\open\command' want='"C:\windows\system32\winebrowser.exe" "%1"' cur
    cur="$(wine_run "$WINE_DIR/bin/wine" reg query "$key" /ve 2>/dev/null | awk -F'REG_SZ +' '/REG_SZ/{print $2}' | tr -d '\r' || true)"   # 全新的 prefix 沒有這個機碼，查詢會失敗
    if [[ "$cur" == "$want" ]]; then
        return 0
    fi
    wine_run "$WINE_DIR/bin/wine" reg add "$key" /ve /t REG_SZ /d "$want" /f >/dev/null 2>&1 \
        || { warn "設定「用系統檔案管理員開資料夾」失敗（不影響使用）"; return 0; }
    # 舊的 DDE 設定會讓 Wine 先嘗試 explorer，移掉
    wine_run "$WINE_DIR/bin/wine" reg delete 'HKLM\Software\Classes\Folder\shell\open\ddeexec' /f >/dev/null 2>&1 || true
    wine_run "$WINE_DIR/bin/wineserver" -w || true
    ok "資料夾改用系統檔案管理員開啟"
}

# 從 LINE 點開檔案：Wine 除了 PDF 之外不知道該用什麼程式開，點了就沒有反應。
# 把常見的檔案類型都交給 winebrowser，由它呼叫 xdg-open，用桌面預設的程式開啟。執行檔不在清單裡。
OPEN_TYPES="pdf doc docx dot dotx rtf odt xls xlsx xlsm csv ods ppt pptx pps ppsx odp odg hwp hwpx pages numbers key epub txt log md json xml yaml yml ini srt ass ics vcf html htm mhtml eml zip rar 7z tar gz tgz bz2 xz zst iso apk jpg jpeg jpe png gif bmp webp heic heif avif tif tiff svg ico psd ai mp4 m4v mov mkv webm avi wmv flv mpg mpeg 3gp ts mp3 m4a aac wav ogg oga opus flac wma amr mid"
setup_open_files() {
    local reg="$CACHE_DIR/open.reg" stamp="$STATE_DIR/open-types" ext
    [[ "$(cat "$stamp" 2>/dev/null)" != "$OPEN_TYPES" ]] || return 0
    mkdir -p "$CACHE_DIR"
    {
        printf 'Windows Registry Editor Version 5.00\r\n\r\n'
        # Wine 查詢檔案類型時不看 HKCU
        printf '[HKEY_LOCAL_MACHINE\\Software\\Classes\\LineForLinux.File\\shell\\open\\command]\r\n'
        printf '@="\\"C:\\\\windows\\\\system32\\\\winebrowser.exe\\" \\"%%1\\""\r\n\r\n'
        for ext in $OPEN_TYPES; do
            printf '[HKEY_LOCAL_MACHINE\\Software\\Classes\\.%s]\r\n@="LineForLinux.File"\r\n\r\n' "$ext"
        done
    } >"$reg"
    wine_run "$WINE_DIR/bin/wine" regedit /S "$reg" || { warn "設定「用系統程式開啟檔案」失敗（不影響其他功能）"; return 0; }
    wine_run "$WINE_DIR/bin/wineserver" -w || true
    rm -f "$reg"
    printf '%s\n' "$OPEN_TYPES" >"$stamp"
    ok "從 LINE 開啟的檔案改用桌面預設的程式"
}

# emoji：系統的彩色 emoji 字型會讓 LINE 閃退（見 font-placeholder.py），擋掉之後大部分 emoji 會變成方塊。
# 補上 Google 的 Noto Emoji（外框字型，SIL Open Font License 1.1），只放在 LINE 的 prefix 裡。
EMOJI_URL="https://raw.githubusercontent.com/google/fonts/8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5/ofl/notoemoji/NotoEmoji%5Bwght%5D.ttf"
EMOJI_SHA256="de6c18832938afc99caf132b39d6a30a19bac7f2e812e28db2535b4608d27551"
setup_emoji() {
    local font="$PREFIX/drive_c/windows/Fonts/line-noto-emoji.ttf" tmp="$CACHE_DIR/NotoEmoji.ttf"
    [[ ! -s "$font" ]] || return 0
    mkdir -p "$CACHE_DIR"
    [[ -s "$tmp" ]] || download "$EMOJI_URL" "$tmp" || { warn "下載 emoji 字型失敗，部分 emoji 會顯示成方塊（下次安裝或更新時會再試）"; return 0; }
    if [[ "$(sha256sum <"$tmp" | cut -d' ' -f1)" != "$EMOJI_SHA256" ]]; then
        rm -f "$tmp"
        warn "emoji 字型的 SHA-256 不符，不使用它。"
        return 0
    fi
    mv -f "$tmp" "$font"
    ok "已安裝 emoji 字型"
}

# LINE 的圖片檢視器和通話視窗會用 DirectComposition 顯示，Wine 畫不出來，視窗會整片白色。
# 只對這兩個程式停用 dcomp，它們就會改用一般方式。使用者自己設定過的值不動。
setup_viewer() {
    local app changed=0
    for app in LineMediaPlayer.exe LineCall.exe; do
        ! awk -v s="[Software\\\\\\\\Wine\\\\\\\\AppDefaults\\\\\\\\$app\\\\\\\\DllOverrides]" '
            /^\[/ { hit = (index($0, s) == 1) } hit && /^"dcomp"=/ { found = 1 } END { exit !found }' "$PREFIX/user.reg" || continue
        wine_run "$WINE_DIR/bin/wine" reg add "HKCU\\Software\\Wine\\AppDefaults\\$app\\DllOverrides" /v dcomp /t REG_SZ /d "" /f >/dev/null 2>&1 \
            || { warn "設定 $app 的顯示方式失敗（圖片可能顯示成白色視窗）"; continue; }
        changed=1
    done
    (( changed )) || return 0
    wine_run "$WINE_DIR/bin/wineserver" -w || true
    ok "圖片檢視器與通話視窗改用相容的顯示方式"
}

# ---------------------------------------------------------------------------
xdg_dir() {
    # 從 ~/.config/user-dirs.dirs 讀出路徑（不 eval，支援中文名稱）；沒設定就回傳預設值
    local key=$1 fallback=$2 file="${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs" val=""
    if [[ -f "$file" ]]; then
        val="$(sed -n "s/^[[:space:]]*${key}=\"\\(.*\\)\"[[:space:]]*\$/\\1/p" "$file" | tail -n1)"
    fi
    if [[ -z "$val" ]]; then
        printf '%s\n' "$fallback"
        return 0
    fi
    val="${val/#\$HOME/$HOME}"
    val="${val/#\$\{HOME\}/$HOME}"
    printf '%s\n' "$val"
}

link_user_dirs() {
    step 5 "確認 Windows 使用者資料夾連到家目錄"
    local user="${USER:-$(id -un)}"
    local udir="$PREFIX/drive_c/users/$user"
    [[ -d "$udir" ]] || die "找不到 $udir，prefix 可能沒有正確建立。"

    local pair win key target link ts changed=0
    ts="$(date +%Y%m%d-%H%M%S)"
    for pair in "Downloads:XDG_DOWNLOAD_DIR" "Documents:XDG_DOCUMENTS_DIR" \
                "Pictures:XDG_PICTURES_DIR" "Desktop:XDG_DESKTOP_DIR"; do
        win="${pair%%:*}"
        key="${pair#*:}"
        target="$(xdg_dir "$key" "$HOME/$win")"
        # XDG 規範：設定成家目錄本身代表「停用」，那就不要把 Windows 資料夾指到家目錄
        if [[ "$target" == "$HOME" || "$target" == "$HOME/" ]]; then
            info "$win：$key 指向家目錄本身，略過"
            continue
        fi
        link="$udir/$win"
        if [[ -L "$link" && "$(readlink -f "$link")" == "$(readlink -f "$target" 2>/dev/null || echo "$target")" ]]; then
            info "$win → $target（正確）"
            continue
        fi
        mkdir -p "$target"
        if [[ -L "$link" ]]; then
            rm -f "$link"
        elif [[ -d "$link" ]]; then
            if [[ -z "$(ls -A "$link")" ]]; then
                rmdir "$link"
            else
                mv "$link" "$link.line-wine-backup-$ts"
                warn "$link 原本是有內容的資料夾，已改名為 $(basename "$link").line-wine-backup-$ts"
            fi
        elif [[ -e "$link" ]]; then
            mv "$link" "$link.line-wine-backup-$ts"
        fi
        ln -s "$target" "$link"
        ok "$win → $target"
        changed=1
    done
    (( changed )) || skip "使用者資料夾連結"
}

# ---------------------------------------------------------------------------
# 步驟 6：簽署 Wine DLL（LINE 會拒絕沒有簽章的系統 DLL：NO_SIGNATURE）
# ---------------------------------------------------------------------------
sign_dlls() {
    step 6 "簽署 Wine DLL（讓 LINE 的簽章檢查通過）"
    local src="$SCRIPT_DIR/sign-dlls.sh"
    [[ -f "$src" ]] || die "找不到 $src（install.sh 要在專案資料夾裡執行）。"
    if write_if_changed "$SIGNER" 755 <"$src"; then
        ok "已安裝 $SIGNER"
    fi
    # 聊天圖片修正；由 sign-dlls.sh 放進 prefix 並簽署
    local fix_src="$SCRIPT_DIR/psapi/psapi.dll"
    [[ -f "$fix_src" ]] || die "找不到 $fix_src。"
    if write_if_changed "$INSTALL_DIR/psapi.dll" 644 <"$fix_src"; then
        ok "已安裝 $INSTALL_DIR/psapi.dll"
    fi
    rm -f "$STATE_DIR/sign-fix-acknowledged"   # 舊版「請手動執行第三方腳本」的紀錄
    # Wine 版本變了（例如 9.22 → 11.23）：先讓新版 Wine 更新 prefix（會把 system32/syswow64 換成新版 DLL），
    # 再簽署，否則簽完又被蓋掉。
    local cur_ver rec_ver=""
    cur_ver="$("$WINE_DIR/bin/wine" --version)"
    [[ -f "$PREFIX/.line-wine-wine-version" ]] && rec_ver="$(cat "$PREFIX/.line-wine-wine-version")"
    if [[ -n "$rec_ver" && "$rec_ver" != "$cur_ver" ]]; then
        info "Wine 版本變更（$rec_ver → $cur_ver），更新 prefix…"
        wine_run "$WINE_DIR/bin/wineboot" -u || warn "wineboot -u 回傳非零，繼續嘗試簽署"
        wine_run "$WINE_DIR/bin/wineserver" -w || true
        ensure_win10
    fi
    # 等這個 prefix 的 wineserver 結束（sign-dlls.sh 遇到仍在執行的 Wine 程式會停下並說明）
    timeout 30 env WINEPREFIX="$PREFIX" "$WINE_DIR/bin/wineserver" -w 2>/dev/null || true
    LINE_WINE_HOME="$INSTALL_DIR" "$SIGNER" || die "DLL 簽署失敗（見上方訊息）。可手動重跑：$SIGNER"
    # 記錄簽署時的 Wine 版本，line.sh 發現版本不同會先更新 prefix 再重簽
    "$WINE_DIR/bin/wine" --version >"$PREFIX/.line-wine-wine-version"
}

# ---------------------------------------------------------------------------
# 步驟 7：安裝 LINE
# ---------------------------------------------------------------------------
install_line() {
    step 7 "安裝 LINE"
    local exe
    if exe="$(find_line_exe)"; then
        skip "LINE 已安裝：${exe#"$PREFIX"/}"
        return 0
    fi

    local inst
    if [[ -n "$USER_INSTALLER" ]]; then
        inst="$USER_INSTALLER"
    else
        local url
        url="$(fetch_text "$LINE_INSTALLER_JSON" 2>/dev/null | grep -oE 'https://desktop\.line-scdn\.net/[^"]+\.exe' | sed -n 1p || true)"
        mkdir -p "$CACHE_DIR"
        inst="$CACHE_DIR/LineInst-full.exe"
        [[ -s "$inst" ]] || download "${url:-$LINE_FULL_INSTALLER_URL}" "$inst" \
            || die "下載 LINE 安裝程式失敗。請手動從 https://line.me/zh-hant/download 下載，再用 --installer 指定。"
    fi
    if [[ "$(od -An -tx1 -N2 "$inst" | tr -d ' ')" != "4d5a" ]]; then
        die "$inst 不是 Windows 執行檔（可能下載到錯誤頁面），請刪除後重試。"
    fi
    local signer
    if command -v osslsigncode >/dev/null 2>&1; then
        # 2.14 起一定要給 -CAfile 才會列出簽章；這裡只看簽署者名稱，給哪張都可以
        signer="$(osslsigncode verify -in "$inst" -CAfile "$INSTALL_DIR/cert/codesign.crt" 2>&1 || true)"
    else
        signer="$(sbverify --list "$inst" 2>&1 || true)"
    fi
    if grep -q 'CN *= *LY Corporation' <<<"$signer"; then
        ok "安裝檔數位簽章屬於 LY Corporation"
    elif [[ -n "$USER_INSTALLER" ]]; then
        warn "無法確認安裝檔簽章屬於 LY Corporation，請確定檔案來源是 LINE 官方。"
    else
        rm -f "$inst"
        die "下載的安裝檔沒有 LY Corporation 的數位簽章，已刪除，不會執行它。"
    fi

    local -a args=()
    if grep -qa 'Nullsoft' "$inst"; then
        args=(/S)
    else
        info "這個安裝檔不支援靜默安裝，請在跳出的視窗裡完成安裝。"
    fi
    wine_run "$WINE_DIR/bin/wine" "$inst" "${args[@]}" || warn "安裝程式回傳非零結束碼，繼續檢查是否已安裝…"

    local i
    for (( i = 0; i < 60; i++ )); do
        if find_line_exe >/dev/null; then
            ok "LINE 已安裝"
            return 0
        fi
        sleep 1
    done
    die "安裝程式結束了，但找不到 LINE 執行檔。請再執行一次；仍失敗的話加上 --verbose 看細節。"
}

# ---------------------------------------------------------------------------
# 步驟 8：找出執行檔並產生 line.sh
# ---------------------------------------------------------------------------
# LINE 靠登錄檔的這個項目找到自己。安裝後太快斷電等情況會讓它遺失，LINE 就只會顯示「Invalid install path」，
# 而重新安裝又會因為檔案都在而跳過，所以在這裡補回來。
repair_registry() {
    local key='HKCU\Software\LINE Corporation\LINE' base dir version
    ! grep -qF '[Software\\LINE Corporation\\LINE]' "$PREFIX/user.reg" || return 0
    dir="$(dirname "$LINE_EXE")"
    version="$(find "$dir" -mindepth 2 -maxdepth 2 -iname LINE.exe 2>/dev/null | sed 's|/[^/]*$||; s|.*/||' | sort -V | tail -n1)"
    [[ -n "$version" ]] || return 0
    base="C:${dir#"$PREFIX/drive_c"}"
    base="${base//\//\\}"
    wine_run "$WINE_DIR/bin/wine" reg add "$key" /v InstallDir /t REG_SZ /d "$base\\$version" /f >/dev/null 2>&1 \
        && wine_run "$WINE_DIR/bin/wine" reg add "$key" /v LauncherPath /t REG_SZ /d "$base\\LineLauncher.exe" /f >/dev/null 2>&1 \
        && wine_run "$WINE_DIR/bin/wine" reg add "$key" /v InstallSystemVersion /t REG_SZ /d 1 /f >/dev/null 2>&1 \
        || { warn "補回 LINE 的登錄資料失敗"; return 0; }
    wine_run "$WINE_DIR/bin/wineserver" -w || true
    ok "已補回 LINE 的登錄資料"
}

write_launcher() {
    step 8 "找出 LINE 執行檔並產生啟動腳本"
    local exe
    exe="$(find_line_exe)" || die "在 $PREFIX/drive_c 裡找不到 LineLauncher.exe 或 LINE.exe。"
    info "找到：$exe"
    LINE_EXE="$exe"
    repair_registry
    # 靜默安裝（/S）不會建立 LINE 的 Data 資料夾，缺了它第一次啟動會報
    # 「Launch error detected … Could not create files in …\LINE\Data」
    local data
    data="$(dirname "$(dirname "$exe")")/Data"
    mkdir -p "$data"
    # LINE 第一次啟動前指定介面語言；之後以使用者在 LINE 裡的設定為準
    if ! grep -qs '^language=' "$data/LINE.ini"; then
        local line_lang="${LINE_LANG%%.*}"
        if grep -qs '^\[global\]' "$data/LINE.ini"; then
            sed -i "s/^\\[global\\]\r\{0,1\}\$/[global]\nlanguage=${line_lang/_/-}/" "$data/LINE.ini"
        else
            printf '[global]\nlanguage=%s\n' "${line_lang/_/-}" >>"$data/LINE.ini"
        fi
    fi

    local tpl="$SCRIPT_DIR/line.sh"
    [[ -f "$tpl" ]] || die "找不到範本 $tpl（install.sh 要在專案資料夾裡執行）。"
    local content
    content="$(<"$tpl")"
    content="${content//@@INSTALL_DIR@@/"$INSTALL_DIR"}"
    content="${content//@@LINE_EXE@@/"$exe"}"
    if printf '%s\n' "$content" | write_if_changed "$LAUNCHER" 755; then
        ok "已寫入 $LAUNCHER"
    else
        skip "$LAUNCHER 沒有變更"
    fi

    # 陰影修正小工具（line.sh 會在啟動 LINE 時一併啟動它）
    local shadow_src="$SCRIPT_DIR/hide-shadow.py"
    if [[ -f "$shadow_src" ]]; then
        if write_if_changed "$SHADOW_HELPER" 755 <"$shadow_src"; then
            ok "已安裝 $SHADOW_HELPER"
            pkill -u "$(id -u)" -f 'line-wine/hide-shadow\.py' 2>/dev/null || true   # 讓下次啟動用新版
        fi
        if command -v python3 >/dev/null 2>&1 \
           && ! python3 -c 'import ctypes; ctypes.CDLL("libX11.so.6")' >/dev/null 2>&1; then
            warn "找不到 libX11.so.6，陰影修正會無法運作（視窗陰影可能殘留在其他程式上）。"
        fi
    else
        warn "找不到 $shadow_src，略過陰影修正工具。"
    fi

    # 原生的系統匣圖示：hide-shadow.py 會載入 tray.py；圖示放進使用者的圖示主題，桌面才會依主題上色
    local icon_src icon_dir="$DATA_HOME/icons/hicolor/scalable/status"
    if write_if_changed "$INSTALL_DIR/tray.py" 644 <"$SCRIPT_DIR/tray.py"; then
        ok "已安裝 $INSTALL_DIR/tray.py"
    fi
    mkdir -p "$icon_dir"
    for icon_src in "$SCRIPT_DIR"/icons/line-wine-*.svg; do
        write_if_changed "$icon_dir/${icon_src##*/}" 644 <"$icon_src" || true
    done

    # 彩色 emoji 字型閃退修正（line.sh 啟動時會用它產生空白字型）
    local font_src="$SCRIPT_DIR/font-placeholder.py"
    if [[ -f "$font_src" ]]; then
        if write_if_changed "$INSTALL_DIR/font-placeholder.py" 755 <"$font_src"; then
            ok "已安裝 $INSTALL_DIR/font-placeholder.py"
        fi
    else
        warn "找不到 $font_src，系統有彩色 emoji 字型時 LINE 可能會隨機閃退。"
    fi

    # LINE 開啟連結與檔案時用的 xdg-open（還原桌面的環境變數）
    local open_src="$SCRIPT_DIR/open-shim.sh"
    if [[ -f "$open_src" ]]; then
        mkdir -p "$INSTALL_DIR/bin"
        if write_if_changed "$INSTALL_DIR/bin/xdg-open" 755 <"$open_src"; then
            ok "已安裝 $INSTALL_DIR/bin/xdg-open"
        fi
    fi

    # 「Open folder」改用系統檔案管理員的小腳本（line.sh 啟動時會放進 LINE 的資料夾）
    local shim_src="$SCRIPT_DIR/explorer-shim.sh"
    if [[ -f "$shim_src" ]]; then
        if write_if_changed "$INSTALL_DIR/explorer-shim.sh" 755 <"$shim_src"; then
            ok "已安裝 $INSTALL_DIR/explorer-shim.sh"
        fi
    else
        warn "找不到 $shim_src，「Open folder」會用 Wine 內建的檔案瀏覽器。"
    fi
}

# ---------------------------------------------------------------------------
# 步驟 9：圖示
# ---------------------------------------------------------------------------
extract_icon_from() {
    # $1 = exe，$2 = 輸出 png。從所有圖示群組裡挑最大（寬 × 色深）的那張。
    local exe=$1 out=$2 tmp best="" best_score=-1 ico line idx w bd score
    tmp="$(mktemp -d)"
    if ! wrestool -x -t 14 -o "$tmp" "$exe" >/dev/null 2>&1; then
        rm -rf "$tmp"; return 1
    fi
    shopt -s nullglob
    for ico in "$tmp"/*.ico; do
        while IFS= read -r line; do
            idx="$(sed -n 's/.*--index=\([0-9]*\).*/\1/p' <<<"$line")"
            w="$(sed -n 's/.*--width=\([0-9]*\).*/\1/p' <<<"$line")"
            bd="$(sed -n 's/.*--bit-depth=\([0-9]*\).*/\1/p' <<<"$line")"
            [[ -n "$idx" && -n "$w" ]] || continue
            score=$(( w * 1000 + ${bd:-0} ))
            if (( score > best_score )); then
                best_score=$score
                best="$ico:$idx"
            fi
        done < <(icotool -l "$ico" 2>/dev/null)
    done
    shopt -u nullglob
    if [[ -z "$best" ]]; then rm -rf "$tmp"; return 1; fi
    if ! icotool -x -i "${best##*:}" -o "$out.tmp" "${best%:*}" >/dev/null 2>&1; then
        rm -rf "$tmp"; rm -f "$out.tmp"; return 1
    fi
    mv -f "$out.tmp" "$out"
    rm -rf "$tmp"
    info "圖示尺寸：$((best_score / 1000))px"
}

make_icon() {
    step 9 "抽取 LINE 圖示"
    if [[ -s "$ICON" ]]; then
        skip "圖示已存在：$ICON"
        return 0
    fi
    local cand
    local -a cands=("$LINE_EXE")
    while IFS= read -r cand; do
        [[ -n "$cand" ]] && cands+=("$cand")
    done < <(find "$PREFIX/drive_c" -type f \( -iname 'LINE.exe' -o -iname 'LineLauncher.exe' \) \
                 -not -ipath '*/windows/*' 2>/dev/null)
    for cand in "${cands[@]}"; do
        if extract_icon_from "$cand" "$ICON"; then
            ok "已從 $(basename "$cand") 抽出圖示 → $ICON"
            return 0
        fi
    done
    warn "抽不出圖示，選單會顯示預設圖示（不影響使用）。"
}

# ---------------------------------------------------------------------------
# 步驟 10：.desktop 檔
# ---------------------------------------------------------------------------
current_wmclass() {
    if [[ -s "$STATE_DIR/wmclass" ]]; then cat "$STATE_DIR/wmclass"; else echo "$DEFAULT_WMCLASS"; fi
}

write_desktop() {
    local wmclass icon_line
    wmclass="$(current_wmclass)"
    if [[ -s "$ICON" ]]; then icon_line="Icon=$ICON"; else icon_line="Icon=wine"; fi
    mkdir -p "$APPS_DIR"
    # 套件移除後指令不見了，TryExec 讓桌面環境自動隱藏這個項目；沒有裝套件時則看啟動腳本在不在
    local try_exec="${LINE_WINE_EXEC:-$LAUNCHER}"
    try_exec="${try_exec% run}"
    # 圖示的右鍵選單：完全結束 LINE（關掉視窗只會縮到系統匣）。只有裝了套件才有這個指令
    local actions=""
    if [[ -n "${LINE_WINE_EXEC:-}" ]]; then
        actions="Actions=quit;

[Desktop Action quit]
Name=Quit LINE
Name[zh_TW]=完全結束 LINE
Name[ja]=LINE を終了
Exec=$try_exec quit"
    fi
    if write_if_changed "$DESKTOP_FILE" 644 <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=LINE
GenericName=Instant Messenger
GenericName[zh_TW]=即時通訊
Comment=LINE for Windows (Wine)
Comment[zh_TW]=透過 Wine 執行的 Windows 版 LINE
GenericName[ja]=メッセンジャー
Comment[ja]=Wine で動作する Windows 版 LINE
Exec=${LINE_WINE_EXEC:-"$LAUNCHER"} %u
TryExec=$try_exec
X-LineWine-Dir=$INSTALL_DIR/
$icon_line
Terminal=false
Categories=Network;InstantMessaging;
Keywords=line;chat;messenger;
StartupNotify=true
StartupWMClass=$wmclass
MimeType=x-scheme-handler/line;x-scheme-handler/lineb;
$actions
EOF
    then
        ok "已寫入 $DESKTOP_FILE（StartupWMClass=$wmclass）"
    else
        skip "$DESKTOP_FILE 沒有變更"
    fi
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" 2>/dev/null || warn "update-desktop-database 執行失敗（不影響使用）"
    fi
}

detect_wmclass() {
    [[ -x "$LAUNCHER" ]] || die "找不到 $LAUNCHER，請先完整執行 ./install.sh。"
    [[ -n "${DISPLAY:-}" ]] || die "沒有 DISPLAY，無法使用 xprop。"
    info "即將啟動 LINE。等視窗出現後，滑鼠會變成十字，請點一下 LINE 的視窗。"
    ask_enter "準備好了按 Enter…"
    setsid "$LAUNCHER" >/dev/null 2>&1 < /dev/null &
    sleep 8
    local out cls
    out="$(xprop WM_CLASS 2>/dev/null || true)"
    # 格式：WM_CLASS(STRING) = "line.exe", "line.exe"  → 取第二個（class）
    cls="$(sed -n 's/^WM_CLASS([^)]*) = "[^"]*", "\([^"]*\)".*/\1/p' <<<"$out")"
    if [[ -z "$cls" ]]; then
        warn "讀不到 WM_CLASS（xprop 輸出：${out:-空}）。維持原設定：$(current_wmclass)"
        return 0
    fi
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$cls" >"$STATE_DIR/wmclass"
    ok "偵測到 WM_CLASS：$cls"
}

desktop_entry() {
    step 10 "建立應用程式選單項目"
    write_desktop
    # 清掉舊檔名的選單項目（只刪我們自己建立的）
    if [[ -f "$OLD_DESKTOP_FILE" ]] && grep -qF "$INSTALL_DIR/" "$OLD_DESKTOP_FILE"; then
        rm -f "$OLD_DESKTOP_FILE"
    fi
    rm -rf "${INSTALL_DIR:?}"/wine.old-*             # prefix 已升級，舊版 Wine 不能再用
    rm -f "$CACHE_DIR"/*.exe "$CACHE_DIR"/*.tar.xz   # 安裝完成，下載檔不再需要
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------
USER_INSTALLER=""
ACCEPT_TERMS=0
LINE_EXE=""

main() {
    local only_wmclass=0
    while (( $# )); do
        case "$1" in
            --installer)
                [[ $# -ge 2 ]] || { usage; exit 2; }
                USER_INSTALLER="$2"; shift 2 ;;
            --installer=*) USER_INSTALLER="${1#*=}"; shift ;;
            --detect-wmclass) only_wmclass=1; shift ;;
            --accept-terms) ACCEPT_TERMS=1; shift ;;
            --lang)
                [[ "${2:-}" =~ ^[a-z]{2,3}_[A-Z]{2}(\.[A-Za-z0-9-]+)?$ ]] || die "--lang: zh_TW.UTF-8 / ja_JP.UTF-8 / en_US.UTF-8 …"
                mkdir -p "$STATE_DIR"; printf '%s\n' "$2" >"$LANG_FILE"; pick_language; shift 2 ;;
            --verbose) UI=verbose; shift ;;
            --gui) UI=gui; shift ;;
            -h|--help) usage; exit 0 ;;
            *) usage >&2; die "不認得的參數：$1" ;;
        esac
    done

    if (( EUID == 0 )); then
        die "請不要用 root 或 sudo 執行；所有檔案都裝在你自己的家目錄。"
    fi

    if (( only_wmclass )); then
        UI=verbose
        CURRENT_STEP="偵測 WM_CLASS"
        LINE_EXE="$(find_line_exe)" || die "LINE 還沒安裝，請先執行 ./install.sh。"
        detect_wmclass
        write_desktop
        exit 0
    fi

    if [[ "$UI" == gui ]] && ! command -v zenity >/dev/null 2>&1; then
        die "--gui 需要 zenity。"
    fi
    if [[ -n "$USER_INSTALLER" ]]; then
        [[ -f "$USER_INSTALLER" ]] || die "找不到你指定的安裝檔：$USER_INSTALLER"
        USER_INSTALLER="$(readlink -f "$USER_INSTALLER")"
    fi
    mkdir -p "$INSTALL_DIR" "$STATE_DIR"
    confirm_terms
    printf '%s\n' "$LINE_LANG" >"$LANG_FILE"
    start_ui
    printf 'LINE on Wine 安裝程式\n安裝目錄：%s\n' "$INSTALL_DIR"

    check_deps
    install_wine
    create_prefix
    setup_fonts
    link_user_dirs
    setup_folder_open
    setup_open_files
    setup_emoji
    setup_viewer
    sign_dlls
    install_line
    write_launcher
    make_icon
    desktop_entry

    case "$UI" in
        gui)     printf '100\n' 2>/dev/null >&3 || true ;;
        quiet)   printf '%s\n' "$(L "完成！從應用程式選單點「LINE」即可啟動。" "Done! Open LINE from the application menu." "完了しました。アプリ一覧から LINE を開いてください。")" >&3 ;;
        verbose) printf '\n%s完成！%s從應用程式選單點「LINE」即可啟動，或執行：\n    %s\n' "$C_GREEN" "$C_OFF" "$LAUNCHER" ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
