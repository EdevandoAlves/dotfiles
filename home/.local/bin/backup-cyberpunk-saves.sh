#!/usr/bin/env bash
# Backup dos saves do Cyberpunk 2077 (Steam/Proton, prefixo 1091500).
# Mantém os 10 backups mais recentes em ~/Backups/cyberpunk-2077/.
set -euo pipefail

SAVES="$HOME/.local/share/Steam/steamapps/compatdata/1091500/pfx/drive_c/users/steamuser/Saved Games/CD Projekt Red/Cyberpunk 2077"
DEST="$HOME/Backups/cyberpunk-2077"

if [ ! -d "$SAVES" ]; then
  echo "ERRO: pasta de saves não encontrada:" >&2
  echo "  $SAVES" >&2
  exit 1
fi

mkdir -p "$DEST"
OUT="$DEST/saves-$(date +%Y%m%d-%H%M%S).tar.zst"
tar --zstd -cf "$OUT" -C "$(dirname "$SAVES")" "Cyberpunk 2077"

# Rotação: mantém apenas os 10 mais recentes
ls -1t "$DEST"/saves-*.tar.zst | tail -n +11 | xargs -r rm --

echo "Backup OK: $OUT ($(du -h "$OUT" | cut -f1))"
