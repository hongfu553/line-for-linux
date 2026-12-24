# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# line-for-linux doctor：唯讀的自我診斷。由 line-for-linux 載入（source），不能單獨執行。
# 沿用 line-for-linux 的 L()、line_running() 與 INSTALL_DIR / LIBDIR / VERSION，
# 相依套件與分數縮放沿用 install.sh 的函式，簽章檢查沿用 sign-dlls.sh --check。
#
# 不需要 root、不連網、不修改任何檔案。每一項都獨立，失敗不影響其他項；跑完一律回傳 0。

DOC_SUMMARY=""   # --issue 用的 Markdown
DOC_QUIET=0      # 1 = 只輸出摘要
DOC_OK=0; DOC_WARN=0; DOC_BAD=0

# 家目錄換成 ~，Windows 路徑裡的使用者名稱換成 <user>
doc_private() {
    local s=$1 home real name tilde='~'
    name="$(id -un 2>/dev/null)"
    real="$(readlink -f "$HOME" 2>/dev/null)"
    for home in "$HOME" "$real"; do
        [[ ${#home} -gt 1 ]] && s="${s//"$home"/$tilde}"
    done
    # 使用者名稱以完整單字比對，跑兩次才能處理緊鄰的兩個
    if [[ -n "$name" ]]; then
        name="$(sed 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$name")"
        s="$(sed -E -e "s/(^|[^[:alnum:]_])$name(\$|[^[:alnum:]_])/\\1<user>\\2/g" \
                    -e "s/(^|[^[:alnum:]_])$name(\$|[^[:alnum:]_])/\\1<user>\\2/g" <<<"$s")"
    fi
    printf '%s' "$s"
}

doc_section() {
    (( DOC_QUIET )) || printf '\n%s\n' "$1"
    DOC_SUMMARY+=$'\n'"**$1**"$'\n\n'
}

# doc_item ok|warn|bad 說明 [建議的指令]
doc_item() {
    local icon text fix
    text="$(doc_private "$2")"
    fix="${3:-}"
    case "$1" in
        ok)   icon="✓"; DOC_OK=$((DOC_OK + 1)) ;;
        warn) icon="⚠"; DOC_WARN=$((DOC_WARN + 1)) ;;
        *)    icon="✗"; DOC_BAD=$((DOC_BAD + 1)) ;;
    esac
    if (( ! DOC_QUIET )); then
        printf '  %s %s\n' "$icon" "$text"
        [[ -z "$fix" ]] || printf '      → %s\n' "$fix"
    fi
    DOC_SUMMARY+="- $icon $text"$'\n'
}

# 在子行程載入 install.sh，取得它的設定值與檢查結果（每行一個 key=value）
doc_facts() {
    LINE_WINE_HOME="$INSTALL_DIR" bash -c '
        source "$1/install.sh" || exit 1
        trap - ERR; set +eEu +o pipefail
        # 依實際裝的 Wine 判斷需不需要 32 位元函式庫
        installed="$(cat "$WINE_DIR/.line-wine-version" 2>/dev/null)"
        if [[ "$installed" == *-amd64* ]]; then WINE_FLAVOR="${installed#*-}"; else choose_flavor >/dev/null 2>&1; fi
        collect_missing
        printf "want=%s\n" "$WINE_VERSION-$WINE_FLAVOR"
        printf "sha=%s\n" "${WINE_SHA256[${installed:-none}]:-}"
        printf "apt=%s\n" "$(printf "%s\n" "${apt[@]}" | sort -u | xargs)"
        printf "dnf=%s\n" "$(printf "%s\n" "${dnf[@]}" | sort -u | xargs)"
        printf "pac=%s\n" "$(printf "%s\n" "${pac[@]}" | sort -u | xargs)"
        has_fractional_scale && printf "fractional=1\n"
        printf "loaded=1\n"
    ' line-doctor "$LIBDIR" 2>/dev/null
}
doc_fact() { sed -n "s/^$1=//p" <<<"$DOC_FACTS" | head -n1; }

