#!/usr/bin/env bash
set -Eeuo pipefail

# Automated tests for NVIDIA GPU model/PCI ID detection, architecture
# classification, multi-kernel DKMS header validation, driver selection,
# existing-driver preservation, and confirmation behavior using mocked tools.

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf -- "$tmp_dir"' EXIT

export XDG_STATE_HOME="$tmp_dir/state"
export LOG_FILE="$tmp_dir/test.log"
export MANIFEST_FILE="$tmp_dir/rollback/manifest.txt"
export BACKUP_DIR="$tmp_dir/backups"
export NO_COLOR=1
export TERM=dumb

source "$ROOT_DIR/lib/common.sh"

tests_run=0
tests_failed=0
DRY_RUN=0

assert() {
    local description="$1"
    shift
    tests_run=$((tests_run + 1))
    if "$@"; then
        printf 'ok - %s\n' "$description"
    else
        printf 'not ok - %s\n' "$description"
        tests_failed=$((tests_failed + 1))
    fi
}

equals_text() {
    [[ "$1" == "$2" ]]
}

# ---------------------------------------------------------------------------
# 1. GPU model and PCI ID detection
# ---------------------------------------------------------------------------
turing_line='01:00.0 VGA compatible controller [0300]: NVIDIA Corporation TU116 [GeForce GTX 1660 SUPER] [10de:21c4] (rev a1)'
ampere_line='01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GA106 [GeForce RTX 3060 Lite Hash Rate] [10de:2504] (rev a1)'
pascal_line='01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP102 [GeForce GTX 1080 Ti] [10de:1b06] (rev a1)'
legacy_mock_line='01:00.0 VGA compatible controller: NVIDIA Corporation (10de:2504)'
sysfs_line='display controller [10de:2783]'
hybrid_info=$'00:02.0 VGA compatible controller [0300]: Intel Corporation Alder Lake-P [8086:46a6]\n'"$ampere_line"

assert "extracts PCI ID from standard lspci -nn line" \
    equals_text "$(nvidia_gpu_pci_id "$turing_line")" "10de:21c4"
assert "extracts clean GPU model from standard lspci -nn line" \
    equals_text "$(nvidia_gpu_model "$turing_line")" "TU116 [GeForce GTX 1660 SUPER]"
assert "extracts PCI ID from parenthesis mock format" \
    equals_text "$(nvidia_gpu_pci_id "$legacy_mock_line")" "10de:2504"
assert "extracts PCI ID from sysfs fallback line" \
    equals_text "$(nvidia_gpu_pci_id "$sysfs_line")" "10de:2783"
assert "falls back to Unknown NVIDIA GPU when sysfs has no model" \
    equals_text "$(nvidia_gpu_model "$sysfs_line")" "Unknown NVIDIA GPU"
assert "detect_nvidia_gpus filters only NVIDIA devices in hybrid systems" \
    equals_text "$(detect_nvidia_gpus "$hybrid_info")" "10de:2504|GA106 [GeForce RTX 3060 Lite Hash Rate]"

# ---------------------------------------------------------------------------
# 2. Architecture classification and support matrix
# ---------------------------------------------------------------------------
assert "classifies Turing (TU116 / 10de:21c4)" \
    equals_text "$(classify_nvidia_architecture 10de:21c4 "TU116 [GeForce GTX 1660 SUPER]")" "turing"
assert "classifies Turing by PCI ID only (10de:1e82)" \
    equals_text "$(classify_nvidia_architecture 10de:1e82 "Unknown NVIDIA GPU")" "turing"
assert "classifies Ampere (GA106 / 10de:2504)" \
    equals_text "$(classify_nvidia_architecture 10de:2504 "GA106 [GeForce RTX 3060 Lite Hash Rate]")" "ampere"
assert "classifies Hopper (GH100 / 10de:2302)" \
    equals_text "$(classify_nvidia_architecture 10de:2302 "Unknown NVIDIA GPU")" "hopper"
assert "classifies Ada Lovelace (AD104 / 10de:2783)" \
    equals_text "$(classify_nvidia_architecture 10de:2783 "AD104 [GeForce RTX 4070 SUPER]")" "ada"
