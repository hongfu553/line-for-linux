Run the Windows version of LINE on Linux like a native app. / 在 Linux 上像原生程式一樣使用 Windows 版 LINE。/ Windows 版 LINE を Linux でネイティブアプリのように。

## 1.3.0

- New: a native tray icon. It is monochrome like the other icons in the panel, shows a dot for unread messages, and its menu is drawn by the desktop. Works on GNOME with the AppIndicator extension (included in Ubuntu); other desktops with StatusNotifierItem support, such as KDE Plasma, should work too. Elsewhere, the previous icon stays.

**繁體中文**

- 新增：桌面原生的系統匣圖示。和面板上其他圖示一樣是單色，有未讀訊息時會顯示小圓點，選單也由桌面繪製。GNOME 需要 AppIndicator 擴充（Ubuntu 已內建）；KDE Plasma 等支援 StatusNotifierItem 的桌面應該也能用。其他桌面沿用原本的圖示。

**日本語**

- 新機能：デスクトップ標準のトレイアイコン。パネルの他のアイコンと同じ単色で、未読があると点が付き、メニューもデスクトップが描画します。GNOME では AppIndicator 拡張機能が必要です（Ubuntu は標準搭載）。KDE Plasma など StatusNotifierItem 対応のデスクトップでも動作する見込みです。それ以外では従来のアイコンを使います。

## 1.2.2

- Fixed: after locking the screen or sleeping, the tray icon ignored clicks and LINE's window could not be opened again.
- Fixed: files received in LINE did not open, except PDF. They now open with your default programs.
- Fixed: garbled Chinese and Japanese file names on systems without that locale.
- Fixed: many emoji showed as boxes; LINE was too small on high-resolution screens; LINE's "start automatically" setting had no effect.
- New: `line-for-linux quit` (also in the icon's right-click menu), an offer to restart LINE when it hangs, and `line://` links.

**繁體中文**

- 修正：鎖定螢幕或睡眠後，系統匣圖示點了沒反應，再也叫不出 LINE 的視窗。
- 修正：在 LINE 裡點開檔案沒有反應（PDF 除外）。現在會用桌面預設的程式開啟。
- 修正：系統沒有中文或日文語言環境時，檔名變成亂碼。
- 修正：很多 emoji 顯示成方塊；高解析度螢幕上 LINE 太小；LINE 的「開機時自動啟動」沒有作用。
- 新增：`line-for-linux quit`（圖示的右鍵選單也有）、LINE 卡住時可選擇重新啟動，以及支援 `line://` 連結。

**日本語**

- 修正：画面ロックやスリープの後、トレイアイコンが反応せず、LINE のウィンドウを開けなくなる問題。
- 修正：LINE で受け取ったファイルが PDF 以外開かない問題。既定のアプリで開くようになりました。
- 修正：日本語や中国語のロケールがない環境でファイル名が文字化けする問題。
- 修正：多くの絵文字が四角になる、高解像度の画面で LINE が小さすぎる、「自動起動」の設定が効かない問題。
- 新機能：`line-for-linux quit`（アイコンの右クリックメニューからも可）、応答しない LINE の再起動の確認、`line://` リンクへの対応。

## 1.2.1

- Fixed: chat photos did not open with LINE 26.7.
- Fixed: the photo viewer could show a white window or leave its shadow on top of other apps.

**繁體中文**

- 修正：LINE 26.7 點聊天圖片沒有反應。
- 修正：圖片檢視器可能整片白色，或把視窗陰影殘留在其他程式上。

**日本語**

- 修正：LINE 26.7 でトークの画像が開かない問題。
- 修正：画像ビューアーが真っ白になる、または影が他のアプリの上に残る問題。

## 1.2.0

- **Behaviour change:** removing the package no longer deletes anything in users' home directories. LINE and its chats stay in `~/.local/share/line-wine/`; only `line-for-linux uninstall` deletes them. **Update to this version before removing 1.1.1 or older**, which still delete the data.
- New: `line-for-linux doctor` checks the installation and suggests fixes.
- Fixed: LINE did not start after an update when the progress window crashed.

**繁體中文**

- **行為變更**：移除套件不再刪除使用者家目錄裡的任何資料。LINE 和聊天紀錄會留在 `~/.local/share/line-wine/`，只有 `line-for-linux uninstall` 會刪除。**1.1.1 以前的版本移除時仍會刪除資料，請先更新到這一版再移除。**
- 新增 `line-for-linux doctor`：檢查安裝狀態並建議修正方式。
- 修正：更新時如果進度視窗崩潰，LINE 會打不開。

**日本語**

- **動作変更**：パッケージを削除しても、ホームディレクトリ内のデータは削除されなくなりました。LINE とトークは `~/.local/share/line-wine/` に残り、`line-for-linux uninstall` でのみ削除されます。**1.1.1 以前は削除時にデータも消えるため、先にこのバージョンへ更新してください。**
- 新機能：`line-for-linux doctor` で状態を診断し、対処法を表示します。
- 修正：更新中に進捗ウィンドウが異常終了すると、LINE が起動しない問題。

## Install / 安裝 / インストール

| Distribution / 發行版 | File / 檔案 | Install / 安裝 |
|---|---|---|
| Ubuntu, Debian, Mint | `line-for-linux_*_all.deb` | `sudo apt install ./line-for-linux_*_all.deb` |
| Fedora | `line-for-linux-*.noarch.rpm` | `sudo dnf install ./line-for-linux-*.noarch.rpm` |
| openSUSE | `line-for-linux-*.noarch.rpm` | `sudo zypper install --allow-unsigned-rpm ./line-for-linux-*.noarch.rpm` |
| Arch, Manjaro | `line-for-linux-*-any.pkg.tar.zst` | `sudo pacman -U ./line-for-linux-*-any.pkg.tar.zst` |
| Others / 其他 | `line-for-linux-*.tar.gz` | `sudo make install` |

Then open **LINE** from the application menu. / 接著從應用程式選單開啟 **LINE**。/ その後、アプリ一覧から **LINE** を開いてください。

README: [English](https://github.com/hongfu553/line-for-linux/blob/main/README.md) · [繁體中文](https://github.com/hongfu553/line-for-linux/blob/main/README.zh-TW.md) · [日本語](https://github.com/hongfu553/line-for-linux/blob/main/README.ja.md)

Unofficial project, not affiliated with LY Corporation. The packages contain neither LINE nor Wine.