# 安裝套件的指令：doc_install_cmd <apt 名稱> <dnf/zypper 名稱> <pacman 名稱>
doc_install_cmd() {
    if command -v apt-get >/dev/null 2>&1; then
        [[ "$1" != *:i386* ]] || printf 'sudo dpkg --add-architecture i386 && sudo apt update && '
        printf 'sudo apt install %s' "$1"
    elif command -v dnf >/dev/null 2>&1; then printf 'sudo dnf install %s' "$2"
    elif command -v zypper >/dev/null 2>&1; then printf 'sudo zypper install %s' "$2"
    elif command -v pacman >/dev/null 2>&1; then printf 'sudo pacman -S %s' "$3"
    else printf '%s' "$1"
    fi
}

doc_environment() {
    doc_section "$(L "環境" "Environment" "環境")"
    local os session
    # shellcheck disable=SC1091
    os="$( . /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-${NAME:-?} ${VERSION_ID:-}}")"
    doc_item ok "line-for-linux $VERSION"
    doc_item ok "$(L "發行版：" "Distribution: " "ディストリビューション：")${os:-?}"
    doc_item ok "$(L "桌面環境：" "Desktop: " "デスクトップ環境：")${XDG_CURRENT_DESKTOP:-?}"
    case "${XDG_SESSION_TYPE:-}" in
        wayland) session="Wayland" ;;
        x11) session="X11" ;;
        *) session="${XDG_SESSION_TYPE:-?}" ;;
    esac
    if [[ -n "${DISPLAY:-}" ]]; then
        doc_item ok "$(L "工作階段：" "Session: " "セッション：")$session"
    else
        doc_item warn "$(L "工作階段：$session，沒有 DISPLAY（LINE 需要 X11 或 XWayland）" \
            "Session: $session, DISPLAY is not set (LINE needs X11 or XWayland)" \
            "セッション：$session、DISPLAY が未設定です（LINE には X11 か XWayland が必要）")" \
            "$(L "請在桌面的終端機裡執行" "Run this in a terminal on your desktop" "デスクトップの端末で実行してください")"
    fi
    if [[ "$(uname -m)" == x86_64 ]]; then
        doc_item ok "$(L "CPU 架構：" "CPU architecture: " "CPU アーキテクチャ：")x86_64"
    else
        doc_item bad "$(L "CPU 架構 $(uname -m) 不支援" "CPU architecture $(uname -m) is not supported" "CPU アーキテクチャ $(uname -m) は未対応です")" \
            "$(L "需要 x86_64 電腦" "An x86_64 PC is required" "x86_64 の PC が必要です")"
    fi
}