assert "classifies Blackwell (GB202 / 10de:2b85)" \
    equals_text "$(classify_nvidia_architecture 10de:2b85 "GB202 [GeForce RTX 5090]")" "blackwell"
assert "classifies Volta (GV100 / 10de:1d81)" \
    equals_text "$(classify_nvidia_architecture 10de:1d81 "GV100 [TITAN V]")" "volta"
assert "classifies Pascal (GP102 / 10de:1b06)" \
    equals_text "$(classify_nvidia_architecture 10de:1b06 "GP102 [GeForce GTX 1080 Ti]")" "pascal"
assert "classifies Pascal entry GPU by PCI ID (10de:1d01 GT 1030)" \
    equals_text "$(classify_nvidia_architecture 10de:1d01 "Unknown NVIDIA GPU")" "pascal"
assert "classifies Maxwell (GM204 / 10de:13c2)" \
    equals_text "$(classify_nvidia_architecture 10de:13c2 "GM204 [GeForce GTX 970]")" "maxwell"
assert "classifies Maxwell 1st-gen by PCI ID (10de:1380 GTX 750 Ti)" \
    equals_text "$(classify_nvidia_architecture 10de:1380 "Unknown NVIDIA GPU")" "maxwell"
assert "classifies Kepler (GK104 / 10de:1180)" \
    equals_text "$(classify_nvidia_architecture 10de:1180 "GK104 [GeForce GTX 680]")" "kepler"
assert "classifies Fermi (GF100 / 10de:06c0)" \
    equals_text "$(classify_nvidia_architecture 10de:06c0 "GF100 [GeForce GTX 480]")" "fermi"
assert "classifies pre-Fermi legacy by PCI ID (10de:0400)" \
    equals_text "$(classify_nvidia_architecture 10de:0400 "Unknown NVIDIA GPU")" "legacy"
assert "classifies unknown PCI ID (10de:ffff) as unknown" \
    equals_text "$(classify_nvidia_architecture 10de:ffff "Unknown NVIDIA GPU")" "unknown"
assert "classifies by marketing model when PCI ID is absent (RTX 4080)" \
    equals_text "$(classify_nvidia_architecture unknown "GeForce RTX 4080")" "ada"
assert "classifies by marketing model when PCI ID is absent (GTX 1060)" \
    equals_text "$(classify_nvidia_architecture unknown "GeForce GTX 1060 6GB")" "pascal"

assert "maps Turing+ to open_supported" \
    equals_text "$(nvidia_architecture_support turing)" "open_supported"
assert "maps Blackwell to open_supported" \
    equals_text "$(nvidia_architecture_support blackwell)" "open_supported"
assert "maps Pascal to legacy_580xx" \
    equals_text "$(nvidia_architecture_support pascal)" "legacy_580xx"
assert "maps Maxwell to legacy_580xx" \
    equals_text "$(nvidia_architecture_support maxwell)" "legacy_580xx"
assert "maps Kepler to legacy_470xx" \
    equals_text "$(nvidia_architecture_support kepler)" "legacy_470xx"
assert "maps Fermi to legacy_390xx" \
    equals_text "$(nvidia_architecture_support fermi)" "legacy_390xx"

# ---------------------------------------------------------------------------
# 3. Multi-kernel detection, DKMS header validation, and driver selection
# ---------------------------------------------------------------------------
test_kernel_and_header_validation() (
    local mods="$tmp_dir/modules-custom"
    mkdir -p -- "$mods/6.12.1-cachyos"
    printf 'linux-cachyos\n' >"$mods/6.12.1-cachyos/pkgbase"
    ARCHKDE_MODULES_DIR="$mods"

    pacman() {
        case "$*" in
            "-Q linux"|"-Q linux-zen"|"-Q linux-cachyos") return 0 ;;
            "-Si -- linux-headers"|"-Si -- linux-zen-headers") return 0 ;;
            "-Q linux-cachyos-headers") return 0 ;;
            *) return 1 ;;
        esac
    }

    local kernels
    kernels="$(detect_installed_kernels)"
    [[ "$kernels" == $'linux\nlinux-zen\nlinux-cachyos' ]] || return 1

    validate_kernel_headers linux linux-zen linux-cachyos || return 1
    [[ "${NVIDIA_VALID_HEADERS[*]}" == "linux-headers linux-zen-headers linux-cachyos-headers" ]] || return 1
    ((${#NVIDIA_MISSING_HEADERS[@]} == 0))
)
assert "detects multiple standard and custom kernels and validates headers" test_kernel_and_header_validation

test_missing_headers_detected() (
    pacman() {
        case "$*" in
            "-Si -- linux-headers") return 0 ;;
            *) return 1 ;;
        esac
    }
    if validate_kernel_headers linux linux-custom; then
        return 1
    fi
    [[ "${NVIDIA_VALID_HEADERS[*]}" == "linux-headers" &&
        "${NVIDIA_MISSING_HEADERS[*]}" == "linux-custom-headers" ]]
)
assert "detects missing DKMS kernel headers accurately" test_missing_headers_detected

