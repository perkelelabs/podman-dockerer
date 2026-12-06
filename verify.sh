#!/usr/bin/env bash
set -euo pipefail

if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_GREEN=$'\033[0;32m'
    C_YELLOW=$'\033[0;33m'
    C_RED=$'\033[0;31m'
else
    C_RESET="" C_BOLD="" C_GREEN="" C_YELLOW="" C_RED=""
fi

PASS=0
WARN=0
FAIL=0

pass() { printf '%s[PASS]%s %s\n' "$C_GREEN"  "$C_RESET" "$*"; PASS=$((PASS + 1)); }
warn() { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; WARN=$((WARN + 1)); }
fail() { printf '%s[FAIL]%s %s\n' "$C_RED"    "$C_RESET" "$*"; FAIL=$((FAIL + 1)); }

printf '%s==> podman-dockerer verification%s\n' "$C_BOLD" "$C_RESET"

# 1. podman
if command -v podman >/dev/null 2>&1; then
    pass "podman found: $(podman --version)"
else
    fail "podman is not installed"
fi

# 2. docker CLI shim
if command -v docker >/dev/null 2>&1; then
    DOCKER_PATH="$(command -v docker)"
    DOCKER_VER="$(docker --version 2>&1 || true)"
    if [[ "$DOCKER_VER" == *podman* ]]; then
        pass "docker shim active (${DOCKER_PATH}): ${DOCKER_VER}"
    else
        warn "docker found at ${DOCKER_PATH}, but output does not mention podman: ${DOCKER_VER}"
    fi
else
    fail "docker command not found in PATH"
fi

# 3. nodocker notice file
if [[ -f /etc/containers/nodocker ]]; then
    pass "/etc/containers/nodocker exists (CLI notice silenced)"
else
    warn "/etc/containers/nodocker not present (CLI may print emulation notice)"
fi

# 4. podman-compose / docker compose
if command -v podman-compose >/dev/null 2>&1; then
    pass "podman-compose found: $(podman-compose --version 2>&1 | head -n 1)"
elif command -v docker-compose >/dev/null 2>&1; then
    pass "docker-compose found: $(docker-compose --version 2>&1 | head -n 1)"
else
    warn "No compose provider found (install podman-compose if you need 'docker compose')"
fi

# 5. Rootless podman.socket
USER_SOCK="/run/user/$(id -u)/podman/podman.sock"
if systemctl --user is-active --quiet podman.socket; then
    pass "User systemd unit podman.socket is active"
else
    fail "User systemd unit podman.socket is NOT active"
fi

if [[ -S "$USER_SOCK" ]]; then
    PING_RESP="$(curl -sf --unix-socket "$USER_SOCK" http://d/_ping 2>/dev/null || true)"
    if [[ "$PING_RESP" == "OK" ]]; then
        pass "Docker API responds OK on ${USER_SOCK}"
    else
        fail "Docker API did not respond OK on ${USER_SOCK}"
    fi
else
    fail "Socket file missing: ${USER_SOCK}"
fi

# 6. DOCKER_HOST config
if [[ -f "${HOME}/.bashrc.d/50-podman-docker.sh" ]]; then
    pass "Bash environment drop-in present: ~/.bashrc.d/50-podman-docker.sh"
else
    warn "Missing ~/.bashrc.d/50-podman-docker.sh"
fi

if [[ -f "${HOME}/.config/environment.d/50-podman-docker.conf" ]]; then
    pass "Systemd environment.d drop-in present: ~/.config/environment.d/50-podman-docker.conf"
else
    warn "Missing ~/.config/environment.d/50-podman-docker.conf"
fi

if [[ "${DOCKER_HOST:-}" == "unix://${USER_SOCK}" ]]; then
    pass "DOCKER_HOST is set in current environment"
else
    warn "DOCKER_HOST is not set in current shell (will apply in new shells)"
fi

printf '\nSummary: %d passed, %d warnings, %d failed\n' "$PASS" "$WARN" "$FAIL"
if [[ "$FAIL" -gt 0 ]]; then
    exit 1
fi
