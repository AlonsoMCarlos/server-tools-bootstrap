#!/usr/bin/env bash
# server-tools-bootstrap — Install essential CLI tools on fresh Linux servers
# https://github.com/titere/server-tools-bootstrap
# License: MIT

set -euo pipefail

VERSION="1.0.0"
VERBOSE=0
INTERACTIVE=0
NO_EGET=0
START_TIME=$(date +%s)

# Counters
INSTALLED_REPO=0
INSTALLED_EGET=0
FAILED=0
SKIPPED=0

# Arrays for tracking
declare -a FAILED_PACKAGES=()
declare -a EGET_PENDING=()
declare -a INSTALLED_LIST=()

# ─── Logging ────────────────────────────────────────────────────────────────

log_info()    { echo -e "\033[34m[INFO]\033[0m $*"; }
log_warn()    { echo -e "\033[33m[WARN]\033[0m $*" >&2; }
log_error()   { echo -e "\033[31m[ERROR]\033[0m $*" >&2; }
log_success() { echo -e "\033[32m[OK]\033[0m $*"; }
log_verbose() { [[ "$VERBOSE" -eq 1 ]] && echo -e "\033[90m[DEBUG]\033[0m $*"; return 0; }

# ─── Usage ───────────────────────────────────────────────────────────────────

usage() {
    cat <<EOF
server-tools-bootstrap v${VERSION}

Usage: sudo bash install.sh [OPTIONS]

Install essential CLI tools on a fresh Linux server.

Options:
  -i, --interactive   Interactive mode (choose categories to install)
  --verbose           Show detailed output in unattended mode
  --no-eget           Disable eget fallback (only use distro repos)
  -h, --help          Show this help message
  -v, --version       Show version

Exit codes:
  0  Success
  1  Invalid arguments
  2  Not running as root
  3  Unsupported distribution
  4  Package manager failure on essential packages
EOF
}

# ─── Root check ──────────────────────────────────────────────────────────────

check_root() {
    if [[ "$EUID" -ne 0 ]]; then
        log_error "This script must be run as root (EUID=0)."
        log_error "Run: sudo bash install.sh"
        exit 2
    fi
}

# ─── Distro detection ───────────────────────────────────────────────────────

detect_distro() {
    if [[ ! -f /etc/os-release ]]; then
        log_error "Cannot detect distribution: /etc/os-release not found."
        exit 3
    fi

    # shellcheck source=/dev/null
    source /etc/os-release

    DISTRO_NAME="${NAME:-unknown}"
    DISTRO_VERSION="${VERSION_ID:-unknown}"
    DISTRO_ID="${ID:-unknown}"
    DISTRO_ID_LIKE="${ID_LIKE:-}"

    case "$DISTRO_ID" in
        debian|ubuntu|linuxmint|pop)
            DISTRO_FAMILY="debian"
            ;;
        fedora|centos|rhel|rocky|almalinux|ol)
            DISTRO_FAMILY="rhel"
            ;;
        *)
            # Check ID_LIKE as fallback
            if [[ "$DISTRO_ID_LIKE" == *"debian"* || "$DISTRO_ID_LIKE" == *"ubuntu"* ]]; then
                DISTRO_FAMILY="debian"
            elif [[ "$DISTRO_ID_LIKE" == *"rhel"* || "$DISTRO_ID_LIKE" == *"fedora"* || "$DISTRO_ID_LIKE" == *"centos"* ]]; then
                DISTRO_FAMILY="rhel"
            else
                log_error "Unsupported distribution: $DISTRO_NAME ($DISTRO_ID)"
                log_error "Supported: Debian, Ubuntu, Fedora, CentOS, Rocky, AlmaLinux, RHEL"
                exit 3
            fi
            ;;
    esac

    # Detect package manager for RHEL family
    if [[ "$DISTRO_FAMILY" == "rhel" ]]; then
        if command -v dnf &>/dev/null; then
            PKG_MGR="dnf"
        elif command -v yum &>/dev/null; then
            PKG_MGR="yum"
        else
            log_error "Neither dnf nor yum found on this RHEL-based system."
            exit 3
        fi
    else
        PKG_MGR="apt-get"
    fi

    log_info "Detected: $DISTRO_NAME $DISTRO_VERSION ($DISTRO_FAMILY, $PKG_MGR)"
}