doc_installation() {
    doc_section "$(L "安裝狀態" "Installation" "インストール状態")"
    local have want recorded expected exe newest stamp short tilde='~'
    short="${INSTALL_DIR/#"$HOME"/$tilde}"
    if [[ ! -d "$INSTALL_DIR" ]]; then
        doc_item bad "$(L "還沒安裝：找不到 " "Not installed: missing " "未インストール：見つかりません ")$INSTALL_DIR" "line-for-linux install"
        return
    fi
    doc_item ok "$(L "安裝資料夾：" "Installation folder: " "インストール先：")$INSTALL_DIR"

    stamp="$(cat "$STAMP" 2>/dev/null)"
    if installed && [[ "$stamp" != "$VERSION" ]]; then
        doc_item warn "$(L "家目錄裡的檔案是 ${stamp:-舊版} 版，下次啟動 LINE 時會更新" \
            "Files in your home are from version ${stamp:-unknown}; they are updated when LINE starts next time" \
            "ホーム内のファイルはバージョン ${stamp:-不明} です。次回の LINE 起動時に更新されます")" "line-for-linux install"
    fi

    have="$(cat "$INSTALL_DIR/wine/.line-wine-version" 2>/dev/null)"
    want="$(doc_fact want)"
    if [[ -z "$have" || ! -x "$INSTALL_DIR/wine/bin/wine" ]]; then
        doc_item bad "$(L "找不到自帶的 Wine" "The bundled Wine is missing" "専用の Wine が見つかりません")" "line-for-linux install"
    else
        if [[ -z "$want" || "$have" == "$want" ]]; then
            doc_item ok "Wine $have"
        else
            doc_item warn "$(L "Wine $have，這版 line-for-linux 使用 $want" "Wine $have; this line-for-linux uses $want" "Wine $have。この line-for-linux は $want を使います")" "line-for-linux install"
        fi
        recorded="$(cat "$INSTALL_DIR/wine/.line-wine-sha256" 2>/dev/null)"
        expected="$(doc_fact sha)"
        if [[ -z "$recorded" ]]; then
            doc_item warn "$(L "Wine 的 SHA-256 沒有紀錄（1.2.0 以前安裝的）；不影響使用，想重新下載並驗證的話，結束 LINE 後執行：" \
                "No SHA-256 on record for Wine (installed before 1.2.0). LINE works fine; to download and verify it again, quit LINE and run:" \
                "Wine の SHA-256 の記録がありません（1.2.0 より前にインストール）。動作に影響はありません。再取得して検証するには LINE を終了して実行：")" \
                "mv $short/wine $short/wine.old-unverified && line-for-linux install"
        elif [[ -z "$expected" ]]; then
            doc_item warn "$(L "這版 line-for-linux 沒有 Wine $have 的 SHA-256 可以比對" "This line-for-linux has no SHA-256 for Wine $have to compare with" "この line-for-linux には Wine $have と照合する SHA-256 がありません")" "line-for-linux install"
        elif [[ "$recorded" == "$expected" ]]; then
            doc_item ok "$(L "Wine 的 SHA-256 相符：" "Wine SHA-256 matches: " "Wine の SHA-256 が一致：")${recorded:0:16}…"
        else
            doc_item bad "$(L "Wine 的 SHA-256 不符：" "Wine SHA-256 does not match: " "Wine の SHA-256 が一致しません：")${recorded:0:16}… ≠ ${expected:0:16}…" \
                "mv $short/wine $short/wine.old-unverified && line-for-linux install"
        fi
    fi

    if [[ -f "$INSTALL_DIR/prefix/system.reg" && -d "$INSTALL_DIR/prefix/drive_c/windows/system32" ]]; then
        doc_item ok "$(L "Windows 環境（prefix）存在" "Windows environment (prefix) exists" "Windows 環境（prefix）があります")"
    else
        doc_item bad "$(L "Windows 環境（prefix）不存在或不完整" "The Windows environment (prefix) is missing or incomplete" "Windows 環境（prefix）がないか不完全です")" "line-for-linux install"
    fi

    exe="$(sed -n 's/^LINE_EXE="\(.*\)"$/\1/p' "$INSTALL_DIR/line.sh" 2>/dev/null | head -n1)"
    if [[ -n "$exe" && -f "$exe" ]]; then
        # 版本就是 bin/<版本>/LINE.exe 的資料夾名稱；LINE 更新後可能有好幾個，取最新的
        newest="$(find "$(dirname "$exe")" -mindepth 2 -maxdepth 2 -iname LINE.exe 2>/dev/null | sed 's|/[^/]*$||; s|.*/||' | sort -V | tail -n1)"
        doc_item ok "LINE ${newest:-?}$(L "：" ": " "：")$exe"
        if ! grep -qF '[Software\\LINE Corporation\\LINE]' "$INSTALL_DIR/prefix/user.reg" 2>/dev/null; then
            doc_item bad "$(L "LINE 的登錄資料遺失，會顯示「Invalid install path」" "LINE's registry data is missing; it shows \"Invalid install path\"" "LINE のレジストリ情報がなく、「Invalid install path」と表示されます")" "line-for-linux install"
        fi
        if [[ -f "$INSTALL_DIR/.state/open-types" ]]; then
            doc_item ok "$(L "從 LINE 開啟的檔案會用桌面預設的程式" "Files opened from LINE use your default programs" "LINE から開くファイルは既定のアプリで開きます")"
        else
            doc_item warn "$(L "從 LINE 點開檔案可能沒有反應" "Files may not open from LINE" "LINE からファイルを開けない可能性があります")" "line-for-linux install"
        fi
    else
        doc_item bad "$(L "找不到 LINE 執行檔" "The LINE program is missing" "LINE の実行ファイルが見つかりません")" "line-for-linux install"
    fi
}

