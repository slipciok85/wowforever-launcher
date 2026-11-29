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
#     wowforever bnet | addons | stop | update | log | uninstall | help
# =============================================================================
set -uo pipefail

APP="WoW Forever Launcher"
VERSION="1.7.4"
PRODUCT_CODE="WoWF"                       # Battle.net code for WoW Forever
REPO_RAW="https://raw.githubusercontent.com/slipciok85/wowforever-launcher/main/wowforever-launcher.sh"

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BASE="$DATA/wowforever-launcher"
PREFIX="$BASE/prefix"
TOOLS="$BASE/tools"
CACHE="$BASE/cache"
CONF="$BASE/launcher.conf"
LOG="$BASE/launcher.log"
LOG_MAX_BYTES=$((5 * 1024 * 1024))
BIN="$HOME/.local/bin/wowforever"
APPS="$DATA/applications"
ICON_DIR="$DATA/icons/hicolor/scalable/apps"
ICON="$ICON_DIR/wowforever-launcher.svg"
UI_DIR="$BASE/ui"

BNET_WIN_DIR='C:\Program Files (x86)\Battle.net'
BNET_EXE=""
WOW_ROOT=""
set_paths() {   # Battle.net / game paths inside the prefix in use
    BNET_EXE="$PREFIX/drive_c/Program Files (x86)/Battle.net/Battle.net.exe"
    if [[ ! -f "$BNET_EXE" && -f "$PREFIX/drive_c/Program Files/Battle.net/Battle.net.exe" ]]; then
        BNET_EXE="$PREFIX/drive_c/Program Files/Battle.net/Battle.net.exe"
    fi
    WOW_ROOT="$PREFIX/drive_c/Program Files (x86)/World of Warcraft"
}
set_paths
BNET_SETUP_URL="https://www.battle.net/download/getInstallerForGame?os=win&locale=enUS&version=LIVE&gameProgram=BATTLENET_APP"

GAME_RX='[Ww]ow[A-Za-z0-9_-]*\.exe'       # Wow.exe, WowClassic.exe, … (game client)
GAME_START_TIMEOUT=420                     # seconds to wait for the game to appear
INSTALL_TIMEOUT=$((60 * 60))               # seconds to wait for the Battle.net setup

UMU=""
PROTON=""
GAME_DIR=""
# Always on (no switches): the dedicated GPU, gaming optimizations, a hidden
# Battle.net that closes once the game runs, and closing the launcher window.
TMP_DIRS=()
trap 'for d in "${TMP_DIRS[@]}"; do rm -rf "$d"; done' EXIT

# ----------------------------------------------------------------------------
#  Window / message helpers (KDE: kdialog, GNOME: zenity, otherwise terminal)
# ----------------------------------------------------------------------------
has()     { command -v "$1" >/dev/null 2>&1; }
has_gui() { [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; }
GUI=""
if has_gui; then
    if   has kdialog; then GUI=kdialog
    elif has zenity;  then GUI=zenity
    fi
fi

say() { printf '\e[1;33m»\e[0m %s\n' "$*"; }
log() { [[ -d "$BASE" ]] || mkdir -p "$BASE"; printf '[%(%F %T)T] %s\n' -1 "$*" >>"$LOG"; }

rotate_log() {   # keep the log small: Wine can be very chatty
    [[ -f "$LOG" ]] || return 0
    local size; size="$(stat -c %s "$LOG" 2>/dev/null || echo 0)"
    (( size > LOG_MAX_BYTES )) && mv -f "$LOG" "$LOG.old"
    return 0
}

info() {
    echo "$1"
    case "$GUI" in
        kdialog) kdialog --title "$APP" --msgbox "$1" 2>/dev/null ;;
        zenity)  zenity --info --title="$APP" --width=420 --text="$1" 2>/dev/null ;;
    esac
}

PROGRESS="$BASE/progress"
progress() {   # progress "what is happening" [percent] – shown in the launcher window
    mkdir -p "$BASE"
    local since="" pct="${2:-}" text="${1//$'\t'/ }"
    # keep the start time while the same step continues (for the elapsed-time counter)
    [[ -f "$PROGRESS" ]] && IFS=$'\t' read -r since _ _ <"$PROGRESS"
    [[ -f "$PROGRESS" && "$(cut -f3 "$PROGRESS")" == "$text" ]] || since="$(date +%s)"
    printf '%s\t%s\t%s\n' "$since" "$pct" "$text" >"$PROGRESS.tmp" && mv -f "$PROGRESS.tmp" "$PROGRESS"
}
progress_clear() { rm -f "$PROGRESS" "$PROGRESS.tmp"; }

fail() {
    progress_clear
    echo "ERROR: $1" >&2
    log "ERROR: $1"
    local msg="$1"$'\n\n'"Details in the log: $LOG"
    case "$GUI" in
        kdialog) kdialog --title "$APP" --error "$msg" 2>/dev/null ;;
        zenity)  zenity --error --title="$APP" --width=420 --text="$msg" 2>/dev/null ;;
        *)       has notify-send && notify-send -a "$APP" "$APP" "$1" ;;
    esac
    exit 1
}

ask() {   # ask "question" -> 0 = yes
    case "$GUI" in
        kdialog) kdialog --title "$APP" --yesno "$1" 2>/dev/null; return ;;
        zenity)  zenity --question --title="$APP" --width=420 --text="$1" 2>/dev/null; return ;;
    esac
    [[ -t 0 ]] || return 1
    local a; read -r -p "$1 [y/N] " a; [[ "$a" =~ ^[yY] ]]
}

notify() { has notify-send && notify-send -a "$APP" -i wowforever-launcher "$APP" "$1" 2>/dev/null; return 0; }

# ----------------------------------------------------------------------------
#  Configuration
# ----------------------------------------------------------------------------
load_conf() {
    [[ -f "$CONF" ]] || return 0
    # Plain KEY=value lines; only the known keys are read and nothing is executed.
    local key val
    while IFS='=' read -r key val; do
        case "$key" in
            UMU|PROTON|GAME_DIR) printf -v "$key" '%s' "$val" ;;
            PREFIX) [[ -n "$val" ]] && PREFIX="$val" ;;
        esac
    done <"$CONF"
    set_paths
}

save_conf() {
    mkdir -p "$BASE"
    {
        printf 'UMU=%s\n' "$UMU"
        printf 'PROTON=%s\n' "$PROTON"
        printf 'GAME_DIR=%s\n' "$GAME_DIR"
        printf 'PREFIX=%s\n' "$PREFIX"
    } >"$CONF.tmp" && mv -f "$CONF.tmp" "$CONF"
}

# ----------------------------------------------------------------------------
#  Downloading tools
# ----------------------------------------------------------------------------
gh_assets() {   # gh_assets owner/repo -> "name<TAB>url" lines of the latest release (GitHub API)
    local out code body
    out="$(curl -sS --retry 2 --connect-timeout 15 -H 'Accept: application/vnd.github+json' \
            -w $'\n%{http_code}' "https://api.github.com/repos/$1/releases/latest" 2>>"$LOG")" \
        || { log "github api: $1 - network error"; return 1; }
    code="${out##*$'\n'}"; body="${out%$'\n'*}"
    if [[ "$code" != 200 ]]; then
        # e.g. 403 "API rate limit exceeded" - logged so the real reason is visible.
        log "github api: $1 - HTTP $code: $(printf '%s' "$body" | tr -s '\n ' ' ' | head -c 240)"
        return 1
    fi
    printf '%s' "$body" | python3 -c '
import json, sys
for a in json.load(sys.stdin).get("assets", []):
    print(a["name"] + "\t" + a["browser_download_url"])
' 2>>"$LOG"
}

gh_latest_tag() {   # newest release tag WITHOUT the API (no rate limit): follow the redirect
    local url
    url="$(curl -sSIL -o /dev/null --retry 2 --connect-timeout 15 -w '%{url_effective}' \
            "https://github.com/$1/releases/latest" 2>>"$LOG")" \
        || { log "github redirect: $1 - network error"; return 1; }
    if [[ "$url" != */releases/tag/* ]]; then log "github redirect: $1 - unexpected: $url"; return 1; fi
    printf '%s' "${url##*/tag/}"
}

pick() { grep -E "^$1"$'\t' | head -n1 | cut -f2; }   # pick regex < gh_assets output

download() {   # download URL FILE  (progress bar only in a terminal, errors to the log)
    if [[ -t 2 ]]; then
        curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 --progress-bar -o "$2" "$1"
    else
        curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$2" "$1" 2>>"$LOG"
    fi
}

download_progress() {   # download_progress URL FILE "label" – like download, plus a % in the window
    local url="$1" out="$2" label="$3" total size pid rc
    total="$(curl -sIL --connect-timeout 15 "$url" 2>/dev/null | tr -d '\r' \
             | awk 'tolower($1)=="content-length:"{n=$2} END{print n+0}')"
    progress "$label" 0
    download "$url" "$out" &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        sleep 1
        if (( total > 0 )); then
            size="$(stat -c %s "$out" 2>/dev/null || echo 0)"
            progress "$label" $(( size * 100 / total ))
        fi
    done
    wait "$pid"; rc=$?
    return "$rc"
}

new_tmp() {   # new_tmp [parent dir] -> $NEW_TMP (removed on exit)
    if [[ -n "${1:-}" ]]; then mkdir -p "$1"; NEW_TMP="$(mktemp -d -p "$1")"; else NEW_TMP="$(mktemp -d)"; fi
    TMP_DIRS+=("$NEW_TMP")
}

find_umu() {
    [[ -n "$UMU" && -x "$UMU" ]] && return 0
    if has umu-run; then UMU="$(command -v umu-run)"; return 0; fi
    if [[ -x "$TOOLS/umu/umu-run" ]]; then UMU="$TOOLS/umu/umu-run"; return 0; fi

    say "Downloading umu-launcher (runs Windows games through Proton)…"
    progress "Downloading umu-launcher…"
    local repo=Open-Wine-Components/umu-launcher url tag tmp found
    url="$(gh_assets "$repo" | pick '.*zipapp\.tar')"
    if [[ -z "$url" ]] && tag="$(gh_latest_tag "$repo")"; then
        url="https://github.com/$repo/releases/download/$tag/umu-launcher-$tag-zipapp.tar"
    fi
    [[ -n "$url" ]] || fail "Could not reach GitHub to download umu-launcher. Check your internet connection."
    log "umu: $url"
    new_tmp; tmp="$NEW_TMP"
    download "$url" "$tmp/umu.tar" || fail "Downloading umu-launcher failed."
    tar -xf "$tmp/umu.tar" -C "$tmp" || fail "Extracting umu-launcher failed."
    found="$(find "$tmp" -type f -name umu-run -print -quit)"
    [[ -n "$found" ]] || fail "The umu-launcher archive does not contain umu-run."
    mkdir -p "$TOOLS"; rm -rf "$TOOLS/umu"
    mv "$(dirname "$found")" "$TOOLS/umu"
    chmod +x "$TOOLS/umu/umu-run"
    UMU="$TOOLS/umu/umu-run"
}

newest_dir() {   # newest_dir PATH… -> the path whose folder name sorts highest by version
    local p
    for p in "$@"; do printf '%s\t%s\n' "${p##*/}" "$p"; done | sort -t $'\t' -V -k1,1 | tail -n1 | cut -f2
}

steam_dirs() {   # Steam roots (native and Flatpak)
    printf '%s\n' "$HOME/.steam/steam" "$HOME/.local/share/Steam" \
                  "$HOME/.var/app/com.valvesoftware.Steam/data/Steam"
}

compat_dirs() {   # Steam compatibility-tool folders (user and system-wide)
    local d
    while IFS= read -r d; do printf '%s\n' "$d/compatibilitytools.d"; done < <(steam_dirs)
    printf '%s\n' /usr/share/steam/compatibilitytools.d /usr/local/share/steam/compatibilitytools.d \
                  "$TOOLS"
}

steam_libraries() {   # every Steam library folder, including ones on other drives
    local d
    while IFS= read -r d; do
        [[ -d "$d" ]] || continue
        printf '%s\n' "$d"
        [[ -f "$d/steamapps/libraryfolders.vdf" ]] && \
            sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)".*/\1/p' "$d/steamapps/libraryfolders.vdf"
    done < <(steam_dirs) | awk '!seen[$0]++'
}

log_reason() {   # the last download-related lines of the log, for error messages
    [[ -f "$LOG" ]] || return 0
    grep -E 'github|proton:|curl|umu' "$LOG" | tail -n 3 | sed 's/^\[[^]]*\] //' | cut -c1-160
}

