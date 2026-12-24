<div align="center">

# line-for-linux

**Run the Windows version of LINE on Linux like a native app**

  <img src="https://img.shields.io/badge/Platform-Linux%20x86__64-06C755?style=flat-square&logo=linux&logoColor=white" alt="Linux x86_64">
  <img src="https://img.shields.io/badge/Wine-11.23-8B1A1A?style=flat-square&logo=wine&logoColor=white" alt="Wine 11.23">
  <img src="https://img.shields.io/badge/Packages-deb%20%7C%20rpm%20%7C%20Arch-4493F8?style=flat-square" alt="deb, rpm, Arch">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--or--later-A371F7?style=flat-square" alt="GPL-3.0-or-later"></a>

**English** · [繁體中文](README.zh-TW.md) · [日本語](README.ja.md)

[Download](https://github.com/hongfu553/line-for-linux/releases/latest) · [Install](#install) · [Troubleshooting](#troubleshooting) · [Release notes](https://github.com/hongfu553/line-for-linux/releases)

</div>

✅ **One package, one question** — Wine and LINE are downloaded and installed silently in 1–3 minutes  
✅ **Self-contained** — everything lives in your home directory; your system Wine and Bottles are not touched  
✅ **Feels native** — menu and dock icon, native tray icon and menu, Chinese/Japanese fonts, fcitx5 / ibus input  
✅ **LINE problems under Wine fixed** — signature errors, chat photos that do not open, leftover window shadows  
✅ **Your file manager** — "Open folder" opens the real one, not Wine's  
✅ **Built-in check-up** — `line-for-linux doctor` finds problems and suggests fixes

> [!NOTE]
> This is an unofficial project, not affiliated with or endorsed by LY Corporation. The packages contain neither LINE nor Wine; both are downloaded from their official sources when you first run it. LINE is subject to its own [terms of use](https://terms.line.me/line_terms?lang=en).

## Install

Requires a 64-bit PC (x86_64). Download the file for your distribution from [Releases](https://github.com/hongfu553/line-for-linux/releases/latest).

| Distribution | Command |
|---|---|
| Ubuntu, Debian, Mint | `sudo apt install ./line-for-linux_*_all.deb` |
| Fedora | `sudo dnf install ./line-for-linux-*.noarch.rpm` |
| openSUSE | `sudo zypper install --allow-unsigned-rpm ./line-for-linux-*.noarch.rpm` |
| Arch, Manjaro | `sudo pacman -U ./line-for-linux-*-any.pkg.tar.zst` |
| Others | Extract `line-for-linux-*.tar.gz`, then `sudo make install` |

Then open **LINE** from the application menu, or run `line-for-linux`. The first start asks you to accept LINE's terms and installs everything by itself.

On GNOME, enable the AppIndicator extension to see the tray icon (Ubuntu already has it).

## Contents

| Topic | Description |
|---|---|
| **[Usage](#usage)** | All commands, updating and uninstalling |
| **[Known limitations](#known-limitations)** | What does not work yet |
| **[Troubleshooting](#troubleshooting)** | Common problems and solutions |
| **[How it works](#how-it-works)** | What the fixes do |
| **[Development](#development)** | Building and testing the packages |

## Usage

| Command | What it does |
|---|---|
| `line-for-linux` | Start LINE (installs or updates first if needed) |
| `line-for-linux install --accept-terms` | Install without any question |
| `line-for-linux install --lang ja_JP.UTF-8` | Choose another language for a new installation (default: your system language). Later, change it in LINE's settings |
| `line-for-linux backup [DIR]` | Back up LINE's data (quit LINE first) |
| `line-for-linux doctor` | Check the installation and suggest fixes; changes nothing. `--issue` prints a summary for a GitHub issue |
| `line-for-linux quit` | Quit LINE completely; closing the window only hides it in the tray |
| `line-for-linux uninstall` | Remove LINE for the current user; asks before deleting chats |
| `line-for-linux help` | Show all commands |

`line-wine` is an alias of the same command.

### Updating

Install the newer package, quit LINE completely and start it again. Your login and chats are kept.

### Uninstalling

Removing the package (`apt remove`, `dnf remove`, `pacman -R`, …) **never deletes your data**. LINE, your login and your chats stay in `~/.local/share/line-wine/`, and work again after you reinstall the package.

To delete everything, run this **before** you remove the package:

```bash
line-for-linux uninstall
```

This is the only command that deletes chat data, only for the current user, and it asks first. Backups in `~/.local/share/line-wine-backups/` are kept. If the package is already gone, delete `~/.local/share/line-wine/` yourself.

> [!IMPORTANT]
> **Changed in 1.2.0:** up to 1.1.1, removing the package deleted LINE and its chats for every user. If you still have an older version, update to 1.2.0 before you remove it.

## Known limitations

- LINE's built-in screenshot tool does not work on Wayland. Use the system screenshot and paste or drag the picture into the chat.
- "Send files" uses Wine's own file dialog. Downloads, Documents, Pictures and Desktop are linked to your real folders.
- "Use Windows notifications" in LINE has no effect on the desktop's notification center; keep LINE's own pop-ups.
- Voice and video calls are not tested.
- With fractional scaling (125 %, 150 %) LINE may look blurry. Enabling `xwayland-native-scaling` in GNOME 47+ helps; LINE then follows your scaling.
- Emoji typed as text are shown in black and white, because colour emoji fonts crash LINE.

## Troubleshooting

| Problem | Try this |
|---|---|
| **Anything** | Run `line-for-linux doctor` first |
| Installation failed | See `~/.local/share/line-wine/install.log` (details are in Chinese), then run `line-for-linux install` again; finished steps are skipped |
| Chinese or Japanese shows as boxes | Install Noto Sans CJK, then `line-for-linux install` |
| `NO_SIGNATURE` or `UNTRUSTED_SIGNER` | Run `line-for-linux quit`, then `line-for-linux sign --force` |
| Clicking the icon does nothing | Run `line-for-linux` in a terminal and read the message |
| Window cannot be resized | Click the LINE window first, then drag just outside its edge |

Restore a backup (quit LINE first):

```bash
mv ~/.local/share/line-wine/prefix ~/.local/share/line-wine/prefix.old
tar -I zstd -xf line-prefix-*.tar.zst -C ~/.local/share/line-wine
```

## How it works

Everything is in `~/.local/share/line-wine/`: a [Kron4ek Wine build](https://github.com/Kron4ek/Wine-Builds) (checked against its SHA-256 list), a dedicated Wine prefix, and small helper scripts.

- **Signature check**: LINE refuses to start when Windows system DLLs are unsigned, and Wine's are. `sign-dlls.sh` creates a self-signed certificate on your computer and signs the DLLs *inside this prefix only*. LINE looks at the signer's name, so the certificate says "Microsoft Windows"; it is **not** a Microsoft certificate, is never added to any trust store, and its key never leaves your computer. The method comes from [maker181/LineMessenger_Wine](https://github.com/maker181/LineMessenger_Wine).
- **Window shadows**: LINE draws its shadow with eight thin windows that stay above other apps under XWayland. They are also the resize handles, so `hide-shadow.py` hides them only while LINE is not focused. How it recognises these windows is also based on [maker181/LineMessenger_Wine](https://github.com/maker181/LineMessenger_Wine).
- **Native tray icon**: `tray.py` registers an icon with the desktop (StatusNotifierItem) and draws LINE's menu there. `psapi.dll` tells it about unread messages and passes the chosen entry to LINE. If the desktop does not support it, Wine's icon is used; `LINE_NATIVE_TRAY=0` forces that.
- **Wine's tray icon**: after the desktop's tray disappears and returns (screen lock, sleep), Wine drops every click on the icon. The same `psapi.dll` notices this and registers the icon again.
- **Chat photos**: LINE 26.7 checks that its photo viewer is really its own program, with a query Wine does not support yet ([Wine bug 61040](https://bugs.winehq.org/show_bug.cgi?id=61040)). A small `psapi.dll` in this prefix answers it; its source is in [`psapi/`](psapi/psapi.c).
- **Open folder**: LINE runs `explorer /select,…`; a small script takes its place and opens your file manager.
- **GNOME file dialogs** (experimental): `line-for-linux build-portal` compiles Wine with an unmerged patch. It is not tested with LINE.

## Development

```bash
make deb                 # or: make dist rpm-spec arch-pkgbuild
make check
psapi/build.sh           # only after changing psapi/psapi.c (uses Docker)
tests/docker-test.sh     # full install test on every supported distribution
```

Pushing a `v*` tag builds all packages on GitHub Actions and publishes a release.

## Project Activity

![Project activity in the last 30 days](docs/activity.svg)

## Support

- 🐛 **Problems**: run `line-for-linux doctor --issue` and paste the result into a [new issue](https://github.com/hongfu553/line-for-linux/issues/new)
- 💡 **Ideas**: [open an issue](https://github.com/hongfu553/line-for-linux/issues)
- 🤝 **Contributing**: see [Development](#development); pull requests are welcome

## License

Copyright (C) 2026 hongfu553. Licensed under the [GNU General Public License, version 3](LICENSE) or (at your option) any later version (`GPL-3.0-or-later`).
