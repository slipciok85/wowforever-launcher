#!/usr/bin/env bash
# =============================================================================
#  WoW Forever Launcher for Bazzite (and other Linux distributions)
#  Installs Battle.net from scratch in its own Proton prefix (umu-launcher +
#  GE-Proton) and launches World of Warcraft: Forever with one click.
#
#  Usage:
#     bash wowforever-launcher.sh            first run = installation
#     wowforever                             launcher menu
#     wowforever play                        launch the game immediately
#     wowforever bnet | addons | stop | log | uninstall | help
# =============================================================================
set -uo pipefail

APP="WoW Forever Launcher"
VERSION="1.0.0"
PRODUCT_CODE="WoWF"                       # Battle.net code for WoW Forever

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BASE="$DATA/wowforever-launcher"
PREFIX="$BASE/prefix"
TOOLS="$BASE/tools"
CACHE="$BASE/cache"
CONF="$BASE/launcher.conf"
LOG="$BASE/launcher.log"
BIN="$HOME/.local/bin/wowforever"
APPS="$DATA/applications"
ICON_DIR="$DATA/icons/hicolor/scalable/apps"
ICON="$ICON_DIR/wowforever-launcher.svg"

BNET_WIN_DIR='C:\Program Files (x86)\Battle.net'
BNET_EXE="$PREFIX/drive_c/Program Files (x86)/Battle.net/Battle.net.exe"
WOW_ROOT="$PREFIX/drive_c/Program Files (x86)/World of Warcraft"
BNET_SETUP_URL="https://www.battle.net/download/getInstallerForGame?os=win&locale=plPL&version=LIVE&gameProgram=BATTLENET_APP"

UMU=""
PROTON=""

