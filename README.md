# podman-dockerer

Idempotent, one-command setup to make **Podman** work as a drop-in **Docker** replacement on a fresh **Fedora Linux** installation.

## What it does

1. Installs `podman`, `podman-docker` (official `docker` CLI shim + man pages), and `podman-compose` via `dnf`.
2. Creates `/etc/containers/nodocker` to silence the *"Emulate Docker CLI using podman"* message on every command.
3. Enables and starts the rootless Docker-compatible API socket (`systemctl --user enable --now podman.socket`).
4. Exports `DOCKER_HOST="unix:///run/user/<uid>/podman/podman.sock"` for:
   - Bash shells (`~/.bashrc.d/50-podman-docker.sh`)
   - Systemd user sessions & GUI apps / IDEs (`~/.config/environment.d/50-podman-docker.conf` + live `systemctl --user set-environment`)
   - Fish shells (`~/.config/fish/conf.d/50-podman-docker.fish`, if Fish is configured)
5. Verifies the CLI shim and Docker Engine API socket.

## Quick start (fresh Fedora)

```bash
git clone https://github.com/perkelelabs/podman-dockerer.git
cd podman-dockerer
./install.sh
```

Run `./install.sh` as your **normal user** (not `sudo ./install.sh`) - it invokes `sudo` only for system-level steps.

## Options

| Flag | Description |
| --- | --- |
| `--no-compose` | Skip installing `podman-compose` |
| `--system-socket` | Also enable rootful `podman.socket` for tools that hardcode `/var/run/docker.sock` |
| `--no-sudo` | User-only mode: skip `dnf` & `/etc`, create `~/.local/bin/docker -> /usr/bin/podman` symlink instead |
| `--keep-notice` | Keep the *"Emulate Docker CLI using podman"* CLI message |
| `--linger` | Enable `loginctl enable-linger` so rootless containers survive logout |
| `--dry-run` | Show what would be done without changing anything |
| `--force` | Proceed even if OS is not detected as Fedora |

### Examples

```bash
# Preview changes without modifying anything
./install.sh --dry-run

# Also enable /var/run/docker.sock (rootful socket)
./install.sh --system-socket

# No sudo / user-only setup (requires podman already installed)
./install.sh --no-sudo
```

## Verify

```bash
./verify.sh
```

Quick container smoke test after opening a new shell:

```bash
docker run --rm docker.io/library/hello-world
```

## Uninstall

Revert user config and disable rootless `podman.socket`:

```bash
./uninstall.sh
```

Also remove `podman-docker`, `podman-compose`, and `/etc/containers/nodocker` (keeps `podman` itself):

```bash
./uninstall.sh --remove-packages
```
