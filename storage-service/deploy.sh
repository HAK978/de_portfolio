#!/bin/bash
# Installs this folder as the running service. Run with sudo on the server; the
# "Deploy storage-service" workflow does that on every push. If the new version
# doesn't come up, the old one goes back.
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
APP=/opt/cs2-storage
ENV_FILE=/etc/cs2-storage.env
UNIT=/etc/systemd/system/cs2-storage.service

id cs2storage &>/dev/null || useradd --system --no-create-home --shell /usr/sbin/nologin cs2storage

if [ ! -f "$ENV_FILE" ]; then
  echo "Create $ENV_FILE with API_KEY=... first (see DEPLOY.md)." >&2
  exit 1
fi

# Code belongs to root, so the service can't change it. Without install
# scripts, a library can't run anything here as root either.
rm -rf "$APP.new"
mkdir "$APP.new"
cp "$SRC"/*.js "$SRC"/package.json "$SRC"/package-lock.json "$APP.new"/
(cd "$APP.new" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund)
chmod -R u=rwX,go=rX "$APP.new"

healthy() {
  # 401 without a key means the API is up, which happens after the Steam login.
  for _ in $(seq 1 45); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3456/status || true)" = 401 ] && return 0
    sleep 2
  done
  return 1
}

rm -rf "$APP.old"
[ -f "$UNIT" ] && cp "$UNIT" "$UNIT.old"
systemctl stop cs2-storage || true
[ -d "$APP" ] && mv "$APP" "$APP.old"
mv "$APP.new" "$APP"
install -m 644 "$SRC/cs2-storage.service" "$UNIT"
cat > /usr/local/sbin/cs2-storage-login <<'LOGIN'
#!/bin/bash
# Signs the storage service in to Steam again with a QR code.
systemctl stop cs2-storage
sudo -u cs2storage env STATE_DIRECTORY=/var/lib/cs2-storage node /opt/cs2-storage/login.js "$@"
result=$?
systemctl start cs2-storage
exit $result
LOGIN
chmod 755 /usr/local/sbin/cs2-storage-login
systemctl daemon-reload
systemctl enable --quiet cs2-storage
systemctl start cs2-storage

if healthy; then
  rm -rf "$APP.old" "$UNIT.old"
  echo "Deployed and healthy."
  exit 0
fi

echo "The new version did not come up. Its log:" >&2
journalctl -u cs2-storage -n 40 --no-pager >&2
if [ -f "$UNIT.old" ]; then
  systemctl stop cs2-storage || true
  if [ -d "$APP.old" ]; then rm -rf "$APP" && mv "$APP.old" "$APP"; fi
  mv "$UNIT.old" "$UNIT"
  systemctl daemon-reload
  systemctl start cs2-storage
  echo "Put the old version back." >&2
fi
exit 1
