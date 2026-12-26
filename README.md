# ArchKDE-play

A simple, guided gaming setup for **Arch Linux + KDE Plasma**.

**Safe by design:** keeps your current kernel, never formats disks, never edits bootloader entries, never reboots automatically, and never runs as root.

---

## Quick start

Download the entry script into your home directory and run it as your regular user:

```bash
curl -fsSL https://raw.githubusercontent.com/Sopanhaa/archKDE-play/main/install.sh -o archkde-install.sh
bash archkde-install.sh
```

The script downloads the repository over HTTPS, verifies every file against `SHA256SUMS`, and launches the menu — nothing is piped directly to `bash`.

Or use a local clone:

```bash
git clone https://github.com/Sopanhaa/archKDE-play.git
cd archKDE-play
bash install.sh
```

## Requirements

- Arch Linux (`x86_64`) with internet access
- Regular user account with `sudo` (**do not run as root**)
- At least 5 GiB free on `/` (10 GiB recommended)
- `[multilib]` enabled for Steam (the installer offers to enable it safely)

---

## What it sets up

Use the interactive menu (**↑/↓** or numbers) to pick **Quick Setup** (`01–07`), **Custom Setup**, a single area, or a read-only **System Check**.

| # | Module | Includes |
|---|--------|----------|
| 01 | System update | `pacman -Syu`, `base-devel`, `git`, `curl`, `wget`, `pciutils` |
| 02 | Zen kernel *(optional)* | `linux-zen` + headers (keeps your existing kernel as fallback) |
| 03 | GPU drivers | NVIDIA, AMD, Intel, and hybrid Vulkan/driver setup |
| 04 | KDE Plasma | Plasma, SDDM, NetworkManager, Bluetooth, PipeWire |
| 05 | Gaming tools | Steam, Lutris, Heroic, Wine, GameMode, MangoHud, Gamescope, ProtonUp-Qt |
| 06 | Flatpak | Flatpak + Flathub |
| 07 | Performance | Weekly SSD trim (`fstrim.timer`) and dynamic power profiles |
| 08 | Virtualization *(optional)* | QEMU/KVM and Virt-Manager (`--full` or `--modules 08`) |

## Common commands

```bash
bash install.sh                       # Interactive menu
bash install.sh --recommended         # Full gaming setup (modules 01-07)
bash install.sh --gaming              # Gaming essentials only (KDE already installed)
bash install.sh --modules 03,05       # Specific modules (or ranges like 03-05)
bash install.sh --dry-run --recommended  # Preview commands without changing anything
bash install.sh --check               # Read-only compatibility check
```

---

## GPU support

- **NVIDIA:** detects GPU model, PCI device ID (`10de:xxxx`), architecture, and installed kernels, displays the driver plan, and asks for confirmation before installing.
  - **Turing and newer** (GTX 16-series, RTX 20/30/40/50-series, Hopper, Blackwell): selects `nvidia-open` (`linux` only), `nvidia-open-lts` (`linux-lts` only), or `nvidia-open-dkms` with validated `*-headers` for `linux-zen`, custom, or multi-kernel systems.
  - **Existing drivers** are never replaced without asking. If `nvidia-open` does not cover every installed kernel (for example after adding `linux-zen`), the installer offers `nvidia-open-dkms`.
  - **Older GPUs still using the `nvidia` package:** a full upgrade (`pacman -Syu`) can replace it with `nvidia-open`, which does not support them. The installer warns and asks before upgrading.
  - After installation, it checks that every installed kernel has an NVIDIA module.
- **AMD / Intel / Hybrid:** installs Mesa, Vulkan (`vulkan-radeon` / `vulkan-intel`), video acceleration, and `nvidia-prime` (`prime-run`) for hybrid laptops without disabling the integrated GPU.

**Unsupported NVIDIA setups** (skipped automatically with guidance):
- **Maxwell (GTX 750/900), Pascal (GTX 10-series), Volta:** not supported by `nvidia-open-dkms`; install `nvidia-580xx-dkms` and `nvidia-580xx-utils` from the AUR.
- **Kepler (GTX 600/700) / Fermi (GTX 400/500) and older:** install `nvidia-470xx-dkms` / `nvidia-390xx-dkms` from the AUR, or use Nouveau.
- **Missing kernel headers / mixed NVIDIA generations / Secure Boot:** DKMS requires matching `*-headers` for every installed kernel; mixed-generation NVIDIA cards need manual selection; Secure Boot requires user-managed module signing.

---

## After install & tools

1. **Reboot** if the kernel or GPU drivers were installed.
2. **Steam:** enable **Steam Play** under *Settings → Compatibility*.
3. **GameMode + MangoHud:** add `gamemoderun mangohud %command%` to a game's Steam launch options.

Maintenance helpers:

```bash
bash scripts/health-check.sh       # Verify drivers, Vulkan, Steam, and services
bash scripts/update.sh             # Update Arch, Flatpak, optional AUR, and this repo
bash scripts/rollback.sh --dry-run # Preview removal of unchanged project config files
```

<details>
<summary>Advanced verification &amp; troubleshooting</summary>

### Pin a commit or archive hash

```bash
ARCHKDE_REF=<full-commit-hash> bash archkde-install.sh
ARCHKDE_SHA256=<sha256> bash archkde-install.sh
```

The `v1.0.0` tag predates the verified installer and cannot be used with `ARCHKDE_REF`.

After a one-command install, the verified source is saved to `~/.local/share/archkde-play/source` and logs to `~/.local/state/archkde-play/logs/`.

### Quick fixes

- **Checksum failed:** delete `archkde-install.sh`, download again, and retry.
- **Pacman locked:** wait for other package managers to finish (`/var/lib/pacman/db.lck`).
- **Steam missing:** enable `[multilib]`, run `sudo pacman -Syu`, then rerun `bash install.sh --modules 05`.
- **NVIDIA module not loading:** check `dkms status`, ensure `*-headers` match every kernel, and sign modules if Secure Boot is enabled.
- **Another login manager is active:** SDDM is installed but never forced over GDM/LightDM/etc.

</details>

---

[Security Policy](./SECURITY.md) · [MIT License](./LICENSE)
