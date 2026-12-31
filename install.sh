#!/usr/bin/env bash
# Install and launch Realm of the Mad God Exalt on Linux with plain Wine (no Steam, no Heroic).
#
# This one script is both the installer and the launcher. `./install.sh` sets everything up
# and copies itself to ~/.local/bin/rotmg; run as `rotmg`, it checks for updates and starts the game.
# The installed `rotmg` keeps itself up to date from the main branch on GitHub.
#
# Usage:
#   ./install.sh [--no-packages]  install packages (unless --no-packages), prefix, game, launcher
#   rotmg                         update this script and the Exalt launcher, check runtimes
#                                 (once a day), then launch the game
#   rotmg --update                check for all updates now, then exit
#   rotmg --repair                force-reinstall DXVK and the VC++ runtimes, then exit
#   rotmg --uninstall             remove the prefix, launcher, and menu entries
#
# Environment:
#   ROTMG_PREFIX           Wine prefix (default: ~/.wine-rotmg; remembered after install)
#   ROTMG_BIN_DIR          where the `rotmg` launcher goes (default: ~/.local/bin)
#   ROTMG_NO_UPDATE_CHECK  set to 1 to skip the update check when launching
#   ROTMG_NO_SELF_UPDATE   set to 1 to keep this script as it is (e.g. while editing it)
set -euo pipefail

CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/rotmg-linux-wine/config"
config_get() { [ -r "$CONFIG_FILE" ] && sed -n "s/^$1=//p" "$CONFIG_FILE" | tail -n 1; }

PREFIX="${ROTMG_PREFIX:-$(config_get prefix || true)}"
PREFIX="${PREFIX:-$HOME/.wine-rotmg}"
BIN_DIR="${ROTMG_BIN_DIR:-$HOME/.local/bin}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
APP_DIR="$DATA_DIR/applications"
ICON_DIR="$DATA_DIR/icons/hicolor/256x256/apps"
LAUNCHER_SCRIPT="$BIN_DIR/rotmg"
DESKTOP_FILE="$APP_DIR/rotmg.desktop"
STATE_FILE="$PREFIX/rotmg-linux-wine.state"
INSTALLER_URL="https://www.realmofthemadgod.com/build/download?platform=standalonewindows64"
SELF_UPDATE_URL="https://raw.githubusercontent.com/BrandonDedolph/rotmg-linux-wine/main/install.sh"
DXVK_RELEASE_API="https://api.github.com/repos/doitsujin/dxvk/releases/latest"
WINETRICKS_VERBS=(win10 corefonts d3dcompiler_47 vcrun2019 dxvk)
RUNTIME_VERBS=(vcrun2019 dxvk)
CHECK_INTERVAL=$((24 * 60 * 60))
LOG_FILE="$PREFIX/rotmg-install.log"
export WINEPREFIX="$PREFIX" WINEDEBUG=-all DXVK_LOG_LEVEL=none

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Desktop notification when launched from the app menu, plus a log line in a terminal.
notify() {
  log "$*"
  command -v notify-send >/dev/null && notify-send -a RotMG -i rotmg-exalt "RotMG" "$*" 2>/dev/null || true
}

# Run a noisy command with output going to the log; show the tail if it fails.
quiet() {
  if ! "$@" >>"$LOG_FILE" 2>&1; then
    tail -n 25 "$LOG_FILE" >&2
    die "'$*' failed. Full log: $LOG_FILE"
  fi
}

state_get() { [ -r "$STATE_FILE" ] && sed -n "s/^$1=//p" "$STATE_FILE" | tail -n 1; }
state_set() {
  local tmp="$STATE_FILE.tmp"
  { [ -r "$STATE_FILE" ] && grep -v "^$1=" "$STATE_FILE"; printf '%s=%s\n' "$1" "$2"; } >"$tmp" || true
  mv -f -- "$tmp" "$STATE_FILE"
}

# "a" is strictly older than "b" (version sort).
version_lt() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]; }

