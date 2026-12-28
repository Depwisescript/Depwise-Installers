#!/usr/bin/env bash
# ==============================================================================
# Depwise Master Control Plane Installer (VPS + Caddy HTTPS + Firebase RTDB)
# Repo público: Depwise-Installers/install_master.sh (cero secretos embebidos)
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

MASTER_DIR="/opt/depwise_master"
ENV_FILE="${MASTER_DIR}/.env"
CACHE_DIR="/var/lib/depwise-master/releases"
BIN_PATH="/usr/local/bin/depwise-master"
SERVICE_FILE="/etc/systemd/system/depwise-master.service"
DEFAULT_REPO="Depwisescript/DEPWISE-UNIFIED"

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    log_error "Este instalador debe ejecutarse como root (usa sudo -i)."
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

load_existing_env() {
  if [[ -f "${ENV_FILE}" ]]; then
    # shellcheck disable=SC1090
    set -a && source "${ENV_FILE}" && set +a
  fi
}

generate_hex_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'
  fi
}

install_base_deps() {
  log_info "Instalando dependencias base (curl, jq, ca-certificates, openssl)..."
  apt-get update -y -qq
  apt-get install -y -qq curl jq ca-certificates openssl gnupg debian-keyring debian-archive-keyring apt-transport-https
  update-ca-certificates >/dev/null 2>&1 || true
}

