<div align="center">

# line-for-linux

**Windows 版 LINE を Linux でネイティブアプリのように**

  <img src="https://img.shields.io/badge/Platform-Linux%20x86__64-06C755?style=flat-square&logo=linux&logoColor=white" alt="Linux x86_64">
  <img src="https://img.shields.io/badge/Wine-11.23-8B1A1A?style=flat-square&logo=wine&logoColor=white" alt="Wine 11.23">
  <img src="https://img.shields.io/badge/Packages-deb%20%7C%20rpm%20%7C%20Arch-4493F8?style=flat-square" alt="deb, rpm, Arch">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--or--later-A371F7?style=flat-square" alt="GPL-3.0-or-later"></a>

[English](README.md) · [繁體中文](README.zh-TW.md) · **日本語**

[ダウンロード](https://github.com/hongfu553/line-for-linux/releases/latest) · [インストール](#インストール) · [トラブルシューティング](#トラブルシューティング) · [リリースノート](https://github.com/hongfu553/line-for-linux/releases)

</div>

✅ **パッケージ 1 つ、確認は 1 回だけ**：Wine と LINE を自動でダウンロードし、1～3 分でインストール  
✅ **独立した環境**：すべてホームディレクトリ内に置かれ、システムの Wine には影響しません。Bottles も不要です  
✅ **自然な使い心地**：メニューとドックのアイコン、標準のトレイアイコンとメニュー、日本語フォント、fcitx5 / ibus での入力  
✅ **Wine 上の LINE の問題を修正**：署名エラー、トークの画像が開かない、ウィンドウの影の残り  
✅ **普段のファイルマネージャーを使用**：「フォルダを開く」で Wine の画面は出ません  
✅ **診断機能つき**：`line-for-linux doctor` が問題を見つけて対処法を表示

> [!NOTE]
> 本プロジェクトは非公式であり、LINEヤフー株式会社とは関係なく、承認も受けていません。パッケージに LINE と Wine は含まれず、初回起動時にそれぞれの公式配布元からダウンロードします。LINE の利用には[利用規約](https://terms.line.me/line_terms?lang=ja)が適用されます。

## インストール

64 ビット PC（x86_64）が必要です。[Releases](https://github.com/hongfu553/line-for-linux/releases/latest) からお使いのディストリビューション用のファイルをダウンロードしてください。

| ディストリビューション | コマンド |
|---|---|
| Ubuntu、Debian、Mint | `sudo apt install ./line-for-linux_*_all.deb` |
| Fedora | `sudo dnf install ./line-for-linux-*.noarch.rpm` |
| openSUSE | `sudo zypper install --allow-unsigned-rpm ./line-for-linux-*.noarch.rpm` |
| Arch、Manjaro | `sudo pacman -U ./line-for-linux-*-any.pkg.tar.zst` |
| その他 | `line-for-linux-*.tar.gz` を展開して `sudo make install` |

その後、アプリ一覧から **LINE** を開くか、`line-for-linux` を実行します。初回は LINE の利用規約への同意を確認したあと、自動でインストールが完了します。

GNOME でトレイアイコンを表示するには AppIndicator 拡張機能を有効にしてください（Ubuntu は標準で有効です）。

## 目次

| 項目 | 内容 |
|---|---|
| **[使い方](#使い方)** | コマンド一覧、更新、削除 |
| **[既知の制限](#既知の制限)** | まだできないこと |
| **[トラブルシューティング](#トラブルシューティング)** | よくある問題と対処法 |
| **[仕組み](#仕組み)** | 各修正のしくみ |
| **[開発](#開発)** | パッケージの作成とテスト |

## 使い方

| コマンド | 内容 |
|---|---|
| `line-for-linux` | LINE を起動（必要なら先にインストールや更新を行う） |
| `line-for-linux install --accept-terms` | 確認なしでインストール |
| `line-for-linux install --lang ja_JP.UTF-8` | 新規インストール時の表示言語を指定（既定はシステムの言語）。以降は LINE の設定で変更 |
| `line-for-linux backup [フォルダ]` | LINE のデータをバックアップ（先に LINE を終了してください） |
| `line-for-linux doctor` | 状態を診断して対処法を表示（何も変更しません）。`--issue` で GitHub issue 用の要約だけを出力 |
| `line-for-linux quit` | LINE を完全に終了（ウィンドウを閉じてもトレイで動作を続けます） |
| `line-for-linux uninstall` | 現在のユーザーの LINE を削除（トークの削除前に確認） |
| `line-for-linux help` | すべてのコマンドを表示 |

`line-wine` は同じコマンドの別名です。

### 更新

新しいパッケージをインストールし、LINE を完全に終了してから起動し直してください。ログイン状態とトークは残ります。

### アンインストール

パッケージを削除しても（`apt remove`、`dnf remove`、`pacman -R` など）、**データは削除されません**。LINE、ログイン状態、トークは `~/.local/share/line-wine/` に残り、パッケージを入れ直せばそのまま使えます。

すべて削除するには、パッケージを削除する**前に**次を実行してください。

```bash
line-for-linux uninstall
```

トークデータを削除するコマンドはこれだけです。対象は現在のユーザーのみで、削除前に確認があります。`~/.local/share/line-wine-backups/` のバックアップは残ります。すでにパッケージを削除した場合は、`~/.local/share/line-wine/` を手動で削除してください。

> [!IMPORTANT]
> **1.2.0 での動作変更**：1.1.1 までは、パッケージを削除すると全ユーザーの LINE とトークも削除されました。古いバージョンをお使いの場合は、1.2.0 に更新してから削除してください。

## 既知の制限

- LINE 内蔵のスクリーンショット機能は Wayland では動作しません。システムのスクリーンショットを使い、画像をトークに貼り付けるかドラッグしてください。
- ファイル送信では Wine のファイル選択画面が表示されます。ダウンロード、ドキュメント、ピクチャ、デスクトップは実際のフォルダにつながっています。
- LINE の「Windows の通知を使用」はデスクトップの通知センターには届きません。LINE 独自のポップアップ通知をお使いください。
- 音声通話とビデオ通話は未検証です。
- 125 % や 150 % などの分数スケーリングでは、表示がぼやけることがあります。GNOME 47 以降では `xwayland-native-scaling` を有効にすると改善し、LINE はデスクトップの倍率に自動で合わせます。
- 文字として入力した絵文字は白黒で表示されます。カラー絵文字フォントは LINE を異常終了させるためです。

## トラブルシューティング

| 症状 | 対処 |
|---|---|
| **すべての問題** | まず `line-for-linux doctor` を実行 |
| インストールに失敗する | `~/.local/share/line-wine/install.log`（詳細は中国語）を確認し、`line-for-linux install` を再実行（完了済みの手順は省略されます） |
| 日本語が四角で表示される | Noto Sans CJK をインストールしてから `line-for-linux install` を実行 |
| `NO_SIGNATURE` や `UNTRUSTED_SIGNER` と表示される | LINE を終了し、`line-for-linux sign --force` を実行 |
| アイコンをクリックしても起動しない | 端末で `line-for-linux` を実行し、メッセージを確認 |
| ウィンドウの大きさを変えられない | LINE のウィンドウを一度クリックし、端のすぐ外側をドラッグ |

バックアップからの復元（先に LINE を終了してください）：

```bash
mv ~/.local/share/line-wine/prefix ~/.local/share/line-wine/prefix.old
tar -I zstd -xf line-prefix-*.tar.zst -C ~/.local/share/line-wine
```

## 仕組み

すべて `~/.local/share/line-wine/` に置かれます。中身は [Kron4ek 版 Wine](https://github.com/Kron4ek/Wine-Builds)（SHA-256 を照合）、LINE 専用の Wine prefix、そして小さな補助スクリプトです。

- **署名チェック**：LINE は Windows のシステム DLL に署名がないと起動しませんが、Wine の DLL には署名がありません。`sign-dlls.sh` はお使いのコンピューター上で自己署名証明書を作り、**この prefix の中の DLL だけ**に署名します。LINE は署名者の名前を見るため、証明書の名義は「Microsoft Windows」です。これは Microsoft の証明書では**なく**、信頼済みの証明書として登録されることも、秘密鍵が外部に送られることもありません。この方法は [maker181/LineMessenger_Wine](https://github.com/maker181/LineMessenger_Wine) を参考にしています。
- **ウィンドウの影**：LINE は 8 個の細いウィンドウで影を描いており、XWayland では他のアプリの上に残ってしまいます。これらはサイズ変更のつまみも兼ねているため、`hide-shadow.py` は LINE が非アクティブのときだけ隠します。これらのウィンドウの判別条件も [maker181/LineMessenger_Wine](https://github.com/maker181/LineMessenger_Wine) を参考にしています。
- **デスクトップ標準のトレイアイコン**：`tray.py` がアイコンをデスクトップに登録し（StatusNotifierItem）、LINE のメニューもデスクトップが描画します。`psapi.dll` は未読の有無を伝え、選ばれた項目を LINE に渡します。未対応のデスクトップでは Wine のアイコンを使います。`LINE_NATIVE_TRAY=0` を設定すると常にそうなります。
- **Wine のトレイアイコン**：画面ロックやスリープでデスクトップのトレイが一度消えて戻ると、Wine はアイコンへのクリックをすべて無視します。同じ `psapi.dll` がこれを検出し、アイコンを登録し直します。
- **トークの画像**：LINE 26.7 は画像ビューアーが本物の自社プログラムかを確認しますが、Wine はまだその問い合わせに対応していません（[Wine bug 61040](https://bugs.winehq.org/show_bug.cgi?id=61040)）。この prefix に置いた小さな `psapi.dll` が代わりに応答します。ソースは [`psapi/`](psapi/psapi.c) にあります。
- **フォルダを開く**：LINE が実行する `explorer /select,…` を小さなスクリプトが受け取り、普段のファイルマネージャーで開きます。
- **GNOME のファイル選択画面**（実験的）：`line-for-linux build-portal` で、未統合のパッチを当てた Wine をビルドできます。LINE との組み合わせは未検証です。

## 開発

```bash
make deb                 # または make dist rpm-spec arch-pkgbuild
make check
psapi/build.sh           # psapi/psapi.c を変更したときだけ必要（Docker を使用）
tests/docker-test.sh     # 対応する全ディストリビューションでインストールを検証
```

`v*` タグを push すると、GitHub Actions が全パッケージをビルドしてリリースを公開します。

## プロジェクトの活動

![過去 30 日間の活動](docs/activity.ja.svg)

## サポート

- 🐛 **不具合の報告**：`line-for-linux doctor --issue` の結果を[新しい issue](https://github.com/hongfu553/line-for-linux/issues/new) に貼り付けてください
- 💡 **要望**：[issue を作成](https://github.com/hongfu553/line-for-linux/issues)
- 🤝 **開発への参加**：[開発](#開発)をご覧ください。PR を歓迎します

## ライセンス

Copyright (C) 2026 hongfu553. [GNU General Public License バージョン 3](LICENSE)、または（任意で）それ以降のバージョンの下で利用できます（`GPL-3.0-or-later`）。