# Version of the DXVK DLLs in the prefix, read from the d3d11.dll version string (e.g. "3.2").
installed_dxvk_version() {
  local dll="$PREFIX/drive_c/windows/system32/d3d11.dll"
  [ -f "$dll" ] || return 0
  LC_ALL=C tr -c '[:print:]' '\n' <"$dll" | grep -m 1 -xE 'v[0-9]+\.[0-9]+(\.[0-9]+)?' | sed 's/^v//' || true
}

record_runtime_state() {
  state_set wine "$(wine --version 2>/dev/null || echo unknown)"
  state_set dxvk "$(installed_dxvk_version)"
}

refresh_runtimes() {
  notify "$1 Updating DXVK and VC++ runtimes; the game will start in a minute."
  mkdir -p "$PREFIX"
  : >"$LOG_FILE"
  if winetricks -q --force "${RUNTIME_VERBS[@]}" >>"$LOG_FILE" 2>&1; then
    record_runtime_state
    notify "DXVK $(state_get dxvk) and VC++ runtimes are up to date."
  else
    notify "Runtime update failed; launching anyway. Log: $LOG_FILE"
  fi
}

# Has it been CHECK_INTERVAL since the last full check (or is the check forced)?
update_due() {
  local last
  last=$(state_get last_check || true)
  [ "${1:-0}" -eq 1 ] || [ -z "$last" ] || [ $(($(date +%s) - last)) -ge "$CHECK_INTERVAL" ]
}

# Replace the installed `rotmg` with the latest install.sh from GitHub. Succeeds only if it was
# replaced, so the caller can re-exec the new version. Never fatal.
self_update() {
  [ "${ROTMG_NO_SELF_UPDATE:-0}" != 1 ] && [ "${ROTMG_SELF_UPDATED:-0}" != 1 ] || return 1
  # Only the installed copy updates itself, never a git checkout.
  [ "$(readlink -f "$0")" = "$(readlink -f "$LAUNCHER_SCRIPT" 2>/dev/null || true)" ] || return 1
  local tmp
  tmp=$(mktemp "$BIN_DIR/.rotmg.XXXXXX") || return 1
  if ! curl -fsS --proto '=https' --max-time 10 -o "$tmp" "$SELF_UPDATE_URL" 2>/dev/null; then
    rm -f -- "$tmp"
    log "Couldn't reach GitHub to check for a new rotmg; will try again next launch."
    return 1
  fi
  # Refuse anything that isn't a complete, parseable copy of this script.
  if ! { head -n 1 "$tmp" | grep -qx '#!/usr/bin/env bash' && tail -n 1 "$tmp" | grep -qx 'main "\$@"' \
         && bash -n "$tmp"; } 2>/dev/null; then
    rm -f -- "$tmp"
    log "Downloaded rotmg doesn't look valid; keeping the current one."
    return 1
  fi
  if cmp -s -- "$tmp" "$LAUNCHER_SCRIPT"; then
    rm -f -- "$tmp"
    log "rotmg is up to date."
    return 1
  fi
  chmod 755 -- "$tmp"
  # rename() is atomic, and bash keeps reading the old file it already has open.
  mv -f -- "$tmp" "$LAUNCHER_SCRIPT" || { rm -f -- "$tmp"; return 1; }
  notify "Updated the rotmg launcher to the latest version."
}

