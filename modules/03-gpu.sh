#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/lib/common.sh"

GPU_INFO="$(detect_system_gpu_info)"
GPU_VENDORS="$(detect_gpu_vendors "$GPU_INFO")"
mapfile -t GPU_VENDOR_LIST <<<"$GPU_VENDORS"
GPU_LABEL="$(gpu_vendor_label "${GPU_VENDOR_LIST[@]}")"
HYBRID=0

if gpu_is_hybrid "$GPU_VENDORS"; then
    HYBRID=1
fi

log INFO "Detected display adapter vendor(s): $GPU_LABEL"
if [[ -n "$GPU_INFO" ]]; then
    while IFS= read -r adapter; do
        [[ -n "$adapter" ]] && log INFO "Adapter: $adapter"
    done <<<"$GPU_INFO"
fi

if [[ "$GPU_VENDORS" == unknown ]]; then
    log WARN "No supported GPU vendor was detected; installing generic Mesa and Vulkan tools only."
elif ((HYBRID)); then
    log INFO "Hybrid graphics detected. The integrated GPU remains enabled for the desktop; use your desktop's per-application GPU option for the discrete GPU."
fi

packages=(mesa mesa-utils vulkan-tools linux-firmware)

if multilib_enabled; then
    packages+=(lib32-mesa)
else
    log WARN "Multilib is disabled; 32-bit Mesa and Vulkan libraries will be skipped. Enable [multilib] for Steam and 32-bit games."
fi

