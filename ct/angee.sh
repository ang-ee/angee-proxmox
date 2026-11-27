#!/usr/bin/env bash
_CS_DEFAULT_URL="https://raw.githubusercontent.com/ang-ee/angee-proxmox/main"
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2026 ang-ee
# Author: ang-ee
# License: MIT | https://github.com/ang-ee/angee-proxmox/raw/main/LICENSE
# Source: https://github.com/ang-ee/angee-django

APP="Angee"
var_tags="${var_tags:-ai;dev-tools;docker}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-8192}"
var_disk="${var_disk:-40}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"
var_nesting="${var_nesting:-1}"
var_keyctl="${var_keyctl:-1}"

export var_angee_version="${var_angee_version:-}"
export var_angee_template="${var_angee_template:-staging}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -f /opt/angee/angee.yaml ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  cd /opt/angee
  ANGEE_RESTART=""

  if check_for_gh_release "angee" "ang-ee/angee-operator"; then
    msg_info "Updating Angee CLI"
    ANGEE_VERSION="${CHECK_UPDATE_RELEASE#v}"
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
    msg_ok "Updated Angee CLI to v${ANGEE_VERSION}"
    ANGEE_RESTART=1
  fi

  ANGEE_MAIN="$(git ls-remote https://github.com/ang-ee/angee-django.git refs/heads/main | cut -f1)"
  if [[ -n "$ANGEE_MAIN" ]] && runuser -u angee -- git -C /opt/angee/workspaces/src/angee merge-base --is-ancestor "$ANGEE_MAIN" HEAD 2>/dev/null; then
    msg_ok "No update available: Angee framework (${ANGEE_MAIN:0:12})"
  else
    msg_info "Updating Angee framework"
    $STD runuser -u angee -- angee --root /opt/angee ws sync-base src
    msg_ok "Updated Angee framework"
    ANGEE_RESTART=1
  fi

  if [[ -n "$ANGEE_RESTART" ]]; then
    msg_info "Pulling Angee images"
    $STD runuser -u angee -- docker compose -f /opt/angee/docker-compose.yaml pull --quiet --ignore-buildable --ignore-pull-failures
    msg_ok "Pulled Angee images"

    msg_info "Restarting Angee"
    systemctl restart angee
    msg_ok "Restarted Angee"
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

ANGEE_ADMIN_PASSWORD="$(pct exec "$CTID" -- runuser -u angee -- angee --root /opt/angee secret reveal admin-password 2>/dev/null || true)"

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:5173${CL}"
echo -e "${INFO}${YW}Login: admin / ${ANGEE_ADMIN_PASSWORD:-run 'runuser -u angee -- angee --root /opt/angee secret reveal admin-password' in the container}${CL}"
