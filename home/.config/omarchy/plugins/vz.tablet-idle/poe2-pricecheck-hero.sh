#!/usr/bin/env bash
set -euo pipefail

# Abre ou fecha o Exiled Exchange 2 (Price Check) encaixado EXATAMENTE na área
# Hero esquerda do monitor TABLET (mantendo relógio/clima embaixo e hardware/mídia à direita).
#
# IMPORTANTE: o Exiled Exchange 2 DEVE rodar em X11 (--ozone-platform=x11) SEM --no-overlay
# para que o electron-overlay-window monitore o foco do Path of Exile 2 e registre Ctrl+D.
# Quando o Chromium abre http://127.0.0.1:<porta> no Hero do TABLET, ele se registra via
# WebSocket como cliente ativo (isOverlay=false) — então apertar Ctrl+D no PoE 2 envia o
# Price Check direto para o Hero do TABLET sem roubar foco do jogo!

ACTION="${1:-toggle}"
TOOLS_DIR="${HOME}/.local/share/poe2-tools"
STATE_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/poe2-tools"
EE2_BIN="${TOOLS_DIR}/exiled-exchange-2.AppImage"
EE2_PID_FILE="${STATE_DIR}/ee2.pid"
EE2_LOG="${STATE_DIR}/ee2.log"
KIOSK_PROFILE="${STATE_DIR}/ee2-kiosk-profile"
FF_PROFILE="${STATE_DIR}/ee2-firefox-profile"
CLASS_NAME="poe2-hero-pricecheck"

mkdir -p "${STATE_DIR}"
unset ELECTRON_RUN_AS_NODE OZONE_PLATFORM
export ELECTRON_OZONE_PLATFORM_HINT=x11

find_hero_window_addr() {
  hyprctl clients -j 2>/dev/null | jq -r --arg cls "${CLASS_NAME}" '
    .[] | select(.class == $cls or (.class | test("^chrome-127\\.0\\.0\\.1"))) | .address
  ' | head -n 1
}

close_hero() {
  local addr
  addr="$(find_hero_window_addr || true)"
  if [[ -n "${addr}" ]]; then
    hyprctl dispatch "hl.dsp.window.close({ window = \"address:${addr}\" })" >/dev/null 2>&1 || true
  fi
}

get_running_ee2_port() {
  local line pid port
  line="$(ss -tlnp 2>/dev/null | grep -m1 '"exiled-exchange"' || true)"
  [[ -z "${line}" ]] && return 0
  pid="$(sed -n 's/.*pid=\([0-9]\+\).*/\1/p' <<<"${line}")"
  if [[ -n "${pid}" && -r "/proc/${pid}/cmdline" ]]; then
    # Se estiver rodando com --no-overlay, Ctrl+D não registra — reinicia em modo completo
    if tr '\0' ' ' < "/proc/${pid}/cmdline" | grep -q -- '--no-overlay'; then
      kill -TERM "${pid}" 2>/dev/null || true
      sleep 0.5
      return 0
    fi
  fi
  port="$(awk '{a=$4; sub(/.*:/, "", a); if (a ~ /^[0-9]+$/) print a}' <<<"${line}")"
  printf '%s' "${port}"
}

ensure_ee2_url() {
  local port=""
  port="$(get_running_ee2_port || true)"

  if [[ -z "${port}" ]]; then
    # Roda em X11 SEM --no-overlay para registrar Ctrl+D quando PoE 2 estiver focado
    setsid env -u ELECTRON_RUN_AS_NODE -u OZONE_PLATFORM \
      ELECTRON_OZONE_PLATFORM_HINT=x11 \
      "${EE2_BIN}" --ozone-platform=x11 >"${EE2_LOG}" 2>&1 < /dev/null &
    printf '%s\n' "$!" > "${EE2_PID_FILE}"

    for _ in $(seq 1 30); do
      port="$(ss -tlnp 2>/dev/null | awk '/"exiled-exchange"/ {a=$4; sub(/.*:/, "", a); if (a ~ /^[0-9]+$/) {print a; exit}}' || true)"
      [[ -n "${port}" ]] && break
      sleep 0.25
    done
  fi

  printf 'http://127.0.0.1:%s\n' "${port:-8584}"
}

prepare_firefox_profile() {
  mkdir -p "${FF_PROFILE}/chrome"
  cat > "${FF_PROFILE}/user.js" <<'EOF'
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("trailhead.firstrun.didSeeAboutWelcome", true);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("browser.sessionstore.resume_from_crash", false);
user_pref("layout.css.prefers-color-scheme.content-override", 0);
user_pref("ui.systemUsesDarkTheme", 1);
EOF
  cat > "${FF_PROFILE}/chrome/userChrome.css" <<'EOF'
#navigator-toolbox, #TabsToolbar, #nav-bar, #PersonalToolbar, #titlebar {
  visibility: collapse !important;
  height: 0 !important;
}
:root, #main-window, #browser, #appcontent, tabpanels {
  background: #0E1012 !important;
}
EOF
}

build_browser_cmd() {
  local url="$1"
  local bin=""
  for candidate in /usr/bin/chromium /usr/bin/google-chrome-stable /usr/bin/brave; do
    if [[ -x "${candidate}" ]]; then
      bin="${candidate}"
      break
    fi
  done

  if [[ -n "${bin}" ]]; then
    mkdir -p "${KIOSK_PROFILE}"
    printf '%s --ozone-platform=wayland --app=%s --user-data-dir=%s --class=%s' \
      "${bin}" "${url}" "${KIOSK_PROFILE}" "${CLASS_NAME}"
    return 0
  fi

  if [[ -x /usr/bin/firefox ]]; then
    prepare_firefox_profile
    printf 'env MOZ_ENABLE_WAYLAND=1 /usr/bin/firefox --no-remote --profile %s --name %s --class %s --new-window %s' \
      "${FF_PROFILE}" "${CLASS_NAME}" "${CLASS_NAME}" "${url}"
    return 0
  fi

  return 1
}

open_hero() {
  local existing
  existing="$(find_hero_window_addr || true)"
  if [[ -n "${existing}" ]]; then
    return 0
  fi

  local url
  url="$(ensure_ee2_url)"

  local cmd
  cmd="$(build_browser_cmd "${url}")" || exit 1

  local mon_json
  mon_json="$(hyprctl monitors -j 2>/dev/null | jq -c '.[] | select(.name == "TABLET")' || true)"
  if [[ -z "${mon_json}" ]]; then
    hyprctl dispatch "hl.dsp.exec_cmd(\"${cmd}\", { workspace = \"4 silent\" })" >/dev/null 2>&1 || true
    return 0
  fi

  local ws_id
  ws_id="$(jq -r '.activeWorkspace.id' <<<"${mon_json}")"
  hyprctl dispatch "hl.dsp.exec_cmd(\"${cmd}\", { workspace = \"${ws_id} silent\" })" >/dev/null 2>&1 || true
}

case "${ACTION}" in
  open)
    open_hero
    ;;
  close)
    close_hero
    ;;
  toggle)
    if [[ -n "$(find_hero_window_addr || true)" ]]; then
      close_hero
    else
      open_hero
    fi
    ;;
esac
