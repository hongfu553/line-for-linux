<div align="center">

# line-for-linux

**在 Linux 上像原生程式一樣使用 Windows 版 LINE**

  <img src="https://img.shields.io/badge/Platform-Linux%20x86__64-06C755?style=flat-square&logo=linux&logoColor=white" alt="Linux x86_64">
  <img src="https://img.shields.io/badge/Wine-11.23-8B1A1A?style=flat-square&logo=wine&logoColor=white" alt="Wine 11.23">
  <img src="https://img.shields.io/badge/Packages-deb%20%7C%20rpm%20%7C%20Arch-4493F8?style=flat-square" alt="deb, rpm, Arch">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--or--later-A371F7?style=flat-square" alt="GPL-3.0-or-later"></a>

[English](README.md) · **繁體中文** · [日本語](README.ja.md)

[下載](https://github.com/hongfu553/line-for-linux/releases/latest) · [安裝](#安裝) · [疑難排解](#疑難排解) · [版本說明](https://github.com/hongfu553/line-for-linux/releases)

</div>

✅ **一個套件、一次確認**：自動下載 Wine 和 LINE，1～3 分鐘靜默裝完  
✅ **自給自足**：所有東西都在你的家目錄，不影響系統的 Wine，也不需要 Bottles  
✅ **像原生程式**：選單與工作列圖示、原生的系統匣圖示與選單、中文字型、fcitx5 和 ibus 輸入法  
✅ **修正 LINE 在 Wine 下的問題**：簽章檢查錯誤、聊天圖片打不開、視窗陰影殘留  
✅ **使用系統的檔案管理員**：「Open folder」不會跳出 Wine 自己的視窗  
✅ **內建健康檢查**：`line-for-linux doctor` 找出問題並建議修正方式

> [!NOTE]
> 這是非官方專案，與 LY Corporation 無關，也未獲其認可。套件本身不含 LINE 和 Wine，兩者都在第一次執行時從官方來源下載。使用 LINE 須遵守其[服務條款](https://terms.line.me/line_terms?lang=zh-Hant)。

## 安裝

需要 64 位元電腦（x86_64）。到 [Releases](https://github.com/hongfu553/line-for-linux/releases/latest) 下載你的發行版適用的檔案。

| 發行版 | 指令 |
|---|---|
| Ubuntu、Debian、Mint | `sudo apt install ./line-for-linux_*_all.deb` |
| Fedora | `sudo dnf install ./line-for-linux-*.noarch.rpm` |
| openSUSE | `sudo zypper install --allow-unsigned-rpm ./line-for-linux-*.noarch.rpm` |
| Arch、Manjaro | `sudo pacman -U ./line-for-linux-*-any.pkg.tar.zst` |
| 其他 | 解開 `line-for-linux-*.tar.gz`，再執行 `sudo make install` |

接著從應用程式選單開啟 **LINE**，或執行 `line-for-linux`。第一次啟動會請你同意 LINE 的服務條款，之後自動裝好。

GNOME 需要啟用 AppIndicator 擴充才看得到系統匣圖示（Ubuntu 已內建）。

## 目錄

| 主題 | 說明 |
|---|---|
| **[使用](#使用)** | 所有指令、更新與移除 |
| **[已知限制](#已知限制)** | 目前還做不到的事 |
| **[疑難排解](#疑難排解)** | 常見問題與解法 |
| **[運作原理](#運作原理)** | 各項修正的做法 |
| **[開發](#開發)** | 建置與測試套件 |

## 使用

| 指令 | 作用 |
|---|---|
| `line-for-linux` | 啟動 LINE（需要時會先安裝或更新） |
| `line-for-linux install --accept-terms` | 安裝，全程不詢問 |
| `line-for-linux install --lang zh_TW.UTF-8` | 全新安裝時指定語言（預設跟隨系統語言）；之後請在 LINE 的設定裡更改 |
| `line-for-linux backup [資料夾]` | 備份 LINE 的資料（請先完全結束 LINE） |
| `line-for-linux doctor` | 檢查安裝狀態並建議修正方式，不修改任何東西；加上 `--issue` 只輸出可貼到 GitHub issue 的摘要 |
| `line-for-linux quit` | 完全結束 LINE；關掉視窗只會縮到系統匣 |
| `line-for-linux uninstall` | 移除目前使用者的 LINE，刪除聊天資料前會再確認 |
| `line-for-linux help` | 顯示所有指令 |

`line-wine` 是同一個指令的別名。

### 更新

安裝新版套件，完全結束 LINE 再重新開啟即可。登入狀態和聊天紀錄都會保留。

### 移除

移除套件（`apt remove`、`dnf remove`、`pacman -R` 等）**不會刪除你的資料**。LINE、登入狀態和聊天紀錄都留在 `~/.local/share/line-wine/`，重新安裝套件就能繼續使用。

要完全刪除，請在移除套件**之前**執行：

```bash
line-for-linux uninstall
```

這是唯一會刪除聊天資料的指令，只影響目前的使用者，而且刪除前會再確認。`~/.local/share/line-wine-backups/` 裡的備份會保留。如果套件已經移除，請自行刪除 `~/.local/share/line-wine/`。

> [!IMPORTANT]
> **1.2.0 的行為變更**：1.1.1 以前的版本在移除套件時，會刪除所有使用者的 LINE 和聊天資料。如果你還在用舊版，請先更新到 1.2.0 再移除。

## 已知限制

- LINE 內建的截圖功能在 Wayland 下無法使用。請改用系統截圖，再貼上或拖進聊天視窗。
- 「傳送檔案」用的是 Wine 的檔案對話框。下載、文件、圖片、桌面都已連到你真正的資料夾。
- LINE 的「使用 Windows 通知」不會接到桌面的通知中心，請維持使用 LINE 自己的彈出通知。
- 語音和視訊通話沒有測試過。
- 使用分數縮放（125%、150%）時 LINE 可能會模糊。GNOME 47 以上可以啟用 `xwayland-native-scaling`，LINE 會自動跟隨桌面的縮放。
- 以文字輸入的 emoji 是黑白的，因為彩色 emoji 字型會讓 LINE 閃退。

## 疑難排解

| 狀況 | 處理方式 |
|---|---|
| **任何問題** | 先執行 `line-for-linux doctor` |
| 安裝失敗 | 看 `~/.local/share/line-wine/install.log`，再執行一次 `line-for-linux install`，已完成的步驟會跳過 |
| 中文顯示成方塊 | 安裝 Noto Sans CJK 字型，再執行 `line-for-linux install` |
| 出現 `NO_SIGNATURE` 或 `UNTRUSTED_SIGNER` | 結束 LINE，執行 `line-for-linux sign --force` |
| 點圖示沒反應 | 在終端機執行 `line-for-linux` 看訊息 |
| 視窗無法縮放 | 先點一下 LINE 視窗，再從邊緣外側一點點的地方拖曳 |

還原備份（請先完全結束 LINE）：

```bash
mv ~/.local/share/line-wine/prefix ~/.local/share/line-wine/prefix.old
tar -I zstd -xf line-prefix-*.tar.zst -C ~/.local/share/line-wine
```

## 運作原理

所有東西都在 `~/.local/share/line-wine/`：[Kron4ek 的 Wine](https://github.com/Kron4ek/Wine-Builds)（會核對 SHA-256）、LINE 專用的 Wine prefix，以及幾個小腳本。

- **簽章檢查**：Windows 系統 DLL 沒有簽章時 LINE 會拒絕啟動，而 Wine 的 DLL 就沒有。`sign-dlls.sh` 會在你的電腦上產生一張自簽憑證，**只簽署這個 prefix 裡**的 DLL。LINE 會看簽署者的名稱，所以憑證上寫的是「Microsoft Windows」；它**不是** Microsoft 的憑證，不會加入任何信任清單，私鑰也不會離開你的電腦。做法來自 [maker181/LineMessenger_Wine](https://github.com/maker181/LineMessenger_Wine)。
- **視窗陰影**：LINE 用八個細視窗畫陰影，在 XWayland 下會蓋在其他程式上面。它們同時也是縮放視窗的把手，所以 `hide-shadow.py` 只在 LINE 不是使用中視窗時隱藏它們。辨識這些視窗的條件同樣參考自 [maker181/LineMessenger_Wine](https://github.com/maker181/LineMessenger_Wine)。
- **原生的系統匣圖示**：`tray.py` 向桌面註冊圖示（StatusNotifierItem），並由桌面繪製 LINE 的選單。`psapi.dll` 負責回報未讀狀態，並把選到的項目交給 LINE。桌面不支援時會使用 Wine 的圖示；設定 `LINE_NATIVE_TRAY=0` 可以強制這樣做。
- **Wine 的系統匣圖示**：桌面的系統匣消失再出現後（鎖定螢幕、睡眠），Wine 會丟掉圖示上的所有點擊。同一個 `psapi.dll` 會發現並重新註冊圖示。
- **聊天圖片**：LINE 26.7 會確認圖片檢視器真的是自己的程式，但 Wine 還不支援這項查詢（[Wine bug 61040](https://bugs.winehq.org/show_bug.cgi?id=61040)）。這個 prefix 裡有一個小型的 `psapi.dll` 負責回答，原始碼在 [`psapi/`](psapi/psapi.c)。
- **Open folder**：LINE 會執行 `explorer /select,…`，由一個小腳本接手，改用你的檔案管理員開啟。
- **GNOME 原生檔案對話框**（實驗性）：`line-for-linux build-portal` 會編譯一份加上未合併補丁的 Wine，還沒有搭配 LINE 測試過。

## 開發

```bash
make deb                 # 或 make dist rpm-spec arch-pkgbuild
make check
psapi/build.sh           # 修改 psapi/psapi.c 之後才需要（使用 Docker）
tests/docker-test.sh     # 在每個支援的發行版上完整測試安裝
```

推送 `v*` 標籤後，GitHub Actions 會自動建置所有套件並發布 Release。

## 專案活動

![最近 30 天的專案活動](docs/activity.zh-TW.svg)

## 支援

- 🐛 **回報問題**：執行 `line-for-linux doctor --issue`，把結果貼到[新的 issue](https://github.com/hongfu553/line-for-linux/issues/new)
- 💡 **功能建議**：[開一個 issue](https://github.com/hongfu553/line-for-linux/issues)
- 🤝 **參與開發**：請看[開發](#開發)，歡迎送 PR

## 授權

Copyright (C) 2026 hongfu553。採用 [GNU 通用公共授權條款第 3 版](LICENSE)或（由你選擇）任何更新版本（`GPL-3.0-or-later`）。
