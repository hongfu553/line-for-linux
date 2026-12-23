Run the Windows version of LINE on Linux like a native app. / 在 Linux 上像原生程式一樣使用 Windows 版 LINE。/ Windows 版 LINE を Linux でネイティブアプリのように。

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