test_driver_selection_matrix() (
    # shellcheck disable=SC2329  # called by the function under test
    pacman() {
        case "$*" in
            "-Si -- nvidia-open"|"-Si -- nvidia-open-lts"|"-Si -- nvidia-open-dkms") return 0 ;;
            *) return 1 ;;
        esac
    }

    local plan
    plan="$(select_nvidia_driver_plan open_supported "" linux)"
    [[ "$plan" == "install|nvidia-open|"* ]] || return 1

    plan="$(select_nvidia_driver_plan open_supported "" linux-lts)"
    [[ "$plan" == "install|nvidia-open-lts|"* ]] || return 1

    plan="$(select_nvidia_driver_plan open_supported "" linux linux-zen)"
    [[ "$plan" == "install|nvidia-open-dkms|"* ]] || return 1

    plan="$(select_nvidia_driver_plan open_supported "" linux-zen)"
    [[ "$plan" == "install|nvidia-open-dkms|"* ]] || return 1

    plan="$(select_nvidia_driver_plan legacy_580xx "" linux)"
    [[ "$plan" == "unsupported|nvidia-580xx-dkms|"* ]] || return 1

    plan="$(select_nvidia_driver_plan legacy_470xx "" linux)"
    [[ "$plan" == "unsupported|nvidia-470xx-dkms|"* ]] || return 1

    plan="$(select_nvidia_driver_plan legacy_390xx "" linux)"
    [[ "$plan" == "unsupported|nvidia-390xx-dkms|"* ]] || return 1

    plan="$(select_nvidia_driver_plan mixed "" linux)"
    [[ "$plan" == "unsupported|none|"* ]] || return 1

    plan="$(select_nvidia_driver_plan unknown "" linux)"
    [[ "$plan" == "unsupported|none|"* ]] || return 1

    plan="$(select_nvidia_driver_plan open_supported "nvidia-open" linux linux-zen)"
    [[ "$plan" == "keep|nvidia-open|"* ]] || return 1

    plan="$(select_nvidia_driver_plan legacy_580xx "nvidia-580xx-dkms" linux)"
    [[ "$plan" == "keep|nvidia-580xx-dkms|"* ]] || return 1
)
assert "selects compatible driver across architectures, kernels, and existing installs" test_driver_selection_matrix

