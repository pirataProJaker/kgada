#!/usr/bin/env bash
set -euo pipefail

# Instalador automático para AWS EC2 Free Tier (Ubuntu/Debian o Amazon Linux 2023).
# Soporta x86_64 (t2.micro/t3.micro) y arm64/Graviton (t4g.micro).
# Uso:
#   chmod +x deploy/aws/setup_aws.sh
#   ./deploy/aws/setup_aws.sh
#
# Variables opcionales:
#   GODOT_VERSION=4.7.2-stable   (por defecto 4.7.2-stable)
#   GODOT_ZIP_URL=https://...    (override manual si quieres otro mirror)
#   ROOM_NAME="Mi Sala LATAM"
#   PUBLIC_IP="1.2.3.4"          (si no se pasa, se auto-detecta vía IMDSv2)

GODOT_VERSION="${GODOT_VERSION:-4.7.2-stable}"
GODOT_ZIP_URL="${GODOT_ZIP_URL:-}"
ROOM_NAME="${ROOM_NAME:-Play Sector X AWS #1}"
MAP_ID="${MAP_ID:-caspian_frontier_1km}"
HTTP_PORT="${HTTP_PORT:-8787}"
PING_PORT="${PING_PORT:-8788}"
GAME_PORT="${GAME_PORT:-8910}"
MAX_ROOMS="${MAX_ROOMS:-1}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUN_USER="${SUDO_USER:-$USER}"
GODOT_DIR="/opt/godot"
ENV_DIR="/etc/play-sector-x"
ENV_FILE="$ENV_DIR/server.env"

echo "=== Play Sector X — Setup AWS EC2 ==="
echo "Repo: $REPO_DIR | Usuario: $RUN_USER"

# 1. Detectar arquitectura
RAW_ARCH="$(uname -m)"
case "$RAW_ARCH" in
  x86_64|amd64) GODOT_ARCH="x86_64" ;;
  aarch64|arm64) GODOT_ARCH="arm64" ;;
  *)
    echo "[ERROR] Arquitectura no soportada: $RAW_ARCH" >&2
    exit 1
    ;;
esac
echo "[1/7] Arquitectura detectada: $GODOT_ARCH"

# 2. Swap automático de 2 GB si RAM < 2.5 GB (vital para compilar Rust en EC2 Free Tier 1 GB)
TOTAL_RAM_MB="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
echo "[2/7] RAM detectada: ${TOTAL_RAM_MB} MB"
if (( TOTAL_RAM_MB < 2500 )) && ! swapon --show | grep -q '/swapfile'; then
  echo "      Creando swap de 2 GB en /swapfile para evitar OOM al compilar Rust..."
  sudo fallocate -l 2G /swapfile 2>/dev/null || sudo dd if=/dev/zero of=/swapfile bs=1M count=2048 status=progress
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  if ! grep -q '^/swapfile ' /etc/fstab; then
    echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  fi
fi

# 3. Instalar dependencias del sistema
echo "[3/7] Instalando dependencias del sistema..."
if command -v apt-get >/dev/null 2>&1; then
  sudo apt-get update -y
  sudo apt-get install -y git curl unzip build-essential pkg-config ca-certificates openssl libfontconfig1
elif command -v dnf >/dev/null 2>&1; then
  sudo dnf install -y git curl unzip gcc gcc-c++ make pkgconfig ca-certificates openssl fontconfig
else
  echo "[AVISO] Gestor de paquetes no reconocido; asegúrate de tener git, curl, unzip, gcc y openssl."
fi

# 4. Instalar Rust (rustup) si falta
echo "[4/7] Verificando Rust / Cargo..."
if ! command -v cargo >/dev/null 2>&1; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
fi
# shellcheck source=/dev/null
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
rustc --version
cargo --version

# 5. Descargar Godot Linux (headless)
echo "[5/7] Instalando Godot ${GODOT_VERSION} (${GODOT_ARCH})..."
sudo mkdir -p "$GODOT_DIR"
if [[ ! -x "$GODOT_DIR/godot" ]] || [[ "${FORCE_GODOT_DOWNLOAD:-0}" == "1" ]]; then
  ZIP_NAME="Godot_v${GODOT_VERSION}_linux.${GODOT_ARCH}.zip"
  URL="${GODOT_ZIP_URL:-https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/${ZIP_NAME}}"
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  echo "      Descargando: $URL"
  curl -fSL "$URL" -o "$TMP_DIR/godot.zip"
  unzip -o "$TMP_DIR/godot.zip" -d "$TMP_DIR/out" >/dev/null
  BIN_FOUND="$(find "$TMP_DIR/out" -maxdepth 2 -type f -name 'Godot_v*' ! -name '*.console.*' | head -n 1)"
  if [[ -z "$BIN_FOUND" ]]; then
    echo "[ERROR] No se encontró el binario de Godot dentro del ZIP." >&2
    exit 1
  fi
  sudo mv "$BIN_FOUND" "$GODOT_DIR/godot"
  sudo chmod +x "$GODOT_DIR/godot"
