<p align="center">
  <img src="assets/icon.svg" width="128" alt="WoW Forever Launcher icon">
</p>

<h1 align="center">WoW Forever Launcher</h1>

<p align="center">
  One-click launcher for <b>World of Warcraft: Forever</b> on <b>Bazzite</b> and other Linux distributions.<br>
  Installs Battle.net from scratch with Proton and starts the game without the Battle.net window getting in the way.
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Linux%20%7C%20Bazzite-2b3a55">
  <img alt="Shell" src="https://img.shields.io/badge/made%20with-bash-e0a93a">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-8a5a12">
</p>

---

<p align="center">
  <img src="assets/screenshot.png" width="620" alt="WoW Forever Launcher window">
</p>

## Features

- **Battle.net-style launcher window**: A small, clean dark window with a big **Play** button and live status – no switches to fiddle with. Your Blizzard password is only ever entered in the real Battle.net window — the launcher never sees or stores it. Needs nothing but Python 3 (already on Bazzite); opens as an app window in your default browser when it is Chromium-based (Brave, Chrome, Chromium, Edge, Vivaldi, Opera…), otherwise in a normal browser window.
- **Your own background picture**: `wowforever background /path/to/image.jpg` (`wowforever background --remove` to go back). The picture stays on your computer; the launcher darkens it only where text sits, so everything stays readable.
- **Your own game logo**: By default the window shows the game's name. Point it at an image you own and it shows that instead — `wowforever logo /path/to/logo.png` (png, jpg, webp or svg). The launcher ships no game artwork; you supply your own.
- **Installs everything from scratch**: Downloads [umu-launcher](https://github.com/Open-Wine-Components/umu-launcher) and [GE-Proton](https://github.com/GloriousEggroll/proton-ge-custom), creates its own prefix and installs Battle.net. Any Proton already on your system is used first – GE-Proton, builds from ProtonPlus/ProtonUp-Qt, or Steam's own Proton (also on other drives) – so usually nothing has to be downloaded.
- **Reuses an existing Battle.net and game**: Already have Battle.net from Lutris, Steam, Bottles, Heroic or Faugus – also on another drive? The launcher finds it and asks whether to use it, so nothing is downloaded again. You can also pick the folder yourself: ⚙ Settings → *Use an existing Battle.net or game folder*, or `wowforever use /path/to/folder`.
- **One-click play**: The **WoW Forever** shortcut opens the launcher; **Play** (or *Play* in the shortcut's right-click menu) starts Battle.net in the background with your saved login and launches the game straight away (`--exec="launch WoWF"`).
- **Small launcher window** (kdialog on KDE, zenity on GNOME) with Play, Open Battle.net, AddOns folder, Close Battle.net & game, Log and Uninstall.
- **Steam Gaming Mode**: Add the **WoW Forever** shortcut as a non-Steam game. Started from Steam it skips the window and plays right away; the launcher stays attached while the game runs, so Steam shows the correct playing status.
- **Dedicated GPU, always**: Always on. On laptops and dual-GPU PCs, the game is launched on the discrete GPU automatically (via `cardwire` on Bazzite, `switcherooctl` on other distributions, or NVIDIA PRIME / `DRI_PRIME` as a fallback).
- **Battle.net out of the way**: Once the game has started, Battle.net closes itself (its own *When I launch a game → Exit Battle.net completely* setting, which also avoids crashes under Proton). Battle.net always starts hidden; its window only appears when you need to sign in. With a saved login, its "Logging in" and main windows are kept minimized while the game starts. If Battle.net closes or updates itself first, the launcher starts it again in the background; if it only opens the game page, the launcher starts the game client itself (it signs in through the running Battle.net). The launcher window closes itself once the game runs, and a spinning ring on the Play button shows when it is busy.
- **Gaming optimizations, always on**: NTSYNC when the kernel has it, Feral GameMode, a persistent shader cache, NVAPI (DLSS/Reflex) on NVIDIA, and the *performance* power profile held only while the game runs.
- **Self-updating**: `wowforever update` pulls the newest launcher straight from GitHub.
- **Your password stays with Blizzard**: The launcher never sees or stores your login data. You sign in once in the official Battle.net app and tick *Remember me*.
- Everything lives in `~/.local/share/wowforever-launcher`. No root, no `rpm-ostree`, no system changes. Works on immutable distros.

## Installation

Open **Terminal** and run:

```bash
curl -fsSL https://raw.githubusercontent.com/slipciok85/wowforever-launcher/main/wowforever-launcher.sh -o /tmp/wowforever-launcher.sh
bash /tmp/wowforever-launcher.sh
```

On the first run, the launcher:

1. Downloads umu-launcher and GE-Proton (~500 MB).
2. Downloads the official Battle.net installer and runs it in the prefix.
3. Adds **WoW Forever** to your application menu (one icon).

Then in Battle.net:

1. Sign in and tick **Remember me**.
2. Pick **World of Warcraft → game version → WoW Forever**.
3. Click **Install** and wait for the download.

From now on, open **WoW Forever** from the menu and press **Play**.

> The first launch can take a few minutes while Proton sets up the prefix and the Steam Runtime.

### Steam Gaming Mode

In Desktop Mode, open Steam → **Games → Add a Non-Steam Game to My Library…** → tick **WoW Forever** → **Add Selected Programs**.

## Usage

| Command | What it does |
| --- | --- |
| `wowforever` | Open the launcher window (runs the installation on first start) |
| `wowforever menu` | Simple KDE/terminal menu instead of the window |
| `wowforever use [folder]` | Use an existing Battle.net or WoW folder (also on another drive) |
| `wowforever background [img\|--remove]` | Your own background picture for the window |
| `wowforever logo <img>` | Show your own game logo in the window (png/jpg/webp/svg) |
| `wowforever play` | Start WoW Forever right away |
| `wowforever direct` | Start the game client directly while Battle.net runs (if Battle.net only opens the game page) |
| `wowforever bnet` | Open Battle.net (sign-in, updates, settings) |
| `wowforever addons` | Open the `Interface/AddOns` folder |
| `wowforever stop` | Close Battle.net and the game |
| `wowforever install` | Install / repair |
| `wowforever update` | Update the launcher from GitHub |
| `wowforever gpu` | Show the dedicated GPU the game runs on (always used) |
| `wowforever optimize` | Show the gaming optimizations (always on) |
| `wowforever log` | Open the log file |
| `wowforever uninstall` | Remove the launcher, the prefix **and the game** |

## Where things are

| Path | Contents |
| --- | --- |
| `~/.local/bin/wowforever` | The launcher |
| `~/.local/share/wowforever-launcher/prefix` | Proton prefix (Battle.net + game) |
| `~/.local/share/wowforever-launcher/tools` | umu-launcher and GE-Proton |
| `~/.local/share/wowforever-launcher/launcher.log` | Log file |
| `~/.local/share/applications/wowforever-*.desktop` | Menu shortcuts |

## Troubleshooting

- **Blank or frozen Battle.net window**: Close it with `wowforever stop` and open it again with `wowforever bnet`. The first start is often the slow one.
- **"WoW Forever is not installed yet"**: Install the game in Battle.net first (game version menu → WoW Forever).
- **Something else**: Run `wowforever log` and attach the end of the log to an [issue](../../issues).

## Requirements

- Required: `bash`, `curl`, `tar`, `python3` and a Vulkan-capable GPU driver. All of these are included in Bazzite.
- Optional: `kdialog` or `zenity` for the windows. Without them, the launcher works in the terminal.

## Disclaimer

This is an unofficial fan project and is not affiliated with or endorsed by Blizzard Entertainment.
World of Warcraft, WoW and Battle.net are trademarks of Blizzard Entertainment, Inc.
The launcher only installs and starts the official Battle.net app. It does not modify the game client and never handles your account credentials.
You need your own active World of Warcraft subscription or Game Time.

## License

[MIT](LICENSE)

