#!/usr/bin/env bash
# ==============================================================================
# Depwise Unified V2 — Instalador Único (Panel + Monitor + Bot Telegram integrado)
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
DEFAULT_MASTER_URL="https://api.depwise.sbs"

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
  local configure_bot="$1"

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

  if [[ "${configure_bot}" == "true" ]]; then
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

  # Single unified mode by default (no split Bot vs Panel prompt!)
  local mode="${INSTALL_MODE:-}"
  local key="${INSTALL_KEY:-}"
  local master_url="${MASTER_URL:-${DEFAULT_MASTER_URL}}"
  local bot_token="${BOT_TOKEN:-}"
  local super_admin="${SUPER_ADMIN:-}"
  local main_domain="${MAIN_DOMAIN:-}"
  local cloudfront_domain="${CLOUDFRONT_DOMAIN:-}"

  echo -e "${CYAN}=== DEPWISE UNIFIED V2 — INSTALADOR ÚNICO ===${NC}"

  if [[ -z "${master_url}" ]]; then
    read -r -p "URL del servidor maestro [${DEFAULT_MASTER_URL}]: " master_url
    master_url="${master_url:-${DEFAULT_MASTER_URL}}"
  fi
  master_url="${master_url%/}"

  if [[ -z "${key}" ]]; then
    read -r -p "Llave de instalación (Depwise-...): " key
  fi
  key="$(printf '%s' "${key}" | tr -d '\r\n ')"
  validate_key_format "${key}"

  # Preflight architecture check BEFORE activating key
  local arch
  arch="$(detect_arch)"
  install_base_deps

  log_info "Verificando conectividad con ${master_url}..."
  if ! curl -fsSL -m 10 "${master_url}/health" >/dev/null; then
    log_error "No se pudo conectar con ${master_url}/health. La llave NO fue quemada."
    exit 1
  fi

  # Load pre-existing bot env / legacy /opt/depwise_bot if upgrading an existing VPS
  if [[ -f "${ENV_FILE}" ]]; then
    # shellcheck disable=SC1090
    set -a && source "${ENV_FILE}" && set +a
    bot_token="${bot_token:-${BOT_TOKEN:-}}"
    super_admin="${super_admin:-${SUPER_ADMIN:-}}"
    main_domain="${main_domain:-${MAIN_DOMAIN:-}}"
    cloudfront_domain="${cloudfront_domain:-${CLOUDFRONT_DOMAIN:-}}"
  fi
  if [[ -f "/opt/depwise_bot/.env" ]]; then
    # shellcheck disable=SC1091
    set -a && source "/opt/depwise_bot/.env" && set +a
    bot_token="${bot_token:-${BOT_TOKEN:-}}"
    super_admin="${super_admin:-${SUPER_ADMIN:-${ADMIN_ID:-}}}"
    log_info "Detectada instalación previa en /opt/depwise_bot/.env (credenciales preservadas)."
  fi
  if [[ -f "/opt/depwise_bot/bot_data.json" ]]; then
    if [[ ! -f "/opt/depwise_bot/bot_data.json.pre-v2.bak" ]]; then
      cp -a /opt/depwise_bot/bot_data.json /opt/depwise_bot/bot_data.json.pre-v2.bak
      log_info "Respaldo de bot_data.json creado en /opt/depwise_bot/bot_data.json.pre-v2.bak"
    fi
    if [[ -z "${main_domain}" ]]; then
      main_domain="$(jq -r '.cloudflare_domain // .domain // ""' /opt/depwise_bot/bot_data.json 2>/dev/null || echo '')"
    fi
    if [[ -z "${cloudfront_domain}" ]]; then
      cloudfront_domain="$(jq -r '.cloudfront_domain // ""' /opt/depwise_bot/bot_data.json 2>/dev/null || echo '')"
    fi
  fi

  # Cloudflare / Main domain is REQUIRED for automatic TLS/SSL & Xray certificates
  local domain_re='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'
  while true; do
    main_domain="$(printf '%s' "${main_domain}" | tr -d '\r\n ' | tr '[:upper:]' '[:lower:]')"
    if [[ -n "${main_domain}" && "${main_domain}" != "skip" && "${main_domain}" != "-" && "${main_domain}" =~ ${domain_re} ]]; then
      break
    fi
    if [[ -n "${main_domain}" ]]; then
      log_warn "Dominio Cloudflare inválido ('${main_domain}'). Debe ser un dominio válido (ej. vps.tudominio.com)."
      main_domain=""
    fi
    if [[ -t 0 ]]; then
      read -r -p "Dominio Cloudflare / Principal (OBLIGATORIO para SSL/TLS y Xray, ej. vps.tudominio.com): " main_domain
    else
      log_error "Dominio Cloudflare (MAIN_DOMAIN) obligatorio no proporcionado. La llave NO fue quemada."
      exit 1
    fi
  done

  if [[ -z "${cloudfront_domain}" && -t 0 ]]; then
    read -r -p "Dominio CloudFront (opcional, para mostrar al crear cuentas, ENTER=omitir): " cloudfront_domain
  fi
  cloudfront_domain="$(printf '%s' "${cloudfront_domain}" | tr -d '\r\n ' | tr '[:upper:]' '[:lower:]')"
  if [[ "${cloudfront_domain}" == "skip" || "${cloudfront_domain}" == "-" ]]; then
    cloudfront_domain=""
  fi
  if [[ -n "${cloudfront_domain}" && ! "${cloudfront_domain}" =~ ${domain_re} ]]; then
    log_warn "Dominio CloudFront inválido '${cloudfront_domain}', se omitirá (puedes configurarlo luego en 'menu' -> [7])."
    cloudfront_domain=""
  fi

  local hostname_val pub_ip
  hostname_val="$(hostname 2>/dev/null || echo 'vps')"
  pub_ip="$(curl -fsSL -m 5 https://api.ipify.org 2>/dev/null || echo '')"

  log_info "Activando licencia ${key} (arq: ${arch})..."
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

  local dl_token bin_file lic_tier
  dl_token="$(echo "${body}" | jq -r '.download_token')"
  bin_file="$(echo "${body}" | jq -r '.binary_file')"
  lic_tier="$(echo "${body}" | jq -r '.license.tier // "premium"')"

  mkdir -p "${CONF_DIR}" "${DATA_DIR}"
  chmod 700 "${CONF_DIR}"
  echo "${body}" | jq '.license' > "${LICENSE_FILE}"
  chmod 600 "${LICENSE_FILE}"

  local tmp_dir hdr_file
  tmp_dir="$(mktemp -d)"
  hdr_file="${tmp_dir}/headers.txt"

  log_info "Descargando binario unificado ${bin_file}..."
  curl -fsSL -m 120 -D "${hdr_file}" \
    -o "${tmp_dir}/${bin_file}" \
    "${master_url}/api/v1/releases/download?file=${bin_file}&token=${dl_token}"

  local expected_sha actual_sha
  expected_sha="$(grep -i '^x-checksum-sha256:' "${hdr_file}" | awk '{print $2}' | tr -d '\r\n' || true)"
  if [[ -n "${expected_sha}" ]]; then
    actual_sha="$(sha256sum "${tmp_dir}/${bin_file}" | awk '{print $1}')"
    if [[ "${expected_sha,,}" != "${actual_sha,,}" ]]; then
      log_error "Verificación SHA-256 fallida (esperado ${expected_sha}, obtenido ${actual_sha})."
      rm -rf "${tmp_dir}"
      exit 1
    fi
    log_info "Integridad SHA-256 verificada correctamente."
  fi

  systemctl stop depwise-bot.service depwise-monitor.service depwise.service 2>/dev/null || true
  systemctl disable depwise.service 2>/dev/null || true
  install -m 0755 "${tmp_dir}/${bin_file}" "${BIN_PATH}"
  rm -rf "${tmp_dir}"
  ln -sf "${BIN_PATH}" "${MENU_LINK}"

  cat > "${ENV_FILE}" <<EOF