# Check for Wine, DXVK and VC++ updates. Never fatal: a failed check just means no update today.
check_updates() {
  local force="${1:-0}" now wine_now latest current
  now=$(date +%s)

  # Wine was upgraded by a system update since the last launch: refresh the runtimes in the prefix.
  wine_now=$(wine --version 2>/dev/null || echo unknown)
  if [ -n "$(state_get wine || true)" ] && [ "$(state_get wine)" != "$wine_now" ]; then
    refresh_runtimes "Wine changed to $wine_now."
  elif [ -z "$(state_get wine || true)" ]; then
    record_runtime_state
  fi

  update_due "$force" || return 0

  # Newer DXVK release on GitHub (winetricks' dxvk verb always installs the latest one).
  latest=$(curl -fsS --max-time 5 "$DXVK_RELEASE_API" 2>/dev/null \
    | sed -n 's/.*"tag_name": *"v\{0,1\}\([^"]*\)".*/\1/p' | head -n 1 || true)
  current=$(state_get dxvk || true)
  if [ -z "$latest" ]; then
    log "Couldn't reach GitHub to check DXVK; will try again next launch."
    return 0
  fi
  if [ -z "$current" ] || version_lt "$current" "$latest"; then
    refresh_runtimes "DXVK $latest is available (you have ${current:-unknown})."
  else
    log "DXVK $current is the latest release."
  fi

  # Newer Wine package in the distro repos. System packages need sudo, so only tell the user.
  if command -v checkupdates >/dev/null; then
    local wine_update
    wine_update=$(timeout 30 checkupdates 2>/dev/null | awk '$1 == "wine" {print $4}' || true)
    if [ -n "$wine_update" ]; then
      local how="sudo pacman -Syu"
      command -v omarchy >/dev/null && how="omarchy update"
      notify "Wine $wine_update is available. Run '$how' to install it; RotMG's runtimes refresh automatically afterwards."
    else
      log "Wine $wine_now is the latest in your repos."
    fi
  fi

  state_set last_check "$now"
}

# The Exalt launcher or game is running. Wine shows it as "RotMG Exalt Launcher.exe" or
# "C:\...\RotMG Exalt.exe", depending on how it was started.
game_running() { pgrep -f '(^|\\)RotMG Exalt[^\\]*\.exe' >/dev/null; }

find_launcher() {
  find "$PREFIX/drive_c" -type f -name 'RotMG Exalt Launcher.exe' -print -quit 2>/dev/null
}

# Where INSTALLER_URL redirects to right now, e.g. .../launcher-release/<build>/RotMG-Exalt-Installer.exe.
# Reading the redirect is enough to see a new build without downloading the installer.
latest_exalt_url() {
  curl -sS --proto '=https' --max-time 5 -o /dev/null -w '%{redirect_url}' "$INSTALLER_URL" 2>/dev/null \
    | grep -E '^https://.*/launcher-release/[^/]+/[^/]+\.exe$' || true
}
exalt_build_of() { printf '%s' "$1" | sed -n 's#.*/launcher-release/\([^/]*\)/.*#\1#p'; }

# Download and run the official installer unattended (it installs over an existing copy).
# $1 = installer URL (default INSTALLER_URL). Records the build so launches can spot the next one.
install_exalt() {
  local url="${1:-$INSTALLER_URL}" tmp ok=1
  tmp=$(mktemp -d)
  curl -fL --proto '=https' --progress-bar -o "$tmp/RotMG-Exalt-Installer.exe" "$url" \
    && wine "$tmp/RotMG-Exalt-Installer.exe" --mode unattended --unattendedmodeui minimal >>"$LOG_FILE" 2>&1 \
    && ok=0
  rm -rf -- "$tmp"
  remove_installer_menu_entries
  [ "$ok" -eq 0 ] && [ -n "$(find_launcher)" ] || return 1
  [ -z "$(exalt_build_of "$url")" ] || state_set exalt_build "$(exalt_build_of "$url")"
}

# The Exalt launcher refuses to run once DECA ships a new one ("Download launcher"), so install
# each new build as soon as it's out. Never fatal.
update_exalt() {
  local url build
  url=$(latest_exalt_url)
  build=$(exalt_build_of "$url")
  if [ -z "$build" ]; then
    log "Couldn't check for a new RotMG Exalt Launcher; will try again next launch."
  elif [ "$build" = "$(state_get exalt_build || true)" ]; then
    log "RotMG Exalt Launcher is up to date."
  else
    notify "Installing the new RotMG Exalt Launcher; the game will start in a moment."
    if install_exalt "$url"; then
      notify "RotMG Exalt Launcher is up to date."
    else
      notify "Couldn't update the RotMG Exalt Launcher; starting the current one. Log: $LOG_FILE"
    fi
  fi
}

