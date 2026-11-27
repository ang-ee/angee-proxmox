#!/usr/bin/env bash

# Copyright (c) 2026 ang-ee
# Author: ang-ee
# License: MIT | https://github.com/ang-ee/angee-proxmox/raw/main/LICENSE
# Source: https://github.com/ang-ee/angee-django

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y git
msg_ok "Installed Dependencies"

DOCKER_NONINTERACTIVE=1 setup_docker

msg_info "Installing Angee CLI"
ANGEE_VERSION="${var_angee_version:-$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/ang-ee/angee-operator/releases/latest | sed -E 's#.*/tag/##')}"
ANGEE_VERSION="${ANGEE_VERSION#v}"
if [[ -z "$ANGEE_VERSION" ]]; then
  msg_error "Could not determine the latest Angee CLI release"
  exit 1
fi
ANGEE_ASSET="angee-linux-$(arch_resolve).tar.gz"
ANGEE_URL="https://github.com/ang-ee/angee-operator/releases/download/v${ANGEE_VERSION}"
ANGEE_TMP="$(mktemp -d)"
curl -fsSL -o "${ANGEE_TMP}/${ANGEE_ASSET}" "${ANGEE_URL}/${ANGEE_ASSET}"
curl -fsSL -o "${ANGEE_TMP}/SHA256SUMS" "${ANGEE_URL}/SHA256SUMS"
if ! (cd "$ANGEE_TMP" && sha256sum --check --ignore-missing --status SHA256SUMS); then
  rm -rf "$ANGEE_TMP"
  msg_error "Checksum verification failed for ${ANGEE_ASSET}"
  exit 1
fi
tar --no-same-owner -xzf "${ANGEE_TMP}/${ANGEE_ASSET}" -C /usr/local/bin angee angee-operator
rm -rf "$ANGEE_TMP"
echo "${ANGEE_VERSION}" >~/.angee
msg_ok "Installed Angee CLI v${ANGEE_VERSION}"

msg_info "Creating Angee User"
useradd --create-home --shell /bin/bash --groups docker angee
install -d -m 700 -o angee -g angee /home/angee/.ssh
install -d -o angee -g angee /opt/angee
msg_ok "Created Angee User"

msg_info "Rendering Angee Stack"
ANGEE_HOSTS="$(hostname -s)"
if [[ -n "${LOCAL_IP:-}" && "$LOCAL_IP" != *:* ]]; then
  ANGEE_HOSTS="${LOCAL_IP},${ANGEE_HOSTS}"
fi
cd /opt/angee
$STD runuser -u angee -- angee init /opt/angee -t "${var_angee_template:-staging}" --yes \
  --input project_name=angee \
  --input deploy_keys=false \
  --input "ingress_aliases=${ANGEE_HOSTS}" \
  --input ui_port=5173 \
  --input edge_port=8080
msg_ok "Rendered Angee Stack"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/angee.service
[Unit]
Description=Angee stack
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=angee
Group=angee
WorkingDirectory=/opt/angee
ExecStart=/usr/local/bin/angee --root /opt/angee up
ExecStop=/usr/local/bin/angee --root /opt/angee down
TimeoutStartSec=45min
TimeoutStopSec=5min

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q angee
msg_ok "Created Service"

msg_info "Starting Angee (the first start builds the app and takes 10-20 minutes)"
if ! systemctl start angee; then
  msg_error "Angee failed to start; see: journalctl -u angee"
  journalctl -u angee --no-pager -n 40
  exit 1
fi
ANGEE_STATUS=""
for _ in $(seq 180); do
  ANGEE_STATUS="$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:5173/auth/csrf/ || true)"
  [[ "$ANGEE_STATUS" == "200" ]] && break
  sleep 5
done
if [[ "$ANGEE_STATUS" == "200" ]]; then
  msg_ok "Started Angee"
else
  msg_warn "Angee has not answered on port 5173 yet (last status ${ANGEE_STATUS:-none}); it may still be provisioning. Check: runuser -u angee -- angee --root /opt/angee status"
fi

motd_ssh
customize
cleanup_lxc