BOT_TOKEN=${bot_token}
SUPER_ADMIN=${super_admin}
DEPWISE_DB_PATH=${DATA_DIR}/depwise.db
MAIN_DOMAIN=${main_domain}
CLOUDFRONT_DOMAIN=${cloudfront_domain}
EOF
  chmod 600 "${ENV_FILE}"

  if [[ -n "${main_domain}" && ! -f /root/depwise_config.json ]]; then
    jq -n --arg d "${main_domain}" '{main_domain:$d}' > /root/depwise_config.json
  fi

  local start_bot="false"
  if [[ -n "${bot_token}" && -n "${super_admin}" ]]; then
    start_bot="true"
  fi

  install_services "${start_bot}"
  if [[ "${SKIP_AUTO_PROTOCOLS:-0}" != "1" ]]; then
    log_info "Instalando protocolos base (BadVPN, HAProxy TLS/WS, Xray/V2Ray, BHTTP todos los puertos)..."
    "${BIN_PATH}" bootstrap-protocols || log_warn "Algunos protocolos se pueden instalar o gestionar luego desde 'menu' -> [4]"
  fi
  enable_safe_autopanel

  echo ""
  log_info "========================================================"
  log_info " Depwise Unified V2 instalado exitosamente"
  log_info " Protocolos base listos: BadVPN · HAProxy TLS/WS · Xray · BHTTP"
  log_info " Gestiona o desinstala cualquiera desde: menu -> [4] (o Bot)"
  log_info " Abre el panel ejecutando: menu"
  if [[ "${start_bot}" == "true" ]]; then
    log_info " Bot Telegram: ACTIVO (gestionable también desde menu -> [6])"
  else
    log_info " Para instalar/activar el Bot Telegram: entra a 'menu' -> Opción [6]"
  fi
  log_info " Actualizar binario: depwise update"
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
