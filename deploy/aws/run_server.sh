#!/usr/bin/env bash
set -euo pipefail

# Arranque del Master Server Rust + 1 sala dedicada Godot headless.
# Lee variables desde /etc/play-sector-x/server.env (o del entorno actual).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="${REPO_DIR:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
GODOT_BIN="${GODOT_BIN:-/opt/godot/godot}"
MASTER_BIN="${MASTER_BIN:-$REPO_DIR/rust_master/target/release/play_sector_x_master}"

HTTP_PORT="${HTTP_PORT:-8787}"
PING_PORT="${PING_PORT:-8788}"
GAME_PORT="${GAME_PORT:-8910}"
ROOM_NAME="${ROOM_NAME:-Play Sector X AWS #1}"
MAP_ID="${MAP_ID:-caspian_frontier_1km}"
MAX_ROOMS="${MAX_ROOMS:-1}"

detect_public_ip() {
  local token ip
  # IMDSv2 (estándar en AWS EC2 moderno)
  token="$(curl -fsS --max-time 2 -X PUT "http://169.254.169.254/latest/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 60" 2>/dev/null || true)"
  if [[ -n "$token" ]]; then
    ip="$(curl -fsS --max-time 2 \
      -H "X-aws-ec2-metadata-token: $token" \
      "http://169.254.169.254/latest/meta-data/public-ipv4" 2>/dev/null || true)"
    if [[ -n "$ip" ]]; then
      echo "$ip"
      return 0
    fi
  fi
  curl -fsS --max-time 3 "https://checkip.amazonaws.com" 2>/dev/null | tr -d '[:space:]' || true
}

if [[ -z "${PUBLIC_IP:-}" ]]; then
  PUBLIC_IP="$(detect_public_ip)"
fi

if [[ ! -x "$MASTER_BIN" ]]; then
  echo "[ERROR] No se encontró el binario $MASTER_BIN. Ejecuta setup_aws.sh primero." >&2
  exit 1
fi

if [[ ! -x "$GODOT_BIN" ]]; then
  echo "[ERROR] No se encontró Godot en $GODOT_BIN. Ejecuta setup_aws.sh primero." >&2
  exit 1
fi

ARGS=(
  "--http-port=$HTTP_PORT"
  "--ping-port=$PING_PORT"
  "--game-port=$GAME_PORT"
  "--godot=$GODOT_BIN"
  "--project=$REPO_DIR"
  "--spawn-default"
  "--name=$ROOM_NAME"
  "--map=$MAP_ID"
  "--max-rooms=$MAX_ROOMS"
)

if [[ -n "${PUBLIC_IP:-}" ]]; then
  ARGS+=("--public-ip=$PUBLIC_IP")
  echo "[run_server] Usando PUBLIC_IP=$PUBLIC_IP"
else
  echo "[run_server] AVISO: No se detectó PUBLIC_IP. Edita /etc/play-sector-x/server.env." >&2
fi

export PLAY_SECTOR_X_MASTER_SECRET="${PLAY_SECTOR_X_MASTER_SECRET:-}"
cd "$REPO_DIR"
exec "$MASTER_BIN" "${ARGS[@]}"
