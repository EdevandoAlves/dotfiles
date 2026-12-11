#!/usr/bin/env bash
set -euo pipefail

# Cria e posiciona um monitor virtual headless no Hyprland (Omarchy/Lua)
# para ser usado como segundo monitor estendido via Sunshine + Artemis/Moonlight.

STATE_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/tablet-monitor"
OUTPUT_FILE="${STATE_DIR}/output-name"
REQUESTED_NAME="${TABLET_OUTPUT_NAME:-TABLET}"

# Usa dimensões e FPS enviados pelo cliente Sunshine/Artemis, com fallback seguro
WIDTH="${SUNSHINE_CLIENT_WIDTH:-1920}"
HEIGHT="${SUNSHINE_CLIENT_HEIGHT:-1200}"
FPS="${SUNSHINE_CLIENT_FPS:-60}"

# Sanitiza valores numéricos recebidos do cliente
[[ "${WIDTH}" =~ ^[0-9]+$ ]] || WIDTH=1920
[[ "${HEIGHT}" =~ ^[0-9]+$ ]] || HEIGHT=1200
[[ "${FPS}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || FPS=60

mkdir -p "${STATE_DIR}"

# Garante acesso ao socket do Hyprland mesmo quando disparado pelo serviço Sunshine
if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  HYPRLAND_INSTANCE_SIGNATURE="$(ls -t "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr" 2>/dev/null | head -n 1 || true)"
  export HYPRLAND_INSTANCE_SIGNATURE
fi

# Calcula escala limpa (divisores de 1/120 compatíveis com Hyprland)
compute_scale() {
  local w="$1" h="$2" target="$3"
  awk -v scale="$target" -v width="$w" -v height="$h" '
    function gcd(a, b, t) { while (b) { t = a % b; a = b; b = t } return a }
    BEGIN {
      g = gcd(width * 120, height * 120)
      k = int(scale * 120 + 0.5)
      if (k < 120) k = 120
      if (k > g) k = g
      while (g % k != 0) k++
      printf "%g\n", k / 120
    }'
}

if [[ -n "${TABLET_MONITOR_SCALE:-}" ]]; then
  SCALE="$(compute_scale "${WIDTH}" "${HEIGHT}" "${TABLET_MONITOR_SCALE}")"
elif (( WIDTH >= 2400 )); then
  SCALE="$(compute_scale "${WIDTH}" "${HEIGHT}" "1.25")"
else
  SCALE="1"
fi

# Verifica se já existe uma saída virtual (TABLET ou HEADLESS-*)
detect_virtual_output() {
  hyprctl monitors all -j 2>/dev/null | jq -r --arg req "${REQUESTED_NAME}" '
    ([.[] | select(.name == $req) | .name] +
     [.[] | select(.name | test("^HEADLESS-")) | .name]) | first // empty
  '
}

OUTPUT_NAME="$(detect_virtual_output)"

if [[ -z "${OUTPUT_NAME}" ]]; then
  hyprctl output create headless "${REQUESTED_NAME}" >/dev/null
  # Aguarda o Hyprland registrar a nova saída virtual
  for _ in $(seq 1 20); do
    OUTPUT_NAME="$(detect_virtual_output)"
    [[ -n "${OUTPUT_NAME}" ]] && break
    sleep 0.1
  done
fi

if [[ -z "${OUTPUT_NAME}" ]]; then
  echo "[tablet-monitor-start] ERRO: não foi possível detectar o monitor virtual criado." >&2
  exit 1
fi

printf '%s\n' "${OUTPUT_NAME}" > "${OUTPUT_FILE}"

# Aplica resolução, FPS, escala e posicionamento abaixo do monitor principal
# mantendo o monitor físico principal intacto (Hyprland 0.57 Lua via hyprctl eval, com fallback)
MODE="${WIDTH}x${HEIGHT}@${FPS}"
LUA_CMD="hl.monitor({ output = \"${OUTPUT_NAME}\", mode = \"${MODE}\", position = \"auto-down\", scale = ${SCALE} })"

# Persiste a regra enquanto o tablet estiver conectado para sobreviver a hyprctl reload
printf '%s\n' "${LUA_CMD}" > "${STATE_DIR}/monitor.lua"

if ! hyprctl eval "${LUA_CMD}" >/dev/null 2>&1; then
  hyprctl keyword monitor "${OUTPUT_NAME},${MODE},auto-down,${SCALE}" >/dev/null 2>&1 || true
fi

# Pequena pausa para o Wayland/wlr anunciar o modo final ao Sunshine antes da captura iniciar
sleep 0.4

echo "[tablet-monitor-start] Monitor virtual ativo: ${OUTPUT_NAME} (${MODE}, auto-down, scale ${SCALE})"
