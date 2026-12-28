#!/usr/bin/env bash
# ==============================================================================
# Depwise Unified V2 — Instalador Comercial Único (Panel + Monitor + Bot + 15 Protos)
# Repo público: Depwise-Installers/install.sh (cero secretos, cero Firebase)
# ==============================================================================
set -euo pipefail

# TrueColor RGB Palette (gracefully renders across modern SSH & mobile terminals)
C_RESET=$'\033[0m'
C_BOLD=$'\033[1m'
C_DIM=$'\033[2m'
C_CYAN=$'\033[38;2;0;229;255m'
C_BLUE=$'\033[38;2;96;165;250m'
C_VIOLET=$'\033[38;2;192;132;252m'
C_GREEN=$'\033[38;2;52;211;153m'
C_GOLD=$'\033[38;2;251;191;36m'
C_RED=$'\033[38;2;248;113;113m'
C_WHITE=$'\033[38;2;241;245;249m'
C_MUTED=$'\033[38;2;148;163;184m'

CONF_DIR="/etc/depwise"
ENV_FILE="${CONF_DIR}/depwise.env"
LICENSE_FILE="${CONF_DIR}/license.json"
DATA_DIR="/var/lib/depwise"
BIN_PATH="/usr/local/bin/depwise"
MENU_LINK="/usr/local/bin/menu"
LOG_FILE="/var/log/depwise-install.log"
DEFAULT_MASTER_URL="https://api.depwise.sbs"

