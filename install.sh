#!/usr/bin/env bash
# ==============================================================================
# Depwise Unified V2 — Instalador Universal para VPS Clientes
# Repo público: Depwise-Installers/install.sh (cero secretos, cero Firebase)
# ==============================================================================
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }

CONF_DIR="/etc/depwise"
ENV_FILE="${CONF_DIR}/depwise.env"
LICENSE_FILE="${CONF_DIR}/license.json"
DATA_DIR="/var/lib/depwise"
BIN_PATH="/usr/local/bin/depwise"
MENU_LINK="/usr/local/bin/menu"

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    log_error "Ejecuta este instalador como root (sudo -i)."
    exit 1
  fi
}

suppress_needrestart() {
  export DEBIAN_FRONTEND=noninteractive
  export NEEDRESTART_MODE=a
  export NEEDRESTART_SUSPEND=1
  mkdir -p /etc/needrestart/conf.d 2>/dev/null || true
  printf '$nrconf{restart} = "a";\n' > /etc/needrestart/conf.d/99-depwise.conf 2>/dev/null || true
}

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64)  echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *)
      log_error "Arquitectura no soportada: $(uname -m)"
      exit 1
      ;;
  esac
}

validate_key_format() {
  local key="$1"
  if [[ ! "${key}" =~ ^(Depwise-[A-Z0-9]{8,16}|KEY-[A-Z0-9]{6,16})$ ]]; then
    log_error "Formato de llave inválido: '${key}' (esperado Depwise-XXXXXXXXXX)."
    exit 1
  fi
}

install_base_deps() {
  log_info "Instalando dependencias base..."
  apt-get update -y -qq
  apt-get install -y -qq curl jq ca-certificates iptables
  update-ca-certificates >/dev/null 2>&1 || true

  for sh in /bin/false /usr/bin/false; do
    grep -qxF "${sh}" /etc/shells 2>/dev/null || echo "${sh}" >> /etc/shells
  done
}

install_services() {
  local mode="$1"

  cat > /etc/systemd/system/depwise-monitor.service <<EOF
[Unit]
Description=Depwise Unified Monitor Daemon (Multilogin, Quotas, Expirations, Traffic)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
EnvironmentFile=-${ENV_FILE}
Environment="GOMEMLIMIT=48MiB" "GOGC=25"
ExecStart=${BIN_PATH} monitor
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable depwise-monitor.service >/dev/null 2>&1
  systemctl restart depwise-monitor.service

  if [[ "${mode}" == "bot" || "${mode}" == "both" ]]; then
    cat > /etc/systemd/system/depwise-bot.service <<EOF
[Unit]
Description=Depwise Unified Telegram VPN Bot
After=network-online.target depwise-monitor.service
Wants=network-online.target

[Service]
Type=simple
User=root
EnvironmentFile=${ENV_FILE}
Environment="GOMEMLIMIT=64MiB" "GOGC=25"
ExecStart=${BIN_PATH} bot
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable depwise-bot.service >/dev/null 2>&1
    systemctl restart depwise-bot.service
  fi
}

enable_safe_autopanel() {
  local line='if [[ $- == *i* ]]; then /usr/local/bin/menu; fi # DEPWISE_AUTO_PANEL'
  touch /root/.bashrc
  if ! grep -q "DEPWISE_AUTO_PANEL" /root/.bashrc; then
    echo "${line}" >> /root/.bashrc
  fi
}

