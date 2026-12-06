#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Defaults
INSTALL_COMPOSE=true
ENABLE_SYSTEM_SOCKET=false
NO_SUDO=false
KEEP_NOTICE=false
ENABLE_LINGER=false
FORCE=false
DRY_RUN=false

# Colors (disabled when not a TTY)
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_GREEN=$'\033[0;32m'
    C_YELLOW=$'\033[0;33m'
    C_RED=$'\033[0;31m'
    C_BLUE=$'\033[0;34m'
else
    C_RESET="" C_BOLD="" C_GREEN="" C_YELLOW="" C_RED="" C_BLUE=""
fi

info()  { printf '%s[INFO]%s %s\n'  "$C_BLUE"   "$C_RESET" "$*"; }
ok()    { printf '%s[OK]%s   %s\n'  "$C_GREEN"  "$C_RESET" "$*"; }
warn()  { printf '%s[WARN]%s %s\n'  "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()   { printf '%s[ERR]%s  %s\n'  "$C_RED"    "$C_RESET" "$*" >&2; }

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Set up Podman as a drop-in Docker replacement on Fedora Linux:
  - Installs podman, podman-docker, and podman-compose (unless --no-compose)
  - Silences the "Emulate Docker CLI using podman" notice (/etc/containers/nodocker)
  - Enables the rootless Podman Docker-compatible API socket (podman.socket)
  - Configures DOCKER_HOST for bash, fish (if used), and systemd user sessions (GUI/IDEs)

Options:
  --no-compose      Skip installing podman-compose
  --system-socket   Also enable system-wide rootful podman.socket (/var/run/docker.sock)
  --no-sudo         User-only install: skip dnf & /etc, create ~/.local/bin/docker symlink
  --keep-notice     Keep the "Emulate Docker CLI using podman" CLI message
  --linger          Enable systemd user lingering (keep containers running after logout)
  --force           Proceed even if OS does not appear to be Fedora
  --dry-run         Print actions without modifying the system
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-compose)    INSTALL_COMPOSE=false ;;
        --system-socket) ENABLE_SYSTEM_SOCKET=true ;;
        --no-sudo)       NO_SUDO=true ;;
        --keep-notice)   KEEP_NOTICE=true ;;
        --linger)        ENABLE_LINGER=true ;;
        --force)         FORCE=true ;;
        --dry-run)       DRY_RUN=true ;;
        -h|--help)       usage; exit 0 ;;
        *)
            err "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
    shift
done

run() {
    if $DRY_RUN; then
        printf '%s[DRY-RUN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"
    else
        "$@"
    fi
}

write_file_content() {
    local target="$1"
    local content="$2"
    if $DRY_RUN; then
        printf '%s[DRY-RUN]%s write %s\n' "$C_YELLOW" "$C_RESET" "$target"
    else
        mkdir -p "$(dirname -- "$target")"
        printf '%s\n' "$content" > "$target"
    fi
}

# 1. Sanity checks
if [[ "$(id -u)" -eq 0 ]]; then
    err "Do not run ./install.sh directly as root (or via sudo)."
    err "Run it as your normal user; it will invoke sudo only for system steps."
    exit 1
fi

if [[ -r /etc/os-release ]]; then
    # shellcheck source=/dev/null
    source /etc/os-release
else
    ID="unknown"
fi

if [[ "${ID:-unknown}" != "fedora" && "${ID_LIKE:-}" != *fedora* ]]; then
    if $FORCE; then
        warn "Non-Fedora OS detected (ID=${ID:-unknown}); continuing due to --force."
    else
        err "This script is designed for Fedora Linux (detected ID=${ID:-unknown})."
        err "Re-run with --force to continue anyway."
        exit 1
    fi
fi

if $ENABLE_SYSTEM_SOCKET && $NO_SUDO; then
    err "--system-socket cannot be combined with --no-sudo."
    exit 1
fi

IS_OSTREE=false
if [[ -f /run/ostree-booted ]]; then
    IS_OSTREE=true
fi

USER_UID="$(id -u)"
USER_SOCK="/run/user/${USER_UID}/podman/podman.sock"
DOCKER_HOST_VAL="unix://${USER_SOCK}"

printf '%s==> podman-dockerer setup%s\n' "$C_BOLD" "$C_RESET"
if $DRY_RUN; then
    warn "Dry-run mode enabled: no changes will be made."
fi

# 2. Packages / CLI shim
if $NO_SUDO; then
    info "Running in --no-sudo mode (user-only setup)."
    if ! command -v podman >/dev/null 2>&1; then
        err "podman is not installed. Install podman first or run without --no-sudo."
        exit 1
    fi
    PODMAN_BIN="$(command -v podman)"
    SHIM_PATH="${HOME}/.local/bin/docker"
    if [[ -e "$SHIM_PATH" && ! -L "$SHIM_PATH" ]]; then
        err "$SHIM_PATH already exists and is not a symlink. Refusing to overwrite."
        exit 1
    fi
    run mkdir -p "${HOME}/.local/bin"
    run ln -sfn "$PODMAN_BIN" "$SHIM_PATH"
    ok "Created user-level shim: ${SHIM_PATH} -> ${PODMAN_BIN}"