fi
"$GODOT_DIR/godot" --version

# 6. Compilar librust_core.so y play_sector_x_master en modo release
echo "[6/7] Compilando Rust (rust_core + rust_master)..."
CARGO_JOBS_ARGS=()
if (( TOTAL_RAM_MB < 2500 )); then
  echo "      Modo baja RAM: usando cargo -j 1 (puede tardar unos minutos la primera vez)..."
  CARGO_JOBS_ARGS=(-j 1)
fi
(cd "$REPO_DIR/rust_core" && cargo build --release "${CARGO_JOBS_ARGS[@]}")
(cd "$REPO_DIR/rust_master" && cargo build --release "${CARGO_JOBS_ARGS[@]}")

echo "      Refrescando caché de clases GDScript en modo headless..."
"$GODOT_DIR/godot" --headless --path "$REPO_DIR" --import --quit || true

# 7. Configurar /etc/play-sector-x/server.env y servicio systemd
echo "[7/7] Configurando servicio systemd play-sector-x.service..."
chmod +x "$REPO_DIR/deploy/aws/run_server.sh"
sudo mkdir -p "$ENV_DIR"

if [[ ! -f "$ENV_FILE" ]]; then
  SECRET="$(openssl rand -hex 32)"
  DETECTED_IP="${PUBLIC_IP:-}"
  if [[ -z "$DETECTED_IP" ]]; then
    IMDS_TOKEN="$(curl -fsS --max-time 2 -X PUT "http://169.254.169.254/latest/api/token" \
      -H "X-aws-ec2-metadata-token-ttl-seconds: 60" 2>/dev/null || true)"
    if [[ -n "$IMDS_TOKEN" ]]; then
      DETECTED_IP="$(curl -fsS --max-time 2 \
        -H "X-aws-ec2-metadata-token: $IMDS_TOKEN" \
        "http://169.254.169.254/latest/meta-data/public-ipv4" 2>/dev/null || true)"
    fi
  fi
  if [[ -z "$DETECTED_IP" ]]; then
    DETECTED_IP="$(curl -fsS --max-time 3 "https://checkip.amazonaws.com" 2>/dev/null | tr -d '[:space:]' || true)"
  fi

  sudo tee "$ENV_FILE" >/dev/null <<EOF
# Configuración del servidor Play Sector X (AWS EC2)
REPO_DIR=$REPO_DIR
GODOT_BIN=$GODOT_DIR/godot
HTTP_PORT=$HTTP_PORT
PING_PORT=$PING_PORT
GAME_PORT=$GAME_PORT
ROOM_NAME=$ROOM_NAME
MAP_ID=$MAP_ID
MAX_ROOMS=$MAX_ROOMS
# Si cambias de IP al reiniciar la EC2 (sin Elastic IP), déjalo vacío para auto-detección:
PUBLIC_IP=$DETECTED_IP
# Secreto requerido en X-Master-Secret para POST /api/servers/heartbeat y /launch:
PLAY_SECTOR_X_MASTER_SECRET=$SECRET
EOF
  sudo chmod 600 "$ENV_FILE"
  sudo chown "$RUN_USER":"$RUN_USER" "$ENV_FILE"
  echo "      Creado $ENV_FILE con secreto aleatorio seguro."
else
  echo "      Conservando $ENV_FILE existente."
fi

SERVICE_DST="/etc/systemd/system/play-sector-x.service"
sed \
  -e "s|__RUN_USER__|$RUN_USER|g" \
  -e "s|__REPO_DIR__|$REPO_DIR|g" \
  "$REPO_DIR/deploy/aws/play-sector-x.service" | sudo tee "$SERVICE_DST" >/dev/null

sudo systemctl daemon-reload
sudo systemctl enable play-sector-x.service
sudo systemctl restart play-sector-x.service

sleep 2
echo ""
echo "=== ¡INSTALACIÓN COMPLETADA! ==="
echo "Estado:  sudo systemctl status play-sector-x --no-pager"
echo "Logs:    journalctl -u play-sector-x -f"
echo "Salud:   curl -s http://127.0.0.1:${HTTP_PORT}/health"
echo "Salas:   curl -s http://127.0.0.1:${HTTP_PORT}/api/servers"
echo ""
echo "Recuerda abrir en el Security Group de AWS EC2:"
echo "  - TCP ${HTTP_PORT}  (Master Server API)"
echo "  - UDP ${PING_PORT}  (Ping navegador)"
echo "  - UDP ${GAME_PORT}  (Juego ENet — ¡UDP, NO TCP!)"