# ─── Architecture detection ─────────────────────────────────────────────────

detect_arch() {
    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64)  ARCH_EGET="amd64" ;;
        aarch64) ARCH_EGET="arm64" ;;
        armv7l)  ARCH_EGET="armv7" ;;
        *)
            log_warn "Architecture '$ARCH' may not be supported by eget."
            ARCH_EGET="$ARCH"
            ;;
    esac
    log_verbose "Architecture: $ARCH ($ARCH_EGET)"
}

# ─── EPEL for RHEL ──────────────────────────────────────────────────────────

ensure_epel() {
    if [[ "$DISTRO_FAMILY" != "rhel" ]]; then
        return 0
    fi

    # Fedora doesn't need EPEL
    if [[ "$DISTRO_ID" == "fedora" ]]; then
        return 0
    fi

    if rpm -q epel-release &>/dev/null; then
        log_verbose "EPEL already installed."
        return 0
    fi

    log_info "Installing EPEL repository..."
    if $PKG_MGR install -y epel-release &>/dev/null; then
        log_success "EPEL repository installed."
    else
        log_warn "Could not install EPEL. Some packages may not be available."
    fi
}

# ─── Package selection ───────────────────────────────────────────────────────

select_packages() {
    # --- Essentials ---
    if [[ "$DISTRO_FAMILY" == "debian" ]]; then
        ESSENTIALS=(curl wget git vim nano htop tmux screen unzip tar jq tree rsync net-tools dnsutils openssh-client openssh-server)
    else
        ESSENTIALS=(curl wget git vim-enhanced nano htop tmux screen unzip tar jq tree rsync net-tools bind-utils openssh-clients openssh-server)
    fi

    # --- Modern tools ---
    if [[ "$DISTRO_FAMILY" == "debian" ]]; then
        MODERNAS_PKG=(bat eza ripgrep fd-find du-dust duf btop git-delta fzf)
    else
        MODERNAS_PKG=(bat eza ripgrep fd-find dust duf btop git-delta fzf)
    fi

    # Eget fallback map: package -> "github_repo:binary_name:asset_filters"
    # Asset filters use | as separator for multiple --asset flags
    declare -gA EGET_MAP=(
        [bat]="sharkdp/bat:bat:musl|tar.gz"
        [eza]="eza-community/eza:eza:gnu|tar.gz"
        [ripgrep]="BurntSushi/ripgrep:rg:musl|tar.gz"
        [fd-find]="sharkdp/fd:fd:musl|tar.gz"
        [du-dust]="bootandy/dust:dust:musl|tar.gz"
        [dust]="bootandy/dust:dust:musl|tar.gz"
        [duf]="muesli/duf:duf:linux|tar.gz"
        [btop]="aristocratos/btop:btop:musl|tbz"
        [git-delta]="dandavison/delta:delta:musl|tar.gz"
        [fzf]="junegunn/fzf:fzf:linux|tar.gz"
    )

    # --- Diagnostics ---
    if [[ "$DISTRO_FAMILY" == "debian" ]]; then
        DIAGNOSTICS=(ncdu lsof strace mtr-tiny tcpdump iotop iftop)
    else
        DIAGNOSTICS=(ncdu lsof strace mtr tcpdump iotop iftop)
    fi

    # --- Productivity ---
    if [[ "$DISTRO_FAMILY" == "debian" ]]; then
        PRODUCTIVITY_PKG=(tldr)
    else
        PRODUCTIVITY_PKG=(tealdeer)
    fi

    declare -gA PRODUCTIVITY_EGET_MAP=(
        [tldr]="dbrgn/tealdeer:tldr:linux|musl"
        [tealdeer]="dbrgn/tealdeer:tldr:linux|musl"
    )

    # --- Interactive mode ---
    if [[ "$INTERACTIVE" -eq 1 ]]; then
        if [[ ! -t 0 ]]; then
            log_warn "Interactive mode requested but stdin is not a TTY. Falling back to unattended mode."
            INTERACTIVE=0
            return 0
        fi

        local answer
        echo ""
        read -r -p "Install essential tools? (curl, wget, git, vim, ...) [Y/n] " answer
        if [[ "${answer,,}" == "n" ]]; then
            ESSENTIALS=()
            log_info "Skipping essentials."
        fi

        read -r -p "Install modern tools? (bat, eza, ripgrep, fd, ...) [Y/n] " answer
        if [[ "${answer,,}" == "n" ]]; then
            MODERNAS_PKG=()
            log_info "Skipping modern tools."
        fi

        read -r -p "Install diagnostic tools? (lsof, strace, mtr, ...) [Y/n] " answer
        if [[ "${answer,,}" == "n" ]]; then
            DIAGNOSTICS=()
            log_info "Skipping diagnostics."
        fi

        read -r -p "Install productivity tools? (tldr) [Y/n] " answer
        if [[ "${answer,,}" == "n" ]]; then
            PRODUCTIVITY_PKG=()
            log_info "Skipping productivity tools."
        fi
        echo ""
    fi
}