doc_signatures() {
    doc_section "$(L "簽章" "Signatures" "署名")"
    local dir dll rc found=0
    for dir in system32 syswow64; do
        for dll in gdiplus.dll crypt32.dll wintrust.dll; do
            [[ -f "$INSTALL_DIR/prefix/drive_c/windows/$dir/$dll" ]] || continue
            found=1
            LINE_WINE_HOME="$INSTALL_DIR" bash "$LIBDIR/sign-dlls.sh" --check "$dir/$dll" >/dev/null 2>&1
            rc=$?
            case "$rc" in
                0) doc_item ok "$dir/$dll" ;;
                2)
                    doc_item bad "$(L "沒有簽署工具（osslsigncode 或 sbsigntools），無法檢查" "No signing tool (osslsigncode or sbsigntools); cannot check" "署名ツール（osslsigncode か sbsigntools）がないため確認できません")" \
                        "$(doc_install_cmd "openssl osslsigncode" "openssl osslsigncode" "openssl sbsigntools")"
                    return ;;
                *) doc_item bad "$dir/$dll$(L " 沒有有效簽章，LINE 會拒絕啟動" " is not signed correctly; LINE will refuse to start" " の署名が無効です。LINE が起動を拒否します")" \
                        "line-for-linux sign --force" ;;
            esac
        done
    done
    if (( found )); then
        # 聊天圖片修正：LINE 26.7 需要它才能打開圖片
        if [[ -f "$INSTALL_DIR/psapi.dll" ]] && LINE_WINE_HOME="$INSTALL_DIR" bash "$LIBDIR/sign-dlls.sh" --check system32/psapi.dll >/dev/null 2>&1; then
            doc_item ok "$(L "聊天圖片修正（psapi.dll）" "Chat photo fix (psapi.dll)" "トーク画像の修正（psapi.dll）")"
        else
            doc_item bad "$(L "沒有聊天圖片修正（psapi.dll），點圖片可能沒有反應" "The chat photo fix (psapi.dll) is missing; photos may not open" "トーク画像の修正（psapi.dll）がなく、画像が開かない可能性があります")" "line-for-linux install"
        fi
    fi
    (( found )) || doc_item warn "$(L "找不到可以檢查的 DLL（還沒安裝？）" "No DLLs to check (not installed yet?)" "確認する DLL がありません（未インストール？）")" "line-for-linux install"
}

doc_fonts() {
    doc_section "$(L "字型" "Fonts" "フォント")"
    local cjk family font found=0
    if ! command -v fc-list >/dev/null 2>&1; then
        doc_item bad "$(L "找不到 fc-list，無法檢查字型" "fc-list is missing; cannot check fonts" "fc-list がないためフォントを確認できません")" "$(doc_install_cmd fontconfig fontconfig fontconfig)"
        return
    fi
    cjk="$( { fc-list -f '%{family[0]}\n' ':lang=zh-tw'; fc-list -f '%{family[0]}\n' ':lang=ja'; } 2>/dev/null | sort -u)"
    if [[ -n "$cjk" ]]; then
        family="$(grep -m1 -E '^(Noto Sans CJK|Source Han Sans)' <<<"$cjk" || head -n1 <<<"$cjk")"
        doc_item ok "$(L "中日韓字型：" "CJK font: " "日中韓フォント：")$family"
    else
        doc_item bad "$(L "找不到中日韓字型，文字會顯示成方塊" "No CJK font; text will show as boxes" "日中韓フォントがなく、文字が四角で表示されます")" \
            "$(doc_install_cmd fonts-noto-cjk google-noto-sans-cjk-fonts noto-fonts-cjk) && line-for-linux install"
    fi
    if [[ -d "$INSTALL_DIR/prefix/drive_c/windows/Fonts" && ! -s "$INSTALL_DIR/prefix/drive_c/windows/Fonts/line-noto-emoji.ttf" ]]; then
        doc_item warn "$(L "沒有 emoji 字型，部分 emoji 會顯示成方塊" "No emoji font; some emoji show as boxes" "絵文字フォントがなく、一部の絵文字が四角で表示されます")" "line-for-linux install"
    fi
    # 條件與檔名要和 line.sh 產生替代字型的地方一致
    while IFS= read -r family; do
        [[ -n "$family" ]] || continue
        found=1
        font="$INSTALL_DIR/prefix/drive_c/windows/Fonts/line-placeholder-${family//[^A-Za-z0-9]/_}.ttf"
        if [[ -s "$font" ]]; then
            doc_item ok "$(L "點陣 emoji 字型 $family 已有替代字型" "Bitmap emoji font $family has its placeholder" "ビットマップ絵文字フォント $family の代替フォントがあります")"
        else
            doc_item warn "$(L "點陣 emoji 字型 $family 還沒有替代字型，LINE 可能隨機閃退；啟動 LINE 時會自動產生" \
                "Bitmap emoji font $family has no placeholder yet and LINE may crash at random; starting LINE creates it" \
                "ビットマップ絵文字フォント $family の代替フォントがなく、LINE が突然終了する可能性があります。LINE の起動時に作成されます")" "line-for-linux"
        fi
    done < <(fc-list -f '%{family[0]}\n' ':outline=false:color=true' 2>/dev/null | sort -u)
    (( found )) || doc_item ok "$(L "沒有會造成閃退的點陣 emoji 字型" "No bitmap emoji font that could crash LINE" "LINE を終了させるビットマップ絵文字フォントはありません")"
}

