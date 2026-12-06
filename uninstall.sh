#!/usr/bin/env bash
set -euo pipefail

REMOVE_PACKAGES=false
REMOVE_SYSTEM_SOCKET=false
DRY_RUN=false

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

info() { printf '%s[INFO]%s %s\n' "$C_BLUE"   "$C_RESET" "$*"; }
ok()   { printf '%s[OK]%s   %s\n' "$C_GREEN"  "$C_RESET" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err()  { printf '%s[ERR]%s  %s\n' "$C_RED"    "$C_RESET" "$*" >&2; }

usage() {
    cat <<'EOF'
Usage: ./uninstall.sh [OPTIONS]

Revert configuration created by podman-dockerer.
By default, removes user environment drop-ins, disables user podman.socket,
and removes ~/.local/bin/docker if it symlinks to podman. System packages
(podman, podman-docker, podman-compose) are kept unless --remove-packages is set.

Options:
  --remove-packages   Also remove podman-docker, podman-compose, and /etc/containers/nodocker (keeps podman)
  --system-socket     Also disable system-wide podman.socket
  --dry-run           Print actions without modifying the system
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --remove-packages) REMOVE_PACKAGES=true ;;
        --system-socket)   REMOVE_SYSTEM_SOCKET=true ;;
        --dry-run)         DRY_RUN=true ;;
        -h|--help)         usage; exit 0 ;;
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

if [[ "$(id -u)" -eq 0 ]]; then
    err "Do not run ./uninstall.sh directly as root."
    exit 1
fi

printf '%s==> podman-dockerer uninstall%s\n' "$C_BOLD" "$C_RESET"

# 1. Remove environment drop-ins
for f in \
    "${HOME}/.bashrc.d/50-podman-docker.sh" \
    "${HOME}/.config/environment.d/50-podman-docker.conf" \
    "${HOME}/.config/fish/conf.d/50-podman-docker.fish"; do
    if [[ -f "$f" ]]; then
        run rm -f "$f"
        ok "Removed $f"
    fi
done

run systemctl --user unset-environment DOCKER_HOST || true

# 2. Remove user-level shim symlink if it points to podman
SHIM_PATH="${HOME}/.local/bin/docker"
if [[ -L "$SHIM_PATH" ]]; then
    TARGET="$(readlink -f "$SHIM_PATH" || true)"
    if [[ "$TARGET" == *podman ]]; then
        run rm -f "$SHIM_PATH"
        ok "Removed user shim ${SHIM_PATH}"
    else
        warn "Leaving ${SHIM_PATH} untouched (points to ${TARGET})"
    fi
fi

# 3. Disable user podman.socket
if systemctl --user is-enabled --quiet podman.socket 2>/dev/null || systemctl --user is-active --quiet podman.socket 2>/dev/null; then
    info "Disabling user podman.socket..."
    run systemctl --user disable --now podman.socket
    ok "Disabled user podman.socket"
fi

# 4. Optional system-wide socket
if $REMOVE_SYSTEM_SOCKET; then
    info "Disabling system-wide podman.socket..."
    run sudo systemctl disable --now podman.socket || true
    ok "Disabled system-wide podman.socket"
fi

# 5. Optional system packages & nodocker
if $REMOVE_PACKAGES; then
    TO_REMOVE=()
    for pkg in podman-docker podman-compose; do
        if rpm -q "$pkg" >/dev/null 2>&1; then
            TO_REMOVE+=("$pkg")
        fi
    done
    if [[ ${#TO_REMOVE[@]} -gt 0 ]]; then
        info "Removing packages via dnf: ${TO_REMOVE[*]}"
        run sudo dnf remove -y "${TO_REMOVE[@]}"
        ok "Removed: ${TO_REMOVE[*]}"
    fi
    if [[ -f /etc/containers/nodocker ]]; then
        run sudo rm -f /etc/containers/nodocker
        ok "Removed /etc/containers/nodocker"
    fi
fi

printf '\n%sUninstall complete.%s Open a new shell to clear DOCKER_HOST.\n' "$C_GREEN$C_BOLD" "$C_RESET"