# ─── Package cache ───────────────────────────────────────────────────────────

update_package_cache() {
    log_info "Updating package cache..."
    if [[ "$DISTRO_FAMILY" == "debian" ]]; then
        if apt-get update -qq &>/dev/null; then
            log_success "Package cache updated."
        else
            log_error "Failed to update apt cache."
            exit 4
        fi
    else
        if $PKG_MGR makecache -q &>/dev/null; then
            log_success "Package cache updated."
        else
            log_warn "Package cache update had warnings (continuing)."
        fi
    fi
}

# ─── Binary name mapping ────────────────────────────────────────────────────

get_binary_name() {
    local pkg="$1"
    case "$pkg" in
        net-tools)        echo "ifconfig" ;;
        dnsutils)         echo "dig" ;;
        bind-utils)       echo "dig" ;;
        openssh-client)   echo "ssh" ;;
        openssh-clients)  echo "ssh" ;;
        openssh-server)   echo "sshd" ;;
        vim-enhanced)     echo "vim" ;;
        mtr-tiny)         echo "mtr" ;;
        fd-find)
            if [[ "$DISTRO_FAMILY" == "debian" ]]; then
                echo "fdfind"
            else
                echo "fd"
            fi
            ;;
        du-dust|dust)     echo "dust" ;;
        git-delta)        echo "delta" ;;
        bat)
            if [[ "$DISTRO_FAMILY" == "debian" ]]; then
                echo "batcat"
            else
                echo "bat"
            fi
            ;;
        ripgrep)          echo "rg" ;;
        tealdeer|tldr)    echo "tldr" ;;
        *)                echo "$pkg" ;;
    esac
}

# ─── Install repo packages ──────────────────────────────────────────────────

install_pkg() {
    local pkg="$1"
    log_verbose "Installing $pkg..."
    if [[ "$DISTRO_FAMILY" == "debian" ]]; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$pkg" &>/dev/null
    else
        $PKG_MGR install -y -q "$pkg" &>/dev/null
    fi
}