launch() {
  local exe
  [ -n "$(find_launcher)" ] || { notify "RotMG Exalt Launcher not found in $PREFIX. Run install.sh again."; exit 1; }
  # Don't touch the prefix while the game or launcher is already running.
  if [ "${ROTMG_NO_UPDATE_CHECK:-0}" != 1 ] && ! game_running; then
    # Every launch: a new rotmg runs the rest of the checks and the launch itself.
    if self_update >>"$PREFIX/rotmg-launch.log" 2>&1; then
      ROTMG_SELF_UPDATED=1 exec "$LAUNCHER_SCRIPT" "$@"
    fi
    update_exalt >>"$PREFIX/rotmg-launch.log" 2>&1 || true
    check_updates 0 >>"$PREFIX/rotmg-launch.log" 2>&1 || true
  fi
  exe=$(find_launcher)
  cd "$(dirname "$exe")"
  if command -v gamemoderun >/dev/null; then
    exec gamemoderun wine "RotMG Exalt Launcher.exe" "$@"
  fi
  exec wine "RotMG Exalt Launcher.exe" "$@"
}

remove_installer_menu_entries() {
  rm -rf -- "$APP_DIR/wine/Programs/DECA Games"
  rm -f -- "$DATA_DIR/desktop-directories/wine-Programs-DECA Games.directory"
}

uninstall() {
  log "Removing $PREFIX, $LAUNCHER_SCRIPT and menu entries"
  if [ -d "$PREFIX" ]; then
    wineserver -k 2>/dev/null || true
    rm -rf -- "$PREFIX"
  fi
  rm -f -- "$LAUNCHER_SCRIPT" "$DESKTOP_FILE" "$ICON_DIR/rotmg-exalt.png" "$CONFIG_FILE"
  rmdir -- "$(dirname "$CONFIG_FILE")" 2>/dev/null || true
  remove_installer_menu_entries
  log "Done. Wine packages were left installed."
}

install_packages() {
  # shellcheck disable=SC1091
  if [ -r /etc/os-release ]; then . /etc/os-release; fi
  local like=" ${ID:-} ${ID_LIKE:-} "
  case "$like" in
    *" arch "*)
      grep -q '^\[multilib\]' /etc/pacman.conf \
        || die "Enable the [multilib] repo in /etc/pacman.conf first (Wine needs 32-bit libraries)."
      log "Installing Wine packages with pacman (no -y: update your system first if this fails)"
      sudo pacman -S --needed wine wine-mono wine-gecko winetricks \
        lib32-vulkan-icd-loader gamemode lib32-gamemode pacman-contrib libnotify
      ;;
    *" fedora "*)
      log "Installing Wine packages with dnf"
      sudo dnf install -y wine winetricks gamemode libnotify
      ;;
    *" debian "*|*" ubuntu "*)
      log "Installing Wine packages with apt"
      sudo dpkg --add-architecture i386
      sudo apt update
      sudo apt install -y wine64 wine32 winetricks gamemode libnotify-bin
      ;;
    *)
      die "Unknown distro '${ID:-?}'. Install wine, winetricks, and gamemode yourself, then rerun with --no-packages."
      ;;
  esac
}

check_tools() {
  local t
  for t in wine wineserver winetricks curl; do
    command -v "$t" >/dev/null || die "'$t' not found. Install it, or run without --no-packages."
  done
  command -v gamemoderun >/dev/null || warn "gamemoderun not found; the game will launch without GameMode."
  command -v vulkaninfo >/dev/null && ! vulkaninfo --summary >/dev/null 2>&1 \
    && warn "vulkaninfo failed. DXVK needs working Vulkan drivers (including 32-bit) for your GPU."
  return 0
}

