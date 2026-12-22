Run the Windows version of LINE on Linux like a native app. / 在 Linux 上像原生程式一樣使用 Windows 版 LINE。/ Windows 版 LINE を Linux でネイティブアプリのように。

| Distribution / 發行版 | File / 檔案 | Install / 安裝 |
|---|---|---|
| Ubuntu, Debian, Mint | `line-for-linux_*_all.deb` | `sudo apt install ./line-for-linux_*_all.deb` |
| Fedora | `line-for-linux-*.noarch.rpm` | `sudo dnf install ./line-for-linux-*.noarch.rpm` |
| openSUSE | `line-for-linux-*.noarch.rpm` | `sudo zypper install --allow-unsigned-rpm ./line-for-linux-*.noarch.rpm` |
| Arch, Manjaro | `line-for-linux-*-any.pkg.tar.zst` | `sudo pacman -U ./line-for-linux-*-any.pkg.tar.zst` |
| Others / 其他 | `line-for-linux-*.tar.gz` | `sudo make install` |

Then open **LINE** from the application menu. / 接著從應用程式選單開啟 **LINE**。/ その後、アプリ一覧から **LINE** を開いてください。

⚠️ Removing the package deletes LINE and its local chat data; back up first with `line-for-linux backup`. / 移除套件會刪除 LINE 和本機聊天資料，請先執行 `line-for-linux backup`。/ パッケージを削除すると LINE と端末内のトークデータも消えます。先に `line-for-linux backup` を実行してください。

README: [English](https://github.com/hongfu553/line-for-linux/blob/main/README.md) · [繁體中文](https://github.com/hongfu553/line-for-linux/blob/main/README.zh-TW.md) · [日本語](https://github.com/hongfu553/line-for-linux/blob/main/README.ja.md)

Unofficial project, not affiliated with LY Corporation. The packages contain neither LINE nor Wine.
