# rotmg-linux-wine

Run **Realm of the Mad God Exalt** on Linux using plain Wine. No Steam, Heroic, or Lutris needed.

You log in with your normal DECA account through the official standalone launcher. That matters because the Steam version on Linux only accepts Steam-created accounts. It won't let you into an existing DECA account.

> Not affiliated with or endorsed by DECA Games. This repo contains no game files. The script downloads the official installer from [realmofthemadgod.com](https://www.realmofthemadgod.com/).

## Quick start

```sh
git clone https://github.com/BrandonDedolph/rotmg-linux-wine.git
cd rotmg-linux-wine
./install.sh
```

The script:

1. Installs `wine`, `winetricks`, and `gamemode` (and on Arch, the 32-bit Vulkan loader). This works on Arch and Arch-based distros (Omarchy, EndeavourOS, Manjaro). The Fedora and Debian/Ubuntu package steps are included but haven't been tested yet.
2. Creates a dedicated Wine prefix at `~/.wine-rotmg` and installs `win10 corefonts d3dcompiler_47 vcrun2019 dxvk`.
3. Downloads the official installer and runs it unattended into the default location.
4. Copies itself to `~/.local/bin/rotmg` and adds a **Realm of the Mad God Exalt** entry to your app menu. The game launches through GameMode when it's available, and the launcher [keeps Wine's runtimes up to date](#updates).

Options:

| Command | What it does |
| --- | --- |
| `./install.sh --no-packages` | Skip the package step if you installed Wine yourself |
| `ROTMG_PREFIX=~/somewhere ./install.sh` | Use a different Wine prefix (remembered for later launches) |
| `rotmg` | Update itself and the Exalt launcher, check Wine and DXVK if it's been a day, then launch the game |
| `rotmg --update` | Check for updates now, including a new `rotmg` |
| `rotmg --repair` | Force-reinstall DXVK and the VC++ runtimes |
| `rotmg --uninstall` | Remove the prefix, launcher, and menu entries (Wine stays installed) |

## Updates

The game patches itself through the Exalt launcher. Everything else is handled by `rotmg` when you start the game. It checks for a new `rotmg` and a new Exalt launcher on every launch, and checks for Wine and DXVK updates at most once a day, gives up after a few seconds if you're offline, and never touches the prefix while the game is running. Results show up as desktop notifications and in `~/.wine-rotmg/rotmg-launch.log`.

| Component | How it updates |
| --- | --- |
| **Wine** | It's a distro package, so it upgrades with your system. On Arch, `rotmg` uses `checkupdates` to tell you when a newer Wine is in the repos. It never runs `sudo` itself. |
| **DXVK** | If GitHub has a newer [release](https://github.com/doitsujin/dxvk/releases), `rotmg` installs it into the prefix before launching. |
| **DXVK + VC++ runtimes** | Reinstalled automatically the first time you launch after Wine's version changes. |
| **Exalt launcher** | DECA ships new launchers as a new installer, and an outdated launcher only offers "Download launcher". `rotmg` spots a new build from the official download link without downloading it, then runs the installer unattended over your existing install. |
| **`rotmg` itself** | On every launch, downloads the latest `install.sh` from this repo's `main` branch and, if it differs, replaces `~/.local/bin/rotmg` and restarts with the new version. A download that's incomplete or doesn't parse is thrown away. |

To turn the check off for a launch, set `ROTMG_NO_UPDATE_CHECK=1`. To keep your installed `rotmg` exactly as it is (say, you've edited it), set `ROTMG_NO_SELF_UPDATE=1`. You can also update by hand with `git pull && ./install.sh --no-packages`. It reuses your existing prefix and doesn't reinstall the game.

## Tested on

| Distro | Wine | DXVK | GPU | Result |
| --- | --- | --- | --- | --- |
| Omarchy (Arch, Hyprland), Nov 2026 | 11.20 | 3.2 | NVIDIA RTX 3070 (proprietary 615) | Smooth at 4K |

Tested your own setup? Open an issue or PR to add a row.

## Manual steps

If you'd rather not run a script, this is everything it does, shown for Arch:

```sh
sudo pacman -S --needed wine wine-mono wine-gecko winetricks lib32-vulkan-icd-loader gamemode lib32-gamemode

export WINEPREFIX=~/.wine-rotmg
wineboot -u
winetricks -q win10 corefonts d3dcompiler_47 vcrun2019 dxvk

curl -fLo /tmp/RotMG-Exalt-Installer.exe \
  'https://www.realmofthemadgod.com/build/download?platform=standalonewindows64'
wine /tmp/RotMG-Exalt-Installer.exe

cd "$WINEPREFIX/drive_c/Program Files/RotMG Exalt Launcher"
gamemoderun wine "RotMG Exalt Launcher.exe"
```

## Troubleshooting

- **Low FPS or stutter:** turn off shadows in the in-game graphics settings (reported to roughly double FPS). On NVIDIA, use the proprietary driver.
- **Black or white window:** DXVK needs working Vulkan, including the 32-bit drivers. Check with `vulkaninfo --summary`.
- **Login spinner never finishes:** `WINEPREFIX=~/.wine-rotmg winetricks -q wininet msxml3`
- **winetricks checksum error:** rerun that verb with `--force`, for example `winetricks --force vcrun2019`.
- **Broke after a Wine or driver update:** `rotmg --repair`
- **Anything else is broken:** run `WINEPREFIX=~/.wine-rotmg wineserver -k`, then `rotmg --uninstall && ./install.sh` for a fresh prefix.
- **Arch: pacman fails to find a package:** your system is out of date. Run a full update first (`sudo pacman -Syu`, or `omarchy update` on Omarchy). Don't run `pacman -Sy` on its own.
- **Logs:** the install script writes to `~/.wine-rotmg/rotmg-install.log`; the game writes to `~/.wine-rotmg/drive_c/users/$USER/AppData/LocalLow/DECA Live Operations GmbH/RotMGExalt/Player.log`.

## Credits

Based on CaueMoura's January 2026 RealmEye guide, [Rotmg on Linux Non Steam + Login 2026](https://www.realmeye.com/forum/t/rotmg-on-linux-non-steam-login-2026/83572). It's adapted here for current Wine. The only Proton step from that guide was running the installer, and plain Wine runs it fine. The guide's download URL also no longer works, so this uses the current official one.

## License

[MIT](LICENSE). Realm of the Mad God is a trademark of DECA Games.
