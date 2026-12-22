#!/usr/bin/env bash
# Installs a release of the Lined backend. Runs as root on the server; scripts/deploy-backend.sh
# calls it from the unpacked release.
set -euo pipefail

release=$(cd "$(dirname "$0")/.." && pwd)
root=/opt/lined-backend
config=/etc/lined-backend

id lined-backend >/dev/null 2>&1 || useradd --system --home-dir /var/lib/lined-backend --shell /usr/sbin/nologin lined-backend
install -d -m 755 "$config"
install -d -m 700 -o lined-backend -g lined-backend /var/lib/lined-backend
[[ -e $config/backend.env ]] || install -m 644 "$release/deploy/backend.env" "$config/backend.env"

install -m 755 "$release/deploy/lined-account" /usr/local/bin/lined-account
install -m 644 "$release/deploy/lined-backend.service" /etc/systemd/system/lined-backend.service
systemctl daemon-reload
ln -sfn "$release" "$root/next"
mv -T "$root/next" "$root/current"

if [[ ! -s $config/anthropic-api-key ]]; then
  echo "Installed, not started: put the API key into $config/anthropic-api-key and deploy again."
  exit 0
fi
systemctl enable --quiet lined-backend.service
systemctl restart lined-backend.service

port=$(sed -n 's/^LINED_PORT=//p' "$config/backend.env")
for _ in $(seq 20); do
  if curl --fail --silent --max-time 2 "http://127.0.0.1:${port:-8787}/healthz" >/dev/null; then
    # The release before this one stays, to go back to.
    find "$root/releases" -mindepth 1 -maxdepth 1 -type d ! -path "$release" -printf '%T@ %p\n' | sort -rn | tail -n +2 | cut -d' ' -f2- | xargs -r rm -rf --
    echo "The backend runs."
    exit 0
  fi
  sleep 1
done
echo "The backend does not answer. See: journalctl -u lined-backend" >&2
exit 1