install_and_configure_caddy() {
  local domain="$1"
  local port="${2:-8080}"
  if [[ -z "${domain}" ]]; then
    log_warn "Sin dominio configurado; omitiendo configuración de Caddy HTTPS."
    return 0
  fi

  if ! command -v caddy >/dev/null 2>&1; then
    log_info "Instalando Caddy para HTTPS automático..."
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -y -qq
    apt-get install -y -qq caddy
  fi

  if [[ ! "${domain}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]; then
    log_error "MASTER_DOMAIN inválido para Caddyfile: ${domain}"
    exit 1
  fi
  if [[ ! "${port}" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    log_error "PORT inválido: ${port}"
    exit 1
  fi

  log_info "Configurando Caddyfile para https://${domain} -> 127.0.0.1:${port}..."
  cat > /etc/caddy/Caddyfile <<EOF
${domain} {
    encode gzip
    reverse_proxy 127.0.0.1:${port} {
        header_up X-Real-IP {remote_host}
        header_up X-Forwarded-For {remote_host}
        header_up X-Forwarded-Proto {scheme}
    }
}
EOF

  systemctl enable caddy >/dev/null 2>&1 || true
  systemctl restart caddy
  if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    ufw allow 80/tcp >/dev/null 2>&1 || true
    ufw allow 443/tcp >/dev/null 2>&1 || true
  fi
  log_info "Caddy activo con TLS automático en https://${domain}"
}

download_master_binary() {
  local repo="$1"
  local gh_token="$2"
  local arch
  arch="$(detect_arch)"
  local asset_name="depwise-master-linux-${arch}"
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir:-}"' RETURN

  local curl_cfg="${tmp_dir}/.curl_auth"
  umask 077
  printf 'header = "Authorization: Bearer %s"\n' "${gh_token}" > "${curl_cfg}"

  log_info "Consultando último release privado de ${repo} (${asset_name})..."
  local rel_json
  rel_json="$(curl -fsSL -K "${curl_cfg}" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${repo}/releases/latest")"

  local bin_api_url sum_api_url tag_name
  tag_name="$(echo "${rel_json}" | jq -r '.tag_name // "latest"')"
  bin_api_url="$(echo "${rel_json}" | jq -r --arg n "${asset_name}" '.assets[] | select(.name == $n) | .url' | head -n1)"
  sum_api_url="$(echo "${rel_json}" | jq -r '.assets[] | select(.name == "checksums.txt") | .url' | head -n1)"

  if [[ -z "${bin_api_url}" || "${bin_api_url}" == "null" ]]; then
    log_error "No se encontró el artefacto ${asset_name} en el último release de ${repo}."
    exit 1
  fi
  if [[ -z "${sum_api_url}" || "${sum_api_url}" == "null" ]]; then
    log_error "No se encontró checksums.txt en el release ${tag_name}; instalación abortada por integridad."
    exit 1
  fi

  log_info "Descargando ${asset_name} (${tag_name})..."
  curl -fsSL -K "${curl_cfg}" \
    -H "Accept: application/octet-stream" \
    -o "${tmp_dir}/${asset_name}" "${bin_api_url}"

  curl -fsSL -K "${curl_cfg}" \
    -H "Accept: application/octet-stream" \
    -o "${tmp_dir}/checksums.txt" "${sum_api_url}"
  log_info "Verificando integridad SHA-256..."
  (cd "${tmp_dir}" && grep " ${asset_name}$" checksums.txt | sha256sum -c -)

  systemctl stop depwise-master.service 2>/dev/null || true
  install -m 0755 "${tmp_dir}/${asset_name}" "${BIN_PATH}"
  log_info "Binario instalado en ${BIN_PATH} (${tag_name})."
}

write_systemd_unit() {
  cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=Depwise Master Control Plane (Bot + License API + Private Release Cache)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=${MASTER_DIR}
EnvironmentFile=${ENV_FILE}
Environment="GOMEMLIMIT=128MiB" "GOGC=30"
ExecStart=${BIN_PATH}
Restart=always
RestartSec=5
LimitNOFILE=65535
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
TasksMax=512
UMask=0077

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable depwise-master.service >/dev/null 2>&1
  systemctl restart depwise-master.service
}

prompt_val() {
  local var_name="$1"
  local label="$2"
  local default_val="${3:-}"
  local secret="${4:-false}"
  local current="${!var_name:-${default_val}}"
  local input=""

  if [[ -n "${current}" ]]; then
    if [[ "${secret}" == "true" ]]; then
      read -r -s -p "${label} [ENTER para mantener actual]: " input
      echo ""
    else
      read -r -p "${label} [${current}]: " input
    fi
    printf -v "${var_name}" '%s' "${input:-${current}}"
  else
    if [[ "${secret}" == "true" ]]; then
      read -r -s -p "${label}: " input
      echo ""
    else
      read -r -p "${label}: " input
    fi
    printf -v "${var_name}" '%s' "${input}"
  fi
}

do_install() {
  require_root
  suppress_needrestart
  install_base_deps
  load_existing_env

  mkdir -p "${MASTER_DIR}" "${CACHE_DIR}"
  chmod 700 "${MASTER_DIR}"

  echo -e "${CYAN}=== Configuración de Depwise Master en VPS ===${NC}"
  prompt_val GITHUB_REPO "Repositorio privado GitHub (owner/repo)" "${DEFAULT_REPO}" false
  prompt_val GITHUB_RELEASE_TOKEN "GitHub Fine-Grained Token (read-only Releases)" "" true
  prompt_val BOT_TOKEN "Telegram BOT_TOKEN del Bot Maestro" "" true
  prompt_val ADMIN_ID "Telegram ID del Super Admin" "" false
  prompt_val FIREBASE_URL "Firebase RTDB URL (https://...firebaseio.com)" "" false
  prompt_val FIREBASE_SECRET "Firebase Secret (recomendado con reglas privadas)" "" true
  prompt_val MASTER_DOMAIN "Subdominio HTTPS de esta VPS (ej. api.tudominio.com, vacío=sin Caddy)" "" false
  prompt_val CF_API_TOKEN "Cloudflare API Token (opcional)" "" true
  prompt_val CF_ZONE_ID "Cloudflare Zone ID (opcional)" "" false
  prompt_val BASE_DOMAIN "Cloudflare Base Domain para clientes (opcional)" "" false
  prompt_val AUDIT_CHANNEL_ID "Telegram AUDIT_CHANNEL_ID (opcional)" "" false

  if [[ -z "${BOT_TOKEN}" || -z "${ADMIN_ID}" || -z "${FIREBASE_URL}" || -z "${GITHUB_RELEASE_TOKEN}" ]]; then
    log_error "BOT_TOKEN, ADMIN_ID, FIREBASE_URL y GITHUB_RELEASE_TOKEN son obligatorios."
    exit 1
  fi

  MASTER_ENCRYPTION_KEY="${MASTER_ENCRYPTION_KEY:-$(generate_hex_secret)}"
  MASTER_SIGNING_SECRET="${MASTER_SIGNING_SECRET:-$(generate_hex_secret)}"
  MASTER_API_TOKEN="${MASTER_API_TOKEN:-$(generate_hex_secret)}"
  PORT="${PORT:-8080}"

  if [[ -n "${MASTER_DOMAIN}" ]]; then
    LISTEN_ADDR="127.0.0.1:${PORT}"
    MASTER_PUBLIC_URL="https://${MASTER_DOMAIN}"
  else
    LISTEN_ADDR="0.0.0.0:${PORT}"
    PUB_IP="$(curl -fsSL -m 5 https://api.ipify.org 2>/dev/null || echo '127.0.0.1')"
    MASTER_PUBLIC_URL="http://${PUB_IP}:${PORT}"
  fi

  cat > "${ENV_FILE}" <<EOF
BOT_TOKEN=${BOT_TOKEN}
ADMIN_ID=${ADMIN_ID}
AUDIT_CHANNEL_ID=${AUDIT_CHANNEL_ID}
FIREBASE_URL=${FIREBASE_URL}
FIREBASE_SECRET=${FIREBASE_SECRET}
MASTER_ENCRYPTION_KEY=${MASTER_ENCRYPTION_KEY}
MASTER_SIGNING_SECRET=${MASTER_SIGNING_SECRET}
MASTER_ED25519_PRIV=${MASTER_ED25519_PRIV:-}
MASTER_BACKUP_KEY=${MASTER_BACKUP_KEY:-}
MASTER_API_TOKEN=${MASTER_API_TOKEN}
MASTER_PUBLIC_URL=${MASTER_PUBLIC_URL}
MASTER_DOMAIN=${MASTER_DOMAIN}
LISTEN_ADDR=${LISTEN_ADDR}
PORT=${PORT}
CF_API_TOKEN=${CF_API_TOKEN}
CF_ZONE_ID=${CF_ZONE_ID}
BASE_DOMAIN=${BASE_DOMAIN}
GITHUB_REPO=${GITHUB_REPO}
GITHUB_RELEASE_TOKEN=${GITHUB_RELEASE_TOKEN}
RELEASE_CACHE_DIR=${CACHE_DIR}
INSTALLER_SCRIPT_URL=https://raw.githubusercontent.com/Depwisescript/Depwise-Installers/main/install.sh
EOF
  chmod 600 "${ENV_FILE}"

  download_master_binary "${GITHUB_REPO}" "${GITHUB_RELEASE_TOKEN}"
  write_systemd_unit
  install_and_configure_caddy "${MASTER_DOMAIN}" "${PORT}"

  echo ""
  log_info "========================================================"
  log_info " Depwise Master instalado y activo en tu VPS"
  log_info " URL Pública: ${MASTER_PUBLIC_URL}"
  log_info " Configuración guardada en: ${ENV_FILE} (chmod 600)"
  log_warn " IMPORTANTE: Guarda una copia de MASTER_ENCRYPTION_KEY y"
  log_warn " MASTER_SIGNING_SECRET de ${ENV_FILE} si algún día migras de VPS."
  log_info "========================================================"
}

do_update() {
  require_root
  load_existing_env
  if [[ -z "${GITHUB_RELEASE_TOKEN:-}" ]]; then
    log_error "No se encontró GITHUB_RELEASE_TOKEN en ${ENV_FILE}. Ejecuta 'install' primero."
    exit 1
  fi
  download_master_binary "${GITHUB_REPO:-${DEFAULT_REPO}}" "${GITHUB_RELEASE_TOKEN}"
  systemctl restart depwise-master.service
  log_info "Depwise Master actualizado y reiniciado."
}

do_restore() {
  require_root
  suppress_needrestart
  install_base_deps
  mkdir -p "${MASTER_DIR}" "${CACHE_DIR}"
  chmod 700 "${MASTER_DIR}"

  echo -e "${CYAN}=== Restaurar / Migrar Depwise Master desde Firebase ===${NC}"
  prompt_val GITHUB_REPO "Repositorio privado GitHub (owner/repo)" "${DEFAULT_REPO}" false
  prompt_val GITHUB_RELEASE_TOKEN "GitHub Fine-Grained Token (read-only Releases)" "" true
  prompt_val FIREBASE_URL "Firebase RTDB URL (https://...firebaseio.com)" "" false
  prompt_val FIREBASE_SECRET "Firebase Secret (clave de descifrado de master_config)" "" true

  if [[ -z "${FIREBASE_URL}" || -z "${FIREBASE_SECRET}" || -z "${GITHUB_RELEASE_TOKEN}" ]]; then
    log_error "FIREBASE_URL, FIREBASE_SECRET y GITHUB_RELEASE_TOKEN son obligatorios."
    exit 1
  fi

  download_master_binary "${GITHUB_REPO}" "${GITHUB_RELEASE_TOKEN}"

  log_info "Descargando y descifrando configuración Master desde Firebase..."
  FIREBASE_URL="${FIREBASE_URL}" \
  FIREBASE_SECRET="${FIREBASE_SECRET}" \
  GITHUB_RELEASE_TOKEN="${GITHUB_RELEASE_TOKEN}" \
    "${BIN_PATH}" restore-env --out "${ENV_FILE}" --cache-dir "${CACHE_DIR}"

  load_existing_env
  write_systemd_unit
  install_and_configure_caddy "${MASTER_DOMAIN:-}" "${PORT:-8080}"

  echo ""
  log_info "========================================================"
  log_info " Depwise Master restaurado y activo desde Firebase"
  log_info " URL Pública: ${MASTER_PUBLIC_URL:-http://127.0.0.1:8080}"
  if [[ -n "${MASTER_DOMAIN:-}" ]]; then
    log_info " Recuerda apuntar el DNS A de ${MASTER_DOMAIN} a la IP de esta VPS."
  fi
  log_info " Envía /sync en tu Bot Maestro para cachear los binarios de clientes."
  log_info "========================================================"
}

do_status() {
  load_existing_env
  systemctl status depwise-master.service --no-pager || true
  echo ""
  curl -fsSL "http://127.0.0.1:${PORT:-8080}/health" 2>/dev/null || true
  echo ""
}

do_uninstall() {
  require_root
  read -r -p "¿Seguro que deseas desinstalar Depwise Master de esta VPS? (escribe 'si'): " ans
  [[ "${ans}" == "si" ]] || exit 0
  systemctl stop depwise-master.service 2>/dev/null || true
  systemctl disable depwise-master.service 2>/dev/null || true
  rm -f "${SERVICE_FILE}" "${BIN_PATH}"
  rm -rf "${MASTER_DIR}" "${CACHE_DIR}"
  systemctl daemon-reload
  log_info "Depwise Master eliminado (tus datos en Firebase RTDB permanecen intactos)."
}

main() {
  local action="${1:-}"
  if [[ -z "${action}" ]]; then
    echo -e "${CYAN}=== DEPWISE MASTER VPS MANAGER ===${NC}"
    echo "1) Instalar / Reconfigurar Depwise Master"
    echo "2) Actualizar binario Depwise Master"
    echo "3) Ver estado y salud del API"
    echo "4) Ver logs en vivo"
    echo "5) Desinstalar de esta VPS"
    echo "6) Migrar / Restaurar Master desde Firebase"
    echo "0) Salir"
    read -r -p "Opción: " opt
    case "${opt}" in
      1) action="install" ;;
      2) action="update" ;;
      3) action="status" ;;
      4) action="logs" ;;
      5) action="uninstall" ;;
      6) action="restore" ;;
      *) exit 0 ;;
    esac
  fi

  case "${action}" in
    install)   do_install ;;
    update)    do_update ;;
    restore)   do_restore ;;
    status)    do_status ;;
    logs)      journalctl -u depwise-master.service -f ;;
    uninstall) do_uninstall ;;
    *)
      log_error "Uso: $0 [install|update|restore|status|logs|uninstall]"
      exit 1
      ;;
  esac
}

main "$@"
