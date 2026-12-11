#!/usr/bin/env bash
set -euo pipefail

# Executor de ações táteis do vz.tablet-idle (Deck, Mixer PipeWire, Tarefas, PoE 2, BPB).

CMD="${1:-}"
PLUGIN_DIR="$(cd "$(dirname "$0")" && pwd)"
STATE_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/vz-tablet-idle"
TASKS_FILE="${PLUGIN_DIR}/notes/tasks.md"

mkdir -p "${STATE_DIR}"

case "${CMD}" in
  mic-toggle)
    omarchy-audio-input-mute >/dev/null 2>&1 || wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle >/dev/null 2>&1 || true
    ;;
  sink-mute)
    wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle >/dev/null 2>&1 || true
    ;;
  sink-vol)
    PCT="${2:-50}"
    wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ "${PCT}%" >/dev/null 2>&1 || true
    ;;
  sink-switch)
    omarchy-audio-output-switch >/dev/null 2>&1 || true
    ;;
  stream-vol)
    SID="${2:-}"
    PCT="${3:-50}"
    [[ -n "${SID}" ]] && pactl set-sink-input-volume "${SID}" "${PCT}%" >/dev/null 2>&1 || true
    ;;
  stream-mute)
    SID="${2:-}"
    [[ -n "${SID}" ]] && pactl set-sink-input-mute "${SID}" toggle >/dev/null 2>&1 || true
    ;;
  dnd-toggle)
    omarchy-shell notifications toggleDnd >/dev/null 2>&1 || true
    ;;
  screenshot)
    setsid omarchy-capture-screenshot fullscreen save >/dev/null 2>&1 < /dev/null &
    ;;
  record-toggle)
    if pgrep -x gpu-screen-recorder >/dev/null 2>&1 || pgrep -x wf-recorder >/dev/null 2>&1; then
      omarchy-capture-screenrecording --stop-recording >/dev/null 2>&1 || true
    else
      setsid omarchy-capture-screenrecording --fullscreen --with-desktop-audio >/dev/null 2>&1 < /dev/null &
    fi
    ;;
  task-toggle)
    LINE_IDX="${2:-0}"
    python3 - "${TASKS_FILE}" "${LINE_IDX}" <<'PY'
import re, sys
from pathlib import Path
p = Path(sys.argv[1])
idx = int(sys.argv[2])
if not p.exists():
    sys.exit(0)
lines = p.read_text(encoding="utf-8").splitlines()
if 0 <= idx < len(lines):
    line = lines[idx]
    if re.match(r"^\s*-\s*\[\s\]", line):
        lines[idx] = re.sub(r"-\s*\[\s\]", "- [x]", line, count=1)
    elif re.match(r"^\s*-\s*\[[xX]\]", line):
        lines[idx] = re.sub(r"-\s*\[[xX]\]", "- [ ]", line, count=1)
    p.write_text("\n".join(lines) + "\n", encoding="utf-8")
PY
    ;;
  # --- PoE 2: checklist de bônus permanentes da campanha ---
  poe2-bonus-toggle)
    BID="${2:-}"
    [[ -z "${BID}" ]] && exit 0
    python3 - "${STATE_DIR}/poe2-bonuses.json" "${BID}" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
bid = sys.argv[2]
done = []
if p.exists():
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
        raw = d.get("done")
        if isinstance(raw, list):
            done = [str(x) for x in raw]
    except Exception:
        done = []
if bid in done:
    done.remove(bid)
else:
    done.append(bid)
p.parent.mkdir(parents=True, exist_ok=True)
p.write_text(json.dumps({"done": done}) + "\n", encoding="utf-8")
PY
    ;;
  poe2-bonus-reset)
    mkdir -p "${STATE_DIR}"
    printf '{"done": []}\n' > "${STATE_DIR}/poe2-bonuses.json"
    ;;
  poe2-copy)
    TEXT="${2:-}"
    if [[ -n "${TEXT}" ]]; then
      printf '%s' "${TEXT}" | wl-copy >/dev/null 2>&1 || true
      if [[ -n "${DISPLAY:-}" ]] && command -v xclip >/dev/null 2>&1; then
        printf '%s' "${TEXT}" | xclip -selection clipboard >/dev/null 2>&1 || true
      fi
    fi
    ;;
  # --- Backpack Battles: estado persistente da run (round/pins/checklist) ---
  bpb-round)
    SUB="${2:-reset}"
    python3 - "${STATE_DIR}/bpb-state.json" "${SUB}" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
sub = sys.argv[2]
st = {"round": 1, "pinned": [], "checked": {}}
if p.exists():
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
        if isinstance(d, dict):
            for k in st:
                if isinstance(d.get(k), type(st[k])):
                    st[k] = d[k]
    except Exception:
        pass
try:
    rnd = int(st.get("round", 1))
except (TypeError, ValueError):
    rnd = 1
