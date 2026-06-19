#!/usr/bin/env bash
#
# Create a dedicated Debian 12 LXC on Proxmox and deploy __APP_NAME__ into it.
# Run this on the Proxmox VE host as root.
#
#   chmod +x create-lxc.sh
#   ./create-lxc.sh
#
# Override any default inline, e.g.:
#   CT_HOSTNAME=myapp STORAGE=local-zfs MEMORY_MB=1024 AUTH_PASS='my-pass' ./create-lxc.sh
#
set -euo pipefail

# ---- Settings (override via environment) -----------------------------------
APP_NAME="__APP_NAME__"                 # used for dir, systemd unit, env file, user
CTID="${CTID:-}"                        # blank = auto-pick next free VMID
CT_HOSTNAME="${CT_HOSTNAME:-__APP_NAME__}"   # container name shown in Proxmox
STORAGE="${STORAGE:-local-lvm}"         # storage for the container rootfs
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"  # storage holding LXC templates
BRIDGE="${BRIDGE:-vmbr0}"
DISK_GB="${DISK_GB:-4}"
MEMORY_MB="${MEMORY_MB:-512}"
SWAP_MB="${SWAP_MB:-256}"
CORES="${CORES:-1}"
APP_PORT="${APP_PORT:-__APP_PORT__}"
NODE_MAJOR="${NODE_MAJOR:-20}"
REPO="${REPO:-__REPO_URL__}"
APP_DIR="/opt/${APP_NAME}"
APP_USER="${APP_NAME//-/}"              # systemd run-as user (no hyphens)

# Web UI basic-auth credentials (server binds to the LAN, so auth is on).
AUTH_USER="${AUTH_USER:-admin}"
AUTH_PASS="${AUTH_PASS:-$(openssl rand -base64 12)}"
# ----------------------------------------------------------------------------

echo ">> Resolving template..."
pveam update >/dev/null
TEMPLATE_FILE="$(pveam available --section system | awk '/debian-12-standard/ {print $2}' | sort -V | tail -n1)"
[ -n "$TEMPLATE_FILE" ] || { echo "No debian-12-standard template found."; exit 1; }
if ! pveam list "$TEMPLATE_STORAGE" | grep -q "$TEMPLATE_FILE"; then
  echo ">> Downloading $TEMPLATE_FILE to $TEMPLATE_STORAGE..."
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE_FILE"
fi
TEMPLATE_REF="${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE_FILE}"

[ -n "$CTID" ] || CTID="$(pvesh get /cluster/nextid)"
echo ">> Creating LXC $CTID ($CT_HOSTNAME)..."
pct create "$CTID" "$TEMPLATE_REF" \
  --hostname "$CT_HOSTNAME" \
  --cores "$CORES" --memory "$MEMORY_MB" --swap "$SWAP_MB" \
  --rootfs "${STORAGE}:${DISK_GB}" \
  --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp" \
  --unprivileged 1 --onboot 1 --start 1 >/dev/null

echo ">> Waiting for the container to boot and get an IP..."
until [ "$(pct status "$CTID")" = "status: running" ]; do sleep 1; done
IP=""
for _ in $(seq 1 30); do
  IP="$(pct exec "$CTID" -- bash -c "hostname -I 2>/dev/null | awk '{print \$1}'" || true)"
  [ -n "$IP" ] && break
  sleep 2
done
[ -n "$IP" ] || { echo "Container did not get an IP; check your bridge/DHCP."; exit 1; }
echo ">> Container IP: $IP"

# ---- Files staged on the host, pushed into the container -------------------
cat > /tmp/app.env <<ENV
PORT=${APP_PORT}
HOST=0.0.0.0
AUTH_USER=${AUTH_USER}
AUTH_PASS=${AUTH_PASS}
ENV

cat > /tmp/app.service <<UNIT
[Unit]
Description=${APP_NAME}
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
WorkingDirectory=${APP_DIR}
EnvironmentFile=/etc/${APP_NAME}.env
ExecStart=/usr/bin/node src/index.js
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

cat > /tmp/app-provision.sh <<PROV
#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates git gnupg
curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash - >/dev/null
apt-get install -y -qq nodejs
id -u ${APP_USER} >/dev/null 2>&1 || useradd --system --create-home --shell /usr/sbin/nologin ${APP_USER}
if [ -d "${APP_DIR}/.git" ]; then
  git -C "${APP_DIR}" pull --ff-only
else
  rm -rf "${APP_DIR}"
  git clone --depth 1 "${REPO}" "${APP_DIR}"
fi
cd "${APP_DIR}"
npm install --omit=dev --no-audit --no-fund
chown -R ${APP_USER}:${APP_USER} "${APP_DIR}"
install -m 600 /root/app.env /etc/${APP_NAME}.env
install -m 644 /root/app.service /etc/systemd/system/${APP_NAME}.service
systemctl daemon-reload
systemctl enable --now ${APP_NAME}
PROV

echo ">> Pushing files into the container..."
pct push "$CTID" /tmp/app.env           /root/app.env
pct push "$CTID" /tmp/app.service       /root/app.service
pct push "$CTID" /tmp/app-provision.sh  /root/provision.sh

echo ">> Provisioning (Node ${NODE_MAJOR}, clone, npm install, systemd)..."
pct exec "$CTID" -- bash /root/provision.sh

rm -f /tmp/app.env /tmp/app.service /tmp/app-provision.sh

cat <<DONE

============================================================
 ${APP_NAME} deployed in LXC ${CTID} (${CT_HOSTNAME})

   Web UI:   http://${IP}:${APP_PORT}
   Login:    ${AUTH_USER} / ${AUTH_PASS}

   ^ Save these credentials now.

 Useful commands (on the Proxmox host):
   Logs:     pct exec ${CTID} -- journalctl -u ${APP_NAME} -f
   Restart:  pct exec ${CTID} -- systemctl restart ${APP_NAME}
   Update:   pct exec ${CTID} -- bash -c 'cd ${APP_DIR} && git pull && npm install --omit=dev && chown -R ${APP_USER}:${APP_USER} ${APP_DIR} && systemctl restart ${APP_NAME}'
============================================================
DONE
