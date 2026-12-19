#!/usr/bin/env bash
# Upgrade the system-wide Nix (multi-user install from the official installer)
# and restart nix-daemon so the new version is actually used.
#
# Usage: scripts/upgrade-nix.sh [--dry-run]
#   Re-executes itself with sudo when not run as root.
set -euo pipefail

PROFILE=/nix/var/nix/profiles/default
NIX="$PROFILE/bin/nix"
DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

log() { printf '[upgrade-nix] %s\n' "$*"; }

if [[ $EUID -ne 0 ]]; then
  # -H: use root's HOME so nix doesn't write root-owned cache files into
  # the invoking user's home (macOS sudo keeps HOME by default).
  exec sudo -H -- "$0" "$@"
fi

if [[ ! -x "$NIX" ]]; then
  log "error: $NIX not found; this script expects a multi-user Nix install" >&2
  exit 1
fi

if command -v determinate-nixd >/dev/null 2>&1; then
  log "error: Determinate Nix detected; use 'determinate-nixd upgrade' instead" >&2
  exit 1
fi

before=$("$NIX" --version)
log "current: $before"

if [[ $DRY_RUN -eq 1 ]]; then
  "$NIX" upgrade-nix --profile "$PROFILE" --dry-run
  exit 0
fi

# --profile is required: without it, upgrade-nix may update root's own
# profile instead of the default profile used by the daemon.
"$NIX" upgrade-nix --profile "$PROFILE"

after=$("$NIX" --version)
if [[ "$before" == "$after" ]]; then
  log "already up to date ($after)"
else
  log "upgraded: $before -> $after"
fi

case "$(uname -s)" in
  Linux)
    # Point the units at the profile path (not a fixed store path) so they
    # follow future upgrades. No-op if already linked this way.
    for unit in nix-daemon.service nix-daemon.socket; do
      src="$PROFILE/lib/systemd/system/$unit"
      dst="/etc/systemd/system/$unit"
      if [[ -e "$src" && "$(readlink "$dst" 2>/dev/null)" != "$src" ]]; then
        log "relinking $dst -> $src"
        ln -sf "$src" "$dst"
      fi
    done
    systemctl daemon-reload
    # Stop the service first; restarting both at once makes the socket
    # fail with "Socket service nix-daemon.service already active".
    systemctl stop nix-daemon.service
    systemctl restart nix-daemon.socket
    systemctl is-active --quiet nix-daemon.socket
    ;;
  Darwin)
    launchctl kickstart -k system/org.nixos.nix-daemon
    ;;
  *)
    log "warning: unknown OS; restart nix-daemon manually" >&2
    ;;
esac

# launchd has no socket activation, so the daemon may need a moment to
# come back after kickstart.
daemon_version=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  daemon_version=$("$NIX" store info --store daemon 2>/dev/null | sed -n 's/^Version: //p' || true)
  [[ -n "$daemon_version" ]] && break
  sleep 1
done
log "daemon: ${daemon_version:-unknown}"
if [[ "$after" != *"$daemon_version"* || -z "$daemon_version" ]]; then
  log "error: daemon version does not match CLI ($after)" >&2
  exit 1
fi
log "done"