find_proton() {
    [[ -n "$PROTON" && -f "$PROTON/proton" ]] && return 0
    local d p
    local -a ge=() other=() valve=()
    shopt -s nullglob
    while IFS= read -r d; do
        for p in "$d"/*; do
            [[ -f "$p/proton" ]] || continue
            if [[ "${p##*/}" == GE-Proton* ]]; then ge+=("$p"); else other+=("$p"); fi
        done
    done < <(compat_dirs)
    while IFS= read -r d; do
        for p in "$d"/steamapps/common/Proton*; do [[ -f "$p/proton" ]] && valve+=("$p"); done
    done < <(steam_libraries)
    shopt -u nullglob

    # 1) A Proton that is already on the system – nothing to download.
    #    GE-Proton first, then other custom builds (ProtonPlus, CachyOS, …), then Valve's.
    if ((${#ge[@]})); then
        PROTON="$(newest_dir "${ge[@]}")"; say "Using the installed ${PROTON##*/}"; return 0
    fi
    if ((${#other[@]})); then
        PROTON="$(newest_dir "${other[@]}")"; say "Using the installed ${PROTON##*/}"; return 0
    fi
    if ((${#valve[@]})); then
        PROTON="$(newest_dir "${valve[@]}")"; say "Using Steam's ${PROTON##*/}"; return 0
    fi

    # 2) No Proton at all: download the newest GE-Proton (API first, then the redirect)
    say "Downloading GE-Proton (about 500 MB)…"
    progress "Looking for the newest GE-Proton…"
    local repo=GloriousEggroll/proton-ge-custom assets url="" sum_url="" tag name tmp
    assets="$(gh_assets "$repo")"
    url="$(pick 'GE-Proton[0-9-]+\.tar\.gz' <<<"$assets")"
    sum_url="$(pick 'GE-Proton[0-9-]+\.sha512sum' <<<"$assets")"
    if [[ -z "$url" ]] && tag="$(gh_latest_tag "$repo")"; then
        url="https://github.com/$repo/releases/download/$tag/$tag.tar.gz"
        sum_url="https://github.com/$repo/releases/download/$tag/$tag.sha512sum"
    fi

    if [[ -n "$url" ]]; then
        name="${url##*/}"; name="${name%.tar.gz}"
        log "proton: $url"
        new_tmp "$CACHE"; tmp="$NEW_TMP"
        local rc=0
        download_progress "$url" "$tmp/$name.tar.gz" "Downloading $name (about 500 MB)…" || rc=$?
        if (( rc == 0 )); then
            if [[ -n "$sum_url" ]] && has sha512sum; then
                say "Verifying the download…"
                progress "Verifying the download…"
                local expected actual
                expected="$(curl -fsSL --retry 2 "$sum_url" 2>>"$LOG" | awk '{print $1; exit}')"
                actual="$(sha512sum "$tmp/$name.tar.gz" | awk '{print $1}')"
                if [[ -n "$expected" && "$expected" != "$actual" ]]; then
                    fail "The GE-Proton download is damaged (checksum mismatch). Please try again."
                fi
            fi
            say "Extracting ${name}…"
            progress "Unpacking $name…"
            mkdir -p "$TOOLS"
            tar -xzf "$tmp/$name.tar.gz" -C "$TOOLS" || fail "Extracting GE-Proton failed."
            rm -f "$tmp/$name.tar.gz"
            if [[ -f "$TOOLS/$name/proton" ]]; then PROTON="$TOOLS/$name"; return 0; fi
            log "proton: $name extracted without a proton script"
        else
            log "proton: download failed (curl exit $rc)"
        fi
    fi

    # 3) Last resort: let umu-launcher download GE-Proton itself on first start
    #    (it uses its own downloader, not curl).
    if [[ -n "$UMU" ]]; then
        PROTON="GE-Proton"
        say "GE-Proton will be downloaded by umu-launcher on the first start."
        log "proton: falling back to umu's own GE-Proton download"
        return 0
    fi
    fail "Could not download GE-Proton, and no Proton was found in Steam.

Reason:
$(log_reason)"
}

# ----------------------------------------------------------------------------
#  Dedicated GPU (laptops / PCs with integrated + dedicated graphics)
# ----------------------------------------------------------------------------
GPU_NAME=""
GPU_VARS=()
GPU_WRAP=()

gpu_count() {   # number of PCI/display GPUs on the system
    local c n=0
    shopt -s nullglob
    for c in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
        [[ -e "$c/device/vendor" ]] && (( n++ ))
    done
    shopt -u nullglob
    echo "$n"
}

detect_gpu() {   # choose how to run on the dedicated GPU: a wrapper and/or env vars
    GPU_NAME=""; GPU_VARS=(); GPU_WRAP=()
    (( "$(gpu_count)" >= 2 )) || return 0               # single GPU: nothing to choose

    # GPU_NO_WRAP=1 (retry after a failed start): skip the wrapper tools and set
    # the environment variables for the dedicated GPU directly.
    local wrap_ok=1; [[ "${GPU_NO_WRAP:-0}" == 1 ]] && wrap_ok=0

    # 1) cardwire – Bazzite's GPU manager (replaces switcherooctl there).
    if (( wrap_ok )) && has cardwire && cardwire launch --help >/dev/null 2>&1; then
        GPU_WRAP=(cardwire launch --)
        GPU_NAME="dedicated GPU (cardwire)"
        return 0
    fi

    # 2) switcheroo-control on other distributions. Never on systems that have
    #    cardwire: Bazzite shows a deprecation notice every time it is called.
    if (( wrap_ok )) && ! has cardwire && has switcherooctl; then
        GPU_WRAP=(switcherooctl launch --)
        GPU_NAME="$(switcherooctl list 2>/dev/null | awk '
            /^Device:/              { name="" }
            /^[[:space:]]*Name:/    { sub(/^[[:space:]]*Name:[[:space:]]*/, ""); name=$0 }
            /Discrete:[[:space:]]*yes/ { print name; exit }')"
        [[ -n "$GPU_NAME" ]] || GPU_NAME="dedicated GPU (switcheroo)"
        return 0
    fi

    # 3) Fallback: pick the discrete card from the PCI graphics devices ourselves.
    local card dev vendor driver vram boot slot best="" best_vram=-1 nvidia=""
    shopt -s nullglob
    for card in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
        [[ -e "$card/device/vendor" ]] || continue
        dev="$(readlink -f "$card/device")"
        vendor="$(<"$card/device/vendor")"
        driver="$(basename "$(readlink -f "$card/device/driver" 2>/dev/null)")"
        boot="$(cat "$card/device/boot_vga" 2>/dev/null || echo 0)"
        slot="${dev##*/}"
        if [[ "$vendor" == 0x10de && "$driver" == nvidia ]]; then nvidia="$slot"; continue; fi
        vram="$(cat "$card/device/mem_info_vram_total" 2>/dev/null || echo 0)"
        if [[ "$boot" != 1 ]] && (( vram > best_vram )); then best="$slot"; best_vram="$vram"; fi
    done
    shopt -u nullglob
    if [[ -n "$nvidia" ]]; then
        GPU_NAME="NVIDIA ($nvidia)"
        GPU_VARS=(__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only)
    elif [[ -n "$best" ]]; then
        GPU_NAME="Dedicated GPU ($best)"
        best="${best//:/_}"; best="${best//./_}"
        GPU_VARS=("DRI_PRIME=pci-$best")
    fi
}

do_gpu() {   # wowforever gpu – show which GPU the game uses (always the dedicated one)
    load_conf
    detect_gpu
    echo "GPU:     ${GPU_NAME:-only one GPU found – nothing to switch}"
    echo "How:     ${GPU_WRAP[*]:-}${GPU_WRAP:+ }${GPU_VARS[*]:-(no change needed)}"
}

# ----------------------------------------------------------------------------
#  Gaming optimizations
# ----------------------------------------------------------------------------
OPT_VARS=()
OPT_WRAP=()
OPT_INFO=()
PERF_HOLD_PID=""

optimizations() {   # fills OPT_VARS (environment) and OPT_WRAP (command wrapper)
    OPT_VARS=(); OPT_WRAP=(); OPT_INFO=()

    # NTSYNC: the fastest Windows synchronisation in the Linux kernel (Bazzite has it).
    # Without /dev/ntsync, Proton keeps using fsync/esync on its own.
    if [[ -e /dev/ntsync ]]; then OPT_VARS+=(PROTON_USE_NTSYNC=1); OPT_INFO+=("NTSYNC"); else OPT_INFO+=("fsync"); fi

    # NVIDIA: DLSS and Reflex through NVAPI.
    if [[ "${GPU_VARS[*]:-}" == *nvidia* || ( ${#GPU_VARS[@]} -eq 0 && -e /proc/driver/nvidia/version ) ]]; then
        OPT_VARS+=(PROTON_ENABLE_NVAPI=1 DXVK_ENABLE_NVAPI=1); OPT_INFO+=("NVAPI (DLSS/Reflex)")
    fi

    # Shader caches in one place, so they survive Proton updates (fewer stutters).
    mkdir -p "$BASE/shadercache"
    OPT_VARS+=(DXVK_STATE_CACHE_PATH="$BASE/shadercache"
               VKD3D_SHADER_CACHE_PATH="$BASE/shadercache"
               MESA_SHADER_CACHE_MAX_SIZE=10G __GL_SHADER_DISK_CACHE_SIZE=10737418240
               __GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1)
    OPT_INFO+=("large shader cache")

    # Feral GameMode: CPU governor, I/O and scheduler tuned while the game runs.
    if has gamemoderun; then OPT_WRAP=(gamemoderun); OPT_INFO+=("GameMode"); fi
    return 0
}

perf_profile_on() {   # hold the "performance" power profile while the game runs
    has powerprofilesctl || return 0
    powerprofilesctl launch -p performance -r "WoW Forever" -- sleep infinity >/dev/null 2>&1 &
    PERF_HOLD_PID=$!
    disown "$PERF_HOLD_PID" 2>/dev/null || true
    sleep 1
    kill -0 "$PERF_HOLD_PID" 2>/dev/null || PERF_HOLD_PID=""
    [[ -n "$PERF_HOLD_PID" ]] && log "power profile: performance"
    return 0
}

perf_profile_off() {
    [[ -n "$PERF_HOLD_PID" ]] || return 0
    pkill -P "$PERF_HOLD_PID" 2>/dev/null; kill "$PERF_HOLD_PID" 2>/dev/null
    PERF_HOLD_PID=""
    log "power profile: released"
}

do_optimize() {   # wowforever optimize – show the gaming optimizations (always on)
    load_conf
    detect_gpu; optimizations
    echo "Active:  ${OPT_INFO[*]:-none}"
    has powerprofilesctl && echo "Power:   performance profile while the game runs"
    echo "Env:     ${OPT_VARS[*]:-}"
}

# ----------------------------------------------------------------------------
#  Running Windows programs in the prefix
# ----------------------------------------------------------------------------
run_win() {   # run_win program.exe [args…]   (in the foreground)
    mkdir -p "$PREFIX"
    detect_gpu
    optimizations
    # GameMode only for the game launch (RUN_WRAP=1), not while Battle.net idles.
    local -a wrap=()
    [[ "${RUN_WRAP:-0}" == 1 ]] && wrap=("${OPT_WRAP[@]}")
    log "run: $* | gpu: ${GPU_NAME:-default} | optimizations: ${OPT_INFO[*]:-}"
    env "${GPU_VARS[@]}" "${OPT_VARS[@]}" \
        WINEPREFIX="$PREFIX" \
        GAMEID="umu-default" \
        PROTONPATH="$PROTON" \
        STORE="battlenet" \
        WINEDEBUG="${WINEDEBUG:--all}" \
        "${GPU_WRAP[@]}" "${wrap[@]}" "$UMU" "$@" >>"$LOG" 2>&1 </dev/null
}

ready() {
    load_conf
    if [[ "$PROTON" == GE-Proton ]]; then   # umu downloaded it: use the concrete folder from now on
        local p; p="$(PROTON=""; find_proton_installed)" && [[ -n "$p" ]] && { PROTON="$p"; save_conf; }
    fi
    [[ -n "$UMU" && -x "$UMU" && -n "$PROTON" && ( "$PROTON" == GE-Proton || -f "$PROTON/proton" ) && -f "$BNET_EXE" ]]
}

find_proton_installed() {   # newest installed GE-Proton folder, if any (prints it)
    local d p; local -a ge=()
    shopt -s nullglob
    while IFS= read -r d; do
        for p in "$d"/GE-Proton*; do [[ -f "$p/proton" ]] && ge+=("$p"); done
    done < <(compat_dirs)
    shopt -u nullglob
    ((${#ge[@]})) && newest_dir "${ge[@]}"
}

in_prefix() {   # in_prefix PID – does this process belong to OUR prefix? (bash only, no extra processes)
    local e; local -a env
    mapfile -d '' -t env <"/proc/$1/environ" 2>/dev/null || return 1
    for e in "${env[@]}"; do
        case "$e" in
            "WINEPREFIX=$PREFIX"|"WINEPREFIX=$PREFIX/"|"WINEPREFIX=$PREFIX/pfx"|"WINEPREFIX=$PREFIX/pfx/"|"STEAM_COMPAT_DATA_PATH=$PREFIX")
                return 0 ;;
        esac
    done
    return 1
}

proc_exe() {   # proc_exe PID -> file name of the Windows program the process IS (not just mentions)
    # Wine shows a program as "C:\\…\\Wow.exe args" in argv[0]. Helper processes
    # (umu-run, Proton, steam.exe) only carry the game path as an argument and
    # must not count as "the game is running".
    local -a argv; local a0
    mapfile -d '' -t argv <"/proc/$1/cmdline" 2>/dev/null || return 1
    a0="${argv[0]:-}"
    shopt -s nocasematch
    [[ "$a0" == *.exe* ]] || { shopt -u nocasematch; return 1; }
    a0="${a0%%.[eE][xX][eE]*}.exe"
    shopt -u nocasematch
    a0="${a0##*[\\/]}"
    printf '%s' "$a0"
}

prefix_pids() {   # prefix_pids [regex] -> PIDs of Windows programs running in OUR prefix
    local rx="${1:-.*\\.exe}" pid exe
    for pid in $(pgrep -u "$UID" -f '\.exe' 2>/dev/null); do
        exe="$(proc_exe "$pid")" || continue
        [[ "$exe" =~ ^($rx)$ ]] || continue
        in_prefix "$pid" && echo "$pid"
    done
}

P_BNET=false; P_GAME=false
prefix_state() {   # one pass over our processes -> P_BNET, P_GAME (used by the status poll)
    P_BNET=false; P_GAME=false
    local pid exe
    for pid in $(pgrep -u "$UID" -f '\.exe' 2>/dev/null); do
        exe="$(proc_exe "$pid")" || continue
        [[ "$exe" =~ ^(Battle\.net\.exe|$GAME_RX)$ ]] || continue
        in_prefix "$pid" || continue
        [[ "$exe" == Battle.net.exe ]] && P_BNET=true
        [[ "$exe" =~ ^($GAME_RX)$ ]] && P_GAME=true
    done
    return 0
}

game_running() { [[ -n "$(prefix_pids "$GAME_RX")" ]]; }
bnet_running() { [[ -n "$(prefix_pids 'Battle\.net\.exe')" ]]; }
any_running()  { [[ -n "$(prefix_pids)" ]]; }

is_forever_dir() {   # is $1 the WoW Forever flavour folder of a WoW install?
    local d="$1" n; n="${d##*/}"; n="${n,,}"
    [[ -d "$d" && -f "$(dirname "$d")/.build.info" ]] || [[ -d "$d" && "$n" == *forever* ]] || return 1
    [[ "$n" == *forever* ]] && return 0
    grep -qiE 'forever|wowf' "$d/.flavor.info" 2>/dev/null
}

find_game_everywhere() {   # look for WoW Forever in the prefix, ~/Games and other drives
    local root d
    {
        find "$PREFIX/drive_c" -maxdepth 6 -name windows -prune -o -type f -name .build.info -print 2>/dev/null
        [[ -d "$HOME/Games" ]] && find "$HOME/Games" -maxdepth 8 -name windows -prune -o -type f -name .build.info -print 2>/dev/null
        while IFS= read -r root; do
            timeout 45 find "$root" -maxdepth 8 \( -name windows -o -name '.Trash*' -o -name lost+found -o -name shadercache \) -prune -o \
                 -type f -name .build.info -print 2>/dev/null
        done < <(mount_roots)
    } | while IFS= read -r f; do
        for d in "$(dirname "$f")"/_*_; do is_forever_dir "$d" && { printf '%s\n' "$d"; break 2; }; done
    done | head -n1
}

find_game_dir() {   # WoW Forever folder (e.g. "_forever_"), remembered in the config
    [[ -n "$GAME_DIR" && -d "$GAME_DIR" ]] && { printf '%s' "$GAME_DIR"; return 0; }
    [[ -d "$PREFIX/drive_c" ]] || return 1
    # Not found a moment ago? Do not search the disk again on every status poll.
    local d now stamp="$BASE/.no-game"
    printf -v now '%(%s)T' -1
    if [[ -f "$stamp" ]] && (( now - $(stat -c %Y "$stamp" 2>/dev/null || echo 0) < 30 )); then return 1; fi
    # The default place first, then any "World of Warcraft" folder in the prefix.
    d="$(find "$WOW_ROOT" -maxdepth 1 -mindepth 1 -type d -iname '_*forever*_' -print -quit 2>/dev/null)"
    [[ -n "$d" ]] || d="$(find "$PREFIX/drive_c" -maxdepth 5 -name windows -prune -o -type d -iname '_*forever*_' \
                          -path '*World of Warcraft*' -print -quit 2>/dev/null)"
    if [[ -z "$d" ]]; then : >"$stamp" 2>/dev/null; return 1; fi
    rm -f "$stamp"
    GAME_DIR="$d"; save_conf
    printf '%s' "$d"
}

# ----------------------------------------------------------------------------
#  Actions
# ----------------------------------------------------------------------------
game_uid() {   # Battle.net product id of the game folder (e.g. from .flavor.info)
    local d; d="$(find_game_dir)" || return 1
    [[ -f "$d/.flavor.info" ]] && sed -n '2{s/[[:space:]]//g;p}' "$d/.flavor.info"
}

bnet_cfg_dir() {   # Battle.net's settings folder inside the prefix (prints it)
    local d
    for d in "$PREFIX"/drive_c/users/*/AppData/Roaming/Battle.net; do
        [[ -d "$d" ]] && { printf '%s' "$d"; return 0; }
    done
    for d in "$PREFIX"/drive_c/users/*; do
        [[ -d "$d" && "${d##*/}" != Public ]] && { printf '%s' "$d/AppData/Roaming/Battle.net"; return 0; }
    done
    return 1
}

bnet_apply_behavior() {   # Battle.net settings: exit once a game starts, start minimized (hidden)
    local dir launch=2 minimized=true
    dir="$(bnet_cfg_dir)" || return 0
    mkdir -p "$dir"
    python3 - "$dir" "$launch" "$minimized" 2>>"$LOG" <<'__BNCFG__' && log "battle.net: exit-on-launch=$launch minimized=$minimized"
import glob, json, os, sys
d, launch, minimized = sys.argv[1], sys.argv[2], sys.argv[3]
main = os.path.join(d, "Battle.net.config")
files = sorted(set(glob.glob(os.path.join(d, "*.config")) + [main]))
for path in files:
    data = {}
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8-sig") as fh:
                data = json.load(fh)
        except Exception:
            continue                       # unknown format: leave it alone
    elif path != main:
        continue
    if not isinstance(data, dict):
        continue
    if path != main and not isinstance(data.get("Client"), dict):
        continue                           # only touch per-account files that have Client settings
    client = data.setdefault("Client", {})
    if not isinstance(client, dict):
        continue
    want = {"MinimizedOnStartup": minimized}
    if path == main:
        want["GameLaunchWindowBehavior"] = launch
    if all(client.get(k) == v for k, v in want.items()):
        continue
    client.update(want)
    with open(path + ".tmp", "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=4)
    os.replace(path + ".tmp", path)
__BNCFG__
    return 0
}

bnet_account() {   # the remembered Battle.net account (empty = sign-in needed)
    local dir; dir="$(bnet_cfg_dir)" || return 0
    [[ -d "$dir" ]] || return 0
    sed -n 's/.*"SavedAccountNames"[[:space:]]*:[[:space:]]*"\([^",]*\).*/\1/p' "$dir"/*.config 2>/dev/null | head -n1
}

mask_account() {   # slipciok@mail.com -> sl…@mail.com
    local a="$1"
    [[ "$a" == *@* ]] && { printf '%s…@%s' "${a:0:2}" "${a#*@}"; return; }
    [[ -n "$a" ]] && printf '%s…' "${a:0:2}"
}

HIDER_PID=""
bnet_hide_start() {   # keep Battle.net minimized and press its Play button if it only opens the page
    [[ -n "${DISPLAY:-}" ]] || return 0               # Proton/Wine windows live on XWayland/X11
    rm -f "$BASE/hider.stop"
    python3 - "$BASE/hider.stop" "$1" 2>>"$LOG" <<'__HIDER__' &
# Battle.net helper (signed-in start). Battle.net often only opens the game page
# for "--exec=launch" instead of starting the game, so this:
#  - keeps the small "Logging in" window minimized,
#  - once the main window has settled, brings it forward for a moment, presses
#    Enter (the focused Play button) and minimizes it again – up to 3 times.
# Uses libX11/libXtst through ctypes on XWayland/X11; touches only Battle.net
# windows. Stops when STOPFILE appears or after TIMEOUT seconds.
import ctypes, ctypes.util, os, sys, time
stop, timeout = sys.argv[1], float(sys.argv[2])
press = len(sys.argv) < 4 or sys.argv[3] != "nopress"
def load(name, fallback):
    try:
        return ctypes.cdll.LoadLibrary(ctypes.util.find_library(name) or fallback)
    except OSError:
        return None
x = load("X11", "libX11.so.6")
if not x:
    sys.exit(0)
xt = load("Xtst", "libXtst.so.6")
vp, ul, ci, ui = ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_uint
x.XOpenDisplay.restype = vp; x.XOpenDisplay.argtypes = [ctypes.c_char_p]
x.XDefaultRootWindow.restype = ul; x.XDefaultRootWindow.argtypes = [vp]
x.XDefaultScreen.restype = ci; x.XDefaultScreen.argtypes = [vp]
x.XInternAtom.restype = ul; x.XInternAtom.argtypes = [vp, ctypes.c_char_p, ci]
x.XGetWindowProperty.argtypes = [vp, ul, ul, ctypes.c_long, ctypes.c_long, ci, ul,
    ctypes.POINTER(ul), ctypes.POINTER(ci), ctypes.POINTER(ul), ctypes.POINTER(ul), ctypes.POINTER(vp)]
x.XFree.argtypes = [vp]
x.XQueryTree.argtypes = [vp, ul, ctypes.POINTER(ul), ctypes.POINTER(ul), ctypes.POINTER(vp), ctypes.POINTER(ui)]
class ClassHint(ctypes.Structure):
    _fields_ = [("res_name", vp), ("res_class", vp)]
x.XGetClassHint.argtypes = [vp, ul, ctypes.POINTER(ClassHint)]
x.XGetGeometry.argtypes = [vp, ul, ctypes.POINTER(ul), ctypes.POINTER(ci), ctypes.POINTER(ci),
    ctypes.POINTER(ui), ctypes.POINTER(ui), ctypes.POINTER(ui), ctypes.POINTER(ui)]
x.XIconifyWindow.argtypes = [vp, ul, ci]
x.XRaiseWindow.argtypes = [vp, ul]
x.XSetInputFocus.argtypes = [vp, ul, ci, ul]
x.XKeysymToKeycode.restype = ctypes.c_ubyte; x.XKeysymToKeycode.argtypes = [vp, ul]
x.XFlush.argtypes = [vp]; x.XSync.argtypes = [vp, ci]
class ClientMessage(ctypes.Structure):
    _fields_ = [("type", ci), ("serial", ul), ("send_event", ci), ("display", vp), ("window", ul),
                ("message_type", ul), ("format", ci), ("data", ctypes.c_long * 5)]
class XEvent(ctypes.Union):
    _fields_ = [("xclient", ClientMessage), ("pad", ctypes.c_long * 24)]
x.XSendEvent.argtypes = [vp, ul, ci, ctypes.c_long, ctypes.POINTER(XEvent)]
HANDLER = ctypes.CFUNCTYPE(ci, vp, vp)(lambda d, e: 0)   # ignore errors (windows vanish)
x.XSetErrorHandler.argtypes = [vp]
x.XSetErrorHandler(ctypes.cast(HANDLER, vp))
if xt:
    xt.XTestFakeKeyEvent.argtypes = [vp, ui, ci, ul]

dpy = x.XOpenDisplay(None)
if not dpy:
    sys.exit(0)
root, scr = x.XDefaultRootWindow(dpy), x.XDefaultScreen(dpy)
A = lambda n: x.XInternAtom(dpy, n, 0)
A_CLIENTS, A_WMSTATE, A_ACTIVE = A(b"_NET_CLIENT_LIST"), A(b"WM_STATE"), A(b"_NET_ACTIVE_WINDOW")
A_NAME, A_WMNAME = A(b"_NET_WM_NAME"), A(b"WM_NAME")

def raw(w, atom, n=4096):
    t, f, cnt, after, data = ul(), ci(), ul(), ul(), vp()
    if x.XGetWindowProperty(dpy, w, atom, 0, n, 0, 0, ctypes.byref(t), ctypes.byref(f),
                            ctypes.byref(cnt), ctypes.byref(after), ctypes.byref(data)) != 0 or not data:
        return None, 0
    try:
        if f.value == 32:
            return list(ctypes.cast(data, ctypes.POINTER(ul))[:cnt.value]), 32
        return ctypes.string_at(data, cnt.value), f.value
    finally:
        x.XFree(data)

def longs(w, atom, n=4096):
    v, f = raw(w, atom, n)
    return v if f == 32 else []

def title(w):
    for atom in (A_NAME, A_WMNAME):
        v, f = raw(w, atom, 256)
        if f == 8 and v:
            return v.decode("utf-8", "replace")
    return ""

def children(w):
    r, p, kids, n = ul(), ul(), vp(), ui()
    if not x.XQueryTree(dpy, w, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)) or not kids:
        return []
    try:
        return list(ctypes.cast(kids, ctypes.POINTER(ul))[:n.value])
    finally:
        x.XFree(kids)

def windows():
    wins = longs(root, A_CLIENTS)
    if wins:
        return wins
    out = []
    for w in children(root):
        out.append(w); out.extend(children(w))
    return out

def is_bnet(w):
    h = ClassHint()
    if not x.XGetClassHint(dpy, w, ctypes.byref(h)):
        return False
    name = b""
    for ptr in (h.res_name, h.res_class):
        if ptr:
            name += ctypes.string_at(ptr) + b" "
            x.XFree(ptr)
    return b"battle.net" in name.lower()

def size(w):
    r, gx, gy, gw, gh, bw, d = ul(), ci(), ci(), ui(), ui(), ui(), ui()
    if not x.XGetGeometry(dpy, w, ctypes.byref(r), ctypes.byref(gx), ctypes.byref(gy),
                          ctypes.byref(gw), ctypes.byref(gh), ctypes.byref(bw), ctypes.byref(d)):
        return 0, 0
    return gw.value, gh.value

def iconic(w):
    s = longs(w, A_WMSTATE, 2)
    return bool(s) and s[0] == 3

def activate(w):
    ev = XEvent()
    ev.xclient.type = 33; ev.xclient.send_event = 1; ev.xclient.window = w
    ev.xclient.message_type = A_ACTIVE; ev.xclient.format = 32
    ev.xclient.data[0] = 2; ev.xclient.data[1] = 0           # source: pager, CurrentTime
    x.XSendEvent(dpy, root, 0, (1 << 19) | (1 << 20), ctypes.byref(ev))
    x.XRaiseWindow(dpy, w)
    x.XSetInputFocus(dpy, w, 1, 0)
    x.XFlush(dpy)

def press_enter():
    if not xt:
        return False
    kc = x.XKeysymToKeycode(dpy, 0xff0d)                      # XK_Return
    xt.XTestFakeKeyEvent(dpy, kc, 1, 0); xt.XTestFakeKeyEvent(dpy, kc, 0, 30)
    x.XFlush(dpy)
    return True

def log(msg):
    print("bnet helper: " + msg, file=sys.stderr, flush=True)

end = time.time() + timeout
minimized = {}          # window -> times minimized (Battle.net sometimes restores itself)
seen_main = None        # when the main window first appeared
presses, last_press = 0, 0.0
while time.time() < end and not os.path.exists(stop):
    now = time.time()
    for w in windows():
        if not is_bnet(w):
            continue
        state = longs(w, A_WMSTATE, 2)
        if not state:
            continue                                          # not mapped
        gw, gh = size(w)
        main = gw >= 700 and gh >= 450 and "login" not in title(w).lower()
        if main and press:
            if seen_main is None:
                seen_main = now; log("main window is up")
            # Give the page time to load, then press Play (Enter) – 3 tries, 25 s apart.
            if presses < 3 and now - seen_main >= 8 and now - last_press >= 25:
                presses += 1; last_press = now
                activate(w); time.sleep(0.6)
                ok = press_enter()
                log("pressed Play (Enter), try %d%s" % (presses, "" if ok else " – XTest missing"))
                time.sleep(0.8)
                x.XIconifyWindow(dpy, w, scr); x.XFlush(dpy)
                continue
        if not iconic(w) and minimized.get(w, 0) < 6:
            minimized[w] = minimized.get(w, 0) + 1
            x.XIconifyWindow(dpy, w, scr)
    x.XFlush(dpy)
    time.sleep(0.25)
log("done (presses: %d)" % presses)
__HIDER__
    HIDER_PID=$!
    log "play: Battle.net helper on (keeps it minimized, presses Play if needed)"
}

bnet_hide_stop() {
    [[ -n "$HIDER_PID" ]] || return 0
    : >"$BASE/hider.stop"
    sleep 0.3; kill "$HIDER_PID" 2>/dev/null; wait "$HIDER_PID" 2>/dev/null
    HIDER_PID=""; rm -f "$BASE/hider.stop"
}

do_play() {
    ready || { do_install; ready || return 1; }
    rotate_log
    if game_running; then notify "WoW Forever is already running."; return 0; fi

    notify "Starting WoW Forever…"
    log "play"
    play_state starting "Starting through Battle.net…"
    # Battle.net reuses the saved login and starts the game straight away.
    # If the game is not installed yet, Battle.net simply opens on its page.
    bnet_running || bnet_apply_behavior   # Battle.net reads it when it starts

    # Try the full set-up first; if Proton/umu gives up within seconds, try again
    # without the dedicated-GPU wrapper and without GameMode (the usual suspects).
    # Signed in: start Battle.net minimized (no window at all).
    # Signed in: Battle.net's windows are kept minimized (no --autostarted:
    # Battle.net may then ignore the launch request).
    local -a hidden=()
    [[ -n "$(bnet_account)" ]] && hidden=(1)
    # Battle.net still flashes its "Logging in" window and may open its main
    # window; with a saved login neither is needed, so keep them minimized.
    (( ${#hidden[@]} )) && bnet_hide_start $((GAME_START_TIMEOUT + 60))
    local attempt pid rc i started=0
    for attempt in full plain; do
        if [[ $attempt == full ]]; then
            RUN_WRAP=1 run_win "$BNET_EXE" --exec="launch $PRODUCT_CODE" --exec="focus play" & pid=$!
        else
            log "play: retrying without the GPU wrapper tool and GameMode (still on the dedicated GPU)"
            play_state starting "Starting again with simpler settings…"
            GPU_NO_WRAP=1 RUN_WRAP=0 run_win "$BNET_EXE" --exec="launch $PRODUCT_CODE" --exec="focus play" & pid=$!
        fi
        for ((i = 0; i < 25; i++)); do
            sleep 1
            kill -0 "$pid" 2>/dev/null || break
            any_running && { started=1; break; }
        done
        if (( started )) || kill -0 "$pid" 2>/dev/null; then disown "$pid" 2>/dev/null; started=1; break; fi
        wait "$pid"; rc=$?
        any_running && { started=1; break; }
        log "play: Battle.net did not start (attempt $attempt, exit $rc)"
    done
    if (( ! started )); then
        bnet_hide_stop
        play_state failed "Battle.net could not be started. Settings → Open the log shows why."
        return 1
    fi

    # Stay alive while the game runs, so Steam (Gaming Mode) knows it is running.
    # Battle.net often updates itself on start and restarts without the launch
    # request, or closes on its own. Keep it going, hidden, and ask it again:
    #  - Battle.net gone  -> start it again (hidden) with the launch request
    #  - running, no game -> ask again / start the client ourselves (see below)
    #  - only after that  -> show its window (sign-in expired, a question…)
    local wrap=1 nowrap=0; [[ $attempt == plain ]] && { wrap=0; nowrap=1; }
    local restarts=0 step=0 gone=0 since=0
    for ((i = 0; i < GAME_START_TIMEOUT; i += 2)); do
        game_running && break
        sleep 2; (( since += 2 ))
        game_running && break
        if ! bnet_running; then
            (( gone += 2 ))
            # Give its own updater/restart a few seconds before stepping in.
            if (( gone >= 8 && restarts < 3 )); then
                (( restarts++ )); gone=0; since=0
                log "play: Battle.net is not running – starting it again (hidden, try $restarts)"
                play_state starting "Starting Battle.net again…"
                RUN_WRAP=$wrap GPU_NO_WRAP=$nowrap run_win "$BNET_EXE" --exec="launch $PRODUCT_CODE" --exec="focus play" &
                disown 2>/dev/null
            fi
            continue
        fi
        gone=0
        # Battle.net is up but no game yet. It may still be signing in or
        # updating, or it only opened the game page. 40 s apart:
        #   1. ask again ("launch WoWF")   2. ask by product id ("launch_uid …")
        #   3. show Battle.net – it needs you (sign-in, update question)
        (( since >= 40 )) || continue
        since=0; (( step++ ))
        case $step in
            1|2)
                local req="launch $PRODUCT_CODE" uid
                if (( step == 2 )); then uid="$(game_uid)"; [[ -n "$uid" ]] && req="launch_uid $uid"; fi
                log "play: no game yet – asking Battle.net again: $req"
                play_state starting "Waiting for Battle.net to start the game…"
                RUN_WRAP=$wrap GPU_NO_WRAP=$nowrap run_win "$BNET_EXE" --exec="$req" --exec="focus play" &
                disown 2>/dev/null ;;
            3)
                log "play: still no game – showing Battle.net"
                bnet_hide_stop
                play_state starting "Battle.net needs you – press Play there if it does not start."
                run_win "$BNET_EXE" & disown 2>/dev/null ;;
        esac
    done
    bnet_hide_stop
    if game_running; then
        play_state clear
        local gp; gp="$(prefix_pids "$GAME_RX" | head -n1)"
        log "game started: $(proc_exe "$gp") (pid $gp)"
        perf_profile_on
        while game_running; do sleep 5; done
        perf_profile_off
        log "game closed"
        # In Gaming Mode close Battle.net too, so no stray window is left behind.
        [[ -n "${SteamGameId:-}${SteamAppId:-}" ]] && do_stop quiet
    else
        if bnet_running; then
            play_state info "Battle.net is open – if the game did not start, press Play there (or install WoW Forever)."
        else
            play_state failed "The game did not start. Settings → Open the log shows why."
        fi
        log "play: no game after ${GAME_START_TIMEOUT}s"
        # Gaming Mode: keep Steam attached to Battle.net.
        if [[ -n "${SteamGameId:-}${SteamAppId:-}" ]]; then while any_running; do sleep 5; done; fi
    fi
    return 0
}

play_state() {   # play_state starting|failed|info|clear ["message"] – shown in the window
    local f="$BASE/play.state"
    if [[ "$1" == clear ]]; then rm -f "$f"; return 0; fi
    local now; printf -v now '%(%s)T' -1
    printf '%s\t%s\t%s\n' "$1" "$now" "${2//$'\t'/ }" >"$f.tmp" && mv -f "$f.tmp" "$f"
}

do_bnet() {   # wowforever bnet [--signin]
    ready || { do_install; ready || return 1; }
    rotate_log
    if [[ "${1:-}" == --signin && -n "$(bnet_account)" ]]; then
        # Already signed in and remembered: no need to show Battle.net at all.
        play_state info "Already signed in to Battle.net – just press Play."
        return 0
    fi
    notify "Opening Battle.net…"
    run_win "$BNET_EXE" &
    disown 2>/dev/null || true
}

do_addons() {
    load_conf
    local f; f="$(find_game_dir)"
    if [[ -z "$f" ]]; then
        [[ -d "$WOW_ROOT" ]] \
            || fail "WoW Forever is not installed yet, so there is no AddOns folder."
        # Folder name not recognised: open the World of Warcraft folder instead.
        xdg-open "$WOW_ROOT" >/dev/null 2>&1 &
        return 0
    fi
    mkdir -p "$f/Interface/AddOns"
    xdg-open "$f/Interface/AddOns" >/dev/null 2>&1 &
}

do_stop() {   # do_stop [quiet]
    load_conf
    local pids
    if [[ -n "$PROTON" && -x "$PROTON/files/bin/wineserver" ]]; then
        WINEPREFIX="$PREFIX" "$PROTON/files/bin/wineserver" -k >>"$LOG" 2>&1 || true
    fi
    sleep 1
    pids="$(prefix_pids)"
    if [[ -n "$pids" ]]; then
        # shellcheck disable=SC2086
        kill $pids 2>/dev/null; sleep 2
        pids="$(prefix_pids)"
        # shellcheck disable=SC2086
        [[ -n "$pids" ]] && kill -9 $pids 2>/dev/null
    fi
    log "stop"
    bnet_apply_behavior   # Battle.net is closed now, so the setting sticks
    [[ "${1:-}" == quiet ]] || notify "Battle.net and the game have been closed."
    return 0
}

do_log() { [[ -f "$LOG" ]] || : >"$LOG"; xdg-open "$LOG" >/dev/null 2>&1 & }

write_icon() {
    mkdir -p "$ICON_DIR"
    cat >"$ICON" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">
  <defs>
    <linearGradient id="cBronze" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#f6dc9a"/><stop offset=".35" stop-color="#c9933a"/>
      <stop offset=".7" stop-color="#8a5a1c"/><stop offset="1" stop-color="#4a2e0c"/>
    </linearGradient>
    <linearGradient id="cBronzeEdge" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#ffefc2"/><stop offset=".5" stop-color="#a8742a"/><stop offset="1" stop-color="#3a230a"/>
    </linearGradient>
    <radialGradient id="cField" cx="50%" cy="35%" r="75%">
      <stop offset="0" stop-color="#2f5e8f"/><stop offset=".55" stop-color="#173456"/><stop offset="1" stop-color="#0a1626"/>
    </radialGradient>
    <linearGradient id="cBlade" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#8d9bb0"/><stop offset=".45" stop-color="#f4f8ff"/>
      <stop offset=".55" stop-color="#c9d3e2"/><stop offset="1" stop-color="#5d6a80"/>
    </linearGradient>
    <radialGradient id="cGem" cx="40%" cy="35%" r="65%">
      <stop offset="0" stop-color="#e6fbff"/><stop offset=".35" stop-color="#5fd4ff"/>
      <stop offset=".8" stop-color="#1679c9"/><stop offset="1" stop-color="#0b3c6e"/>
    </radialGradient>
    <radialGradient id="cGlow" cx="50%" cy="50%" r="50%">
      <stop offset="0" stop-color="#5fd4ff" stop-opacity=".75"/><stop offset="1" stop-color="#5fd4ff" stop-opacity="0"/>
    </radialGradient>
  </defs>

  <!-- feathered wings behind the shield -->
  <g stroke="#3a230a" stroke-width="1.8" stroke-linejoin="round">
    <g fill="url(#cBronze)">
      <path d="M66 62 C40 52 16 58 4 80 C24 76 42 78 58 86 Z"/>
      <path d="M62 84 C38 80 18 90 8 112 C28 104 46 104 60 108 Z"/>
      <path d="M62 106 C42 106 26 118 20 138 C36 128 52 126 64 128 Z"/>
      <path d="M190 62 C216 52 240 58 252 80 C232 76 214 78 198 86 Z"/>
      <path d="M194 84 C218 80 238 90 248 112 C228 104 210 104 196 108 Z"/>
      <path d="M194 106 C214 106 230 118 236 138 C220 128 204 126 192 128 Z"/>
    </g>
    <g fill="none" stroke="#ffe6a8" stroke-opacity=".5" stroke-width="1.2">
      <path d="M58 70 C40 66 24 70 14 78"/><path d="M56 92 C40 90 26 96 18 106"/><path d="M58 114 C44 114 34 120 28 130"/>
      <path d="M198 70 C216 66 232 70 242 78"/><path d="M200 92 C216 90 230 96 238 106"/><path d="M198 114 C212 114 222 120 228 130"/>
    </g>
  </g>

  <!-- shield: bronze rim -->
  <path d="M128 22 L210 48 C210 128 186 190 128 234 C70 190 46 128 46 48 Z"
        fill="url(#cBronzeEdge)" stroke="#2a1806" stroke-width="3" stroke-linejoin="round"/>
  <!-- shield: field -->
  <path d="M128 38 L196 59 C195 128 175 180 128 216 C81 180 61 128 60 59 Z"
        fill="url(#cField)" stroke="#e0b25a" stroke-width="2" stroke-opacity=".55"/>
  <!-- rim highlight -->
  <path d="M128 26 L206 51" stroke="#fff3cf" stroke-opacity=".7" stroke-width="2" fill="none"/>
  <path d="M128 26 L50 51" stroke="#fff3cf" stroke-opacity=".45" stroke-width="2" fill="none"/>
  <!-- rim rivets -->
  <g fill="#ffe6a8" stroke="#5a3a10" stroke-width="1">
    <circle cx="128" cy="31" r="4"/><circle cx="203" cy="55" r="3.5"/><circle cx="53" cy="55" r="3.5"/>
    <circle cx="196" cy="118" r="3.2"/><circle cx="60" cy="118" r="3.2"/><circle cx="128" cy="225" r="3.5"/>
  </g>

  <!-- arcane glow behind crossguard -->
  <circle cx="128" cy="108" r="40" fill="url(#cGlow)"/>

  <!-- sword -->
  <path d="M120 112 L136 112 L134 190 L128 204 L122 190 Z" fill="url(#cBlade)" stroke="#2c3442" stroke-width="1.5"/>
  <path d="M128 114 L128 198" stroke="#ffffff" stroke-opacity=".55" stroke-width="1.2"/>
  <!-- grip + pommel -->
  <rect x="123" y="66" width="10" height="34" rx="3" fill="#4a2e14" stroke="#24160a" stroke-width="1.5"/>
  <path d="M123 74 h10 M123 82 h10 M123 90 h10" stroke="#c9933a" stroke-width="1.6"/>
  <circle cx="128" cy="60" r="8" fill="url(#cBronze)" stroke="#2a1806" stroke-width="1.5"/>
  <!-- crossguard -->
  <path d="M84 104 C96 98 110 100 128 100 C146 100 160 98 172 104 C164 110 150 114 128 114 C106 114 92 110 84 104 Z"
        fill="url(#cBronze)" stroke="#2a1806" stroke-width="2" stroke-linejoin="round"/>
  <!-- gem -->
  <circle cx="128" cy="107" r="10.5" fill="url(#cGem)" stroke="#f6dc9a" stroke-width="2.2"/>
  <circle cx="124.5" cy="103.5" r="3" fill="#ffffff" opacity=".85"/>
</svg>
SVG
}

write_desktop() {   # one menu entry: "WoW Forever" (window; Play etc. in its right-click menu)
    mkdir -p "$APPS"
    rm -f "$APPS/wowforever-play.desktop"   # older versions added a second entry
    cat >"$APPS/wowforever-launcher.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=WoW Forever
GenericName=Game launcher
Comment=Launch World of Warcraft: Forever through Battle.net (Proton)
Exec="$BIN" ui
Icon=wowforever-launcher
Terminal=false
Categories=Game;
StartupWMClass=wowforever-launcher
Keywords=wow;warcraft;forever;battle.net;launcher;
Actions=play;bnet;addons;

[Desktop Action play]
Name=Play
Exec="$BIN" play

[Desktop Action bnet]
Name=Open Battle.net
Exec="$BIN" bnet

[Desktop Action addons]
Name=AddOns folder
Exec="$BIN" addons
EOF
    has update-desktop-database && update-desktop-database "$APPS" >/dev/null 2>&1
    # refresh the icon theme cache, so the menu shows the icon right away
    has gtk-update-icon-cache && gtk-update-icon-cache -f -t -q "$DATA/icons/hicolor" >/dev/null 2>&1
    return 0
}

install_self() {   # copy this script to ~/.local/bin/wowforever
    local self; self="$(readlink -f "${BASH_SOURCE[0]}")"
    mkdir -p "$(dirname "$BIN")"
    if [[ "$self" != "$(readlink -f "$BIN" 2>/dev/null)" ]]; then
        cp -f "$self" "$BIN.tmp" && chmod +x "$BIN.tmp" && mv -f "$BIN.tmp" "$BIN"
    fi
}

mount_roots() {   # other drives (Bazzite/Fedora mount them under /run/media or /var/mnt)
    local u d; u="$(id -un)"
    for d in /run/media/"$u"/* /media/"$u"/* /var/mnt/* /mnt/* /run/mnt/*; do
        [[ -d "$d" && -r "$d" ]] && printf '%s\n' "$d"
    done
}

find_existing_bnet() {   # prefixes elsewhere that already contain Battle.net (one per line)
    local root
    for root in "$HOME/Games" \
                "$HOME/.local/share/Steam/steamapps/compatdata" "$HOME/.steam/steam/steamapps/compatdata" \
                "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/steamapps/compatdata" \
                "$HOME/.var/app/com.usebottles.bottles/data/bottles/bottles" "$HOME/.local/share/bottles/bottles" \
                "$HOME/Faugus" "$HOME/.var/app/io.github.Faugus.faugus-launcher/data/faugus" \
                "$HOME/.wine" "$HOME/.local/share/wineprefixes"; do
        [[ -d "$root" ]] || continue
        find "$root" -maxdepth 7 \( -name windows -o -name 'World of Warcraft' -o -name users \) -prune -o \
             -type f -path '*/drive_c/Program Files*/Battle.net/Battle.net.exe' -print 2>/dev/null
    done
    # other drives: a bit deeper, skipping big game and system folders
    while IFS= read -r root; do
        timeout 45 find "$root" -maxdepth 8 \( -name windows -o -name 'World of Warcraft' -o -name users -o -name common \
             -o -name shadercache -o -name '.Trash*' -o -name lost+found \) -prune -o \
             -type f -path '*/drive_c/Program Files*/Battle.net/Battle.net.exe' -print 2>/dev/null
    done < <(mount_roots)
}
existing_bnet_prefixes() {   # unique prefixes, without the one in use
    find_existing_bnet | sed 's#/drive_c/.*##' | awk -v own="$PREFIX" '$0 != own && !seen[$0]++'
}

finish_setup() {   # make the launcher ready around an existing Battle.net – nothing is reinstalled
    mkdir -p "$BASE" "$TOOLS" "$CACHE"
    exec 9>"$BASE/install.lock"
    if has flock && ! flock -n 9; then return 0; fi
    progress "Finishing the setup – looking for Proton…"
    install_self
    find_umu
    find_proton
    save_conf
    write_icon; write_desktop; write_ui
    bnet_apply_behavior
    log "setup finished: umu=$UMU proton=$PROTON prefix=$PREFIX"
    progress_clear
    exec 9>&-
}

missing_parts() {   # what is still missing for "ready" (used by the window)
    local m=""
    [[ -n "$UMU" && -x "$UMU" ]] || m+="umu "
    [[ "$PROTON" == GE-Proton || ( -n "$PROTON" && -f "$PROTON/proton" ) ]] || m+="proton "
    [[ -f "$BNET_EXE" ]] || m+="battlenet "
    printf '%s' "${m% }"
}

do_install() {
    [[ $EUID -ne 0 ]] || fail "Do not run the launcher as root (no sudo)."
    mkdir -p "$BASE"
    # Only one installation at a time (e.g. when Install is clicked twice).
    exec 9>"$BASE/install.lock"
    if has flock && ! flock -n 9; then notify "The installation is already running."; return 0; fi
    local t; for t in curl tar python3 find pgrep timeout; do has "$t" || fail "Missing program: $t"; done

    say "$APP $VERSION – installation"
    progress "Preparing the installation…"
    mkdir -p "$BASE" "$TOOLS" "$CACHE"
    rotate_log
    load_conf

    # 1) The launcher itself in ~/.local/bin
    install_self

    # 2) umu-launcher + GE-Proton
    find_umu
    find_proton
    save_conf
    log "install: umu=$UMU proton=$PROTON"

    # 3) Shortcuts, icon and the launcher window
    write_icon
    write_desktop
    write_ui

    # 4) Battle.net – reuse an existing installation if there is one
    if [[ ! -f "$BNET_EXE" ]]; then
        local found
        progress "Looking for a Battle.net that is already installed (also on other drives)…"
        found="$(existing_bnet_prefixes | head -n1)"
        if [[ -n "$found" ]] && ask "Battle.net is already installed here:
$found

Use this installation? Your games and sign-in there are reused and nothing is downloaded again.
Choose No to install a separate, fresh Battle.net."; then
            PREFIX="$found"; set_paths; GAME_DIR=""; save_conf
            log "install: using existing prefix $PREFIX"
        fi
    fi
    if [[ -f "$BNET_EXE" ]]; then
        say "Battle.net is already installed in the prefix."
    else
        say "Downloading the Battle.net installer…"
        download_progress "$BNET_SETUP_URL" "$CACHE/Battle.net-Setup.exe" "Downloading the Battle.net installer…" \
            || fail "Downloading the Battle.net installer failed."

        progress "Read the message window, then click OK."
        info "The Battle.net installer will open in a moment.

The first start can take a few minutes (Proton prepares the prefix and downloads the Steam Runtime). The launcher window shows what is happening.

After the installation:
1. Sign in and tick \"Remember me\".
2. Choose World of Warcraft → game version → WoW Forever.
3. Click Install and wait for the game to download.

From then on, start the game with the \"WoW Forever\" shortcut – no password needed."

        say "Starting the Battle.net installer (this can take a while)…"
        progress "Preparing Proton and the Steam Runtime…"
        run_win "$CACHE/Battle.net-Setup.exe" --lang=enUS --installpath="$BNET_WIN_DIR" &
        local setup_pid=$! waited=0
        # Battle.net starts on its own after the setup and keeps running, so do not
        # wait for the setup process to exit – only until Battle.net.exe exists.
        while [[ ! -f "$BNET_EXE" ]] && kill -0 "$setup_pid" 2>/dev/null && (( waited < INSTALL_TIMEOUT )); do
            # Windows programs show Windows paths (C:\…) – that means the installer is up.
            if pgrep -u "$UID" -f '[A-Za-z]:\\.*[Bb]attle' >/dev/null 2>&1; then
                progress "The Battle.net installer is open – follow its steps in its window."
            fi
            sleep 3; (( waited += 3 ))
        done
        disown "$setup_pid" 2>/dev/null || true
    fi

    if [[ -f "$BNET_EXE" ]]; then
        rm -f "$CACHE/Battle.net-Setup.exe"
        bnet_apply_behavior
        log "install: done"
        progress_clear
        exec 9>&-   # release the install lock
        info "All done! 🎉

Your application menu now has:
• WoW Forever – starts the game right away
• WoW Forever Launcher – menu (Battle.net, AddOns, close)

Gaming Mode: Steam → Add a Non-Steam Game → WoW Forever."
    else
        fail "The Battle.net installer finished, but Battle.net.exe was not found.
Run it again: wowforever install"
    fi
}

do_update() {   # fetch the newest launcher from GitHub
    say "Checking for a new version…"
    local tmp new_ver
    new_tmp; tmp="$NEW_TMP"
    # raw.githubusercontent.com caches ".../main/..." for a few minutes after a push.
    # Ask GitHub for the newest commit and download that exact, never-stale version.
    local sha url="$REPO_RAW"
    sha="$(curl -fsSL --retry 2 --connect-timeout 15 \
            "https://api.github.com/repos/slipciok85/wowforever-launcher/commits/main" 2>>"$LOG" \
           | python3 -c 'import json,sys; print(json.load(sys.stdin)["sha"])' 2>/dev/null)"
    [[ "$sha" =~ ^[0-9a-f]{40}$ ]] && url="https://raw.githubusercontent.com/slipciok85/wowforever-launcher/$sha/wowforever-launcher.sh"
    log "update: $url"
    download "$url" "$tmp/wowforever" || fail "Could not download the new version."
    bash -n "$tmp/wowforever" 2>/dev/null && grep -q '^APP="WoW Forever Launcher"' "$tmp/wowforever" \
        || fail "The downloaded file is not a valid launcher."
    new_ver="$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$tmp/wowforever" | head -n1)"
    if [[ "$new_ver" == "$VERSION" ]]; then
        info "You already have the newest version ($VERSION)."
        return 0
    fi
    mkdir -p "$(dirname "$BIN")"
    # Replace atomically (new file + rename), so a running copy is never overwritten mid-read.
    cp -f "$tmp/wowforever" "$BIN.tmp" && chmod 755 "$BIN.tmp" && mv -f "$BIN.tmp" "$BIN" \
        || fail "Could not replace $BIN."
    write_icon; write_desktop
    log "update: $VERSION -> $new_ver"
    info "Updated from $VERSION to $new_ver."
}

do_uninstall() {
    load_conf
    if [[ "$PREFIX" == "$BASE"/* ]]; then
        ask "Remove WoW Forever Launcher TOGETHER with its prefix?

This also deletes Battle.net and the downloaded game from:
$BASE" || return 0
    else
        ask "Remove WoW Forever Launcher?

Your existing Battle.net installation is kept:
$PREFIX" || return 0
    fi
    do_stop quiet
    rm -rf "$BASE" "$HOME"/.var/app/*/data/wowforever-launcher
    rm -f "$APPS/wowforever-launcher.desktop" "$APPS/wowforever-play.desktop" "$ICON" "$BIN"
    has update-desktop-database && update-desktop-database "$APPS" >/dev/null 2>&1
    info "The launcher has been removed."
}

do_menu() {
    ready || { do_install; return; }
    local state="Battle.net: not running" game="WoW Forever: not found yet"
    bnet_running && state="Battle.net: running"
    if game_running; then game="WoW Forever: running"
    elif [[ -n "$(find_game_dir)" ]]; then game="WoW Forever: ready to play"
    fi
    local text="$state  •  $game" choice=""
    local -a items=(
        play      "▶  Play"
        bnet      "Open Battle.net (sign-in, updates, settings)"
        addons    "AddOns folder"
        stop      "Close Battle.net and the game"
        update    "Update the launcher"
        log       "Show log"
        uninstall "Uninstall launcher"
    )

    case "$GUI" in
        kdialog)
            choice="$(kdialog --title "$APP $VERSION" --menu "$text" "${items[@]}" 2>/dev/null)" ;;
        zenity)
            choice="$(zenity --list --title="$APP $VERSION" --text="$text" --width=460 --height=380 \
                --column=id --column="Action" --hide-column=1 --print-column=1 \
                "${items[@]}" 2>/dev/null)" ;;
        *)
            echo "$text"
            local c
            select c in play bnet addons stop update log uninstall; do choice="$c"; break; done ;;
    esac

    case "$choice" in
        play) do_play ;; bnet) do_bnet ;; addons) do_addons ;; stop) do_stop ;;
        update) do_update ;; log) do_log ;; uninstall) do_uninstall ;;
        *) : ;;
    esac
}

usage() {
    cat <<EOF
$APP $VERSION

  wowforever              Battle.net-style launcher window (installs on first run)
  wowforever menu         Simple text/KDE menu instead of the window
  wowforever logo <img>   Set your own game logo for the window (png/jpg/webp/svg)
  wowforever use [folder] Use an existing Battle.net or game folder (also on other drives)
  wowforever background [image|--remove]   Your own background picture for the window
  wowforever play         Start WoW Forever right away
  wowforever bnet         Open Battle.net
  wowforever addons       Open the Interface/AddOns folder
  wowforever stop         Close Battle.net and the game
  wowforever install      Install / repair
  wowforever update       Update the launcher from GitHub
  wowforever gpu          Show the dedicated GPU the game runs on (always used)
  wowforever optimize     Show the gaming optimizations (always on)
  wowforever log          Show the log
  wowforever uninstall    Remove the launcher, the prefix and the game
EOF
}

# ----------------------------------------------------------------------------
# ----------------------------------------------------------------------------
#  Launcher window (local web UI)
# ----------------------------------------------------------------------------
write_ui() {   # write the window's files (server + page) into $UI_DIR
    mkdir -p "$UI_DIR"
    cat >"$UI_DIR/wowforever-ui.py" <<'__WOWUI_PY__'
#!/usr/bin/env python3
# Local web UI for WoW Forever Launcher.
# Serves a Battle.net-style window on 127.0.0.1 and calls back into the
# `wowforever` shell launcher. It never handles your Blizzard password:
# signing in happens in the real Battle.net window (once, "Remember me").
import json
import os
import secrets
import socketserver
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.environ.get("WOWFOREVER_BIN") or os.path.expanduser("~/.local/bin/wowforever")
TOKEN = secrets.token_urlsafe(16)
IDLE_LIMIT = 15 * 60          # no request for 15 minutes: the window is gone, stop
last_seen = time.monotonic()

# endpoint -> fixed argument list for `wowforever`. No user text is ever
# passed to the shell, so the API cannot be used to run arbitrary commands.
ACTIONS = {
    "play":    ["play"],
    "signin":  ["bnet", "--signin"],
    "bnet":    ["bnet"],
    "stop":    ["stop"],
    "addons":  ["addons"],
    "update":  ["update"],
    "install": ["install"],
    "use":     ["use"],
    "log":     ["log"],
}


def spawn(args):
    """Run `wowforever <args>` detached; never block the request."""
    try:
        subprocess.Popen(
            [BIN, *args],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            stdin=subprocess.DEVNULL, start_new_session=True,
        )
        return True
    except Exception:
        return False


def status():
    try:
        out = subprocess.run([BIN, "status"], capture_output=True, text=True,
                             timeout=20).stdout.strip()
        return json.loads(out)
    except Exception:
        return {"installed": False, "error": True}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def setup(self):
        global last_seen
        last_seen = time.monotonic()
        super().setup()

    # --- guards -------------------------------------------------------------
    def _host_ok(self):
        host = self.headers.get("Host", "").split(":")[0]
        return host in ("127.0.0.1", "localhost")

    def _auth(self, q):
        tok = (q.get("t", [""])[0]) or self.headers.get("X-Token", "")
        return bool(tok) and secrets.compare_digest(tok, TOKEN)

    def _send(self, code, body=b"", ctype="text/plain"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if body:
            try:
                self.wfile.write(body)
            except BrokenPipeError:
                pass

    # --- routes -------------------------------------------------------------
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        if not self._host_ok():
            return self._send(403, "forbidden")
        if u.path in ("/", "/index.html"):
            try:
                with open(os.path.join(HERE, "index.html"), "rb") as f:
                    return self._send(200, f.read(), "text/html; charset=utf-8")
            except OSError:
                return self._send(500, "ui missing")
        if u.path == "/background":
            # A background picture the user chose ("wowforever background <file>").
            for ext, ctype in (("jpg", "image/jpeg"), ("jpeg", "image/jpeg"),
                               ("png", "image/png"), ("webp", "image/webp")):
                p = os.path.join(HERE, "background." + ext)
                if os.path.exists(p):
                    with open(p, "rb") as f:
                        return self._send(200, f.read(), ctype)
            return self._send(404, "no background")
        if u.path == "/game-logo":
            # A logo the user placed themselves ("wowforever logo <file>").
            for ext, ctype in (("png", "image/png"), ("jpg", "image/jpeg"),
                               ("jpeg", "image/jpeg"), ("webp", "image/webp"),
                               ("svg", "image/svg+xml")):
                p = os.path.join(HERE, "game-logo." + ext)
                if os.path.exists(p):
                    with open(p, "rb") as f:
                        return self._send(200, f.read(), ctype)
            return self._send(404, "no logo")
        if u.path == "/api/status":
            if not self._auth(q):
                return self._send(403, "forbidden")
            return self._send(200, json.dumps(status()), "application/json")
        return self._send(404, "not found")

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        if not self._host_ok() or not self._auth(q):
            return self._send(403, "forbidden")
        name = u.path[5:] if u.path.startswith("/api/") else ""
        if name == "quit":
            threading.Thread(target=self.server.shutdown, daemon=True).start()
            return self._send(200, "bye")
        if name in ACTIONS:
            spawn(ACTIONS[name])
            return self._send(200, '{"ok":true}', "application/json")
        return self._send(404, "not found")


def main():
    srv = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler)
    srv.daemon_threads = True
    port = srv.server_address[1]
    # First line of stdout is the URL the launcher opens.
    print(f"http://127.0.0.1:{port}/?t={TOKEN}", flush=True)

    def watchdog():
        while True:
            time.sleep(30)
            if time.monotonic() - last_seen > IDLE_LIMIT:
                srv.shutdown()
                return
    threading.Thread(target=watchdog, daemon=True).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
__WOWUI_PY__
    cat >"$UI_DIR/index.html" <<'__WOWUI_HTML__'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>WoW Forever Launcher</title>
<style>
  :root{
    --bg:#0a0d14; --panel:#10151f; --panel2:#171e2b; --line:#232c3d; --text:#e9edf5; --muted:#8c97ab; --dim:#5f6b7f;
    --blue:#1c9bff; --blue-hi:#5bb8ff; --blue-lo:#1374d6; --gold:#e0a93a; --gold-hi:#ffe7a3; --ok:#51d08a; --off:#6b7688;
  }
  *{box-sizing:border-box;margin:0;padding:0}
  [hidden]{display:none!important}
  html,body{height:100%}
  body{background:var(--bg);color:var(--text);font:13px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,Ubuntu,sans-serif;
    overflow:hidden;user-select:none;-webkit-user-select:none}
  .win{display:flex;height:100vh}
  /* thin gold frame around the whole window, in the WoW launcher style */
  body::after{content:"";position:fixed;inset:0;pointer-events:none;z-index:50;
    border:2px solid rgba(206,156,66,.85);
    box-shadow:inset 0 0 0 1px rgba(0,0,0,.6),inset 0 0 0 2px rgba(255,214,130,.18),inset 0 0 22px rgba(214,165,72,.12)}

  /* ---------- left: banner ---------- */
  .banner{position:relative;flex:1;min-width:0;overflow:hidden;
    background:radial-gradient(700px 420px at 60% 10%,#1b2a45 0%,transparent 65%),linear-gradient(180deg,#0e1420,#090c13)}
  .bg{position:absolute;inset:0;background-size:cover;background-position:right center;opacity:0;transition:opacity .6s ease}
  .banner.has-bg .bg{opacity:1}
  .bg-shade{position:absolute;inset:0;display:none;
    background:linear-gradient(90deg,rgba(8,11,17,.75) 0%,rgba(8,11,17,.35) 40%,rgba(8,11,17,0) 70%),
               linear-gradient(0deg,rgba(8,11,17,.85) 0%,rgba(8,11,17,0) 30%)}
  .banner.has-bg .bg-shade{display:block}
  .fx{position:absolute;inset:0;width:100%;height:100%;pointer-events:none}
  .art{position:absolute;inset:0;display:grid;place-items:center;padding:0 7% 24px;pointer-events:none}
  .banner.has-bg .art{place-items:center start}
  #gameLogo{max-width:80%;max-height:60%;object-fit:contain;filter:drop-shadow(0 12px 34px rgba(0,0,0,.6))}
  .logo-text{text-align:center;font-family:Georgia,"Times New Roman",serif;line-height:1}
  .banner.has-bg .logo-text{text-align:left;text-shadow:0 3px 16px rgba(0,0,0,.75)}
  .logo-text span,.logo-text b,.logo-text i{display:block;
    background:linear-gradient(105deg,transparent 40%,rgba(255,252,236,.98) 49%,rgba(255,240,190,.6) 52%,transparent 60%),
               linear-gradient(180deg,#fff7da 0%,#ffe08a 28%,#f2b843 52%,#b97a1a 74%,#ffd774 100%);
    background-size:260% 100%,100% 100%;background-repeat:no-repeat;
    -webkit-background-clip:text;background-clip:text;color:transparent;
    animation:shine 4.6s ease-in-out infinite,glow 4.6s ease-in-out infinite}
  .logo-text span{font-size:clamp(21px,3.7vw,34px);letter-spacing:1.2px;margin-bottom:4px;animation-delay:.25s}
  .logo-text b{font-weight:400;font-size:clamp(40px,7.7vw,74px);letter-spacing:.16em;text-transform:uppercase;padding-left:.16em}
  .logo-text i{font-style:normal;font-size:clamp(12px,2.1vw,17px);letter-spacing:.55em;padding-left:.55em;text-transform:uppercase;
    margin-top:10px;animation-delay:-.35s}
  .banner.has-bg .logo-text b,.banner.has-bg .logo-text i{padding-left:0}
  @keyframes shine{0%{background-position:170% 0,0 0}60%,100%{background-position:-70% 0,0 0}}
  @keyframes glow{0%,100%{filter:drop-shadow(0 0 6px rgba(255,190,80,.28)) drop-shadow(0 2px 2px rgba(0,0,0,.5))}
    35%{filter:drop-shadow(0 0 18px rgba(255,200,100,.6)) drop-shadow(0 2px 2px rgba(0,0,0,.5))}}
  .banner-foot{position:absolute;left:14px;bottom:12px;display:flex;align-items:center;gap:7px;color:var(--muted);font-size:11.5px}
  .dot{width:8px;height:8px;border-radius:50%;background:var(--off)}
  .dot.on{background:var(--ok);box-shadow:0 0 8px rgba(81,208,138,.7)}

  /* ---------- right: panel ---------- */
  .panel{width:250px;flex:none;background:var(--panel);border-left:1px solid var(--line);display:flex;flex-direction:column;padding:16px 18px 12px}

  .account{background:var(--panel2);border:1px solid var(--line);border-radius:10px;padding:10px 12px;margin-bottom:12px}
  .acc-label{color:var(--dim);font-size:10.5px;text-transform:uppercase;letter-spacing:.8px;margin-bottom:4px}
  .acc-row{display:flex;align-items:center;gap:8px;min-height:26px}
  #accName{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--muted)}
  .account.signed #accName{color:#9fe3b8}
  .account.signed #accName::before{content:"✓ ";color:var(--ok)}
  .signin{padding:5px 12px;border-radius:7px;border:1px solid var(--blue-lo);background:rgba(28,155,255,.12);color:var(--blue-hi);
    cursor:pointer;font:inherit;font-weight:600;font-size:12px}
  .signin:hover{background:rgba(28,155,255,.22)}
  .account.signed .signin{display:none}


  .grow{flex:1}
  .play{width:100%;height:46px;flex:none;border:0;border-radius:9px;cursor:pointer;font:inherit;font-size:16px;font-weight:800;letter-spacing:1.2px;
    text-transform:uppercase;color:#04121f;background:linear-gradient(180deg,var(--blue-hi),var(--blue) 55%,var(--blue-lo));
    box-shadow:0 8px 22px rgba(28,155,255,.3),0 1px 0 rgba(255,255,255,.4) inset;transition:filter .12s,transform .12s}
  .play:hover{filter:brightness(1.08);transform:translateY(-1px)}
  .play.install{background:linear-gradient(180deg,var(--gold-hi),var(--gold) 55%,#9a6a1c);color:#1b1206;box-shadow:0 8px 22px rgba(224,169,58,.28)}
  .play.busy{background:linear-gradient(180deg,#36414f,#222b38);color:var(--muted);box-shadow:none;cursor:default;transform:none}
  .play .ring{display:inline-block;vertical-align:middle;width:24px;height:24px;border-radius:50%;
    border:3px solid rgba(224,169,58,.18);border-top-color:var(--gold-hi);border-right-color:var(--gold);
    filter:drop-shadow(0 0 6px rgba(240,194,96,.45));animation:spin .8s linear infinite}
  .status-txt{color:var(--muted);font-size:11.5px;text-align:center;margin-top:7px;min-height:17px}
  .status-txt.warn{color:#ff9b8a}
  .have-it{background:none;border:0;color:var(--blue-hi);font:inherit;font-size:11.5px;cursor:pointer;text-decoration:underline;
    text-underline-offset:3px;margin:2px auto 0;display:block}

  .prog{margin-bottom:8px;flex:none}
  .prog-head{display:flex;align-items:center;gap:8px;font-size:12px}
  .prog-head #progTxt{flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .prog-pct{color:var(--gold-hi);font-weight:700;font-variant-numeric:tabular-nums}
  .prog-time{color:var(--muted);font-variant-numeric:tabular-nums}
  .spin{width:13px;height:13px;border-radius:50%;flex:none;border:2px solid rgba(224,169,58,.25);border-top-color:var(--gold);animation:spin .9s linear infinite}
  @keyframes spin{to{transform:rotate(360deg)}}
  .bar-track{position:relative;height:5px;border-radius:999px;background:#0b1019;margin-top:8px;overflow:hidden;border:1px solid #1f2838}
  .bar-fill{position:absolute;left:0;top:0;bottom:0;width:0;border-radius:999px;background:linear-gradient(90deg,var(--gold),var(--gold-hi));transition:width .8s ease}
  .bar-track.indet .bar-fill{width:32%;animation:indet 1.6s ease-in-out infinite;transition:none}
  @keyframes indet{0%{left:-32%}100%{left:100%}}

  .icons{display:flex;justify-content:center;gap:8px;margin-top:12px;padding-top:11px;border-top:1px solid var(--line)}
  .ico{width:36px;height:32px;border-radius:8px;border:1px solid var(--line);background:var(--panel2);color:var(--muted);cursor:pointer;
    display:grid;place-items:center}
  .ico:hover{color:var(--text);border-color:#36506f}
  .ico svg{width:17px;height:17px}

  /* ---------- dialogs ---------- */
  dialog{margin:auto;border:1px solid var(--line);background:var(--panel);color:var(--text);border-radius:12px;padding:0;max-width:420px;width:92%}
  dialog::backdrop{background:rgba(4,7,12,.65)}
  .dlg{padding:14px 16px}
  .dlg h3{font-family:Georgia,serif;color:var(--gold-hi);margin-bottom:8px;font-weight:400;font-size:18px}
  .dlg p{color:var(--muted);margin-bottom:8px}
  .dlg .row{display:flex;justify-content:flex-end;gap:8px;margin-top:14px}
  .btn{padding:6px 14px;border-radius:7px;border:1px solid var(--line);background:var(--panel2);color:var(--text);cursor:pointer;font:inherit}
  .btn:hover{border-color:#36506f}
  .set-list{display:flex;flex-direction:column;gap:5px;max-height:calc(100vh - 110px);overflow:auto;outline:none}
  .set-item{text-align:left;padding:7px 11px;border-radius:9px;border:1px solid var(--line);background:var(--panel2);color:var(--text);cursor:pointer;font:inherit}
  .set-item:hover{border-color:#36506f;background:#1d2636}
  .set-item b{display:block;font-size:12.5px;margin-bottom:1px}
  .set-item span{color:var(--muted);font-size:11.5px}
</style>
</head>
<body>
<div class="win">
  <section class="banner" id="banner">
    <div class="bg" id="bg"></div>
    <div class="bg-shade"></div>
    <canvas class="fx" id="fx"></canvas>
    <div class="art">
      <img id="gameLogo" src="/game-logo" alt="World of Warcraft: Forever">
      <div class="logo-text" id="logoText" hidden><span>World of Warcraft</span><b>Forever</b><i>Launcher</i></div>
    </div>
    <div class="banner-foot"><span class="dot" id="bnetDot"></span><span id="bnetTxt">Battle.net offline</span></div>
  </section>

  <aside class="panel">
    <div class="account" id="account">
      <div class="acc-label">Battle.net account</div>
      <div class="acc-row"><span id="accName">Not signed in</span><button class="signin" id="signinBtn">Sign in</button></div>
    </div>


    <div class="grow"></div>

    <div class="prog" id="prog" hidden>
      <div class="prog-head"><span class="spin"></span><span id="progTxt">Preparing…</span><span class="prog-pct" id="progPct"></span><span class="prog-time" id="progTime">0:00</span></div>
      <div class="bar-track indet" id="progBar"><div class="bar-fill" id="progFill"></div></div>
    </div>
    <button class="play busy" id="playBtn" disabled aria-label="Loading"><span class="ring"></span></button>
    <div class="status-txt" id="statusTxt">Checking…</div>
    <button class="have-it" id="haveIt" hidden>Already have it? Choose its folder</button>

    <div class="icons">
      <button class="ico" id="bnetBtn" title="Open Battle.net (updates, settings)"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 9h18M7 6.5h.01M10 6.5h.01"/></svg></button>
      <button class="ico" id="addonsBtn" title="AddOns folder"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/></svg></button>
      <button class="ico" id="gear" title="Settings"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg></button>
    </div>
  </aside>
</div>

<dialog id="signDlg">
  <div class="dlg">
    <h3>Sign in through Battle.net</h3>
    <p>For your account's safety, your Blizzard password is entered in the real Battle.net window, never here.</p>
    <p>Battle.net will open now. Sign in once and tick <b>Remember me</b> — after that Battle.net stays hidden and Play starts the game directly.</p>
    <div class="row">
      <button class="btn" id="signCancel">Cancel</button>
      <button class="signin" id="signGo">Open Battle.net</button>
    </div>
  </div>
</dialog>

<dialog id="setDlg">
  <div class="dlg">
    <h3>Settings</h3>
    <div class="set-list">
      <button class="set-item" id="setUse" title="Already have Battle.net or WoW Forever, also on another drive? Pick its folder."><b>Use an existing Battle.net / game folder…</b></button>
      <button class="set-item" id="setUpdate" title="Get the newest version from GitHub."><b>Update the launcher</b></button>
      <button class="set-item" id="setLog" title="Details for troubleshooting."><b>Open the log</b></button>
    </div>
    <div class="row"><button class="btn" id="setClose">Close</button></div>
  </div>
</dialog>

<script>
"use strict";
const T = new URLSearchParams(location.search).get("t") || "";
const $ = (id) => document.getElementById(id);
let st = {};
let busy = false;
let installAsked = 0;    // time the user asked for an installation (until the installer reports in)
let closing = false;
let clockSkew = 0;       // server clock minus browser clock

// Show the game logo the user dropped in; fall back to the styled name.
const logoImg = $("gameLogo");
logoImg.addEventListener("error", () => { logoImg.style.display = "none"; $("logoText").hidden = false; });

async function api(path, method = "POST") {
  try {
    const r = await fetch("/api/" + path + "?t=" + encodeURIComponent(T), { method });
    return r.ok ? r.json().catch(() => ({})) : null;
  } catch (e) { return null; }
}

function loading(btn, label) {   // spinning ring instead of text while the launcher works
  if (!btn.querySelector(".ring")) btn.innerHTML = '<span class="ring"></span>';
  btn.setAttribute("aria-label", label);
}

function render() {
  $("bnetDot").classList.toggle("on", !!st.bnet);
  $("bnetTxt").textContent = st.bnet ? "Battle.net running (hidden)" : "Battle.net offline";
  $("gear").title = st.version ? "Settings · Launcher v" + st.version : "Settings";
  $("account").classList.toggle("signed", !!st.account);
  $("accName").textContent = st.account || (st.installed === false ? "Set up first" : "Not signed in");

  const btn = $("playBtn"), txt = $("statusTxt");
  btn.className = "play"; btn.disabled = false; txt.classList.remove("warn");
  $("haveIt").hidden = !(st.installed === false || (st.installed && !st.game_installed && !st.game));
  const waitingForInstaller = !st.installing && installAsked && Date.now() - installAsked < 30000;
  const showProg = !!st.installing || waitingForInstaller;
  $("prog").hidden = !showProg;
  if (showProg) {
    $("progTxt").textContent = st.installing ? (st.progress || "Installing…") : "Starting the installation…";
    const pct = st.installing ? st.progress_pct : -1;
    const bar = $("progBar");
    if (pct >= 0) { bar.classList.remove("indet"); $("progFill").style.width = Math.min(pct, 100) + "%"; $("progPct").textContent = pct + "%"; }
    else { bar.classList.add("indet"); $("progFill").style.width = ""; $("progPct").textContent = ""; }
    tick();
    btn.classList.add("busy"); btn.disabled = true; loading(btn, "Installing");
    $("haveIt").hidden = true;
    txt.textContent = "The first setup can take a few minutes.";
    return;
  }
  if (st.installed === false) {
    const needsBnet = (st.missing || "").indexOf("battlenet") >= 0;
    btn.classList.add("install");
    btn.textContent = needsBnet ? "Install" : "Finish setup";
    txt.textContent = needsBnet ? "First run — sets up Battle.net." : "Battle.net found — one click to finish.";
  } else if (st.game) {
    btn.classList.add("busy"); btn.disabled = true; btn.textContent = "Playing";
    txt.textContent = "WoW Forever is running.";
  } else if (st.play === "failed" || st.play === "info") {
    busy = false;
    btn.textContent = "Play";
    txt.textContent = st.play_msg || "The game did not start.";
    txt.classList.toggle("warn", st.play === "failed");
  } else if (busy || st.play === "starting") {
    btn.classList.add("busy"); btn.disabled = true; loading(btn, "Starting");
    txt.textContent = st.play_msg || "Launching through Battle.net…";
  } else if (st.game_installed) {
    btn.textContent = "Play";
    txt.textContent = "Ready to play.";
  } else {
    btn.classList.add("install"); btn.textContent = "Get the game";
    txt.textContent = "WoW Forever was not found.";
  }
}

function tick() {   // elapsed time of the current step
  if ($("prog").hidden) return;
  const since = st.installing ? st.progress_since * 1000 : installAsked;
  const secs = Math.max(0, Math.floor((Date.now() + (st.installing ? clockSkew : 0) - since) / 1000));
  $("progTime").textContent = Math.floor(secs / 60) + ":" + String(secs % 60).padStart(2, "0");
}

function closeLauncher() {
  if (closing) return;
  closing = true;
  $("statusTxt").textContent = "WoW Forever is running — closing…";
  try { navigator.sendBeacon("/api/quit?t=" + encodeURIComponent(T)); } catch (e) {}
  setTimeout(() => {
    window.close();
    // Some browsers refuse window.close() for a normal tab: show a clear message instead.
    setTimeout(() => { document.body.innerHTML =
      '<div style="height:100vh;display:grid;place-items:center;color:#8c97ab;font:15px system-ui;text-align:center">'
      + 'WoW Forever is running.<br>You can close this window.</div>'; }, 500);
  }, 1300);
}

async function refresh() {
  const s = await api("status", "GET");
  if (s) {
    st = s;
    if (st.now) clockSkew = st.now * 1000 - Date.now();
    if (st.game) { render(); closeLauncher(); return; }
    if (st.game) busy = false;
    if (st.installing) installAsked = 0;
    if (st.installed && !st.installing) busy = false;
    render();
  }
  setTimeout(refresh, (st.installing || installAsked) ? 1000 : 2500);   // faster while installing
}

function askInstall() { installAsked = Date.now(); render(); }

$("playBtn").onclick = async () => {
  if ($("playBtn").disabled) return;
  if (st.installed === false) { askInstall(); api("install"); return; }
  if (!st.game_installed) { openSign(); return; }
  busy = true; st.play = ""; render(); await api("play"); setTimeout(refresh, 1500);
};
$("signinBtn").onclick = () => openSign();
$("bnetBtn").onclick = () => { if (st.installed === false) askInstall(); api("bnet"); };
$("addonsBtn").onclick = () => api("addons");

const dlg = $("signDlg");
function openSign() { if (typeof dlg.showModal === "function") dlg.showModal(); else api("signin"); }
$("signCancel").onclick = () => dlg.close();
$("signGo").onclick = () => { dlg.close(); if (st.installed === false) askInstall(); api("signin"); };
const setDlg = $("setDlg");
$("gear").onclick = () => { if (typeof setDlg.showModal === "function") setDlg.showModal(); };
$("haveIt").onclick = () => api("use");
$("setClose").onclick = () => setDlg.close();
$("setUse").onclick = () => { setDlg.close(); api("use"); };
$("setUpdate").onclick = () => { setDlg.close(); api("update"); };
$("setLog").onclick = () => { setDlg.close(); api("log"); };

// Background picture the user chose (served from their own computer).
function loadBackground() {
  const img = new Image(), url = "/background?v=" + Date.now();
  img.onload = () => { $("bg").style.backgroundImage = "url('" + url + "')"; $("banner").classList.add("has-bg"); };
  img.onerror = () => { $("bg").style.backgroundImage = ""; $("banner").classList.remove("has-bg"); };
  img.src = url;
}
loadBackground();

// Close the local server when the window closes.
window.addEventListener("pagehide", () => {
  try { navigator.sendBeacon("/api/quit?t=" + encodeURIComponent(T)); } catch (e) {}
});

// A small landscape window, centred – in case the browser ignored --window-size.
(function () {
  try {
    const W = Math.min(620, screen.availWidth - 40), H = Math.min(340, screen.availHeight - 40);
    if (Math.abs(window.outerWidth - W) > 60 || window.outerHeight > window.outerWidth * 0.8) {
      window.resizeTo(W, H);
      window.moveTo(Math.round((screen.availWidth - W) / 2), Math.round((screen.availHeight - H) / 2));
    }
  } catch (e) {}
})();

// Floating embers and arcane motes behind the title – always gently moving (~30 fps).
(function particles() {
  const c = $("fx"), ctx = c.getContext("2d");
  let w = 0, h = 0, dpr = 1, parts = [], last = 0;
  function sprite(rgb) {            // a soft glow drawn once, then reused
    const s = document.createElement("canvas"); s.width = s.height = 64;
    const g = s.getContext("2d"), r = g.createRadialGradient(32, 32, 0, 32, 32, 32);
    r.addColorStop(0, "rgba(" + rgb + ",1)"); r.addColorStop(0.25, "rgba(" + rgb + ",.55)"); r.addColorStop(1, "rgba(" + rgb + ",0)");
    g.fillStyle = r; g.fillRect(0, 0, 64, 64); return s;
  }
  const GOLD = sprite("255,196,110"), BLUE = sprite("120,195,255"), CORE = sprite("255,250,230");
  function spawn(p, fresh) {
    p.x = Math.random() * w; p.y = fresh ? Math.random() * h : h + 10;
    p.r = 0.5 + Math.random() * 1.9; p.vy = 0.1 + Math.random() * 0.3; p.sway = Math.random() * 6.28;
    p.sw = 0.006 + Math.random() * 0.012; p.drift = (Math.random() - 0.5) * 0.1; p.spark = Math.random() < 0.18;
    p.blue = Math.random() < 0.2; p.tw = Math.random() * 6.28; p.tws = 0.015 + Math.random() * 0.03; p.a = 0.18 + Math.random() * 0.32;
    return p;
  }
  function resize() {
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    w = c.clientWidth; h = c.clientHeight; c.width = w * dpr; c.height = h * dpr;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const n = Math.round(Math.min(70, w * h / 5000));
    while (parts.length < n) parts.push(spawn({}, true));
    parts.length = n;
  }
  function draw(t) {
    requestAnimationFrame(draw);
    if (document.hidden || t - last < 16) return;
    const dt = Math.min(3, (t - last) / 16.7); last = t;
    ctx.clearRect(0, 0, w, h);
    ctx.globalCompositeOperation = "lighter";
    for (const p of parts) {
      p.y -= p.vy * dt; p.sway += p.sw * dt; p.x += (Math.sin(p.sway) * 0.22 + p.drift) * dt; p.tw += p.tws * dt;
      if (p.y < -10 || p.x < -20 || p.x > w + 20) spawn(p, false);
      const twinkle = 0.55 + 0.45 * Math.sin(p.tw);
      const fade = Math.max(0, Math.min(1, p.y / (h * 0.3))) * twinkle;
      const size = p.r * 10 * (0.85 + 0.25 * twinkle);
      ctx.globalAlpha = Math.min(1, p.a * fade);
      ctx.drawImage(p.blue ? BLUE : GOLD, p.x - size / 2, p.y - size / 2, size, size);
      if (p.spark && twinkle > 0.8) {      // brief bright glint
        const g = size * 0.45; ctx.globalAlpha = (twinkle - 0.8) * 2.5 * fade;
        ctx.drawImage(CORE, p.x - g / 2, p.y - g / 2, g, g);
      }
    }
    ctx.globalAlpha = 1;
  }
  window.addEventListener("resize", resize); resize(); requestAnimationFrame(draw);
})();

refresh();
setInterval(tick, 1000);
</script>
</body>
</html>
__WOWUI_HTML__
}

do_status() {   # tiny JSON used by the launcher window (polled every 1–2.5 s: keep it cheap)
    local installed=false gi=false name now
    ready && installed=true          # ready() also reads the config
    prefix_state                     # Battle.net / game running – one pass
    [[ -n "$(find_game_dir)" ]] && gi=true
    printf -v now '%(%s)T' -1
    local missing; missing="$(missing_parts)"
    local account=""; [[ "$installed" == true ]] && account="$(mask_account "$(bnet_account)")"
    account="${account//\"/}"
    local pstate="" pmsg="" pts=0
    if [[ -f "$BASE/play.state" ]]; then
        IFS=$'\t' read -r pstate pts pmsg <"$BASE/play.state"
        [[ "$pts" =~ ^[0-9]+$ ]] || pts=0
        # "starting" only counts for a few minutes; messages stay for 10 minutes
        if [[ "$P_GAME" == true ]] || { [[ "$pstate" == starting ]] && (( now - pts > 300 )); } || (( now - pts > 600 )); then
            pstate=""; pmsg=""
        fi
        pmsg="$(printf '%s' "$pmsg" | tr -d '\\"')"
    fi
    # Cheap on purpose: the window polls this every few seconds, so no GPU
    # tools are run here (they only run when the game is launched).
    name=""
    # Installation in progress? Only while the installer really holds its lock.
    local installing=false psince=0 ppct=-1 ptext=""
    if [[ -f "$PROGRESS" ]]; then
        if has flock && ! flock -n "$BASE/install.lock" true 2>/dev/null; then
            installing=true
            IFS=$'\t' read -r psince ppct ptext <"$PROGRESS"
            [[ "$psince" =~ ^[0-9]+$ ]] || psince=0
            [[ "$ppct" =~ ^[0-9]+$ ]] || ppct=-1
            ptext="$(printf '%s' "$ptext" | tr -d '\\"')"
        else
            progress_clear   # left over from an interrupted installation
        fi
    fi
    printf '{"installed":%s,"bnet":%s,"game_installed":%s,"game":%s,"missing":"%s","account":"%s","play":"%s","play_msg":"%s","version":"%s","installing":%s,"progress":"%s","progress_pct":%s,"progress_since":%s,"now":%s}\n' \
        "$installed" "$P_BNET" "$gi" "$P_GAME" "$missing" "$account" "$pstate" "$pmsg" "$VERSION" \
        "$installing" "$ptext" "$ppct" "$psince" "$now"
}

BROWSER_CMD=()
desktop_exec() {   # desktop_exec FILE -> BROWSER_CMD = program + fixed args from its Exec= line
    BROWSER_CMD=()
    # Proper parsing: quotes, "env VAR=value …" prefixes and %U-style field codes.
    mapfile -d '' -t BROWSER_CMD < <(python3 - "$1" <<'__EXECPY__'
import re, shlex, sys
line, section = None, None
for raw in open(sys.argv[1], encoding="utf-8", errors="ignore"):
    raw = raw.strip()
    if raw.startswith("["):
        section = raw
        continue
    if section == "[Desktop Entry]" and raw.startswith("Exec="):
        line = raw[5:]
        break
if not line:
    sys.exit(0)
try:
    toks = shlex.split(line)
except ValueError:
    toks = line.split()
toks = [t for t in toks if not re.fullmatch(r"%[a-zA-Z]", t) and t not in ("@@", "@@u", "@@U")]
# Keep "env VAR=value …" (the browser may need it) but check the real program exists.
i = 0
if toks and toks[0].rsplit("/", 1)[-1] == "env":
    i = 1
    while i < len(toks) and (toks[i] == "-u" or re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", toks[i])):
        i += 2 if toks[i] == "-u" else 1
import os, shutil
prog = toks[i] if i < len(toks) else ""
ok = prog and ((prog.startswith("/") and os.access(prog, os.X_OK)) or shutil.which(prog))
if ok:
    sys.stdout.write("\0".join(toks) + "\0")
__EXECPY__
)
    ((${#BROWSER_CMD[@]}))
}

default_browser() {   # BROWSER_CMD = the default browser, if it is Chromium-based (has --app)
    BROWSER_CMD=()
    has xdg-settings || return 1
    local id; id="$(xdg-settings get default-web-browser 2>/dev/null)"; id="${id%.desktop}"
    [[ -n "$id" ]] || return 1
    local lid="${id,,}"
    [[ "$lid" =~ (chrom|brave|edge|vivaldi|opera|helium|thorium|cromite|yandex) ]] || return 1
    if has flatpak && flatpak info "$id" >/dev/null 2>&1; then BROWSER_CMD=(flatpak run "$id"); return 0; fi
    local d
    for d in "$DATA/applications" "$HOME/.local/share/flatpak/exports/share/applications" \
             /var/lib/flatpak/exports/share/applications /usr/local/share/applications /usr/share/applications; do
        [[ -f "$d/$id.desktop" ]] && desktop_exec "$d/$id.desktop" && return 0
    done
    return 1
}

try_launch() {   # start a browser; fail if it exits with an error within ~2 s
    "$@" >>"$LOG" 2>&1 &
    local pid=$! i
    for ((i = 0; i < 4; i++)); do
        sleep 0.5
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid"; local rc=$?
            # rc 0 = handed the window to an already running browser: that is fine.
            (( rc == 0 )) && return 0
            log "browser failed (exit $rc): $*"
            return 1
        fi
    done
    disown "$pid" 2>/dev/null || true
    return 0
}

reset_placement() {   # forget the remembered window size, so --window-size always applies
    local pref="$1/Default/Preferences"
    [[ -f "$pref" ]] || return 0
    python3 - "$pref" 2>/dev/null <<'__PREFS__' || true
import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding="utf-8"))
b = d.get("browser", {})
if [b.pop(k) for k in ("app_window_placement", "window_placement") if k in b]:
    json.dump(d, open(p, "w", encoding="utf-8"))
__PREFS__
}

launch_app() {   # launch_app URL browser-command… – app window in its own small profile
    local url="$1"; shift
    # A separate profile starts a separate browser process, so the window always opens
    # wide (a running browser ignores --window-size) and stays apart from your browsing.
    local prof="$BASE/browser"
    [[ "$1" == flatpak ]] && prof="$HOME/.var/app/$3/data/wowforever-launcher"
    mkdir -p "$prof"; reset_placement "$prof"
    try_launch "$@" --app="$url" --user-data-dir="$prof" --window-size=620,340 --class=wowforever-launcher \
               --no-first-run --no-default-browser-check
}

open_window() {   # open $1 as a wide app window (no tabs or address bar) when possible
    local url="$1" b
    # 1) your default browser, if it supports app windows
    if default_browser && launch_app "$url" "${BROWSER_CMD[@]}"; then return 0; fi
    # 2) any installed Chromium-family browser
    for b in chromium chromium-browser brave-browser brave google-chrome google-chrome-stable \
             microsoft-edge microsoft-edge-stable vivaldi-stable vivaldi opera helium helium-browser thorium-browser; do
        has "$b" && launch_app "$url" "$b" && return 0
    done
    if has flatpak; then
        for b in com.brave.Browser com.google.Chrome org.chromium.Chromium com.microsoft.Edge \
                 com.vivaldi.Vivaldi com.opera.Opera io.github.ungoogled_software.ungoogled_chromium \
                 net.imput.helium; do
            flatpak info "$b" >/dev/null 2>&1 && launch_app "$url" flatpak run "$b" && return 0
        done
    fi
    # 3) otherwise a normal browser window
    has firefox && try_launch firefox --new-window "$url" && return 0
    xdg-open "$url" >/dev/null 2>&1 &
}

do_ui() {   # start the local server and open the launcher window
    # Started from Steam / Gaming Mode: no window there – just play.
    if [[ -n "${SteamGameId:-}${SteamAppId:-}" || "${XDG_CURRENT_DESKTOP:-}" == gamescope ]]; then
        do_play; return
    fi
    has python3 || fail "python3 is required for the launcher window."
    install_self
    write_icon; write_desktop   # (re)add the menu shortcut and icon every time
    write_ui
    rotate_log
    local urlf; new_tmp; urlf="$NEW_TMP/url"
    # Detach the server into its own session so it outlives this command and
    # keeps serving the window; it exits itself when the window is closed.
    setsid env WOWFOREVER_BIN="$BIN" python3 "$UI_DIR/wowforever-ui.py" \
        >"$urlf" 2>>"$LOG" </dev/null &
    disown 2>/dev/null || true
    local url="" i
    for ((i = 0; i < 60; i++)); do
        url="$(head -n1 "$urlf" 2>/dev/null)"
        [[ "$url" == http* ]] && break
        sleep 0.1
    done
    [[ "$url" == http* ]] || fail "Could not start the launcher window. See the log."
    log "ui: $url"
    open_window "$url"
}

pick_folder() {   # folder chooser (zenity / kdialog); prints the folder
    case "$GUI" in
        zenity)  zenity --file-selection --directory --title="$1" 2>/dev/null ;;
        kdialog) kdialog --title "$APP" --getexistingdirectory "$HOME" 2>/dev/null ;;
        *)       return 1 ;;
    esac
}

win_path() { local p="${1//\//\\}"; printf 'Z:%s' "$p"; }   # how Wine/Battle.net sees a Linux path

do_use() {   # wowforever use [folder] – use an existing Battle.net or game folder
    load_conf
    local p="${1:-}" old_prefix="$PREFIX" own="$BASE/prefix"
    if [[ -z "$p" ]]; then
        p="$(pick_folder "Choose your existing Battle.net folder (or the World of Warcraft folder)")" || return 0
        [[ -n "$p" ]] || return 0
    fi
    p="$(readlink -f "$p")"; [[ -e "$p" ]] || fail "Folder not found: $p"
    [[ -f "$p" ]] && p="$(dirname "$p")"

    # 1) Inside a Wine/Proton prefix that has Battle.net? Use that prefix.
    local q="$p" pre=""
    [[ "$q" == */drive_c/* || "$q" == */drive_c ]] && pre="${q%%/drive_c*}"
    while [[ -z "$pre" && "$q" != / ]]; do
        if   [[ -d "$q/drive_c" ]];     then pre="$q"
        elif [[ -d "$q/pfx/drive_c" ]]; then pre="$q/pfx"      # Steam: compatdata/<id>/pfx
        fi
        q="$(dirname "$q")"
    done
    if [[ -z "$pre" ]]; then   # a folder that CONTAINS the prefix (e.g. ~/Games or a whole drive)
        local hit
        hit="$(timeout 30 find "$p" -maxdepth 6 \( -name windows -o -name 'World of Warcraft' \) -prune -o \
               -type f -path '*/drive_c/Program Files*/Battle.net/Battle.net.exe' -print -quit 2>/dev/null)"
        [[ -n "$hit" ]] && pre="${hit%%/drive_c/*}"
    fi
    if [[ -n "$pre" ]] && [[ -f "$pre/drive_c/Program Files (x86)/Battle.net/Battle.net.exe" || -f "$pre/drive_c/Program Files/Battle.net/Battle.net.exe" ]]; then
        do_stop quiet
        PREFIX="$pre"; set_paths; GAME_DIR=""; save_conf
        bnet_apply_behavior
        progress "Looking for WoW Forever…"
        local g; g="$(find_game_everywhere)"; progress_clear
        [[ -n "$g" ]] && { GAME_DIR="$g"; save_conf; }
        log "use: prefix $PREFIX, game ${g:-not found}"
        offer_remove_own_prefix "$old_prefix" "$own"
        # Proton / umu not set up yet (e.g. an earlier setup stopped)? Finish it now.
        ready || finish_setup
        log "use: ready=$(ready && echo yes || echo "no – missing: $(missing_parts)")"
        info "Now using the Battle.net in:
$PREFIX
${g:+
WoW Forever found in:
$g
}
Nothing has to be downloaded again. Press Play."
        return 0
    fi

    # 2) A World of Warcraft folder? Remember it and let Battle.net "Locate" it.
    local g=""
    if is_forever_dir "$p"; then g="$p"
    else for g in "$p"/_*_ "$p"/*/_*_; do is_forever_dir "$g" && break; g=""; done
    fi
    if [[ -n "$g" ]]; then
        GAME_DIR="$g"; save_conf
        log "use: game folder $g"
        info "Game folder remembered:
$g

So that Battle.net uses it without downloading the game again:
1. Open Battle.net (button in the launcher).
2. Choose World of Warcraft → WoW Forever.
3. Click \"Locate the game\" under the Install button.
4. Pick this folder (in the window it is drive Z:):
$(win_path "$(dirname "$g")")

Battle.net checks the files and only downloads what is missing."
        return 0
    fi
    fail "No Battle.net and no WoW Forever installation was found in:
$p

Choose the folder of the old Battle.net (a Wine/Proton prefix with drive_c),
or the \"World of Warcraft\" folder."
}

offer_remove_own_prefix() {   # the launcher's own Battle.net copy is no longer needed
    local old="$1" own="$2" size
    [[ "$old" == "$own" && "$PREFIX" != "$own" && -d "$own" ]] || return 0
    size="$(du -sh "$own" 2>/dev/null | cut -f1)"
    if ask "The launcher's own Battle.net copy is not needed any more:
$own ($size)

Delete it to free the space? Your other installation is not touched."; then
        rm -rf "$own" && log "use: removed unused $own"
    fi
}

pick_image() {   # image chooser (zenity / kdialog); prints the file
    case "$GUI" in
        zenity)  zenity --file-selection --title="Choose a background image" \
                     --file-filter="Images | *.jpg *.jpeg *.png *.webp *.JPG *.PNG" 2>/dev/null ;;
        kdialog) kdialog --title "$APP" --getopenfilename "$HOME" "image/jpeg image/png image/webp" 2>/dev/null ;;
        *)       return 1 ;;
    esac
}

do_background() {   # wowforever background [image | --remove]
    local src="${1:-}"
    if [[ "$src" == --remove ]]; then
        rm -f "$UI_DIR"/background.*; log "background removed"; return 0
    fi
    if [[ -z "$src" ]]; then
        src="$(pick_image)" || return 0
        [[ -n "$src" ]] || return 0
    fi
    [[ -f "$src" ]] || fail "Image not found: $src"
    local ext="${src##*.}"; ext="${ext,,}"
    case "$ext" in jpg|jpeg|png|webp) ;; *) fail "Use a jpg, png or webp image." ;; esac
    mkdir -p "$UI_DIR"
    rm -f "$UI_DIR"/background.*
    cp -f "$src" "$UI_DIR/background.$ext" || fail "Could not copy the image."
    log "background set: $src"
}

do_logo() {   # wowforever logo <image>   (your own logo shown in the window)
    local src="${1:-}"
    [[ -n "$src" && -f "$src" ]] || fail "Usage: wowforever logo <image file: png, jpg, webp or svg>"
    local ext="${src##*.}"; ext="${ext,,}"
    case "$ext" in png|jpg|jpeg|webp|svg) ;; *) fail "Use a png, jpg, webp or svg image." ;; esac
    mkdir -p "$UI_DIR"
    rm -f "$UI_DIR"/game-logo.*
    cp -f "$src" "$UI_DIR/game-logo.$ext" || fail "Could not copy the image."
    info "Logo set. Open the launcher window to see it."
}

case "${1:-ui}" in
    ui)        do_ui ;;
    menu)      do_menu ;;
    status)    do_status ;;
    logo)      shift; do_logo "$@" ;;
    use)       shift; do_use "$@" ;;
    background|bg) shift; do_background "$@" ;;
    play)      do_play ;;
    bnet)      shift; do_bnet "$@" ;;
    addons)    do_addons ;;
    stop)      do_stop ;;
    install)   do_install ;;
    update)    do_update ;;
    gpu)       shift; do_gpu "$@" ;;
    optimize|optimise) shift; do_optimize "$@" ;;
    log)       do_log ;;
    uninstall) do_uninstall ;;
    -h|--help|help) usage ;;
    -v|--version)   echo "$VERSION" ;;
    *) usage; exit 1 ;;
esac
