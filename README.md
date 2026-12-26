# ArchKDE-play

Easy gaming setup for **Arch Linux + KDE Plasma**.

It installs your graphics drivers, KDE, Steam, and gaming tools from a simple menu.

**Safe by design:** it asks before installing, keeps your current kernel, and never formats disks, edits your bootloader, or reboots for you.

## Before you start

You need:

- Arch Linux (64-bit) with internet
- A normal user with `sudo` (do not run as root)
- 10 GB of free space (5 GB minimum)

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/Sopanhaa/archKDE-play/main/install.sh -o archkde-install.sh
bash archkde-install.sh
```

Choose **Quick Setup** and follow the questions on screen.

Want to look first? This shows every step without changing anything:

```bash
bash archkde-install.sh --dry-run --recommended
```

## What you get

| # | Part | What it does |
|---|------|--------------|
| 01 | System | Updates Arch and adds basic tools |
| 02 | Zen kernel | Adds a second kernel, `linux-zen` |
| 03 | Graphics | Sets up NVIDIA, AMD, or Intel drivers |
| 04 | KDE Plasma | Desktop, login screen, Wi-Fi, Bluetooth, sound |
| 05 | Gaming | Steam, Lutris, Heroic, Wine, GameMode, MangoHud, Gamescope, ProtonUp-Qt |
| 06 | Flatpak | Adds the Flathub app store |
| 07 | Performance | SSD trim and power profiles |
| 08 | Virtual machines | QEMU/KVM and Virt-Manager (optional) |

Quick Setup installs 01–07. Use **Custom Setup** to pick only what you want.

## After installing

1. **Restart** your computer, unless the installer warns you not to.
2. In Steam, open **Settings → Compatibility** and turn on **Steam Play**.
3. For better performance and an FPS display, add this to a game's launch options:

   ```
   gamemoderun mangohud %command%
   ```

## NVIDIA cards

| Your card | What happens |
|-----------|--------------|
| GTX 16, RTX 20 or newer | Driver is installed after you confirm |
| GTX 750, 900, 10 series | Not automatic: install `nvidia-580xx-dkms` from the AUR |
| GTX 600, 700 series | Not automatic: install `nvidia-470xx-dkms` from the AUR |
| GTX 400, 500 series | Not automatic: install `nvidia-390xx-dkms` from the AUR |

AMD and Intel graphics need no extra steps.

## Useful commands

Run these from the project folder. After the install above, that is `~/.local/share/archkde-play/source`.

```bash
bash install.sh --check          # Check your system, change nothing
bash install.sh --modules 03,05  # Install only some parts
bash scripts/health-check.sh     # Check that everything works
bash scripts/update.sh           # Update your system and apps
bash scripts/rollback.sh         # Remove config files this project added
```

## Something wrong?

| Problem | Try this |
|---------|----------|
| Checksum failed | Delete `archkde-install.sh` and download it again |
| Pacman is locked | Wait for other updates to finish |
| Steam is missing | Run `bash install.sh --modules 05` and accept `[multilib]` |
| NVIDIA not working | Run `sudo pacman -Syu`, then `bash install.sh --modules 03` |
| NVIDIA with Secure Boot | Sign the driver modules yourself, or turn Secure Boot off |

Logs are saved in `~/.local/state/archkde-play/logs/`.

---

[Security and advanced options](./SECURITY.md) · [MIT License](./LICENSE)
