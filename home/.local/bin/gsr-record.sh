#!/usr/bin/env bash
# Inicia/para uma gravação de sessão (até você parar), mantendo o replay buffer ativo.
# Uso: gsr-record.sh   (uma tecla alterna início/fim)
set -u

SOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gsr.sock"
FLAG="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gsr-recording.active"

if ! gsr-cli -ipc "$SOCK" status 2>/dev/null | grep -q '^running$'; then
  notify-send -u critical "Gravação" "Replay buffer não está rodando (gsr-replay.service)" 2>/dev/null
  echo "ERRO: replay buffer não está rodando" >&2
  exit 1
fi

if [ -f "$FLAG" ]; then
  OUT=$(gsr-cli -ipc "$SOCK" stop-replay-recording 2>&1)
  RC=$?
  rm -f "$FLAG"
  if [ "$RC" -eq 0 ]; then
    notify-send -i video-x-generic "Gravação salva" "$OUT" 2>/dev/null
  else
    notify-send -u critical "Falha ao parar gravação" "$OUT" 2>/dev/null
  fi
  echo "$OUT"
  exit "$RC"
else
  OUT=$(gsr-cli -ipc "$SOCK" start-replay-recording 2>&1)
  RC=$?
  if [ "$RC" -eq 0 ]; then
    touch "$FLAG"
    notify-send -i media-record "Gravação iniciada" "SUPER + , para parar e salvar" 2>/dev/null
  else
    notify-send -u critical "Falha ao iniciar gravação" "$OUT" 2>/dev/null
  fi
  echo "$OUT"
  exit "$RC"
fi