else
    if $IS_OSTREE; then
        warn "Fedora Atomic / ostree system detected."
        warn "Layer packages manually with: rpm-ostree install podman-docker"
        warn "Or re-run this script with --no-sudo for a rootless ~/.local/bin/docker shim."
        exit 1
    fi

    # Check for conflicting Docker Engine packages
    for conflict in docker-ce docker-ce-cli moby-engine; do
        if rpm -q "$conflict" >/dev/null 2>&1; then
            err "Conflicting package '$conflict' is installed. Remove it before installing podman-docker."
            exit 1
        fi
    done

    PKGS=(podman podman-docker)
    if $INSTALL_COMPOSE; then
        PKGS+=(podman-compose)
    fi

    MISSING_PKGS=()
    for pkg in "${PKGS[@]}"; do
        if ! rpm -q "$pkg" >/dev/null 2>&1; then
            MISSING_PKGS+=("$pkg")
        fi
    done

    if [[ ${#MISSING_PKGS[@]} -gt 0 ]]; then
        info "Installing packages via dnf: ${MISSING_PKGS[*]}"
        run sudo dnf install -y "${MISSING_PKGS[@]}"
        ok "Installed: ${MISSING_PKGS[*]}"
    else
        ok "All required packages already installed: ${PKGS[*]}"
    fi

    if ! $KEEP_NOTICE; then
        if [[ ! -f /etc/containers/nodocker ]]; then
            info "Silencing 'Emulate Docker CLI using podman' notice..."
            run sudo mkdir -p /etc/containers
            run sudo touch /etc/containers/nodocker
            ok "Created /etc/containers/nodocker"
        else
            ok "/etc/containers/nodocker already exists"
        fi
    fi
fi

# 3. Rootless Podman API socket
info "Enabling rootless Podman Docker-compatible API socket..."
run systemctl --user enable --now podman.socket
ok "User podman.socket enabled (${USER_SOCK})"

if $ENABLE_LINGER; then
    info "Enabling systemd lingering for user ${USER}..."
    run loginctl enable-linger "${USER}"
    ok "Lingering enabled for ${USER}"
fi

# 4. Environment configuration (DOCKER_HOST)
info "Configuring DOCKER_HOST=${DOCKER_HOST_VAL}..."

BASHRC_D_FILE="${HOME}/.bashrc.d/50-podman-docker.sh"
write_file_content "$BASHRC_D_FILE" "# Managed by podman-dockerer
if [ -z \"\${DOCKER_HOST:-}\" ]; then
    export DOCKER_HOST=\"unix://\${XDG_RUNTIME_DIR:-/run/user/\$(id -u)}/podman/podman.sock\"
fi"
ok "Wrote ${BASHRC_D_FILE}"

ENV_D_FILE="${HOME}/.config/environment.d/50-podman-docker.conf"
write_file_content "$ENV_D_FILE" "# Managed by podman-dockerer
DOCKER_HOST=${DOCKER_HOST_VAL}"
ok "Wrote ${ENV_D_FILE}"

# Apply immediately to the current systemd user session (for GUI apps launched now)
run systemctl --user set-environment "DOCKER_HOST=${DOCKER_HOST_VAL}"

if [[ -d "${HOME}/.config/fish" ]]; then
    FISH_FILE="${HOME}/.config/fish/conf.d/50-podman-docker.fish"
    write_file_content "$FISH_FILE" "# Managed by podman-dockerer
if not set -q DOCKER_HOST
    set -gx DOCKER_HOST \"unix://\$XDG_RUNTIME_DIR/podman/podman.sock\"
end"
    ok "Wrote ${FISH_FILE}"
fi

if [[ "${SHELL:-}" == */zsh ]]; then
    warn "zsh detected. Ensure your ~/.zshrc sets:"
    warn "  export DOCKER_HOST=\"unix://\${XDG_RUNTIME_DIR:-/run/user/\$(id -u)}/podman/podman.sock\""
fi

# 5. Optional system-wide socket (/var/run/docker.sock)
if $ENABLE_SYSTEM_SOCKET; then
    info "Enabling system-wide rootful podman.socket..."
    run sudo systemctl enable --now podman.socket
    if [[ -f /usr/lib/tmpfiles.d/podman-docker.conf ]]; then
        run sudo systemd-tmpfiles --create /usr/lib/tmpfiles.d/podman-docker.conf
    fi
    ok "System-wide podman.socket enabled"
fi

# 6. Verify
if ! $DRY_RUN && [[ -x "${SCRIPT_DIR}/verify.sh" ]]; then
    printf '\n'
    DOCKER_HOST="${DOCKER_HOST_VAL}" "${SCRIPT_DIR}/verify.sh"
fi

printf '\n%sDone!%s Open a new shell or run:\n' "$C_GREEN$C_BOLD" "$C_RESET"
printf '  export DOCKER_HOST="%s"\n' "$DOCKER_HOST_VAL"
