#!/usr/bin/env bash
# Salva os últimos N segundos do replay buffer do GPU Screen Recorder.
# Uso: gsr-clip.sh [segundos]   (padrão: 60)
set -u

SOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gsr.sock"
SECONDS_TO_SAVE="${1:-60}"

if ! gsr-cli -ipc "$SOCK" status 2>/dev/null | grep -q '^running$'; then
  notify-send -u critical "Clip de jogo" "Replay buffer não está rodando (gsr-replay.service)" 2>/dev/null
  echo "ERRO: replay buffer não está rodando" >&2
  exit 1
fi

OUT=$(gsr-cli -ipc "$SOCK" save-replay "$SECONDS_TO_SAVE" 2>&1)
RC=$?

if [ "$RC" -eq 0 ]; then
  notify-send -i video-x-generic "Clip salvo (${SECONDS_TO_SAVE}s)" "$OUT" 2>/dev/null
else
  notify-send -u critical "Falha ao salvar clip" "$OUT" 2>/dev/null
fi

echo "$OUT"
exit "$RC"