do_install() {
  require_root
  suppress_needrestart

  local mode="${INSTALL_MODE:-}"
  local key="${INSTALL_KEY:-}"
  local master_url="${MASTER_URL:-}"
  local bot_token="${BOT_TOKEN:-}"
  local super_admin="${SUPER_ADMIN:-}"
  local main_domain="${MAIN_DOMAIN:-}"

  if [[ -z "${mode}" ]]; then
    echo -e "${CYAN}=== DEPWISE UNIFIED V2 — INSTALADOR ===${NC}"
    echo "1) Bot Telegram + Panel Terminal (Unificado - Recomendado)"
    echo "2) Solo Panel Terminal (menu)"
    echo "3) Solo Bot Telegram"
    echo "4) Solo Agente Multi-Nodo"
    read -r -p "Selecciona el modo [1-4]: " opt
    case "${opt}" in
      1) mode="both" ;;
      2) mode="panel" ;;
      3) mode="bot" ;;
      4) mode="agent" ;;
      *) log_error "Opción inválida"; exit 1 ;;
    esac
  fi

  if [[ -z "${master_url}" ]]; then
    read -r -p "URL del servidor maestro (ej. https://api.tudominio.com): " master_url
  fi
  master_url="${master_url%/}"
  if [[ -z "${master_url}" ]]; then
    log_error "MASTER_URL es obligatorio."
    exit 1
  fi

  if [[ -z "${key}" ]]; then
    read -r -p "Llave de instalación (Depwise-...): " key
  fi
  key="$(printf '%s' "${key}" | tr -d '\r\n ')"
  validate_key_format "${key}"

  # Preflight architecture check BEFORE burning key!
  local arch
  arch="$(detect_arch)"
  install_base_deps

  # Verify master health BEFORE activating key
  log_info "Verificando conectividad con ${master_url}..."
  if ! curl -fsSL -m 10 "${master_url}/health" >/dev/null; then
    log_error "No se pudo conectar con ${master_url}/health. La llave NO fue quemada."
    exit 1
  fi

  # Collect Bot credentials BEFORE activating key (prevents wasting key on cancel)
  if [[ "${mode}" == "bot" || "${mode}" == "both" ]]; then
    if [[ -f "${ENV_FILE}" ]]; then
      # shellcheck disable=SC1090
      set -a && source "${ENV_FILE}" && set +a
      bot_token="${bot_token:-${BOT_TOKEN:-}}"
      super_admin="${super_admin:-${SUPER_ADMIN:-}}"
    fi
    if [[ -z "${bot_token}" ]]; then
      read -r -p "Telegram BOT_TOKEN (@BotFather): " bot_token
    fi
    if [[ -z "${super_admin}" ]]; then
      read -r -p "Telegram ID del Super Admin: " super_admin
    fi
    if [[ -z "${bot_token}" || -z "${super_admin}" ]]; then
      log_error "BOT_TOKEN y SUPER_ADMIN son obligatorios para modo ${mode}."
      exit 1
    fi
  fi

  local hostname_val pub_ip
  hostname_val="$(hostname 2>/dev/null || echo 'vps')"
  pub_ip="$(curl -fsSL -m 5 https://api.ipify.org 2>/dev/null || echo '')"

  log_info "Activando licencia ${key} (modo: ${mode}, arq: ${arch})..."
  local payload act_resp
  payload="$(jq -n \
    --arg key "${key}" \
    --arg arch "${arch}" \
    --arg mode "${mode}" \
    --arg host "${hostname_val}" \
    --arg ip "${pub_ip}" \
    '{key:$key, arch:$arch, mode:$mode, hostname:$host, public_ip:$ip}')"

  act_resp="$(curl -sS -m 20 -w "\n%{http_code}" \
    -X POST "${master_url}/api/v1/licenses/activate" \
    -H "Content-Type: application/json" \
    -d "${payload}")"

  local http_code body
  http_code="$(echo "${act_resp}" | tail -n1)"
  body="$(echo "${act_resp}" | sed '$d')"

  if [[ "${http_code}" != "200" ]]; then
    local err_msg
    err_msg="$(echo "${body}" | jq -r '.message // .error // "Error desconocido"' 2>/dev/null || echo "${body}")"
    log_error "Activación rechazada (HTTP ${http_code}): ${err_msg}"
    exit 1
  fi

  local dl_token bin_file
  dl_token="$(echo "${body}" | jq -r '.download_token')"
  bin_file="$(echo "${body}" | jq -r '.binary_file')"

  mkdir -p "${CONF_DIR}" "${DATA_DIR}"
  chmod 700 "${CONF_DIR}"
  echo "${body}" | jq '.license' > "${LICENSE_FILE}"
  chmod 600 "${LICENSE_FILE}"

  # Download private binary directly from master VPS with SHA-256 verification
  local tmp_dir hdr_file
  tmp_dir="$(mktemp -d)"
  hdr_file="${tmp_dir}/headers.txt"
  trap 'rm -rf "${tmp_dir}"' RETURN

  log_info "Descargando binario privado ${bin_file} desde tu servidor maestro..."
  curl -fsSL -m 120 -D "${hdr_file}" \
    -o "${tmp_dir}/${bin_file}" \
    "${master_url}/api/v1/releases/download?file=${bin_file}&token=${dl_token}"

  local expected_sha actual_sha
  expected_sha="$(grep -i '^x-checksum-sha256:' "${hdr_file}" | awk '{print $2}' | tr -d '\r\n' || true)"
  if [[ -n "${expected_sha}" ]]; then
    actual_sha="$(sha256sum "${tmp_dir}/${bin_file}" | awk '{print $1}')"
    if [[ "${expected_sha,,}" != "${actual_sha,,}" ]]; then
      log_error "Verificación SHA-256 fallida (esperado ${expected_sha}, obtenido ${actual_sha})."
      exit 1
    fi
    log_info "Integridad SHA-256 verificada correctamente."
  fi

  # Stop running services to avoid ETXTBSY before atomic install
  systemctl stop depwise-bot.service depwise-monitor.service depwise.service 2>/dev/null || true
  install -m 0755 "${tmp_dir}/${bin_file}" "${BIN_PATH}"
  ln -sf "${BIN_PATH}" "${MENU_LINK}"

  cat > "${ENV_FILE}" <<EOF
