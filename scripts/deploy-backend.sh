#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/deploy-backend.sh [<ssh destination>]

Tests the committed backend and installs it on a Linux server with systemd and Node 22.18 or later.
The first run also creates the user, the settings in /etc/lined-backend and the service. The user
of the SSH connection needs sudo without a password.

Environment:
  LINED_BACKEND_HOST  the SSH destination, unless given as the argument
USAGE
}

case ${1-} in
  -h|--help) usage; exit 0 ;;
  -*) usage >&2; exit 2 ;;
esac
host=${1:-${LINED_BACKEND_HOST:-}}
[[ -n $host ]] || { usage >&2; exit 2; }

cd "$(dirname "$0")/.."
if [[ -n $(git status --porcelain -- backend) ]]; then
  echo "Commit the changes in backend/ first." >&2
  exit 1
fi

build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
git archive HEAD:backend | tar -x -C "$build"
(
  cd "$build"
  npm ci --ignore-scripts --silent
  npm run --silent check
  npm run --silent test
  npm prune --omit=dev --ignore-scripts --silent
  rm -rf tests
)

release="$(date -u +%Y%m%dT%H%M%SZ)-$(git rev-parse --short=12 HEAD)"
COPYFILE_DISABLE=1 tar -cz --no-xattrs -C "$build" . | ssh -T "$host" "
  set -eu
  sudo -n install -d -m 755 /opt/lined-backend/releases/$release
  sudo -n tar -xz --no-same-owner -C /opt/lined-backend/releases/$release
  sudo -n chmod -R a+rX /opt/lined-backend/releases/$release
  sudo -n /opt/lined-backend/releases/$release/deploy/install.sh
"