if sub == "prev":
    rnd = max(1, rnd - 1)
elif sub == "next":
    rnd = min(18, rnd + 1)
else:  # reset
    rnd = 1
    st["pinned"], st["checked"] = [], {}
st["round"] = max(1, min(18, rnd))
p.parent.mkdir(parents=True, exist_ok=True)
p.write_text(json.dumps(st) + "\n", encoding="utf-8")
PY
    ;;
  bpb-pin-toggle)
    RID="${2:-}"
    [[ -z "${RID}" ]] && exit 0
    python3 - "${STATE_DIR}/bpb-state.json" "${RID}" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
rid = sys.argv[2]
st = {"round": 1, "pinned": [], "checked": {}}
if p.exists():
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
        if isinstance(d, dict):
            for k in st:
                if isinstance(d.get(k), type(st[k])):
                    st[k] = d[k]
    except Exception:
        pass
pinned = [str(x) for x in st.get("pinned", [])]
checked = {str(k): bool(v) for k, v in st.get("checked", {}).items()}

def _drop_keys(key):
    for k in [k for k in checked if k == key or k.startswith(key + ":")]:
        del checked[k]

if rid in pinned:
    pinned.remove(rid)
    _drop_keys(rid)
else:
    pinned.append(rid)
    if len(pinned) > 3:
        _drop_keys(pinned.pop(0))
st["pinned"], st["checked"] = pinned, checked
p.parent.mkdir(parents=True, exist_ok=True)
p.write_text(json.dumps(st) + "\n", encoding="utf-8")
PY
    ;;
  bpb-ing-toggle)
    KEY="${2:-}"
    [[ -z "${KEY}" ]] && exit 0
    python3 - "${STATE_DIR}/bpb-state.json" "${KEY}" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
key = sys.argv[2]
st = {"round": 1, "pinned": [], "checked": {}}
if p.exists():
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
        if isinstance(d, dict):
            for k in st:
                if isinstance(d.get(k), type(st[k])):
                    st[k] = d[k]
    except Exception:
        pass
checked = {str(k): bool(v) for k, v in st.get("checked", {}).items()}
checked[key] = not bool(checked.get(key, False))
st["checked"] = checked
p.parent.mkdir(parents=True, exist_ok=True)
p.write_text(json.dumps(st) + "\n", encoding="utf-8")
PY
    ;;
  # --- Quick Scene: Foco / Jogos / Chill ---
  scene-foco)
    omarchy-shell -q notifications setDnd true >/dev/null 2>&1 || true
    powerprofilesctl set balanced >/dev/null 2>&1 || true
    printf 'foco\n' > "${STATE_DIR}/active-scene.txt"
    ;;
  scene-jogos)
    omarchy-shell -q notifications setDnd true >/dev/null 2>&1 || true
    powerprofilesctl set performance >/dev/null 2>&1 || true
    SINK="$(pactl list short sinks 2>/dev/null | awk '$0 ~ /analog-stereo/ && $0 !~ /aloop/ {print $2; exit}')"
    [[ -n "${SINK}" ]] && pactl set-default-sink "${SINK}" >/dev/null 2>&1 || true
    printf 'jogos\n' > "${STATE_DIR}/active-scene.txt"
    ;;
  scene-chill)
    omarchy-shell -q notifications setDnd false >/dev/null 2>&1 || true
    powerprofilesctl set balanced >/dev/null 2>&1 || true
    SINK="$(pactl list short sinks 2>/dev/null | awk 'tolower($0) ~ /hdmi/ {print $2; exit}')"
    [[ -n "${SINK}" ]] && pactl set-default-sink "${SINK}" >/dev/null 2>&1 || true
    if command -v playerctl >/dev/null 2>&1; then
      playerctl play >/dev/null 2>&1 || true
    fi
    printf 'chill\n' > "${STATE_DIR}/active-scene.txt"
    ;;
  # --- Modo noturno: persiste preferência ("auto" | "on" | "off") entre recargas ---
  night-pref)
    VAL="${2:-auto}"
    case "${VAL}" in
      auto|on|off) ;;
      *) VAL="auto" ;;
    esac
    printf '%s\n' "${VAL}" > "${STATE_DIR}/night-mode-pref.txt"
    ;;
  # --- Notificações: marcar como lidas / limpar tudo ---
  notif-mark-read|notif-clear-all)
    date +%s.%N > "${STATE_DIR}/notif-seen-ts.txt" 2>/dev/null \
      || python3 -c 'import time; print(time.time())' > "${STATE_DIR}/notif-seen-ts.txt"
    if [[ "${CMD}" == "notif-clear-all" ]]; then
      omarchy-shell -q notifications dismissAll >/dev/null 2>&1 || true
    fi
    ;;
  # --- Lembretes ---
  reminder-open)
    omarchy-shell -q shell summon omarchy.reminders '{}' >/dev/null 2>&1 || true
    ;;
esac