BOT_TOKEN=${bot_token}
SUPER_ADMIN=${super_admin}
DEPWISE_DB_PATH=${DATA_DIR}/depwise.db
MAIN_DOMAIN=${main_domain}
EOF
  chmod 600 "${ENV_FILE}"

  if [[ -n "${main_domain}" && ! -f /root/depwise_config.json ]]; then
    jq -n --arg d "${main_domain}" '{main_domain:$d}' > /root/depwise_config.json
  fi

  install_services "${mode}"
  if [[ "${mode}" == "panel" || "${mode}" == "both" ]]; then
    enable_safe_autopanel
  fi

  echo ""
  log_info "========================================================"
  log_info " Depwise Unified V2 instalado exitosamente (modo: ${mode})"
  log_info " Panel Terminal: ejecuta 'menu' o 'depwise panel'"
  log_info " Actualizar:     ejecuta 'depwise update'"
  log_info " Base de datos:  ${DATA_DIR}/depwise.db (SQLite WAL)"
  log_info "========================================================"
}

do_uninstall() {
  require_root
  read -r -p "¿Desinstalar servicios Depwise de esta VPS? (escribe 'si'): " ans
  [[ "${ans}" == "si" ]] || exit 0
  systemctl stop depwise-bot.service depwise-monitor.service bhttp.service 2>/dev/null || true
  systemctl disable depwise-bot.service depwise-monitor.service bhttp.service 2>/dev/null || true
  rm -f /etc/systemd/system/depwise-bot.service /etc/systemd/system/depwise-monitor.service /etc/systemd/system/bhttp.service
  rm -f "${BIN_PATH}" "${MENU_LINK}"
  rm -rf "${CONF_DIR}"
  sed -i '/DEPWISE_AUTO_PANEL/d' /root/.bashrc 2>/dev/null || true
  systemctl daemon-reload
  log_info "Servicios Depwise eliminados (usuarios del sistema intactos)."
}

main() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode)        INSTALL_MODE="${2:-}"; shift 2 ;;
      --key)         INSTALL_KEY="${2:-}"; shift 2 ;;
      --master-url)  MASTER_URL="${2:-}"; shift 2 ;;
      --bot-token)   BOT_TOKEN="${2:-}"; shift 2 ;;
      --super-admin) SUPER_ADMIN="${2:-}"; shift 2 ;;
      --domain)      MAIN_DOMAIN="${2:-}"; shift 2 ;;
      uninstall|--uninstall) do_uninstall; exit 0 ;;
      *) shift ;;
    esac
  done
  do_install
}

main "$@"
