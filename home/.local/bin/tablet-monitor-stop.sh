#!/usr/bin/env bash
set -euo pipefail

# Move quaisquer workspaces do monitor virtual de volta para o monitor físico principal
# e remove a saída virtual headless do Hyprland.

STATE_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/tablet-monitor"
OUTPUT_FILE="${STATE_DIR}/output-name"
REQUESTED_NAME="${TABLET_OUTPUT_NAME:-TABLET}"

if [[ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  HYPRLAND_INSTANCE_SIGNATURE="$(ls -t "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr" 2>/dev/null | head -n 1 || true)"
  export HYPRLAND_INSTANCE_SIGNATURE
fi

# Detecta o nome da saída virtual (arquivo de estado ou busca por TABLET / HEADLESS-*)
OUTPUT_NAME=""
if [[ -f "${OUTPUT_FILE}" ]]; then
  OUTPUT_NAME="$(cat "${OUTPUT_FILE}" 2>/dev/null || true)"
fi

if [[ -z "${OUTPUT_NAME}" ]] || ! hyprctl monitors all -j 2>/dev/null | jq -e --arg n "${OUTPUT_NAME}" '.[] | select(.name == $n)' >/dev/null; then
  OUTPUT_NAME="$(hyprctl monitors all -j 2>/dev/null | jq -r --arg req "${REQUESTED_NAME}" '
    ([.[] | select(.name == $req) | .name] +
     [.[] | select(.name | test("^HEADLESS-")) | .name]) | first // empty
  ')"
fi

if [[ -z "${OUTPUT_NAME}" ]]; then
  rm -f "${OUTPUT_FILE}"
  echo "[tablet-monitor-stop] Nenhum monitor virtual ativo para remover."
  exit 0
fi

# Identifica o monitor físico principal (primeiro monitor que não seja o virtual nem HEADLESS-*)
PRIMARY_MONITOR="$(hyprctl monitors -j 2>/dev/null | jq -r --arg virt "${OUTPUT_NAME}" '
  [.[] | select(.name != $virt and (.name | test("^HEADLESS-") | not))] | first | .name // empty
')"

# Preserva o workspace atualmente ativo no monitor principal para não trocar a tela do usuário
PRIMARY_ACTIVE_WS=""
if [[ -n "${PRIMARY_MONITOR}" ]]; then
  PRIMARY_ACTIVE_WS="$(hyprctl monitors -j 2>/dev/null | jq -r --arg p "${PRIMARY_MONITOR}" '
    .[] | select(.name == $p) | .activeWorkspace.id // empty
  ')"

  # Move todos os workspaces abertos no monitor virtual para o monitor físico principal
  mapfile -t VIRTUAL_WORKSPACES < <(hyprctl workspaces -j 2>/dev/null | jq -r --arg virt "${OUTPUT_NAME}" '
    .[] | select(.monitor == $virt) | .id
  ')

  for ws_id in "${VIRTUAL_WORKSPACES[@]:-}"; do
    [[ -n "${ws_id}" ]] || continue
    if ! hyprctl dispatch "hl.dsp.workspace.move({ workspace = \"${ws_id}\", monitor = \"${PRIMARY_MONITOR}\" })" >/dev/null 2>&1; then
      hyprctl dispatch moveworkspacetomonitor "${ws_id} ${PRIMARY_MONITOR}" >/dev/null 2>&1 || true
    fi
  done
fi

# Remove o monitor virtual
hyprctl output remove "${OUTPUT_NAME}" >/dev/null 2>&1 || true
rm -f "${OUTPUT_FILE}" "${STATE_DIR}/monitor.lua"

# Restaura a barra lateral do Omacale no TABLET caso tenha sido ocultada pelo modo idle
if [[ -x "${HOME}/.config/omarchy/plugins/vz.tablet-idle/tablet-bar-toggle.sh" ]]; then
  "${HOME}/.config/omarchy/plugins/vz.tablet-idle/tablet-bar-toggle.sh" show "${OUTPUT_NAME}" >/dev/null 2>&1 || true
fi

# Garante que o monitor principal volte ao workspace que estava focado antes
if [[ -n "${PRIMARY_MONITOR}" && -n "${PRIMARY_ACTIVE_WS}" ]]; then
  hyprctl dispatch "hl.dsp.focus({ workspace = \"${PRIMARY_ACTIVE_WS}\" })" >/dev/null 2>&1 || true
fi

echo "[tablet-monitor-stop] Monitor virtual ${OUTPUT_NAME} removido; workspaces preservados em ${PRIMARY_MONITOR:-principal}."