log_info()  { printf '  %s✔%s %s%s%s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_WHITE}" "$*" "${C_RESET}"; }
log_warn()  { printf '  %s▲%s %s%s%s\n' "${C_GOLD}${C_BOLD}" "${C_RESET}" "${C_GOLD}" "$*" "${C_RESET}"; }
log_error() { printf '  %s✖%s %s%s%s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "${C_RED}" "$*" "${C_RESET}" >&2; }

RULE_LINE="─────────────────────────────────────────────────────────────────"

print_banner() {
  if [[ -t 1 ]]; then
    clear 2>/dev/null || true
  fi
  echo ""
  printf '%s╭%s╮%s\n' "${C_CYAN}${C_BOLD}" "${RULE_LINE}" "${C_RESET}"
  printf '%s│%s%s      ██████╗ ███████╗██████╗ ██╗    ██╗██╗███████╗███████╗      %s│%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_CYAN}${C_BOLD}" "${C_CYAN}${C_BOLD}" "${C_RESET}"
  printf '%s│%s%s      ██╔══██╗██╔════╝██╔══██╗██║    ██║██║██╔════╝██╔════╝      %s│%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_CYAN}${C_BOLD}" "${C_CYAN}${C_BOLD}" "${C_RESET}"
  printf '%s│%s%s      ██║  ██║█████╗  ██████╔╝██║ █╗ ██║██║███████╗█████╗        %s│%s\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" "${C_BLUE}${C_BOLD}" "${C_BLUE}${C_BOLD}" "${C_RESET}"
  printf '%s│%s%s      ██║  ██║██╔══╝  ██╔═══╝ ██║███╗██║██║╚════██║██╔══╝        %s│%s\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" "${C_BLUE}${C_BOLD}" "${C_BLUE}${C_BOLD}" "${C_RESET}"
  printf '%s│%s%s      ██████╔╝███████╗██║     ╚███╔███╔╝██║███████║███████╗      %s│%s\n' "${C_VIOLET}${C_BOLD}" "${C_RESET}" "${C_VIOLET}${C_BOLD}" "${C_VIOLET}${C_BOLD}" "${C_RESET}"
  printf '%s│%s%s      ╚═════╝ ╚══════╝╚═╝      ╚══╝╚══╝ ╚═╝╚══════╝╚══════╝      %s│%s\n' "${C_VIOLET}${C_BOLD}" "${C_RESET}" "${C_VIOLET}${C_BOLD}" "${C_VIOLET}${C_BOLD}" "${C_RESET}"
  printf '%s│%s%s        UNIFIED VPN PLATFORM V2 · PANEL + MONITOR + BOT          %s│%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_WHITE}${C_BOLD}" "${C_CYAN}${C_BOLD}" "${C_RESET}"
  printf '%s╰%s╯%s\n' "${C_VIOLET}${C_BOLD}" "${RULE_LINE}" "${C_RESET}"
}

emit_progress() {
  local pct="$1" msg="$2"
  if [[ "${DEPWISE_PROGRESS:-0}" == "1" ]]; then
    printf '@@DEPWISE_STEP|%s|%s@@\n' "${pct}" "${msg}"
  fi
}

print_phase() {
  local step="$1" total="$2" pct="$3" title="$4"
  local filled=$(( pct / 10 ))
  local empty=$(( 10 - filled ))
  local bar="" i
  for ((i=0; i<filled; i++)); do bar="${bar}█"; done
  for ((i=0; i<empty; i++)); do bar="${bar}░"; done
  emit_progress "${pct}" "[${step}/${total}] ${title}"
  echo ""
  printf '  %s[%s/%s]%s %s%s%s  %s[%s] %s%%%s\n' \
    "${C_CYAN}${C_BOLD}" "${step}" "${total}" "${C_RESET}" \
    "${C_WHITE}${C_BOLD}" "${title}" "${C_RESET}" \
    "${C_BLUE}" "${bar}" "${pct}" "${C_RESET}"
}

print_server_telemetry() {
  local arch="$1" master_url="$2"
  local os_name ram_total cpu_cores pub_ip
  os_name="$(. /etc/os-release 2>/dev/null && printf '%s' "${PRETTY_NAME:-Linux}" || uname -s)"
  ram_total="$(free -m 2>/dev/null | awk '/Mem:/ {print $2 " MB"}' || echo "N/A")"
  cpu_cores="$(nproc 2>/dev/null || echo "1")"
  pub_ip="$(curl -fsSL -m 3 https://api.ipify.org 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}' || echo "Auto")"

  echo ""
  printf '  %s┃%s %sSISTEMA DETECTADO%s\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" "${C_MUTED}${C_BOLD}" "${C_RESET}"
  printf '  %s┃%s 🖥  OS: %s%s%s   %s│%s   Arq: %s%s%s\n' "${C_BLUE}" "${C_RESET}" "${C_WHITE}" "${os_name}" "${C_RESET}" "${C_DIM}" "${C_CYAN}" "${arch}" "${C_RESET}"
  printf '  %s┃%s 🌐 IP: %s%s%s   %s│%s   CPU/RAM: %s%s vCPU · %s%s\n' "${C_BLUE}" "${C_RESET}" "${C_WHITE}" "${pub_ip}" "${C_RESET}" "${C_DIM}" "${C_RESET}" "${C_WHITE}" "${cpu_cores}" "${ram_total}" "${C_RESET}"
  printf '  %s┃%s 🔗 Master API: %s%s%s\n' "${C_BLUE}" "${C_RESET}" "${C_CYAN}" "${master_url}" "${C_RESET}"
}

run_step_quiet() {
  local label="$1"
  shift
  local start_ts rc=0
  start_ts="$(date +%s)"

  if [[ -t 1 ]]; then
    local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
    local i=0
    "$@" >> "${LOG_FILE}" 2>&1 &
    local pid=$!
    while kill -0 "${pid}" 2>/dev/null; do
      printf '\r  %s%s%s %s%s%s\033[K' "${C_CYAN}${C_BOLD}" "${frames[i % 10]}" "${C_RESET}" "${C_MUTED}" "${label}" "${C_RESET}"
      i=$((i + 1))
      sleep 0.12
    done
    set +e
    wait "${pid}"
    rc=$?
    set -e
    local elapsed=$(( $(date +%s) - start_ts ))
    if [[ ${rc} -eq 0 ]]; then
      printf '\r  %s✔%s %s%s%s %s(%ss)%s\033[K\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_WHITE}" "${label}" "${C_RESET}" "${C_MUTED}" "${elapsed}" "${C_RESET}"
    else
      printf '\r  %s✖%s %s%s%s\033[K\n' "${C_RED}${C_BOLD}" "${C_RESET}" "${C_RED}" "${label}" "${C_RESET}"
      echo ""
      log_error "Últimas líneas de diagnóstico (${LOG_FILE}):"
      tail -n 15 "${LOG_FILE}" 2>/dev/null || true
      exit ${rc}
    fi
  else
    printf '  %s•%s %s\n' "${C_CYAN}" "${C_RESET}" "${label}"
    set +e
    "$@" </dev/null >> "${LOG_FILE}" 2>&1
    rc=$?
    set -e
    if [[ ${rc} -ne 0 ]]; then
      log_error "Fallo en: ${label}"
      tail -n 15 "${LOG_FILE}" 2>/dev/null || true
      exit ${rc}
    fi
    log_info "${label} — OK"
  fi
}

render_license_card() {
  local key="$1" role="$2" owner_name="$3" owner_user="$4" edition="$5" rel_tag="$6"
  local accent="${C_GREEN}" badge="🚀 LICENCIA DEPWISE UNIFIED V2" issuer_label="Titular"
  local issuer_val="${owner_name:-Usuario Depwise}"
  [[ -n "${owner_user}" ]] && issuer_val="${issuer_val} (${owner_user})"

  case "${role}" in
    super_admin)
      accent="${C_GOLD}"
      badge="👑 LICENCIA OFICIAL · SUPER ADMIN"
      issuer_label="Emitida por"
      [[ -z "${owner_name}" ]] && issuer_val="Depwise Official"
      ;;
    reseller)
      accent="${C_CYAN}"
      badge="💎 DISTRIBUIDOR AUTORIZADO · RESELLER"
      issuer_label="Reseller"
      [[ -z "${owner_name}" ]] && issuer_val="Reseller Autorizado"
      ;;
  esac

  echo ""
  printf '  %s╭%s╮%s\n' "${accent}${C_BOLD}" "──────────────────────────────────────────────────────────────" "${C_RESET}"
  printf '  %s┃%s  %s%s%s\n' "${accent}${C_BOLD}" "${C_RESET}" "${accent}${C_BOLD}" "${badge}" "${C_RESET}"
  printf '  %s┃%s  %s🔑 Key:%s        %s%s%s\n' "${accent}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_WHITE}${C_BOLD}" "${key}" "${C_RESET}"
  printf '  %s┃%s  %s👤 %-11s%s %s%s%s\n' "${accent}" "${C_RESET}" "${C_MUTED}" "${issuer_label}:" "${C_RESET}" "${accent}${C_BOLD}" "${issuer_val}" "${C_RESET}"
  if [[ -n "${edition}" ]]; then
    printf '  %s┃%s  %s🏷  Edición:%s    %s%s%s\n' "${accent}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_WHITE}" "${edition}" "${C_RESET}"
  fi
  if [[ -n "${rel_tag}" ]]; then
    printf '  %s┃%s  %s📦 Release:%s    %s%s%s\n' "${accent}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_BLUE}" "${rel_tag}" "${C_RESET}"
  fi
  printf '  %s╰%s╯%s\n' "${accent}${C_BOLD}" "──────────────────────────────────────────────────────────────" "${C_RESET}"
}

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    log_error "Ejecuta este instalador como root (sudo -i)."
    exit 1
  fi
}