setup_prefix() {
  export WINEARCH=win64
  mkdir -p "$PREFIX"
  : >"$LOG_FILE"
  if [ ! -f "$PREFIX/system.reg" ]; then
    log "Creating Wine prefix at $PREFIX"
    quiet wineboot -u
    quiet wineserver -w
  else
    log "Reusing existing Wine prefix at $PREFIX"
  fi
  log "Installing runtime dependencies: ${WINETRICKS_VERBS[*]} (downloads ~50 MB)"
  quiet winetricks -q "${WINETRICKS_VERBS[@]}"
  record_runtime_state
  state_set last_check "$(date +%s)"
}

install_game() {
  if [ -n "$(find_launcher)" ]; then
    log "RotMG Exalt Launcher already installed, skipping installer"
    return
  fi
  log "Downloading and running the official installer from realmofthemadgod.com"
  local url
  url=$(latest_exalt_url)
  install_exalt "${url:-$INSTALLER_URL}" \
    || die "The installer failed or 'RotMG Exalt Launcher.exe' was not found in $PREFIX. Log: $LOG_FILE"
}

install_launcher() {
  log "Installing launcher $LAUNCHER_SCRIPT and menu entry"
  mkdir -p "$BIN_DIR" "$APP_DIR" "$(dirname "$CONFIG_FILE")"
  printf 'prefix=%s\n' "$PREFIX" >"$CONFIG_FILE"
  if [ "$(readlink -f "$0")" != "$(readlink -f "$LAUNCHER_SCRIPT" 2>/dev/null || true)" ]; then
    install -m 755 -- "$0" "$LAUNCHER_SCRIPT"
  fi
  # Reuse the icon Wine extracted from the launcher, if there is one.
  local icon=applications-games src
  src=$(find "$ICON_DIR" -name '*_RotMG Exalt Launcher.0.png' -print -quit 2>/dev/null || true)
  if [ -n "$src" ]; then
    cp -f -- "$src" "$ICON_DIR/rotmg-exalt.png"
    icon=rotmg-exalt
  fi
  cat >"$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Realm of the Mad God Exalt
Comment=RotMG Exalt launcher (Wine)
Exec=$LAUNCHER_SCRIPT
Icon=$icon
Categories=Game;
Terminal=false
EOF
  # The installer adds its own menu entry that bypasses GameMode and update checks; drop it.
  remove_installer_menu_entries
  command -v update-desktop-database >/dev/null && update-desktop-database "$APP_DIR" 2>/dev/null || true
}

install_all() {
  [ "$(id -u)" -ne 0 ] || die "Run as your normal user, not root (sudo is used only for packages)."
  [ "$1" -eq 0 ] || install_packages
  check_tools
  setup_prefix
  install_game
  install_launcher
  log "Done. Start 'Realm of the Mad God Exalt' from your app menu, or run: $LAUNCHER_SCRIPT"
  case ":$PATH:" in *":$BIN_DIR:"*) ;; *) warn "$BIN_DIR is not on your PATH; the menu entry still works." ;; esac
}

main() {
  local default=install
  [ "$(basename "$0")" = rotmg ] && default=launch
  case "${1:-}" in
    --uninstall) uninstall ;;
    --update)
      if self_update; then ROTMG_SELF_UPDATED=1 exec "$LAUNCHER_SCRIPT" --update; fi
      if game_running; then
        die "Close the game first: updating it while it runs can break the prefix."
      fi
      update_exalt
      check_updates 1
      ;;
    --repair) refresh_runtimes "Repair requested." ;;
    --no-packages) install_all 0 ;;
    --install) install_all 1 ;;
    -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' ;;
    *)
      if [ "$default" = launch ]; then
        launch "$@"
      elif [ -z "${1:-}" ]; then
        install_all 1
      else
        die "Unknown option '$1'. See --help."
      fi
      ;;
  esac
}

main "$@"