# ----------------------------------------------------------------------------
#  Window / message helpers (KDE: kdialog, GNOME: zenity, otherwise terminal)
# ----------------------------------------------------------------------------
has_gui() { [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; }
has()     { command -v "$1" >/dev/null 2>&1; }

say()  { printf '\e[1;33m»\e[0m %s\n' "$*"; }
log()  { mkdir -p "$BASE"; printf '[%(%F %T)T] %s\n' -1 "$*" >>"$LOG"; }

info() {
    echo "$1"
    if has_gui; then
        if   has kdialog; then kdialog --title "$APP" --msgbox "$1" 2>/dev/null
        elif has zenity;  then zenity --info --title="$APP" --width=420 --text="$1" 2>/dev/null
        fi
    fi
}

fail() {
    echo "BŁĄD: $1" >&2
    log "ERROR: $1"
    local msg="$1"$'\n\n'"Szczegóły w logu: $LOG"
    if has_gui; then
        if   has kdialog;     then kdialog --title "$APP" --error "$msg" 2>/dev/null
        elif has zenity;      then zenity --error --title="$APP" --width=420 --text="$msg" 2>/dev/null
        elif has notify-send; then notify-send -a "$APP" "$APP" "$1"
        fi
    fi
    exit 1
}

ask() {   # ask "question" -> 0 = yes
    if has_gui && has kdialog; then kdialog --title "$APP" --yesno "$1" 2>/dev/null; return
    elif has_gui && has zenity; then zenity --question --title="$APP" --width=420 --text="$1" 2>/dev/null; return
    fi
    local a; read -r -p "$1 [t/N] " a; [[ "$a" =~ ^[tTyY] ]]
}

notify() { has notify-send && notify-send -a "$APP" -i wowforever-launcher "$APP" "$1" 2>/dev/null || true; }

# ----------------------------------------------------------------------------
#  Configuration
# ----------------------------------------------------------------------------
load_conf() { [[ -f "$CONF" ]] && source "$CONF"; return 0; }
save_conf() {
    mkdir -p "$BASE"
    { printf 'UMU=%q\n' "$UMU"; printf 'PROTON=%q\n' "$PROTON"; } >"$CONF"
}

# ----------------------------------------------------------------------------
#  Downloading tools
# ----------------------------------------------------------------------------
gh_asset() {   # gh_asset owner/repo regex -> download URL of the latest release
    curl -fsSL "https://api.github.com/repos/$1/releases/latest" | python3 -c '
import json, re, sys
data = json.load(sys.stdin)
rx = re.compile(sys.argv[1])
for a in data.get("assets", []):
    if rx.search(a["name"]):
        print(a["browser_download_url"]); break
' "$2"
}

download() { curl -fL --retry 3 --progress-bar -o "$2" "$1"; }

find_umu() {
    [[ -n "$UMU" && -x "$UMU" ]] && return 0
    if has umu-run; then UMU="$(command -v umu-run)"; return 0; fi
    if [[ -x "$TOOLS/umu/umu-run" ]]; then UMU="$TOOLS/umu/umu-run"; return 0; fi

    say "Pobieram umu-launcher (uruchamia gry Windows przez Proton)…"
    local url tmp
    url="$(gh_asset Open-Wine-Components/umu-launcher 'zipapp\.tar$')" || true
    [[ -n "$url" ]] || fail "Nie udało się znaleźć umu-launcher na GitHubie. Sprawdź internet."
    tmp="$(mktemp -d)"
    download "$url" "$tmp/umu.tar" || fail "Pobieranie umu-launcher nie powiodło się."
    tar -xf "$tmp/umu.tar" -C "$tmp" || fail "Rozpakowanie umu-launcher nie powiodło się."
    local found; found="$(find "$tmp" -type f -name umu-run | head -n1)"
    [[ -n "$found" ]] || fail "W paczce umu-launcher brak pliku umu-run."
    rm -rf "$TOOLS/umu"; mkdir -p "$TOOLS"
    mv "$(dirname "$found")" "$TOOLS/umu"
    chmod +x "$TOOLS/umu/umu-run"
    rm -rf "$tmp"
    UMU="$TOOLS/umu/umu-run"
}

find_proton() {
    [[ -n "$PROTON" && -f "$PROTON/proton" ]] && return 0
    local d best="" cands=()
    shopt -s nullglob
    for d in "$TOOLS" \
             "$HOME/.steam/steam/compatibilitytools.d" \
             "$HOME/.local/share/Steam/compatibilitytools.d" \
             "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"; do
        for p in "$d"/GE-Proton*; do [[ -f "$p/proton" ]] && cands+=("$p"); done
    done
    shopt -u nullglob
    if ((${#cands[@]})); then
        # newest version by folder name (GE-Proton10-25 > GE-Proton9-27)
        best="$(for p in "${cands[@]}"; do printf '%s\t%s\n' "${p##*/}" "$p"; done | sort -V -k1,1 | tail -n1 | cut -f2)"
    fi
    if [[ -n "$best" && -f "$best/proton" ]]; then PROTON="$best"; say "Używam istniejącego: ${best##*/}"; return 0; fi

    say "Pobieram GE-Proton (ok. 500 MB)…"
    local url name
    url="$(gh_asset GloriousEggroll/proton-ge-custom '^GE-Proton[0-9-]+\.tar\.gz$')" || true
    [[ -n "$url" ]] || fail "Nie udało się znaleźć GE-Proton na GitHubie. Sprawdź internet."
    name="${url##*/}"; name="${name%.tar.gz}"
    mkdir -p "$TOOLS" "$CACHE"
    download "$url" "$CACHE/$name.tar.gz" || fail "Pobieranie GE-Proton nie powiodło się."
    say "Rozpakowuję ${name}…"
    tar -xzf "$CACHE/$name.tar.gz" -C "$TOOLS" || fail "Rozpakowanie GE-Proton nie powiodło się."
    rm -f "$CACHE/$name.tar.gz"
    PROTON="$TOOLS/$name"
    [[ -f "$PROTON/proton" ]] || fail "GE-Proton rozpakował się niepoprawnie."
}

# ----------------------------------------------------------------------------
#  Running Windows programs in the prefix
# ----------------------------------------------------------------------------
run_win() {   # run_win program.exe [args…]   (in the foreground)
    mkdir -p "$PREFIX"
    log "run: $*"
    env WINEPREFIX="$PREFIX" \
        GAMEID="umu-default" \
        PROTONPATH="$PROTON" \
        STORE="battlenet" \
        PROTON_ENABLE_NVAPI=1 \
        "$UMU" "$@" >>"$LOG" 2>&1
}

run_win_bg() { ( run_win "$@" & ) ; }   # detached from the launcher window

ready() {
    load_conf
    [[ -n "$UMU" && -x "$UMU" && -n "$PROTON" && -f "$PROTON/proton" && -f "$BNET_EXE" ]]
}

forever_dir() {   # WoW Forever folder in the World of Warcraft install (e.g. _forever_)
    [[ -d "$WOW_ROOT" ]] || return 1
    find "$WOW_ROOT" -maxdepth 1 -mindepth 1 -type d -iname '_*forever*_' | head -n1
}

bnet_running() { pgrep -u "$UID" -f 'Battle\.net\.exe' >/dev/null 2>&1; }

# ----------------------------------------------------------------------------
#  Actions
# ----------------------------------------------------------------------------
do_play() {
    ready || fail "Launcher nie jest zainstalowany. Uruchom: wowforever install"
    if [[ -z "$(forever_dir)" ]]; then
        if ask "Nie widzę jeszcze zainstalowanego WoW Forever.

Otworzyć Battle.net, żeby się zalogować i zainstalować grę?
(Wersja gry: World of Warcraft → menu wersji → WoW Forever → Zainstaluj)"; then
            do_bnet
        fi
        return
    fi
    notify "Uruchamiam WoW Forever…"
    log "play"
    # Battle.net reuses the saved login and starts the game straight away.
    run_win_bg "$BNET_EXE" --exec="launch $PRODUCT_CODE"
}

do_bnet() {
    ready || fail "Launcher nie jest zainstalowany. Uruchom: wowforever install"
    notify "Otwieram Battle.net…"
    run_win_bg "$BNET_EXE"
}

do_addons() {
    local f; f="$(forever_dir)"
    [[ -n "$f" ]] || fail "WoW Forever nie jest jeszcze zainstalowany, więc nie ma folderu z addonami."
    mkdir -p "$f/Interface/AddOns"
    xdg-open "$f/Interface/AddOns" >/dev/null 2>&1 &
}

do_stop() {
    load_conf
    if [[ -n "$PROTON" && -x "$PROTON/files/bin/wineserver" ]]; then
        WINEPREFIX="$PREFIX" "$PROTON/files/bin/wineserver" -k >>"$LOG" 2>&1 || true
    fi
    sleep 1
    pkill -u "$UID" -f 'Battle\.net\.exe|Agent\.exe|Wow\.exe|WowClassic\.exe|WowForever\.exe' 2>/dev/null || true
    notify "Battle.net i gra zostały zamknięte."
}

do_log() { xdg-open "$LOG" >/dev/null 2>&1 & }

write_icon() {
    mkdir -p "$ICON_DIR"
    cat >"$ICON" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">
  <defs>
    <radialGradient id="bg" cx="50%" cy="40%" r="60%">
      <stop offset="0" stop-color="#2b3a55"/><stop offset="1" stop-color="#0d121c"/>
    </radialGradient>
    <linearGradient id="gold" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#ffe7a3"/><stop offset=".55" stop-color="#e0a93a"/><stop offset="1" stop-color="#8a5a12"/>
    </linearGradient>
  </defs>
  <circle cx="128" cy="128" r="118" fill="url(#bg)" stroke="url(#gold)" stroke-width="10"/>
  <path d="M128 52 C150 92 176 104 176 146 C176 176 154 198 128 198 C102 198 80 176 80 146 C80 120 96 104 104 86 C110 108 118 116 128 120 C126 98 120 76 128 52 Z"
        fill="url(#gold)"/>
  <path d="M128 132 C140 150 148 158 148 172 C148 184 139 192 128 192 C117 192 108 184 108 172 C108 160 118 152 128 132 Z"
        fill="#fff4cf" opacity=".85"/>
</svg>
SVG
}

write_desktop() {
    mkdir -p "$APPS"
    cat >"$APPS/wowforever-launcher.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=WoW Forever Launcher
GenericName=Launcher gry
Comment=Uruchom World of Warcraft: Forever przez Battle.net (Proton)
Exec="$BIN" menu
Icon=wowforever-launcher
Terminal=false
Categories=Game;
Keywords=wow;warcraft;forever;battle.net;
Actions=play;bnet;addons;stop;

[Desktop Action play]
Name=Graj
Exec="$BIN" play

[Desktop Action bnet]
Name=Otwórz Battle.net
Exec="$BIN" bnet

[Desktop Action addons]
Name=Folder z addonami
Exec="$BIN" addons

[Desktop Action stop]
Name=Zamknij Battle.net i grę
Exec="$BIN" stop
EOF
    # Separate "play" entry – handy for Steam (Add a non-Steam game) and Gaming Mode.
    cat >"$APPS/wowforever-play.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=WoW Forever
Comment=Uruchom od razu World of Warcraft: Forever
Exec="$BIN" play
Icon=wowforever-launcher
Terminal=false
Categories=Game;
EOF
    has update-desktop-database && update-desktop-database "$APPS" >/dev/null 2>&1 || true
}

do_install() {
    [[ $EUID -ne 0 ]] || fail "Nie uruchamiaj launchera jako root (bez sudo)."
    local t; for t in curl tar python3 find; do has "$t" || fail "Brak programu: $t"; done

    say "$APP $VERSION – instalacja"
    mkdir -p "$BASE" "$TOOLS" "$CACHE" "$(dirname "$BIN")"
    load_conf

    # 1) The launcher itself in ~/.local/bin
    local self; self="$(readlink -f "${BASH_SOURCE[0]}")"
    if [[ "$self" != "$(readlink -f "$BIN" 2>/dev/null)" ]]; then
        cp -f "$self" "$BIN"; chmod +x "$BIN"
    fi

    # 2) umu-launcher + GE-Proton
    find_umu
    find_proton
    save_conf
    log "umu=$UMU proton=$PROTON"

    # 3) Shortcuts and icon
    write_icon
    write_desktop

    # 4) Battle.net
    if [[ -f "$BNET_EXE" ]]; then
        say "Battle.net jest już zainstalowany w prefiksie."
    else
        say "Pobieram instalator Battle.net…"
        download "$BNET_SETUP_URL" "$CACHE/Battle.net-Setup.exe" \
            || fail "Pobieranie instalatora Battle.net nie powiodło się."

        info "Za chwilę otworzy się instalator Battle.net.

Pierwsze uruchomienie może potrwać kilka minut (Proton przygotowuje środowisko i pobiera Steam Runtime).

Po instalacji:
1. Zaloguj się i zaznacz „Zapamiętaj mnie”.
2. Wybierz World of Warcraft → menu wersji → WoW Forever.
3. Kliknij Zainstaluj i poczekaj na pobranie gry.

Potem uruchamiaj grę skrótem „WoW Forever” – bez wpisywania hasła."

        say "Uruchamiam instalator Battle.net (może to chwilę potrwać)…"
        run_win "$CACHE/Battle.net-Setup.exe" --lang=plPL --installpath="$BNET_WIN_DIR"
    fi

    if [[ -f "$BNET_EXE" ]]; then
        rm -f "$CACHE/Battle.net-Setup.exe"
        info "Gotowe! 🎉

W menu aplikacji znajdziesz:
• „WoW Forever” – od razu uruchamia grę
• „WoW Forever Launcher” – menu (Battle.net, addony, zamykanie)

W trybie gry: Steam → Dodaj grę spoza Steam → „WoW Forever”."
    else
        fail "Instalator Battle.net zakończył się, ale nie widzę pliku Battle.net.exe.
Uruchom ponownie: wowforever install"
    fi
}

do_uninstall() {
    ask "Usunąć WoW Forever Launcher RAZEM z prefiksem?

To usunie też Battle.net i pobraną grę z:
$BASE" || return 0
    do_stop >/dev/null 2>&1 || true
    rm -rf "$BASE"
    rm -f "$APPS/wowforever-launcher.desktop" "$APPS/wowforever-play.desktop" "$ICON" "$BIN"
    has update-desktop-database && update-desktop-database "$APPS" >/dev/null 2>&1 || true
    info "Launcher został usunięty."
}

do_menu() {
    ready || { do_install; return; }
    local state="Battle.net: wyłączony"
    bnet_running && state="Battle.net: działa"
    local game="WoW Forever: nie zainstalowany"
    [[ -n "$(forever_dir)" ]] && game="WoW Forever: gotowy do gry"
    local text="$state  •  $game" choice=""

    if has_gui && has kdialog; then
        choice="$(kdialog --title "$APP" --menu "$text" \
            play   "▶  Graj" \
            bnet   "Otwórz Battle.net (logowanie, aktualizacje, ustawienia)" \
            addons "Folder z addonami" \
            stop   "Zamknij Battle.net i grę" \
            log    "Pokaż log" \
            uninstall "Odinstaluj launcher" 2>/dev/null)"
    elif has_gui && has zenity; then
        choice="$(zenity --list --title="$APP" --text="$text" --width=460 --height=340 \
            --column=id --column="Akcja" --hide-column=1 --print-column=1 \
            play   "▶  Graj" \
            bnet   "Otwórz Battle.net (logowanie, aktualizacje, ustawienia)" \
            addons "Folder z addonami" \
            stop   "Zamknij Battle.net i grę" \
            log    "Pokaż log" \
            uninstall "Odinstaluj launcher" 2>/dev/null)"
    else
        echo "$text"
        select c in play bnet addons stop log uninstall; do choice="$c"; break; done
    fi

    case "$choice" in
        play) do_play ;; bnet) do_bnet ;; addons) do_addons ;;
        stop) do_stop ;; log) do_log ;; uninstall) do_uninstall ;;
        *) : ;;
    esac
}

usage() {
    cat <<EOF
$APP $VERSION

  wowforever              menu launchera (przy pierwszym uruchomieniu: instalacja)
  wowforever play         uruchom WoW Forever od razu
  wowforever bnet         otwórz Battle.net
  wowforever addons       otwórz folder Interface/AddOns
  wowforever stop         zamknij Battle.net i grę
  wowforever install      zainstaluj / napraw instalację
  wowforever log          pokaż log
  wowforever uninstall    usuń launcher, prefiks i grę
EOF
}

# ----------------------------------------------------------------------------
case "${1:-menu}" in
    menu)      do_menu ;;
    play)      do_play ;;
    bnet)      do_bnet ;;
    addons)    do_addons ;;
    stop)      do_stop ;;
    install)   do_install ;;
    log)       do_log ;;
    uninstall) do_uninstall ;;
    -h|--help|help) usage ;;
    *) usage; exit 1 ;;
esac