# ---------------------------------------------------------------------------
# 4. End-to-end mocked modules/03-gpu.sh execution tests
# ---------------------------------------------------------------------------
run_gpu_module_scenario() {
    local name="$1"
    local lspci_output="$2"
    local installed_pkgs="$3"
    local available_pkgs="$4"
    local dry_run="$5"
    local tty_input="${6:-}"

    local sc_dir="$tmp_dir/sc-$name"
    local bin_dir="$sc_dir/bin"
    local mods_dir="$sc_dir/modules"
    local marker="$sc_dir/commands.log"
    local out_log="$sc_dir/output.log"
    local pconf="$sc_dir/pacman.conf"

    mkdir -p -- "$bin_dir" "$mods_dir"
    cat >"$pconf" <<'EOF'
[options]
HoldPkg = pacman glibc

[multilib]
Include = /etc/pacman.d/mirrorlist
EOF

    cat >"$bin_dir/lspci" <<EOF
#!/usr/bin/env bash
cat <<'LSPCI_EOF'
$lspci_output
LSPCI_EOF
EOF

    cat >"$bin_dir/pacman" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    -Q)
        pkg="$2"
        # Like real pacman, resolve "provides" and print the providing package.
        for provided in ${MOCK_PROVIDES:-}; do
            [[ "${provided%%=*}" == "$pkg" ]] && { printf '%s 1.0-1\n' "${provided#*=}"; exit 0; }
        done
        [[ " ${MOCK_INSTALLED_PKGS:-} " == *" $pkg "* ]] || exit 1
        printf '%s 1.0-1\n' "$pkg"
        exit 0
        ;;
    -Si)
        shift
        [[ "${1:-}" == "--" ]] && shift
        for pkg in "$@"; do
            [[ " ${MOCK_AVAILABLE_PKGS:-} " == *" $pkg "* ]] || exit 1
            printf 'Version         : %s\n' "${MOCK_REPO_VERSION:-1.0-1}"
        done
        exit 0
        ;;
    -S)
        printf 'pacman %s\n' "$*" >>"$MOCK_CMD_LOG"
        exit 0
        ;;
esac
exit 0
EOF

    cat >"$bin_dir/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "pacman" ]]; then
    shift
    pacman "$@"
    exit $?
fi
printf 'sudo %s\n' "$*" >>"$MOCK_CMD_LOG"
exit 0
EOF

    # The mocked sudo installs nothing, so give /etc files a placeholder digest.
    cat >"$bin_dir/sha256sum" <<'EOF'