doc_input_method() {
    doc_section "$(L "輸入法" "Input method" "入力メソッド")"
    local framework="" expected="" block actual
    if pgrep -u "$(id -u)" -x fcitx5 >/dev/null 2>&1; then
        framework=fcitx5; expected=@im=fcitx
    elif pgrep -u "$(id -u)" -x ibus-daemon >/dev/null 2>&1; then
        framework=ibus; expected=@im=ibus
    fi
    if [[ -z "$framework" ]]; then
        doc_item ok "$(L "沒有偵測到 fcitx5 或 ibus，LINE 會沿用目前的設定（XMODIFIERS=${XMODIFIERS:-空}）" \
            "Neither fcitx5 nor ibus is running; LINE inherits the current setting (XMODIFIERS=${XMODIFIERS:-empty})" \
            "fcitx5 も ibus も動作していません。LINE は現在の設定を引き継ぎます（XMODIFIERS=${XMODIFIERS:-空}）")"
        return
    fi
    if [[ ! -f "$INSTALL_DIR/line.sh" ]]; then
        doc_item warn "$(L "正在使用 $framework，但還沒有啟動腳本可以核對" "$framework is running, but there is no launcher to compare with yet" "$framework が動作中ですが、照合する起動スクリプトがまだありません")" "line-for-linux install"
        return
    fi
    # 取出 line.sh 設定輸入法的那一段，在子行程執行，看它實際會設成什麼
    block="$(sed -n '/^if pgrep .*-x fcitx5/,/^fi$/p' "$INSTALL_DIR/line.sh")"
    actual="$(env -u XMODIFIERS bash -c "$block"$'\nprintf %s "${XMODIFIERS:-}"' 2>/dev/null)"
    if [[ "$actual" == "$expected" ]]; then
        doc_item ok "$framework$(L "，LINE 會使用 " "; LINE will use " "。LINE は次の設定を使います：")XMODIFIERS=$actual"
    else
        doc_item bad "$(L "正在使用 $framework，但 LINE 會設成 XMODIFIERS=${actual:-空}（應為 $expected）" \
            "$framework is running, but LINE would use XMODIFIERS=${actual:-empty} (expected $expected)" \
            "$framework が動作中ですが、LINE は XMODIFIERS=${actual:-空} を使います（正しくは $expected）")" "line-for-linux install"
    fi
}

