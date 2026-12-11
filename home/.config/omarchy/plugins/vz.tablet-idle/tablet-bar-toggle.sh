#!/usr/bin/env bash
set -euo pipefail

# Oculta ou restaura a barra lateral do Omacale SOMENTE no monitor TABLET
# via bar.excludedScreens em ~/.config/omacale/settings.json (preservando symlink).

ACTION="${1:-show}"
SCREEN="${2:-TABLET}"
SETTINGS_LINK="${HOME}/.config/omacale/settings.json"

[[ -e "${SETTINGS_LINK}" ]] || exit 0
TARGET="$(readlink -f "${SETTINGS_LINK}")"

if [[ "${ACTION}" == "hide" ]]; then
  has_screen="$(jq -r --arg s "${SCREEN}" '(.bar.excludedScreens // []) | index($s) != null' "${TARGET}" 2>/dev/null || echo "false")"
  [[ "${has_screen}" == "true" ]] && exit 0
  tmp="${TARGET}.tmp.$$"
  jq --arg s "${SCREEN}" '.bar.excludedScreens = ((.bar.excludedScreens // []) + [$s] | unique)' "${TARGET}" > "${tmp}" && mv "${tmp}" "${TARGET}"
else
  has_screen="$(jq -r --arg s "${SCREEN}" '(.bar.excludedScreens // []) | index($s) != null' "${TARGET}" 2>/dev/null || echo "false")"
  [[ "${has_screen}" == "false" ]] && exit 0
  tmp="${TARGET}.tmp.$$"
  jq --arg s "${SCREEN}" '.bar.excludedScreens = ((.bar.excludedScreens // []) | map(select(. != $s)))' "${TARGET}" > "${tmp}" && mv "${tmp}" "${TARGET}"
fi
