#!/usr/bin/env bash
# Install Realm of the Mad God Exalt on Linux with plain Wine (no Steam, no Heroic).
#
# Usage:
#   ./install.sh               install packages, prefix, game, and menu entry
#   ./install.sh --no-packages skip the distro package step (you installed Wine yourself)
#   ./install.sh --uninstall   remove the prefix, launcher script, and menu entries
#
# Environment:
#   ROTMG_PREFIX   Wine prefix to use (default: ~/.wine-rotmg)
#   ROTMG_BIN_DIR  where the `rotmg` launcher script goes (default: ~/.local/bin)
set -euo pipefail

PREFIX="${ROTMG_PREFIX:-$HOME/.wine-rotmg}"
BIN_DIR="${ROTMG_BIN_DIR:-$HOME/.local/bin}"
APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
LAUNCHER_SCRIPT="$BIN_DIR/rotmg"
DESKTOP_FILE="$APP_DIR/rotmg.desktop"
INSTALLER_URL="https://www.realmofthemadgod.com/build/download?platform=standalonewindows64"
WINETRICKS_VERBS=(win10 corefonts d3dcompiler_47 vcrun2019 dxvk)
LOG_FILE="$PREFIX/rotmg-install.log"
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"
export WINEDEBUG=-all DXVK_LOG_LEVEL=none

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Run a noisy command with output going to the log; show the tail if it fails.
quiet() {
  if ! "$@" >>"$LOG_FILE" 2>&1; then
    tail -n 25 "$LOG_FILE" >&2
    die "'$*' failed. Full log: $LOG_FILE"
  fi
}

remove_installer_menu_entries() {
  local share="${XDG_DATA_HOME:-$HOME/.local/share}"
  rm -rf -- "$APP_DIR/wine/Programs/DECA Games"
  rm -f -- "$share/desktop-directories/wine-Programs-DECA Games.directory"
}

uninstall() {
  log "Removing $PREFIX, $LAUNCHER_SCRIPT and menu entries"
  if [ -d "$PREFIX" ]; then
    WINEPREFIX="$PREFIX" wineserver -k 2>/dev/null || true
    rm -rf -- "$PREFIX"
  fi
  rm -f -- "$LAUNCHER_SCRIPT" "$DESKTOP_FILE" "$ICON_DIR/rotmg-exalt.png"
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
        lib32-vulkan-icd-loader gamemode lib32-gamemode
      ;;
    *" fedora "*)
      log "Installing Wine packages with dnf"
      sudo dnf install -y wine winetricks gamemode
      ;;
    *" debian "*|*" ubuntu "*)
      log "Installing Wine packages with apt"
      sudo dpkg --add-architecture i386
      sudo apt update
      sudo apt install -y wine64 wine32 winetricks gamemode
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
  export WINEPREFIX="$PREFIX" WINEARCH=win64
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
}

find_launcher() {
  find "$PREFIX/drive_c" -type f -name 'RotMG Exalt Launcher.exe' -print -quit 2>/dev/null
}

install_game() {
  if [ -n "$(find_launcher)" ]; then
    log "RotMG Exalt Launcher already installed, skipping installer"
    return
  fi
  local tmp
  tmp="$(mktemp -d)"
  log "Downloading the official installer from realmofthemadgod.com"
  curl -fL --progress-bar --proto '=https' -o "$tmp/RotMG-Exalt-Installer.exe" "$INSTALLER_URL"
  log "Running the installer. Click through it with the default location."
  log "(It's fine to press Play at the end; this script continues once the game is closed.)"
  wine "$tmp/RotMG-Exalt-Installer.exe" >>"$LOG_FILE" 2>&1 || true
  wineserver -w
  rm -rf -- "$tmp"
  [ -n "$(find_launcher)" ] || die "Installer finished but 'RotMG Exalt Launcher.exe' was not found in $PREFIX."
}

install_launcher() {
  log "Installing launcher script $LAUNCHER_SCRIPT and menu entry"
  mkdir -p "$BIN_DIR" "$APP_DIR"
  cat > "$LAUNCHER_SCRIPT" <<EOF
#!/bin/sh
# Launch RotMG Exalt through its standalone launcher in a dedicated Wine prefix.
export WINEPREFIX="$PREFIX" WINEDEBUG=-all DXVK_LOG_LEVEL=none
exe=\$(find "\$WINEPREFIX/drive_c" -type f -name 'RotMG Exalt Launcher.exe' -print -quit)
[ -n "\$exe" ] || { echo "RotMG Exalt Launcher not found in \$WINEPREFIX" >&2; exit 1; }
cd "\$(dirname "\$exe")" || exit 1
if command -v gamemoderun >/dev/null; then
  exec gamemoderun wine "RotMG Exalt Launcher.exe" "\$@"
fi
exec wine "RotMG Exalt Launcher.exe" "\$@"
EOF
  chmod +x "$LAUNCHER_SCRIPT"
  # Reuse the icon Wine extracted from the launcher, if there is one.
  local icon=applications-games src
  src=$(find "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps" \
    -name '*_RotMG Exalt Launcher.0.png' -print -quit 2>/dev/null || true)
  if [ -n "$src" ]; then
    mkdir -p "$ICON_DIR"
    cp -f -- "$src" "$ICON_DIR/rotmg-exalt.png"
    icon=rotmg-exalt
  fi
  cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Realm of the Mad God Exalt
Comment=RotMG Exalt launcher (Wine)
Exec=$LAUNCHER_SCRIPT
Icon=$icon
Categories=Game;
Terminal=false
EOF
  # The installer adds its own menu entry that bypasses GameMode; drop the duplicate.
  remove_installer_menu_entries
  command -v update-desktop-database >/dev/null && update-desktop-database "$APP_DIR" 2>/dev/null || true
}

main() {
  local do_packages=1
  case "${1:-}" in
    --uninstall) uninstall; exit 0 ;;
    --no-packages) do_packages=0 ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    "") ;;
    *) die "Unknown option '$1'. See --help." ;;
  esac
  [ "$(id -u)" -ne 0 ] || die "Run as your normal user, not root (sudo is used only for packages)."
  [ "$do_packages" -eq 0 ] || install_packages
  check_tools
  setup_prefix
  install_game
  install_launcher
  log "Done. Start 'Realm of the Mad God Exalt' from your app menu, or run: $LAUNCHER_SCRIPT"
  case ":$PATH:" in *":$BIN_DIR:"*) ;; *) warn "$BIN_DIR is not on your PATH; the menu entry still works." ;; esac
}

main "$@"