nvidia_driver_selected=0
if gpu_has_vendor nvidia "$GPU_VENDORS"; then
    nvidia_gpu_entries=()
    nvidia_pci_ids=()
    nvidia_models=()
    nvidia_archs=()
    nvidia_supports=()
    overall_support=""

    while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue
        nvidia_gpu_entries+=("$entry")
    done < <(detect_nvidia_gpus "$GPU_INFO")

    for entry in "${nvidia_gpu_entries[@]}"; do
        IFS='|' read -r pci_id model <<<"$entry"
        arch="$(classify_nvidia_architecture "$pci_id" "$model")"
        support="$(nvidia_architecture_support "$arch")"
        nvidia_pci_ids+=("$pci_id")
        nvidia_models+=("$model")
        nvidia_archs+=("$arch")
        nvidia_supports+=("$support")

        if [[ -z "$overall_support" ]]; then
            overall_support="$support"
        elif [[ "$overall_support" != "$support" ]]; then
            overall_support="mixed"
        fi
    done
    [[ -n "$overall_support" ]] || overall_support="unknown"

    installed_kernels=()
    while IFS= read -r kernel; do
        [[ -n "$kernel" ]] && installed_kernels+=("$kernel")
    done < <(detect_installed_kernels)

    header_kernels=("${installed_kernels[@]}")
    if ((${#header_kernels[@]} == 0)); then
        header_kernels=(linux)
        if ((!DRY_RUN)); then
            log WARN "No installed Arch kernel package was detected; defaulting header validation to linux-headers."
        fi
    fi

    installed_driver="$(detect_installed_nvidia_driver || true)"
    plan="$(select_nvidia_driver_plan "$overall_support" "$installed_driver" "${installed_kernels[@]}")"
    IFS='|' read -r nvidia_action nvidia_module_package nvidia_reason <<<"$plan"

    # Warn about kernel or architecture mismatches when preserving an existing driver.
    if [[ "$nvidia_action" == "keep" ]]; then
        case "$nvidia_module_package" in
            nvidia-open|nvidia)
                if ((${#installed_kernels[@]} > 1)) ||
                    { ((${#installed_kernels[@]} == 1)) && [[ "${installed_kernels[0]}" != "linux" ]]; }; then
                    log WARN "The $nvidia_module_package package is built for the standard linux kernel only. For linux-zen or multiple kernels, switch manually to nvidia-open-dkms (Turing+) or a matching DKMS driver."
                fi
                ;;
            nvidia-open-lts|nvidia-lts)
                if ((${#installed_kernels[@]} > 1)) ||
                    { ((${#installed_kernels[@]} == 1)) && [[ "${installed_kernels[0]}" != "linux-lts" ]]; }; then
                    log WARN "The $nvidia_module_package package is built for linux-lts only. For additional kernels, switch manually to a DKMS driver."
                fi
                ;;
        esac
        # A prebuilt open module leaves other kernels without a driver. Offer the
        # DKMS package instead; the confirmation below still applies.
        kernel_mismatch=0
        for kernel in "${installed_kernels[@]}"; do
            case "$nvidia_module_package:$kernel" in
                nvidia-open:linux|nvidia-open-lts:linux-lts) ;;
                nvidia-open:*|nvidia-open-lts:*) kernel_mismatch=1 ;;
            esac
        done
        if ((kernel_mismatch)) && [[ "$overall_support" == "open_supported" ]] &&
            { ((DRY_RUN)) || [[ -t 0 ]]; } && package_available nvidia-open-dkms; then
            nvidia_reason="$nvidia_module_package does not cover every installed kernel (${installed_kernels[*]}). Pacman will ask to replace it with nvidia-open-dkms; answer yes there to continue."
            nvidia_action="install"
            nvidia_module_package="nvidia-open-dkms"
        fi
        if [[ "$nvidia_module_package" == nvidia-open* &&
            "$overall_support" != "open_supported" &&
            "$overall_support" != "unknown" ]]; then
            log WARN "Existing driver $nvidia_module_package may not support the detected older NVIDIA GPU generation; leaving it untouched."
        fi
    fi

    headers_status="not required (prebuilt kernel module)"
    nvidia_packages=()
    headers_hint="Install headers for all installed kernels (or switch to a supported kernel), then rerun module 03."
    if [[ "$nvidia_action" == "install" || "$nvidia_action" == "keep" ]]; then
        if nvidia_driver_is_dkms "$nvidia_module_package"; then
            if validate_kernel_headers "${header_kernels[@]}"; then
                headers_status="${NVIDIA_VALID_HEADERS[*]} (validated)"
            else
                headers_status="missing: ${NVIDIA_MISSING_HEADERS[*]}"
                if [[ "$nvidia_action" == "install" ]]; then
                    log ERROR "Required kernel headers are unavailable for DKMS: ${NVIDIA_MISSING_HEADERS[*]}"
                    nvidia_action="blocked_headers"
                    nvidia_reason="DKMS requires matching kernel headers for every installed kernel; install or enable repositories providing ${NVIDIA_MISSING_HEADERS[*]}."
                else
                    log WARN "Missing kernel headers for installed DKMS driver ($nvidia_module_package): ${NVIDIA_MISSING_HEADERS[*]}"
                fi
            fi
            mismatched="$(kernels_with_mismatched_headers "${installed_kernels[@]}")"
            if [[ -n "$mismatched" && "$nvidia_action" != "blocked_headers" ]]; then
                headers_status="version mismatch: ${mismatched//$'\n'/ }"
                headers_hint="Run 'sudo pacman -Syu', reboot, then rerun module 03."
                if [[ "$nvidia_action" == "install" ]]; then
                    nvidia_action="blocked_headers"
                    nvidia_reason="Kernel and header versions differ, so DKMS cannot build the driver until the system is fully upgraded."
                else
                    log WARN "Kernel and header versions differ (${mismatched//$'\n'/ }). $headers_hint"
                fi
            fi
        fi
    fi

    if [[ "$nvidia_action" == "install" || "$nvidia_action" == "keep" ]]; then
        if nvidia_driver_is_legacy_aur "$nvidia_module_package"; then
            if [[ "$nvidia_action" == "install" ]]; then
                nvidia_packages+=(dkms "${NVIDIA_VALID_HEADERS[@]}" "$nvidia_module_package")
                utils_pkg="${nvidia_module_package%-dkms}-utils"
                settings_pkg="${nvidia_module_package%-dkms}-settings"
                lib32_utils_pkg="lib32-${utils_pkg}"
                if package_available "$utils_pkg"; then
                    nvidia_packages+=("$utils_pkg")
                fi
                if package_available "$settings_pkg"; then
                    nvidia_packages+=("$settings_pkg")
                fi
                if ((HYBRID)); then
                    nvidia_packages+=(nvidia-prime)
                fi
                if multilib_enabled && package_available "$lib32_utils_pkg"; then
                    nvidia_packages+=("$lib32_utils_pkg")
                fi
            else
                # Preserve legacy AUR userspace packages without pulling conflicting 590+ nvidia-utils.
                nvidia_packages+=(dkms "${NVIDIA_VALID_HEADERS[@]}")
            fi
        elif nvidia_driver_is_dkms "$nvidia_module_package"; then
            nvidia_packages+=(dkms "${NVIDIA_VALID_HEADERS[@]}" "$nvidia_module_package" nvidia-utils nvidia-settings)
            if ((HYBRID)); then
                nvidia_packages+=(nvidia-prime)
            fi
            if multilib_enabled; then
                nvidia_packages+=(lib32-nvidia-utils)
            else
                log WARN "Multilib is disabled; skipping 32-bit NVIDIA libraries."
            fi
        else
            nvidia_packages+=("$nvidia_module_package" nvidia-utils nvidia-settings)
            if ((HYBRID)); then
                nvidia_packages+=(nvidia-prime)
            fi
            if multilib_enabled; then
                nvidia_packages+=(lib32-nvidia-utils)
            else
                log WARN "Multilib is disabled; skipping 32-bit NVIDIA libraries."
            fi
        fi
    fi

    # Display the detected hardware and selected NVIDIA driver plan before installing.
    section "NVIDIA GPU detection and driver plan"
    if ((${#nvidia_gpu_entries[@]})); then
        for i in "${!nvidia_gpu_entries[@]}"; do
            arch_label="$(nvidia_architecture_label "${nvidia_archs[$i]}")"
            printf '  GPU:              %s [%s] (%s)\n' \
                "${nvidia_models[$i]}" "${nvidia_pci_ids[$i]}" "$arch_label"
        done
    else
        printf '  GPU:              Unknown NVIDIA GPU [unknown] (Unknown)\n'
    fi
    if ((${#installed_kernels[@]})); then
        printf '  Installed kernel: %s\n' "${installed_kernels[*]}"
    else
        printf '  Installed kernel: none detected (defaulting to %s)\n' "${header_kernels[*]}"
    fi
    printf '  Existing driver:  %s\n' "${installed_driver:-none}"
    printf '  Selected driver:  %s\n' "${nvidia_module_package:-none}"
    printf '  Action:           %s\n' "$nvidia_action"
    if [[ "$nvidia_action" == "install" || "$nvidia_action" == "keep" || "$nvidia_action" == "blocked_headers" ]]; then
        printf '  Kernel headers:   %s\n' "$headers_status"
    fi
    printf '  Reason:           %s\n' "$nvidia_reason"
    if ((${#nvidia_packages[@]})); then
        printf '  NVIDIA packages:  %s\n' "${nvidia_packages[*]}"
    fi

    case "$nvidia_action" in
        keep)
            log INFO "Keeping the already-installed NVIDIA driver ($nvidia_module_package)."
            nvidia_driver_selected=1
            packages+=("${nvidia_packages[@]}")
            ;;
        install)
            if ((DRY_RUN)); then
                log INFO "Dry run: would ask for confirmation before installing NVIDIA driver ($nvidia_module_package)."
                nvidia_driver_selected=1
                packages+=("${nvidia_packages[@]}")
            elif [[ ! -t 0 ]]; then
                log WARN "Interactive terminal unavailable; skipping automatic NVIDIA driver installation ($nvidia_module_package). Run interactively to confirm."
            else
                printf '\n'
                read -r -p "Proceed with NVIDIA driver installation ($nvidia_module_package)? [y/N] " nvidia_confirm || nvidia_confirm=""
                if [[ "$nvidia_confirm" =~ ^[Yy]$ ]]; then
                    nvidia_driver_selected=1
                    packages+=("${nvidia_packages[@]}")
                else
                    log WARN "Skipping NVIDIA driver installation (not confirmed)."
                fi
            fi
            ;;
        blocked_headers)
            log ERROR "Skipping NVIDIA DKMS driver installation because of kernel headers ($headers_status)."
            log WARN "$headers_hint"
            ;;
        unsupported|*)
            log WARN "Automatic NVIDIA driver installation skipped: $nvidia_reason"
            case "$overall_support" in
                legacy_580xx)
                    log WARN "Manual AUR setup for Maxwell/Pascal/Volta: install dkms, kernel headers (${header_kernels[*]/%/-headers}), nvidia-580xx-dkms, and nvidia-580xx-utils (plus lib32-nvidia-580xx-utils if multilib is enabled)."
                    ;;
                legacy_470xx)
                    log WARN "Manual setup for Kepler: install nvidia-470xx-dkms and nvidia-470xx-utils from the AUR, or use the open-source Nouveau driver."
                    ;;
                legacy_390xx)
                    log WARN "Manual setup for Fermi: install nvidia-390xx-dkms and nvidia-390xx-utils from the AUR, or use the open-source Nouveau driver."
                    ;;
            esac
            ;;
    esac
fi

if gpu_has_vendor amd "$GPU_VENDORS"; then
    packages+=(vulkan-radeon libva-mesa-driver)
    if multilib_enabled; then
        packages+=(lib32-vulkan-radeon)
    else
        log WARN "Multilib is disabled; skipping 32-bit AMD Vulkan libraries."
    fi
fi

if gpu_has_vendor intel "$GPU_VENDORS"; then
    packages+=(vulkan-intel intel-media-driver)
    if multilib_enabled; then
        packages+=(lib32-vulkan-intel)
    else
        log WARN "Multilib is disabled; skipping 32-bit Intel Vulkan libraries."
    fi
fi

log INFO "Integrated graphics will remain enabled; no PRIME or GPU power settings are changed automatically."
install_available_packages "${packages[@]}"

if ((nvidia_driver_selected)); then
    nvidia_config="/etc/modprobe.d/archkde-play-nvidia.conf"
    legacy_nvidia_config="/etc/modprobe.d/arch-extreme-gaming-nvidia.conf"
    if [[ -e "$legacy_nvidia_config" ]]; then
        log INFO "Existing project NVIDIA configuration found; keeping $legacy_nvidia_config unchanged."
    else
        ensure_managed_config "$ROOT_DIR/config/nvidia-drm.conf" "$nvidia_config"
        log INFO "NVIDIA DRM modesetting is configured through the project-managed modprobe file."
    fi
fi

# pacman succeeds even when a DKMS build fails, so check the result directly.
if ((!DRY_RUN)) && gpu_has_vendor nvidia "$GPU_VENDORS"; then
    active_driver="$(detect_installed_nvidia_driver || true)"
    missing_modules=""
    [[ -z "$active_driver" ]] || missing_modules="$(kernels_missing_nvidia_module)"
    if [[ -n "$missing_modules" ]]; then
        while IFS= read -r kernel; do
            log WARN "No NVIDIA module was found for kernel: $kernel"
        done <<<"$missing_modules"
        if nvidia_driver_is_dkms "$active_driver" ||
            { ((nvidia_driver_selected)) && [[ "$nvidia_action" == "install" ]]; }; then
            log ERROR "The NVIDIA driver is not ready. Do not reboot into the kernel(s) above yet."
            log ERROR "Check 'dkms status' and /var/lib/dkms/nvidia/*/build/make.log, run 'sudo pacman -Syu', then rerun module 03."
            exit 1
        fi
        log WARN "$active_driver does not cover these kernels; do not boot them until a matching driver is installed."
    fi
fi

log INFO "GPU setup finished. Reboot before testing games or running vulkaninfo."