suppress_needrestart() {
  export DEBIAN_FRONTEND=noninteractive
  export DEBCONF_NONINTERACTIVE_SEEN=true
  export UCF_FORCE_CONFFOLD=1
  export APT_LISTCHANGES_FRONTEND=none
  export NEEDRESTART_MODE=a
  export NEEDRESTART_SUSPEND=1
  mkdir -p /etc/needrestart/conf.d 2>/dev/null || true
  cat > /etc/needrestart/conf.d/99-depwise.conf 2>/dev/null <<'EOF' || true
$nrconf{restart} = 'a';
$nrconf{kernelhints} = -1;
EOF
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

apt_install_base_deps() {
  apt-get -o DPkg::Lock::Timeout=120 update -y -qq </dev/null
  apt-get \
    -o DPkg::Lock::Timeout=120 \
    -o Dpkg::Options::="--force-confdef" \
    -o Dpkg::Options::="--force-confold" \
    -o Dpkg::Use-Pty=0 \
    install -y -qq curl jq ca-certificates iptables </dev/null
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
LimitNOFILE=65535
PrivateTmp=true
TasksMax=512

[Install]
WantedBy=multi-user.target
EOF

  cat > /etc/logrotate.d/depwise-xray <<EOF
/var/log/xray/*.log {
    daily
    size 20M
    rotate 3
    missingok
    notifempty
    compress
    delaycompress
    copytruncate
}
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
LimitNOFILE=65535
PrivateTmp=true
TasksMax=512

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
  : > "${LOG_FILE}"

  local mode="${INSTALL_MODE:-both}"
  local key="${INSTALL_KEY:-}"
  local master_url="${MASTER_URL:-${DEFAULT_MASTER_URL}}"
  local bot_token="${BOT_TOKEN:-}"
  local super_admin="${SUPER_ADMIN:-}"
  local main_domain="${MAIN_DOMAIN:-}"
  local cloudfront_domain="${CLOUDFRONT_DOMAIN:-}"

  local arch
  arch="$(detect_arch)"
  master_url="${master_url%/}"

  print_banner
  print_server_telemetry "${arch}" "${master_url}"

  if [[ -z "${master_url}" ]]; then
    read -r -p "  🌐 URL del servidor maestro [${DEFAULT_MASTER_URL}]: " master_url
    master_url="${master_url:-${DEFAULT_MASTER_URL}}"
    master_url="${master_url%/}"
  fi
  if [[ ! "${master_url}" =~ ^https:// ]]; then
    log_error "MASTER_URL debe usar HTTPS (${master_url})."
    exit 1
  fi

  if [[ -z "${key}" ]]; then
    read -r -p "  🔑 Llave de instalación (Depwise-...): " key
  fi
  key="$(printf '%s' "${key}" | tr -d '\r\n ')"
  validate_key_format "${key}"

  # Phase 1: Dependencies + Master health + Non-burning license verification
  print_phase 1 6 15 "Preparando entorno y verificando licencia"
  run_step_quiet "Instalando paquetes base del sistema" apt_install_base_deps
  run_step_quiet "Conectando con servidor maestro (${master_url})" curl -fsSL -m 10 "${master_url}/health"

  local ver_payload ver_resp ver_code ver_body
  ver_payload="$(jq -n --arg key "${key}" --arg arch "${arch}" --arg mode "${mode}" '{key:$key, arch:$arch, mode:$mode}')"
  ver_resp="$(curl -sS -m 15 -w "\n%{http_code}" -X POST "${master_url}/api/v1/licenses/verify" -H "Content-Type: application/json" -d "${ver_payload}")"
  ver_code="$(echo "${ver_resp}" | tail -n1)"
  ver_body="$(echo "${ver_resp}" | sed '$d')"

  if [[ "${ver_code}" != "200" ]]; then
    local ver_err
    ver_err="$(echo "${ver_body}" | jq -r '.message // "Llave inválida o no disponible"' 2>/dev/null || echo "${ver_body}")"
    log_error "Licencia rechazada (HTTP ${ver_code}): ${ver_err}"
    exit 1
  fi

  local owner_role owner_name owner_user edition_label rel_tag
  owner_role="$(echo "${ver_body}" | jq -r '.owner_role // "user"')"
  owner_name="$(echo "${ver_body}" | jq -r '.owner_name // ""')"
  owner_user="$(echo "${ver_body}" | jq -r '.owner_username // ""')"
  edition_label="$(echo "${ver_body}" | jq -r '.edition_label // ""')"
  rel_tag="$(echo "${ver_body}" | jq -r '.release_tag // ""')"

  render_license_card "${key}" "${owner_role}" "${owner_name}" "${owner_user}" "${edition_label}" "${rel_tag}"

  # Preserve existing bot credentials / domains on VPS upgrade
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
    log_info "Credenciales previas detectadas en /opt/depwise_bot/.env"
  fi
  if [[ -f "/opt/depwise_bot/bot_data.json" ]]; then
    if [[ ! -f "/opt/depwise_bot/bot_data.json.pre-v2.bak" ]]; then
      cp -a /opt/depwise_bot/bot_data.json /opt/depwise_bot/bot_data.json.pre-v2.bak
    fi
    [[ -z "${main_domain}" ]] && main_domain="$(jq -r '.cloudflare_domain // .domain // ""' /opt/depwise_bot/bot_data.json 2>/dev/null || echo '')"
    [[ -z "${cloudfront_domain}" ]] && cloudfront_domain="$(jq -r '.cloudfront_domain // ""' /opt/depwise_bot/bot_data.json 2>/dev/null || echo '')"
  fi

  # Phase 2: Cloudflare (required) + CloudFront (optional)
  print_phase 2 6 30 "Configuración de dominios TLS / CDN"
  local domain_re='^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'
  while true; do
    main_domain="$(printf '%s' "${main_domain}" | tr -d '\r\n ' | tr '[:upper:]' '[:lower:]')"
    if [[ -n "${main_domain}" && "${main_domain}" != "skip" && "${main_domain}" != "-" && "${main_domain}" =~ ${domain_re} ]]; then
      break
    fi
    if [[ -n "${main_domain}" ]]; then
      log_warn "Dominio inválido ('${main_domain}'). Usa un dominio real (ej. vps.tudominio.com)."
      main_domain=""
    fi
    if [[ -t 0 ]]; then
      read -r -p "  🌐 Dominio Cloudflare (OBLIGATORIO para SSL/TLS y Xray): " main_domain
    else
      log_error "Dominio Cloudflare (MAIN_DOMAIN) obligatorio no proporcionado. La llave NO fue quemada."
      exit 1
    fi
  done
  log_info "Dominio Cloudflare: ${main_domain}"

  if [[ -z "${cloudfront_domain}" && -t 0 ]]; then
    read -r -p "  ☁️  Dominio CloudFront (Opcional, ENTER para omitir): " cloudfront_domain
  fi
  cloudfront_domain="$(printf '%s' "${cloudfront_domain}" | tr -d '\r\n ' | tr '[:upper:]' '[:lower:]')"
  if [[ "${cloudfront_domain}" == "skip" || "${cloudfront_domain}" == "-" ]]; then
    cloudfront_domain=""
  fi
  if [[ -n "${cloudfront_domain}" && ! "${cloudfront_domain}" =~ ${domain_re} ]]; then
    log_warn "Dominio CloudFront inválido '${cloudfront_domain}', omitido."
    cloudfront_domain=""
  fi
  [[ -n "${cloudfront_domain}" ]] && log_info "Dominio CloudFront: ${cloudfront_domain}"

  # Phase 3: Activate license + download & verify binary
  print_phase 3 6 50 "Activando licencia y descargando binario unificado"
  local hostname_val pub_ip
  hostname_val="$(hostname 2>/dev/null || echo 'vps')"
  pub_ip="$(curl -fsSL -m 5 https://api.ipify.org 2>/dev/null || echo '')"

  local payload act_resp http_code body
  payload="$(jq -n \
    --arg key "${key}" \
    --arg arch "${arch}" \
    --arg mode "${mode}" \
    --arg host "${hostname_val}" \
    --arg ip "${pub_ip}" \
    '{key:$key, arch:$arch, mode:$mode, hostname:$host, public_ip:$ip}')"

  act_resp="$(curl -sS -m 20 -w "\n%{http_code}" -X POST "${master_url}/api/v1/licenses/activate" -H "Content-Type: application/json" -d "${payload}")"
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
  owner_role="$(echo "${body}" | jq -r --arg d "${owner_role}" '.owner_role // .license.owner_role // $d')"
  owner_name="$(echo "${body}" | jq -r --arg d "${owner_name}" '.owner_name // $d')"
  owner_user="$(echo "${body}" | jq -r --arg d "${owner_user}" '.owner_username // $d')"

  mkdir -p "${CONF_DIR}" "${DATA_DIR}"
  chmod 700 "${CONF_DIR}"
  echo "${body}" | jq '.license' > "${LICENSE_FILE}"
  chmod 600 "${LICENSE_FILE}"
  log_info "Licencia firmada Ed25519 + HMAC guardada en ${LICENSE_FILE}"

  # Phase 4: Download binary + SHA-256 verification
  print_phase 4 6 65 "Descargando e instalando binario (${bin_file})"
  local tmp_dir hdr_file curl_cfg
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir:-}"' EXIT
  hdr_file="${tmp_dir}/headers.txt"
  curl_cfg="${tmp_dir}/.curl_auth"
  (umask 077 && printf 'header = "Authorization: Bearer %s"\n' "${dl_token}" > "${curl_cfg}")

  run_step_quiet "Descargando ${bin_file} vía TLS privado" \
    curl -fsSL -m 120 -K "${curl_cfg}" -D "${hdr_file}" -o "${tmp_dir}/${bin_file}" \
    "${master_url}/api/v1/releases/download?file=${bin_file}"

  local expected_sha actual_sha
  expected_sha="$(grep -i '^x-checksum-sha256:' "${hdr_file}" | awk '{print $2}' | tr -d '\r\n' || true)"
  if [[ -z "${expected_sha}" ]]; then
    log_error "El servidor no devolvió X-Checksum-SHA256; abortando por seguridad."
    rm -rf "${tmp_dir}"
    exit 1
  fi
  actual_sha="$(sha256sum "${tmp_dir}/${bin_file}" | awk '{print $1}')"
  if [[ "${expected_sha,,}" != "${actual_sha,,}" ]]; then
    log_error "Verificación SHA-256 fallida (esperado ${expected_sha}, obtenido ${actual_sha})."
    rm -rf "${tmp_dir}"
    exit 1
  fi
  log_info "Integridad SHA-256 verificada"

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

  # Phase 5: Systemd services + Auto-Panel
  print_phase 5 6 80 "Configurando servicios systemd y Panel (menu)"
  local start_bot="false"
  if [[ -n "${bot_token}" && -n "${super_admin}" ]]; then
    start_bot="true"
  fi
  run_step_quiet "Iniciando demonio Monitor 24/7 (depwise-monitor)" install_services "${start_bot}"
  enable_safe_autopanel

  # Phase 6: Core VPN Protocols Bootstrap
  print_phase 6 6 95 "Desplegando protocolos base (BadVPN · HAProxy · Xray · BHTTP)"
  if [[ "${SKIP_AUTO_PROTOCOLS:-0}" != "1" ]]; then
    run_step_quiet "Instalando BadVPN, HAProxy TLS/WS, Xray/V2Ray y BHTTP" "${BIN_PATH}" bootstrap-protocols
  else
    log_warn "Preinstalación de protocolos omitida por SKIP_AUTO_PROTOCOLS=1"
  fi
  emit_progress 100 "Instalación completada al 100%"

  # Final commercial receipt card
  local credit_line="Depwise Unified Platform V2"
  case "${owner_role}" in
    super_admin) credit_line="👑 Depwise Official (${owner_user:-Super Admin})" ;;
    reseller)    credit_line="💎 ${owner_name:-Reseller Autorizado} ${owner_user:+(${owner_user})}" ;;
    *)           credit_line="🚀 ${owner_name:-Edición Estándar}" ;;
  esac

  local bot_line="Ejecuta 'menu' -> Opción [6] para activar tu Bot Telegram"
  [[ "${start_bot}" == "true" ]] && bot_line="🟢 ACTIVO (gestionable desde 'menu' -> Opción [6])"

  echo ""
  printf '  %s╭%s╮%s\n' "${C_GREEN}${C_BOLD}" "──────────────────────────────────────────────────────────────" "${C_RESET}"
  printf '  %s┃%s  %s✨ ¡INSTALACIÓN COMPLETADA EXITOSAMENTE!%s   %s[100%%]%s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_CYAN}${C_BOLD}" "${C_RESET}"
  printf '  %s┃%s  %s──────────────────────────────────────────────────────────%s\n' "${C_GREEN}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
  printf '  %s┃%s  %sDistribuidor:%s %s%s%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_GOLD}${C_BOLD}" "${credit_line}" "${C_RESET}"
  printf '  %s┃%s  %sCloudflare:%s   %s%s%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_CYAN}" "${main_domain}" "${C_RESET}"
  [[ -n "${cloudfront_domain}" ]] && printf '  %s┃%s  %sCloudFront:%s   %s%s%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_CYAN}" "${cloudfront_domain}" "${C_RESET}"
  printf '  %s┃%s  %sProtocolos:%s   %sBadVPN · HAProxy TLS/WS · Xray (5inb) · BHTTP%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_WHITE}" "${C_RESET}"
  printf '  %s┃%s  %sBot Telegram:%s %s%s%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_WHITE}" "${bot_line}" "${C_RESET}"
  printf '  %s┃%s  %s──────────────────────────────────────────────────────────%s\n' "${C_GREEN}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
  printf '  %s┃%s  %sComandos:%s %smenu%s (Panel) · %sdepwise update%s (Actualizar)%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_CYAN}${C_BOLD}" "${C_MUTED}" "${C_CYAN}${C_BOLD}" "${C_MUTED}" "${C_RESET}"
  printf '  %s┃%s  %sLog completo:%s %s%s%s\n' "${C_GREEN}" "${C_RESET}" "${C_MUTED}" "${C_RESET}" "${C_DIM}" "${LOG_FILE}" "${C_RESET}"
  printf '  %s╰%s╯%s\n\n' "${C_GREEN}${C_BOLD}" "──────────────────────────────────────────────────────────────" "${C_RESET}"
}

do_uninstall() {
  require_root
  read -r -p "¿Desinstalar servicios Depwise de esta VPS? (escribe 'si'): " ans
  [[ "${ans}" == "si" ]] || exit 0
  local units=(
    depwise-bot.service
    depwise-monitor.service
    bhttp.service
    h2relay.service
    ssh-ws-internal.service
    soardns.service
  )
  systemctl stop "${units[@]}" 2>/dev/null || true
  systemctl disable "${units[@]}" 2>/dev/null || true
  for u in "${units[@]}"; do
    rm -f "/etc/systemd/system/${u}"
  done
  rm -f /etc/logrotate.d/depwise-xray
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
      --cloudfront)  CLOUDFRONT_DOMAIN="${2:-}"; shift 2 ;;
      uninstall|--uninstall) do_uninstall; exit 0 ;;
      *) shift ;;
    esac
  done
  do_install
}

main "$@"