#!/usr/bin/env bash
printf '%064d  %s\n' 0 "${@: -1}"
EOF

    chmod +x "$bin_dir"/*

    if [[ -n "$tty_input" ]] && command -v script >/dev/null 2>&1; then
        {
            printf '%s\n' "$tty_input"
            sleep 0.1
        } | PATH="$bin_dir:$PATH" \
            MOCK_INSTALLED_PKGS="$installed_pkgs" \
            MOCK_AVAILABLE_PKGS="$available_pkgs" \
            MOCK_CMD_LOG="$marker" \
            ARCHKDE_MODULES_DIR="$mods_dir" \
            PACMAN_CONF="$pconf" \
            ARCHKDE_ALLOW_PACMAN_CONF_OVERRIDE=1 \
            XDG_STATE_HOME="$sc_dir/state" \
            LOG_FILE="$sc_dir/run.log" \
            MANIFEST_FILE="$sc_dir/manifest.txt" \
            BACKUP_DIR="$sc_dir/backups" \
            DRY_RUN="$dry_run" \
            NO_COLOR=1 \
            TERM=dumb \
            SHELL=/bin/bash \
            script -qec "bash '$ROOT_DIR/modules/03-gpu.sh'" /dev/null \
                >"$out_log" 2>&1 || true
    else
        PATH="$bin_dir:$PATH" \
            MOCK_INSTALLED_PKGS="$installed_pkgs" \
            MOCK_AVAILABLE_PKGS="$available_pkgs" \
            MOCK_CMD_LOG="$marker" \
            ARCHKDE_MODULES_DIR="$mods_dir" \
            PACMAN_CONF="$pconf" \
            ARCHKDE_ALLOW_PACMAN_CONF_OVERRIDE=1 \
            XDG_STATE_HOME="$sc_dir/state" \
            LOG_FILE="$sc_dir/run.log" \
            MANIFEST_FILE="$sc_dir/manifest.txt" \
            BACKUP_DIR="$sc_dir/backups" \
            DRY_RUN="$dry_run" \
            NO_COLOR=1 \
            TERM=dumb \
            bash "$ROOT_DIR/modules/03-gpu.sh" </dev/null >"$out_log" 2>&1 || true
    fi
}

std_avail="mesa mesa-utils vulkan-tools linux-firmware lib32-mesa dkms linux-headers linux-zen-headers nvidia-open nvidia-open-lts nvidia-open-dkms nvidia-utils nvidia-settings lib32-nvidia-utils nvidia-prime"

# Scenario A: Turing+ multi-kernel dry-run displays plan and makes no changes
run_gpu_module_scenario "turing-dry" "$ampere_line" "linux linux-zen" "$std_avail" 1
scenario_turing_dry() {
    local out="$tmp_dir/sc-turing-dry/output.log"
    local cmds="$tmp_dir/sc-turing-dry/commands.log"
    [[ ! -e "$cmds" ]] &&
        grep -Fq "GA106 [GeForce RTX 3060 Lite Hash Rate] [10de:2504] (Ampere)" "$out" &&
        grep -Fq "Installed kernel: linux linux-zen" "$out" &&
        grep -Fq "Selected driver:  nvidia-open-dkms" "$out" &&
        grep -Fq "linux-headers linux-zen-headers (validated)" "$out" &&
        grep -Fq "Dry run: would ask for confirmation before installing NVIDIA driver (nvidia-open-dkms)." "$out"
}
assert "03-gpu.sh displays full Turing+ multi-kernel DKMS plan in dry-run" scenario_turing_dry

# Scenario B: Pascal GTX 1080 Ti refuses nvidia-open-dkms and prints AUR 580xx guidance
run_gpu_module_scenario "pascal" "$pascal_line" "linux" "$std_avail" 0
scenario_pascal() {
    local out="$tmp_dir/sc-pascal/output.log"
    local cmds="$tmp_dir/sc-pascal/commands.log"
    grep -Fq "GP102 [GeForce GTX 1080 Ti] [10de:1b06] (Pascal)" "$out" &&
        grep -Fq "nvidia-580xx-dkms" "$out" &&
        grep -Fq "Automatic NVIDIA driver installation skipped" "$out" &&
        ! grep -Fq "nvidia-open-dkms" "$cmds" 2>/dev/null
}
assert "03-gpu.sh refuses nvidia-open-dkms on Pascal and prints AUR 580xx guidance" scenario_pascal

# Scenario C: Mixed-generation NVIDIA GPUs refused
mixed_gpus="$ampere_line"$'\n'"$pascal_line"
run_gpu_module_scenario "mixed" "$mixed_gpus" "linux" "$std_avail" 0
scenario_mixed() {
    local out="$tmp_dir/sc-mixed/output.log"
    local cmds="$tmp_dir/sc-mixed/commands.log"
    grep -Fq "incompatible generations" "$out" &&
        ! grep -Fq "nvidia-open" "$cmds" 2>/dev/null
}
assert "03-gpu.sh refuses automatic install on mixed-generation NVIDIA GPUs" scenario_mixed

# Scenario D: Missing kernel headers blocks DKMS driver installation
run_gpu_module_scenario "missing-headers" "$ampere_line" "linux linux-zen" \
    "mesa mesa-utils vulkan-tools linux-firmware lib32-mesa dkms linux-headers nvidia-open-dkms nvidia-utils nvidia-settings lib32-nvidia-utils" 0
scenario_missing_headers() {
    local out="$tmp_dir/sc-missing-headers/output.log"
    local cmds="$tmp_dir/sc-missing-headers/commands.log"
    grep -Fq "Required kernel headers are unavailable for DKMS: linux-zen-headers" "$out" &&
        grep -Fq "Action:           blocked_headers" "$out" &&
        ! grep -Fq "nvidia-open-dkms" "$cmds" 2>/dev/null
}
assert "03-gpu.sh blocks DKMS install when required kernel headers are missing" scenario_missing_headers

# Scenario E: Existing nvidia-open with linux-zen kept with mismatch warning
run_gpu_module_scenario "keep-open" "$ampere_line" "linux linux-zen nvidia-open nvidia-utils nvidia-settings lib32-nvidia-utils" "$std_avail" 0
scenario_keep_open() {
    local out="$tmp_dir/sc-keep-open/output.log"
    local cmds="$tmp_dir/sc-keep-open/commands.log"
    grep -Fq "Action:           keep" "$out" &&
        grep -Fq "Existing driver:  nvidia-open" "$out" &&
        grep -Fq "built for the standard linux kernel only" "$out" &&
        ! grep -Fq "nvidia-open-dkms" "$cmds" 2>/dev/null
}
assert "03-gpu.sh keeps existing nvidia-open and warns on linux-zen mismatch" scenario_keep_open

# Scenario F: Existing legacy nvidia-580xx-dkms kept without pulling 590+ nvidia-utils
run_gpu_module_scenario "keep-580xx" "$pascal_line" "linux dkms linux-headers nvidia-580xx-dkms" "$std_avail" 0
scenario_keep_580xx() {
    local out="$tmp_dir/sc-keep-580xx/output.log"
    local cmds="$tmp_dir/sc-keep-580xx/commands.log"
    grep -Fq "Existing driver:  nvidia-580xx-dkms" "$out" &&
        grep -Fq "Action:           keep" "$out" &&
        ! grep -Fq "nvidia-utils" "$cmds" 2>/dev/null &&
        ! grep -Fq "nvidia-open-dkms" "$cmds" 2>/dev/null
}
assert "03-gpu.sh preserves existing legacy nvidia-580xx-dkms without pulling conflicting nvidia-utils" scenario_keep_580xx

# Scenario G: Non-interactive real run refuses to install new NVIDIA driver without confirmation
run_gpu_module_scenario "non-tty" "$ampere_line" "linux linux-zen" "$std_avail" 0
scenario_non_tty() {
    local out="$tmp_dir/sc-non-tty/output.log"
    local cmds="$tmp_dir/sc-non-tty/commands.log"
    grep -Fq "Interactive terminal unavailable; skipping automatic NVIDIA driver installation" "$out" &&
        ! grep -Fq "nvidia-open-dkms" "$cmds" 2>/dev/null
}
assert "03-gpu.sh requires interactive confirmation before installing new NVIDIA driver" scenario_non_tty

# Scenarios H & I: Interactive TTY decline and accept
if command -v script >/dev/null 2>&1; then
    run_gpu_module_scenario "tty-decline" "$ampere_line" "linux linux-zen" "$std_avail" 0 "n"
    scenario_tty_decline() {
        local out="$tmp_dir/sc-tty-decline/output.log"
        local cmds="$tmp_dir/sc-tty-decline/commands.log"
        grep -Fq "Proceed with NVIDIA driver installation (nvidia-open-dkms)?" "$out" &&
            grep -Fq "Skipping NVIDIA driver installation (not confirmed)." "$out" &&
            ! grep -Fq "nvidia-open-dkms" "$cmds" 2>/dev/null &&
            ! grep -Fq "archkde-play-nvidia.conf" "$cmds" 2>/dev/null
    }
    assert "03-gpu.sh skips NVIDIA driver and modprobe config when user declines confirmation" scenario_tty_decline

    run_gpu_module_scenario "tty-accept" "$ampere_line" "linux linux-zen" "$std_avail" 0 "y"
    scenario_tty_accept() {
        local cmds="$tmp_dir/sc-tty-accept/commands.log"
        grep -Fq "dkms" "$cmds" &&
            grep -Fq "linux-headers" "$cmds" &&
            grep -Fq "linux-zen-headers" "$cmds" &&
            grep -Fq "nvidia-open-dkms" "$cmds" &&
            grep -Fq "nvidia-utils" "$cmds" &&
            grep -Fq "lib32-nvidia-utils" "$cmds"
    }
    assert "03-gpu.sh installs validated DKMS driver and headers when user confirms" scenario_tty_accept
fi

# Create a fake installed kernel: name, version, and "module" to add nvidia.ko.
add_kernel_dir() {
    local dir="$tmp_dir/sc-$1/modules/$3"
    mkdir -p -- "$dir/updates/dkms"
    printf '%s\n' "$2" >"$dir/pkgbase"
    [[ "${4:-}" != module ]] || : >"$dir/updates/dkms/nvidia.ko.zst"
}

# Scenario J: nvidia-580xx-dkms provides "nvidia" but must not be mistaken for it
MOCK_PROVIDES="nvidia=nvidia-580xx-dkms nvidia-utils=nvidia-580xx-utils" \
    run_gpu_module_scenario "provides-580xx" "$pascal_line" \
    "linux dkms linux-headers nvidia-580xx-dkms nvidia-580xx-utils" "$std_avail" 0
scenario_provides_580xx() {
    local out="$tmp_dir/sc-provides-580xx/output.log"
    local cmds="$tmp_dir/sc-provides-580xx/commands.log"
    grep -Fq "Existing driver:  nvidia-580xx-dkms" "$out" &&
        ! grep -Eq "nvidia-utils|nvidia-settings" "$cmds"
}
assert "03-gpu.sh identifies nvidia-580xx-dkms even though it provides nvidia" scenario_provides_580xx

# Scenario K: a prebuilt open driver plus linux-zen proposes the DKMS package
run_gpu_module_scenario "switch-dkms" "$ampere_line" "linux linux-zen nvidia-open nvidia-utils" "$std_avail" 1
scenario_switch_dkms() {
    local out="$tmp_dir/sc-switch-dkms/output.log"
    grep -Fq "Selected driver:  nvidia-open-dkms" "$out" &&
        grep -Fq "nvidia-open does not cover every installed kernel (linux linux-zen)" "$out" &&
        grep -Fq "would ask for confirmation" "$out"
}
assert "03-gpu.sh offers DKMS when nvidia-open does not cover linux-zen" scenario_switch_dkms

# Scenario L: DKMS build failures and missing modules are reported
dkms_installed="linux linux-zen linux-headers linux-zen-headers dkms nvidia-open-dkms nvidia-utils nvidia-settings lib32-nvidia-utils"
add_kernel_dir dkms-failed linux 1.0-arch module
add_kernel_dir dkms-failed linux-zen 1.0-zen
run_gpu_module_scenario "dkms-failed" "$ampere_line" "$dkms_installed" "$std_avail" 0
scenario_dkms_failed() {
    local out="$tmp_dir/sc-dkms-failed/output.log"
    grep -Fq "No NVIDIA module was found for kernel: linux-zen 1.0-zen" "$out" &&
        ! grep -Fq "found for kernel: linux 1.0-arch" "$out" &&
        grep -Fq "The NVIDIA driver is not ready" "$out" &&
        ! grep -Fq "GPU setup finished" "$out"
}
assert "03-gpu.sh fails when a DKMS module was not built" scenario_dkms_failed

add_kernel_dir dkms-ok linux 1.0-arch module
add_kernel_dir dkms-ok linux-zen 1.0-zen module
run_gpu_module_scenario "dkms-ok" "$ampere_line" "$dkms_installed" "$std_avail" 0
assert "03-gpu.sh succeeds when every kernel has a module" \
    grep -Fq "GPU setup finished" "$tmp_dir/sc-dkms-ok/output.log"

# Scenario M: headers newer than the installed kernel block a DKMS install
MOCK_REPO_VERSION=2.0-1 run_gpu_module_scenario "header-mismatch" "$ampere_line" "linux linux-zen" "$std_avail" 0
scenario_header_mismatch() {
    local out="$tmp_dir/sc-header-mismatch/output.log"
    grep -Fq "Action:           blocked_headers" "$out" &&
        grep -Fq "version mismatch: linux linux-zen" "$out" &&
        ! grep -Fq "nvidia-open-dkms" "$tmp_dir/sc-header-mismatch/commands.log"
}
assert "03-gpu.sh blocks DKMS when headers do not match the kernel version" scenario_header_mismatch

# Upgrade guard for GPUs that current official packages no longer support
upgrade_guard() (
    local installed="$1"
    local gpu="$2"
    # shellcheck disable=SC2329  # called by the function under test
    pacman() { [[ "$1" == -Q && "$2" == "$installed" ]] && printf '%s 580-1\n' "$2"; }
    # shellcheck disable=SC2329
    detect_system_gpu_info() { printf '%s\n' "$gpu"; }
    confirm_legacy_nvidia_upgrade </dev/null >/dev/null
)
assert_failure() {
    local description="$1"
    shift
    if "$@"; then assert "$description" false; else assert "$description" true; fi
}
assert_failure "full upgrade needs confirmation for Pascal with the nvidia package" upgrade_guard nvidia "$pascal_line"
assert "full upgrade is not blocked for Pascal with nvidia-580xx-dkms" upgrade_guard nvidia-580xx-dkms "$pascal_line"
assert "full upgrade is not blocked for Turing and newer GPUs" upgrade_guard nvidia "$ampere_line"

printf '\n%d NVIDIA tests, %d failures\n' "$tests_run" "$tests_failed"
((tests_failed == 0))
