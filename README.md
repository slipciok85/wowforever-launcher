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

<p align="center"><a href="#po-polsku">🇵🇱 Po polsku</a></p>

---

## Features

- **Installs everything from scratch**: downloads [umu-launcher](https://github.com/Open-Wine-Components/umu-launcher) and [GE-Proton](https://github.com/GloriousEggroll/proton-ge-custom), creates its own prefix and installs Battle.net. It reuses a GE-Proton you already have (e.g. from ProtonUp-Qt).
- **One-click play**: the **WoW Forever** shortcut starts Battle.net in the background with your saved login and launches the game straight away (`--exec="launch WoWF"`).
- **Small launcher window** (kdialog on KDE, zenity on GNOME) with Play, Open Battle.net, AddOns folder, Close Battle.net & game, Log and Uninstall.
- **Steam Gaming Mode**: add the **WoW Forever** shortcut as a non-Steam game.
- **Your password stays with Blizzard**: the launcher never sees or stores your login data. You sign in once in the official Battle.net app and tick *Remember me*.
- Everything lives in `~/.local/share/wowforever-launcher`. No root, no `rpm-ostree`, no system changes. Works on immutable distros.

## Installation

Open **Konsole** (or any terminal) and run:

```bash
curl -fsSL https://raw.githubusercontent.com/slipciok85/wowforever-launcher/main/wowforever-launcher.sh -o /tmp/wowforever-launcher.sh
bash /tmp/wowforever-launcher.sh
```

The first run:

1. downloads umu-launcher and GE-Proton (~500 MB),
2. downloads the official Battle.net installer and runs it in the prefix,
3. adds **WoW Forever** and **WoW Forever Launcher** to your application menu.

Then in Battle.net:

1. Sign in and tick **Remember me**.
2. Pick **World of Warcraft → game version → WoW Forever**.
3. Click **Install** and wait for the download.

From now on start the game with the **WoW Forever** shortcut.

> The first launch can take a few minutes while Proton sets up the prefix and the Steam Runtime.

### Steam Gaming Mode

In Desktop Mode open Steam → **Games → Add a Non-Steam Game to My Library…** → tick **WoW Forever** → **Add Selected Programs**.

## Usage

| Command | What it does |
| --- | --- |
| `wowforever` | Launcher menu (runs the installation on first start) |
| `wowforever play` | Start WoW Forever right away |
| `wowforever bnet` | Open Battle.net (sign-in, updates, settings) |
| `wowforever addons` | Open the `Interface/AddOns` folder |
| `wowforever stop` | Close Battle.net and the game |
| `wowforever install` | Install / repair |
| `wowforever log` | Open the log file |
| `wowforever uninstall` | Remove the launcher, the prefix **and the game** |

## Where things are

| Path | Contents |
| --- | --- |
| `~/.local/bin/wowforever` | the launcher |
| `~/.local/share/wowforever-launcher/prefix` | Proton prefix (Battle.net + game) |
| `~/.local/share/wowforever-launcher/tools` | umu-launcher and GE-Proton |
| `~/.local/share/wowforever-launcher/launcher.log` | log |
| `~/.local/share/applications/wowforever-*.desktop` | menu shortcuts |

## Troubleshooting

- **Blank or frozen Battle.net window**: close it with `wowforever stop` and open it again with `wowforever bnet`. The first start is often the slow one.
- **"WoW Forever is not installed yet"**: install the game in Battle.net first (game version menu → WoW Forever).
- **Something else**: run `wowforever log` and attach the end of the log to an [issue](../../issues).

## Requirements

`bash`, `curl`, `tar`, `python3` and a Vulkan-capable GPU driver. All of these are included in Bazzite.
`kdialog` or `zenity` for the windows (optional; without them the launcher works in the terminal).

## Disclaimer

This is an unofficial fan project and is not affiliated with or endorsed by Blizzard Entertainment.
World of Warcraft, WoW and Battle.net are trademarks of Blizzard Entertainment, Inc.
The launcher only installs and starts the official Battle.net app. It does not modify the game client and never handles your account credentials.
You need your own active World of Warcraft subscription or Game Time.

## License

[MIT](LICENSE)

---

## Po polsku

**WoW Forever Launcher** uruchamia World of Warcraft: Forever jednym kliknięciem na Bazzite i innych dystrybucjach Linuksa. Sam instaluje Battle.net przez Proton i odpala grę bez przeklikiwania się przez okno Battle.net.

**Instalacja:** otwórz Konsole i wpisz:

```bash
curl -fsSL https://raw.githubusercontent.com/slipciok85/wowforever-launcher/main/wowforever-launcher.sh -o /tmp/wowforever-launcher.sh
bash /tmp/wowforever-launcher.sh
```

Potem w Battle.net zaloguj się raz (zaznacz „Zapamiętaj mnie”), wybierz World of Warcraft → menu wersji → WoW Forever i kliknij Zainstaluj. Od tej pory grę uruchamiasz skrótem **WoW Forever** z menu aplikacji. W trybie gry dodaj go w Steamie jako grę spoza Steam.

Launcher nigdy nie widzi ani nie zapisuje Twojego hasła. Logujesz się wyłącznie w oficjalnej aplikacji Battle.net.