doc_desktop() {
    doc_section "$(L "桌面整合" "Desktop integration" "デスクトップ連携")"
    local file="$DATA_HOME/applications/line-wine.desktop" out extensions
    if [[ ! -f "$file" ]]; then
        doc_item bad "$(L "找不到選單項目：" "Menu entry is missing: " "メニュー項目がありません：")$file" "line-for-linux install"
    elif ! command -v desktop-file-validate >/dev/null 2>&1; then
        doc_item ok "$(L "選單項目存在（沒有 desktop-file-validate，略過格式檢查）" "Menu entry exists (desktop-file-validate not found, format not checked)" "メニュー項目があります（desktop-file-validate がないため形式は未確認）")"
    elif out="$(desktop-file-validate "$file" 2>&1)"; then
        doc_item ok "$(L "選單項目存在，格式正確" "Menu entry exists and is valid" "メニュー項目があり、形式も正しいです")"
    else
        doc_item bad "$(L "選單項目格式錯誤：" "Menu entry is invalid: " "メニュー項目の形式エラー：")$(head -n1 <<<"${out#"$file: "}")" "line-for-linux install"
    fi

    if [[ "${XDG_CURRENT_DESKTOP:-}" != *GNOME* ]]; then
        doc_item ok "$(L "不是 GNOME，不需要 AppIndicator 擴充" "Not GNOME; the AppIndicator extension is not needed" "GNOME ではないため AppIndicator 拡張機能は不要です")"
    elif ! command -v gnome-extensions >/dev/null 2>&1; then
        doc_item ok "$(L "沒有 gnome-extensions 指令，略過 AppIndicator 檢查" "gnome-extensions not found; AppIndicator check skipped" "gnome-extensions がないため AppIndicator の確認を省略")"
    else
        extensions="$(timeout 10 gnome-extensions list --enabled 2>/dev/null)"
        if grep -qi appindicator <<<"$extensions"; then
            doc_item ok "$(L "AppIndicator 擴充已啟用" "AppIndicator extension is enabled" "AppIndicator 拡張機能は有効です")"
        else
            doc_item warn "$(L "AppIndicator 擴充沒有啟用，看不到 LINE 的系統匣圖示（安裝後要登出再登入）" \
                "AppIndicator extension is not enabled; LINE's tray icon is invisible (log out and in after installing it)" \
                "AppIndicator 拡張機能が無効なため、LINE のトレイアイコンが表示されません（インストール後は再ログインが必要）")" \
                "$(doc_install_cmd gnome-shell-extension-appindicator gnome-shell-extension-appindicator gnome-shell-extension-appindicator) && gnome-extensions enable appindicatorsupport@rgcjonas.gmail.com"
        fi
    fi

    if installed && line_running; then
        # tray.py 每秒更新這個檔案；超過 8 秒沒更新時 LINE 會換回 Wine 的圖示
        local alive="${XDG_RUNTIME_DIR:-/nonexistent}/line-for-linux-tray/alive"
        if [[ -f "$alive" ]] && (( $(date +%s) - $(stat -c %Y "$alive" 2>/dev/null || echo 0) <= 8 )); then
            doc_item ok "$(L "系統匣圖示：桌面原生" "Tray icon: native" "トレイアイコン：デスクトップ標準")"
        else
            doc_item ok "$(L "系統匣圖示：由 Wine 顯示（桌面不支援原生圖示）" "Tray icon: drawn by Wine (the desktop does not support native icons)" "トレイアイコン：Wine が表示（デスクトップが標準アイコンに未対応）")"
        fi
    fi

    if [[ -z "$(doc_fact fractional)" ]]; then
        doc_item ok "$(L "沒有偵測到分數縮放" "No fractional scaling detected" "分数スケーリングは検出されませんでした")"
    elif [[ "$(timeout 10 gsettings get org.gnome.mutter experimental-features 2>/dev/null)" == *xwayland-native-scaling* ]]; then
        doc_item ok "$(L "使用分數縮放，已啟用 xwayland-native-scaling" "Fractional scaling is on, with xwayland-native-scaling" "分数スケーリングを使用中、xwayland-native-scaling も有効です")"
    else
        doc_item warn "$(L "使用分數縮放，LINE 可能會模糊（GNOME 47 以上可執行下面的指令，再登出登入）" \
            "Fractional scaling is on and LINE may look blurry (on GNOME 47+ run this, then log out and in)" \
            "分数スケーリングを使用中のため、LINE がぼやけることがあります（GNOME 47 以降は次を実行して再ログイン）")" \
            "gsettings set org.gnome.mutter experimental-features \"['scale-monitor-framebuffer', 'xwayland-native-scaling']\""
    fi
}

doc_dependencies() {
    doc_section "$(L "相依套件" "Dependencies" "依存パッケージ")"
    local apt dnf pac names
    if [[ -z "$(doc_fact loaded)" ]]; then
        doc_item warn "$(L "無法讀取 install.sh 的相依清單" "Could not read the dependency list of install.sh" "install.sh の依存リストを読み込めません")" \
            "$(L "重新安裝 line-for-linux 套件" "Reinstall the line-for-linux package" "line-for-linux パッケージを再インストール")"
        return
    fi
    apt="$(doc_fact apt)"; dnf="$(doc_fact dnf)"; pac="$(doc_fact pac)"
    if [[ -z "$apt" ]]; then
        if [[ "$(doc_fact want)" == *wow64* ]]; then
            doc_item ok "$(L "工具齊全；這個 Wine（wow64）不需要 32 位元函式庫" "All tools found; this Wine (wow64) needs no 32-bit libraries" "ツールはすべてあります。この Wine（wow64）に 32 ビットライブラリは不要です")"
        else
            doc_item ok "$(L "工具和 32 位元函式庫齊全" "All tools and 32-bit libraries found" "ツールと 32 ビットライブラリはすべてあります")"
        fi
    else
        if command -v apt-get >/dev/null 2>&1; then names=$apt
        elif command -v pacman >/dev/null 2>&1; then names=$pac
        else names=$dnf; fi
        doc_item bad "$(L "缺少：" "Missing: " "不足：")$names" "$(doc_install_cmd "$apt" "$dnf" "$pac")"
    fi
}

doc_running() {
    doc_section "$(L "執行狀態" "Running state" "実行状態")"
    if line_running; then
        doc_item ok "$(L "LINE 正在執行" "LINE is running" "LINE は起動中です")"
    else
        doc_item ok "$(L "LINE 沒有在執行" "LINE is not running" "LINE は起動していません")"
    fi
}

doc_errors() {
    doc_section "$(L "最近的錯誤" "Recent errors" "最近のエラー")"
    local log="$INSTALL_DIR/install.log" lines line
    if [[ ! -f "$log" ]]; then
        doc_item ok "$(L "沒有 install.log" "There is no install.log" "install.log はありません")"
        return
    fi
    lines="$(grep -aE '✗|⚠|(^|[^[:alpha:]])([Ee]rror|ERROR|[Ff]atal)([^[:alpha:]]|$)' "$log" | sed 's/^[[:space:]]*//' | cut -c1-300 | tail -n 5)"
    if [[ -z "$lines" ]]; then
        doc_item ok "$(L "install.log 沒有錯誤" "No errors in install.log" "install.log にエラーはありません")"
        return
    fi
    doc_item warn "$(L "install.log 最後幾行錯誤：" "Last errors in install.log:" "install.log の最近のエラー：")" "line-for-linux install"
    DOC_SUMMARY+=$'\n```\n'
    while IFS= read -r line; do
        line="$(doc_private "$line")"
        (( DOC_QUIET )) || printf '        %s\n' "$line"
        DOC_SUMMARY+="$line"$'\n'
    done <<<"$lines"
    DOC_SUMMARY+=$'```\n'
}

doctor_main() {
    local check
    case "${1:-}" in
        "") ;;
        --issue) DOC_QUIET=1 ;;
        *) usage >&2; return 2 ;;
    esac
    set +eu +o pipefail   # 任何一項失敗都要繼續
    (( DOC_QUIET )) || printf 'line-for-linux doctor\n'
    DOC_FACTS="$(doc_facts)"
    for check in environment installation signatures fonts input_method desktop dependencies running errors; do
        "doc_$check"
    done
    if (( ! DOC_QUIET )); then
        printf '\n%s\n' "$(L "結果：✓ $DOC_OK　⚠ $DOC_WARN　✗ $DOC_BAD" "Result: ✓ $DOC_OK  ⚠ $DOC_WARN  ✗ $DOC_BAD" "結果：✓ $DOC_OK　⚠ $DOC_WARN　✗ $DOC_BAD")"
        printf '\n%s\n\n' "$(L "──── 以下可以直接貼到 GitHub issue（只要這段：line-for-linux doctor --issue）────" \
            "──── Paste the following into a GitHub issue (only this part: line-for-linux doctor --issue) ────" \
            "──── 以下を GitHub issue に貼り付けられます（この部分のみ：line-for-linux doctor --issue）────")"
    fi
    printf '### line-for-linux doctor\n%s\n✓ %d ⚠ %d ✗ %d\n' "$DOC_SUMMARY" "$DOC_OK" "$DOC_WARN" "$DOC_BAD"
    return 0
}