install_repo_packages() {
    # Phase 1a: Essentials in bulk
    if [[ ${#ESSENTIALS[@]} -gt 0 ]]; then
        log_info "Installing essential tools (${#ESSENTIALS[@]} packages)..."
        if [[ "$DISTRO_FAMILY" == "debian" ]]; then
            if DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${ESSENTIALS[@]}" &>/dev/null; then
                for pkg in "${ESSENTIALS[@]}"; do
                    INSTALLED_LIST+=("$pkg")
                    ((INSTALLED_REPO++)) || true
                done
                log_success "Essential tools installed."
            else
                log_error "Bulk install of essentials failed. Trying individually..."
                for pkg in "${ESSENTIALS[@]}"; do
                    if install_pkg "$pkg"; then
                        INSTALLED_LIST+=("$pkg")
                        ((INSTALLED_REPO++)) || true
                        log_verbose "Installed: $pkg"
                    else
                        local bin
                        bin=$(get_binary_name "$pkg")
                        if command -v "$bin" &>/dev/null; then
                            log_verbose "Already available: $bin (skipping $pkg)"
                            ((SKIPPED++)) || true
                        else
                            FAILED_PACKAGES+=("$pkg")
                            ((FAILED++)) || true
                            log_warn "Failed to install: $pkg"
                        fi
                    fi
                done
                # If core packages failed, exit
                if ! command -v curl &>/dev/null || ! command -v git &>/dev/null; then
                    log_error "Critical essential packages failed to install."
                    exit 4
                fi
            fi
        else
            if $PKG_MGR install -y -q "${ESSENTIALS[@]}" &>/dev/null; then
                for pkg in "${ESSENTIALS[@]}"; do
                    INSTALLED_LIST+=("$pkg")
                    ((INSTALLED_REPO++)) || true
                done
                log_success "Essential tools installed."
            else
                log_error "Bulk install of essentials failed. Trying individually..."
                for pkg in "${ESSENTIALS[@]}"; do
                    if install_pkg "$pkg"; then
                        INSTALLED_LIST+=("$pkg")
                        ((INSTALLED_REPO++)) || true
                        log_verbose "Installed: $pkg"
                    else
                        local bin
                        bin=$(get_binary_name "$pkg")
                        if command -v "$bin" &>/dev/null; then
                            log_verbose "Already available: $bin (skipping $pkg)"
                            ((SKIPPED++)) || true
                        else
                            FAILED_PACKAGES+=("$pkg")
                            ((FAILED++)) || true
                            log_warn "Failed to install: $pkg"
                        fi
                    fi
                done
                if ! command -v curl &>/dev/null || ! command -v git &>/dev/null; then
                    log_error "Critical essential packages failed to install."
                    exit 4
                fi
            fi
        fi
    fi

    # Phase 1b: Diagnostics in bulk
    if [[ ${#DIAGNOSTICS[@]} -gt 0 ]]; then
        log_info "Installing diagnostic tools (${#DIAGNOSTICS[@]} packages)..."
        if [[ "$DISTRO_FAMILY" == "debian" ]]; then
            if DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${DIAGNOSTICS[@]}" &>/dev/null; then
                for pkg in "${DIAGNOSTICS[@]}"; do
                    INSTALLED_LIST+=("$pkg")
                    ((INSTALLED_REPO++)) || true
                done
                log_success "Diagnostic tools installed."
            else
                log_warn "Bulk install of diagnostics failed. Trying individually..."
                for pkg in "${DIAGNOSTICS[@]}"; do
                    if install_pkg "$pkg"; then
                        INSTALLED_LIST+=("$pkg")
                        ((INSTALLED_REPO++)) || true
                    else
                        local bin
                        bin=$(get_binary_name "$pkg")
                        if command -v "$bin" &>/dev/null; then
                            log_verbose "Already available: $bin (skipping $pkg)"
                            ((SKIPPED++)) || true
                        else
                            FAILED_PACKAGES+=("$pkg")
                            ((FAILED++)) || true
                            log_warn "Failed to install: $pkg"
                        fi
                    fi
                done
            fi
        else
            if $PKG_MGR install -y -q "${DIAGNOSTICS[@]}" &>/dev/null; then
                for pkg in "${DIAGNOSTICS[@]}"; do
                    INSTALLED_LIST+=("$pkg")
                    ((INSTALLED_REPO++)) || true
                done
                log_success "Diagnostic tools installed."
            else
                log_warn "Bulk install of diagnostics failed. Trying individually..."
                for pkg in "${DIAGNOSTICS[@]}"; do
                    if install_pkg "$pkg"; then
                        INSTALLED_LIST+=("$pkg")
                        ((INSTALLED_REPO++)) || true
                    else
                        local bin
                        bin=$(get_binary_name "$pkg")
                        if command -v "$bin" &>/dev/null; then
                            log_verbose "Already available: $bin (skipping $pkg)"
                            ((SKIPPED++)) || true
                        else
                            FAILED_PACKAGES+=("$pkg")
                            ((FAILED++)) || true
                            log_warn "Failed to install: $pkg"
                        fi
                    fi
                done
            fi
        fi
    fi

    # Phase 1c: Modern tools one by one (track failures for eget)
    if [[ ${#MODERNAS_PKG[@]} -gt 0 ]]; then
        log_info "Installing modern tools from repos..."
        for pkg in "${MODERNAS_PKG[@]}"; do
            if install_pkg "$pkg" 2>/dev/null; then
                INSTALLED_LIST+=("$pkg")
                ((INSTALLED_REPO++)) || true
                log_verbose "Installed from repo: $pkg"
            else
                local binary_name
                binary_name=$(get_binary_name "$pkg")
                if command -v "$binary_name" &>/dev/null; then
                    log_verbose "Already available: $binary_name (skipping $pkg)"
                    ((SKIPPED++)) || true
                elif [[ -n "${EGET_MAP[$pkg]:-}" ]]; then
                    EGET_PENDING+=("$pkg")
                    log_verbose "Not in repos, queued for eget: $pkg"
                else
                    FAILED_PACKAGES+=("$pkg")
                    ((FAILED++)) || true
                    log_warn "Failed to install: $pkg (no eget fallback)"
                fi
            fi
        done
    fi

    # Phase 1d: Productivity tools one by one
    if [[ ${#PRODUCTIVITY_PKG[@]} -gt 0 ]]; then
        log_info "Installing productivity tools from repos..."
        for pkg in "${PRODUCTIVITY_PKG[@]}"; do
            if install_pkg "$pkg" 2>/dev/null; then
                INSTALLED_LIST+=("$pkg")
                ((INSTALLED_REPO++)) || true
                log_verbose "Installed from repo: $pkg"
            else
                local binary_name
                binary_name=$(get_binary_name "$pkg")
                if command -v "$binary_name" &>/dev/null; then
                    log_verbose "Already available: $binary_name (skipping $pkg)"
                    ((SKIPPED++)) || true
                elif [[ -n "${PRODUCTIVITY_EGET_MAP[$pkg]:-}" ]]; then
                    EGET_PENDING+=("$pkg")
                    log_verbose "Not in repos, queued for eget: $pkg"
                else
                    FAILED_PACKAGES+=("$pkg")
                    ((FAILED++)) || true
                    log_warn "Failed to install: $pkg (no eget fallback)"
                fi
            fi
        done
    fi
}

# ─── eget installation ──────────────────────────────────────────────────────

install_eget() {
    if command -v eget &>/dev/null; then
        log_verbose "eget already installed."
        return 0
    fi

    log_info "Installing eget..."

    local tmpdir
    tmpdir=$(mktemp -d)
    if (cd "$tmpdir" && curl -fsSL "https://zyedidia.github.io/eget.sh" | sh) &>/dev/null && [[ -f "$tmpdir/eget" ]]; then
        mv "$tmpdir/eget" /usr/local/bin/eget
        chmod +x /usr/local/bin/eget
        rm -rf "$tmpdir"
        log_success "eget installed to /usr/local/bin/eget"
    else
        rm -rf "$tmpdir"
        log_error "Failed to install eget. Skipping eget-based installations."
        return 1
    fi
}

install_eget_packages() {
    if [[ "$NO_EGET" -eq 1 ]]; then
        log_info "eget fallback disabled (--no-eget). Skipping ${#EGET_PENDING[@]} tools."
        for pkg in "${EGET_PENDING[@]}"; do
            FAILED_PACKAGES+=("$pkg")
            ((FAILED++)) || true
        done
        return 0
    fi

    if [[ ${#EGET_PENDING[@]} -eq 0 ]]; then
        log_verbose "No tools pending for eget installation."
        return 0
    fi

    log_info "Installing ${#EGET_PENDING[@]} tools via eget fallback..."

    if ! install_eget; then
        for pkg in "${EGET_PENDING[@]}"; do
            FAILED_PACKAGES+=("$pkg")
            ((FAILED++)) || true
        done
        return 0
    fi

    for pkg in "${EGET_PENDING[@]}"; do
        local eget_spec=""
        local binary_name=""

        # Look up in both maps
        if [[ -n "${EGET_MAP[$pkg]:-}" ]]; then
            eget_spec="${EGET_MAP[$pkg]}"
        elif [[ -n "${PRODUCTIVITY_EGET_MAP[$pkg]:-}" ]]; then
            eget_spec="${PRODUCTIVITY_EGET_MAP[$pkg]}"
        fi

        if [[ -z "$eget_spec" ]]; then
            log_warn "No eget mapping for $pkg, skipping."
            FAILED_PACKAGES+=("$pkg")
            ((FAILED++)) || true
            continue
        fi

        # Parse spec: "github_repo:binary_name:asset_filters"
        local github_repo binary_name asset_filters
        IFS=':' read -r github_repo binary_name asset_filters <<< "$eget_spec"

        # Build eget command with asset filters
        local eget_cmd=(eget "$github_repo" --to /usr/local/bin)
        if [[ -n "$asset_filters" ]]; then
            IFS='|' read -ra filters <<< "$asset_filters"
            for filter in "${filters[@]}"; do
                eget_cmd+=(--asset "$filter")
            done
        fi

        log_verbose "eget: downloading $github_repo -> $binary_name"
        if "${eget_cmd[@]}" 2>/dev/null; then
            # If the expected binary isn't found, try to find and rename it
            if ! command -v "$binary_name" &>/dev/null; then
                local repo_name="${github_repo##*/}"
                if [[ -f "/usr/local/bin/$repo_name" ]]; then
                    mv "/usr/local/bin/$repo_name" "/usr/local/bin/$binary_name"
                    chmod +x "/usr/local/bin/$binary_name"
                    log_verbose "Renamed $repo_name -> $binary_name"
                fi
            fi
            if command -v "$binary_name" &>/dev/null; then
                INSTALLED_LIST+=("$pkg (eget)")
                ((INSTALLED_EGET++)) || true
                log_success "Installed via eget: $binary_name"
            else
                log_warn "eget downloaded $github_repo but '$binary_name' not found in PATH."
                FAILED_PACKAGES+=("$pkg")
                ((FAILED++)) || true
            fi
        else
            log_warn "eget failed to download: $github_repo"
            FAILED_PACKAGES+=("$pkg")
            ((FAILED++)) || true
        fi
    done
}

# ─── Verification ────────────────────────────────────────────────────────────

verify_install() {
    log_info "Verifying installations..."
    local verified=0
    local missing=0

    local all_packages=()
    [[ ${#ESSENTIALS[@]} -gt 0 ]] && all_packages+=("${ESSENTIALS[@]}")
    [[ ${#DIAGNOSTICS[@]} -gt 0 ]] && all_packages+=("${DIAGNOSTICS[@]}")
    [[ ${#MODERNAS_PKG[@]} -gt 0 ]] && all_packages+=("${MODERNAS_PKG[@]}")
    [[ ${#PRODUCTIVITY_PKG[@]} -gt 0 ]] && all_packages+=("${PRODUCTIVITY_PKG[@]}")

    for pkg in "${all_packages[@]}"; do
        local binary
        binary=$(get_binary_name "$pkg")
        if command -v "$binary" &>/dev/null; then
            ((verified++)) || true
            log_verbose "Verified: $binary"
        else
            ((missing++)) || true
            log_verbose "Missing: $binary (from $pkg)"
        fi
    done

    log_info "Verification: $verified available, $missing missing."
}

# ─── Summary ─────────────────────────────────────────────────────────────────

print_summary() {
    local end_time
    end_time=$(date +%s)
    local elapsed=$(( end_time - START_TIME ))
    local minutes=$(( elapsed / 60 ))
    local seconds=$(( elapsed % 60 ))

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo " server-tools-bootstrap — Summary"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo " Distro:          $DISTRO_NAME $DISTRO_VERSION"
    echo " Package manager: $PKG_MGR"
    echo " Architecture:    $ARCH"
    echo " Installed (repo): $INSTALLED_REPO"
    echo " Installed (eget): $INSTALLED_EGET"
    echo " Skipped:          $SKIPPED"
    echo " Failed:           $FAILED"
    echo " Time:             ${minutes}m ${seconds}s"

    if [[ ${#FAILED_PACKAGES[@]} -gt 0 ]]; then
        echo ""
        echo " Failed packages:"
        for pkg in "${FAILED_PACKAGES[@]}"; do
            echo "   - $pkg"
        done
    fi

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
}

# ─── Main ────────────────────────────────────────────────────────────────────

main() {
    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -i|--interactive)
                INTERACTIVE=1
                VERBOSE=1
                shift
                ;;
            --verbose)
                VERBOSE=1
                shift
                ;;
            --no-eget)
                NO_EGET=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            -v|--version)
                echo "server-tools-bootstrap v${VERSION}"
                exit 0
                ;;
            *)
                log_error "Unknown option: $1"
                usage
                exit 1
                ;;
        esac
    done

    echo ""
    echo "  server-tools-bootstrap v${VERSION}"
    echo "  Installing CLI tools for server management"
    echo ""

    check_root
    detect_distro
    detect_arch
    ensure_epel
    select_packages
    update_package_cache
    install_repo_packages
    install_eget_packages
    verify_install
    print_summary

    if [[ "$FAILED" -gt 0 ]]; then
        log_warn "Some packages could not be installed. Check the summary above."
    else
        log_success "All tools installed successfully."
    fi

    exit 0
}

main "$@"
