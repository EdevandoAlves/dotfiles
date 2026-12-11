#!/usr/bin/env python3
"""
Status unificado do Deck Tátil + Mixer PipeWire + Detector Multi-Game + Foco (Tarefas).
Adicionalmente: rede... (ver telemetry.sh) — aqui: notificações, lembretes, Dev/Agent Pulse,
perfil de energia, night light e cena ativa.
Executado pelo vz.tablet-idle a cada ~2.5s (execução típica < 40ms, limite prático < 300ms).
"""

import json
import os
import re
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HOME = Path.home()
STATE_HOME = Path(os.environ.get("XDG_STATE_HOME") or (HOME / ".local/state"))
PLUGIN_DIR = Path(__file__).resolve().parent
NOTES_DIR = PLUGIN_DIR / "notes"
QUIET_FILE = STATE_HOME / "omarchy" / "notifications" / "quiet.json"

PLUGIN_STATE_DIR = STATE_HOME / "vz-tablet-idle"
BPB_STATE_FILE = PLUGIN_STATE_DIR / "bpb-state.json"
LIVE_NOTIF_FILE = STATE_HOME / "omarchy" / "notifications" / "live.json"
HIST_NOTIF_FILE = STATE_HOME / "omarchy" / "notifications" / "history.json"
SEEN_TS_FILE = PLUGIN_STATE_DIR / "notif-seen-ts.txt"
ACTIVE_SCENE_FILE = PLUGIN_STATE_DIR / "active-scene.txt"
NIGHT_PREF_FILE = PLUGIN_STATE_DIR / "night-mode-pref.txt"

SUNSHINE_STREAM_SUMMARIES = ("stream started", "stream paused")

AGENT_LABELS = (
    ("claude", "Claude"),
    ("codex", "Codex"),
    ("t3code", "T3"),
    ("t3-code", "T3"),
    ("antigravity", "AGY"),
    ("opencode", "OpenCode"),
)

DEV_PORT_RANGES = ((3000, 3099), (4000, 4399), (5173, 5199), (8000, 8099))
DEV_PORT_SINGLE = {8888, 5432, 6379}
PORT_EXCLUDE_PROCS = ("steamwebhelper", "steam", "sunshine", "cupsd")

GIT_TERMINAL_CLASSES = {"alacritty", "kitty", "ghostty", "foot", "code", "cursor", "t3code", "zed", "nvim"}

ALERT_PATTERNS = (
    "t3", "claude", "codex", "opencode", "antigravity",
    "build", "omarchy-action", "cargo", "npm", "pytest",
)

KNOWN_APP_NAMES = {
    "steam_app_2694490": ("poe2", "Path of Exile 2", "poe2"),
    "steam_app_2427700": ("backpack-battles", "Backpack Battles", "backpack-battles"),
    "steam_app_1091500": ("generic", "Cyberpunk 2077", "cyberpunk-2077"),
    "steam_app_292030": ("generic", "The Witcher 3", "the-witcher-3"),
}


def run_cmd(cmd, timeout=1.2):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.stdout.strip()
    except Exception:
        return ""


def sanitize(text, limit):
    """Texto seguro para JSON: remove newlines/controle, colapsa espaços, limita tamanho."""
    s = re.sub(r"[\x00-\x1f\x7f]+", " ", str(text or ""))
    s = re.sub(r"\s+", " ", s).strip()
    return s[:limit]


def parse_wpctl_vol(out: str):
    # "Volume: 0.90" or "Volume: 0.90 [MUTED]"
    muted = "MUTED" in out
    vol = 0
    m = re.search(r"Volume:\s*([0-9.]+)", out)
    if m:
        try:
            vol = max(0, min(150, int(round(float(m.group(1)) * 100))))
        except Exception:
            pass
    return vol, muted


def read_audio():
    mic_out = run_cmd(["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"])
    _, mic_muted = parse_wpctl_vol(mic_out)

    sink_out = run_cmd(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
    sink_vol, sink_muted = parse_wpctl_vol(sink_out)

    sink_label = "Áudio"
    def_sink = run_cmd(["pactl", "get-default-sink"])
    if def_sink:
        low = def_sink.lower()
        if "hdmi" in low or "displayport" in low or "tu106" in low:
            sink_label = "HDMI"
        elif "analog" in low or "headset" in low or "usb" in low or "bluetooth" in low or "bluez" in low:
            sink_label = "Fone"
        elif "loopback" in low:
            sink_label = "Loop"
        else:
            sink_label = def_sink.split(".")[-1][:10]

    streams = []
    raw_inputs = run_cmd(["pactl", "-f", "json", "list", "sink-inputs"])
    if raw_inputs:
        try:
            arr = json.loads(raw_inputs)
            by_name = {}
            for s in arr:
                props = s.get("properties") or {}
                name = str(
                    props.get("application.name")
                    or props.get("media.name")
                    or props.get("node.name")
                    or "App"
                ).strip()
                if not name or name.lower() in ("pipewire", "wireplumber", "quickshell"):
                    continue
                # Normaliza nomes comuns
                if "chromium" in name.lower():
                    name = "Chromium"
                elif "firefox" in name.lower():
                    name = "Firefox"
                elif "discord" in name.lower() or "vesktop" in name.lower():
                    name = "Discord"
                elif "limusic" in name.lower():
                    name = "Limusic"
                elif "pathofexile" in name.lower() or "path of exile" in name.lower():
                    name = "PoE 2"
                elif "wine" in name.lower() or "fmod" in name.lower():
                    mname = str(props.get("media.name") or "").strip()
                    name = mname[:16] if mname and mname.lower() != "audio stream" else "Jogo"

                idx = int(s.get("index", 0))
                muted = bool(s.get("mute", False))
                corked = bool(s.get("corked", False))
                vol_pct = 100
                vol_obj = s.get("volume") or {}
                if isinstance(vol_obj, dict) and vol_obj:
                    first_ch = next(iter(vol_obj.values()))
                    vp = str(first_ch.get("value_percent") or "100%").replace("%", "").strip()
                    if vp.isdigit():
                        vol_pct = max(0, min(150, int(vp)))

                # Prioriza stream ativo (não-corked) ao deduplicar por nome
                prev = by_name.get(name)
                if prev is None or (prev["corked"] and not corked):
                    by_name[name] = {
                        "id": idx,
                        "name": name[:16],
                        "vol": vol_pct,
                        "muted": muted,
                        "corked": corked,
                    }
            # Ordena: ativos primeiro, depois alfabético; máximo 3
            ordered = sorted(by_name.values(), key=lambda x: (x["corked"], x["name"].lower()))
            streams = [
                {"id": x["id"], "name": x["name"], "vol": x["vol"], "muted": x["muted"]}
                for x in ordered[:3]
            ]
        except Exception:
            pass

    return mic_muted, sink_muted, sink_vol, sink_label, streams


def read_dnd() -> bool:
    if QUIET_FILE.exists():
        try:
            d = json.loads(QUIET_FILE.read_text(encoding="utf-8"))
            return bool(d.get("dnd", False))
        except Exception:
            pass
    out = run_cmd(["omarchy-shell", "notifications", "isDnd"])
    return out.lower() == "on"


def is_recording() -> bool:
    out = run_cmd(["pgrep", "-x", "gpu-screen-recorder"])
    if out:
        return True
    out2 = run_cmd(["pgrep", "-x", "wf-recorder"])
    return bool(out2)


def slugify(text: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return s or "game"


def fetch_clients():
    """hyprctl é consultado UMA única vez por execução; clientes são reutilizados
    pelo detector de jogos e pelo Dev/Agent Pulse (git)."""
    raw = run_cmd(["hyprctl", "clients", "-j"])
    if not raw:
        return []
    try:
        clients = json.loads(raw)
        return clients if isinstance(clients, list) else []
    except Exception:
        return []


def detect_active_game(clients):
    if not clients:
        return {"id": "none", "title": "", "slug": ""}

    # Prioridade: jogos com painel dedicado primeiro
    generic_candidate = None
    for c in clients:
        cls = str(c.get("class") or "")
        title = str(c.get("title") or "")
        tags = c.get("tags") or []
        low = f"{cls} {title}".lower()

        if "path of exile 2" in low or cls == "steam_app_2694490":
            return {"id": "poe2", "title": "Path of Exile 2", "slug": "poe2"}
        if "backpack battles" in low or cls == "steam_app_2427700":
            return {"id": "backpack-battles", "title": "Backpack Battles", "slug": "backpack-battles"}
        if "dawnwalker" in low:
            # Sem modo dedicado: cai no modo Genérico e carrega notes/dawnwalker.md.
            return {"id": "generic", "title": "The Blood of Dawnwalker", "slug": "dawnwalker"}

        if cls in KNOWN_APP_NAMES:
            gid, gtitle, gslug = KNOWN_APP_NAMES[cls]
            generic_candidate = {"id": gid, "title": gtitle, "slug": gslug}
        elif (
            "game" in tags
            or cls.startswith("steam_app_")
            or cls == "steam_proton"
        ) and not any(skip in low for skip in ("exiled exchange", "path of levelling", "steamwebhelper")):
            gtitle = title.strip() or cls
            generic_candidate = {"id": "generic", "title": gtitle, "slug": slugify(gtitle)}

    return generic_candidate or {"id": "none", "title": "", "slug": ""}


def read_tasks():
    p = NOTES_DIR / "tasks.md"
    tasks = []
    if p.exists():
        try:
            for idx, line in enumerate(p.read_text(encoding="utf-8").splitlines()):
                m = re.match(r"^\s*-\s*\[([ xX])\]\s*(.+)$", line)
                if m:
                    tasks.append({
                        "line": idx,
                        "done": m.group(1).lower() == "x",
                        "text": m.group(2).strip(),
                    })
                if len(tasks) >= 5:
                    break
        except Exception:
            pass
    return tasks


def read_note_text(slug: str) -> str:
    if not slug:
        return ""
    p = NOTES_DIR / f"{slug}.md"
    if p.exists():
        try:
            return p.read_text(encoding="utf-8").strip()
        except Exception:
            pass
    return ""


def read_bpb_state():
    """Estado persistente da run atual de Backpack Battles (BPB)."""
    default = {"round": 1, "pinned": [], "checked": {}}
    if BPB_STATE_FILE.exists():
        try:
            d = json.loads(BPB_STATE_FILE.read_text(encoding="utf-8"))
            if not isinstance(d, dict):
                return default
            try:
                rnd = int(d.get("round", 1))
            except (TypeError, ValueError):
                rnd = 1
            rnd = max(1, min(18, rnd))
            pinned_raw = d.get("pinned")
            pinned = []
            if isinstance(pinned_raw, list):
                for x in pinned_raw:
                    if isinstance(x, str) and x.strip():
                        pinned.append(x[:64])
            pinned = pinned[:3]
            checked_raw = d.get("checked")
            checked = {}
            if isinstance(checked_raw, dict):
                for k, v in list(checked_raw.items())[:24]:
                    if isinstance(k, str) and k.strip():
                        checked[k[:64]] = bool(v)
            return {"round": rnd, "pinned": pinned, "checked": checked}
        except Exception:
            pass
    return default


# ---------------------------------------------------------------------------
# Notificações (histórico + unread)
# ---------------------------------------------------------------------------

def _load_json_array(path):
    if not path.exists():
        return []
    try:
        d = json.loads(path.read_text(encoding="utf-8"))
        return d if isinstance(d, list) else []
    except Exception:
        return []


def read_seen_ts() -> float:
    try:
        return float(SEEN_TS_FILE.read_text(encoding="utf-8").strip())
    except Exception:
        return 0.0


def is_sunshine_noise(item) -> bool:
    """Ruído repetitivo de streaming (Sunshine 'Stream Started'/'Stream Paused')."""
    return (
        item["app"].lower() == "sunshine"
        and item["summary"].lower() in SUNSHINE_STREAM_SUMMARIES
    )


def build_notifications():
    """Mescla live+history, dedup por key (live vence), ordena por ts desc, máx 8.
    Retorna (items, unread_count); ruído Sunshine conta como lido."""
    seen_ts = read_seen_ts()
    merged = {}
    for is_live, path in ((True, LIVE_NOTIF_FILE), (False, HIST_NOTIF_FILE)):
        for raw in _load_json_array(path):
            if not isinstance(raw, dict):
                continue
            key = sanitize(raw.get("key"), 40)
            summary = sanitize(raw.get("summary"), 72)
            body = sanitize(raw.get("body"), 110)
            if not key or (not summary and not body):
                continue  # item vazio
            try:
                ts = float(raw.get("ts") or 0.0)
            except Exception:
                ts = 0.0
            item = {
                "key": key,
                "app": sanitize(raw.get("app"), 28) or "?",
                "summary": summary,
                "body": body,
                "ts": ts,
                "live": is_live,
            }
            prev = merged.get(key)
            if prev is None or (not prev["live"] and is_live):
                merged[key] = item

    items = sorted(merged.values(), key=lambda x: x["ts"], reverse=True)

    # Mantém no máximo 1 item Sunshine de stream, para não enterrar notificações reais
    capped = []
    sunshine_kept = 0
    for it in items:
        if is_sunshine_noise(it):
            sunshine_kept += 1
            if sunshine_kept > 1:
                continue
        capped.append(it)

    final = []
    unread = 0
    for it in capped[:8]:
        unread_flag = bool(it["live"] or it["ts"] > seen_ts)
        if unread_flag and not is_sunshine_noise(it):
            unread += 1
        final.append({
            "key": it["key"],
            "app": it["app"],
            "summary": it["summary"],
            "body": it["body"],
            "time": time.strftime("%H:%M", time.localtime(it["ts"])) if it["ts"] > 0 else "--:--",
            "live": it["live"],
            "unread": unread_flag,
            "ts": it["ts"],
        })
    return final, unread


# ---------------------------------------------------------------------------
# Lembretes (omarchy-reminder)
# ---------------------------------------------------------------------------

def read_next_reminder():
    raw = run_cmd(["omarchy-reminder", "show", "--json"], timeout=1.2)
    if not raw:
        return None
    try:
        d = json.loads(raw)
    except Exception:
        return None
    if not isinstance(d, dict):
        return None
    try:
        count = int(d.get("count") or 0)
    except Exception:
        count = 0
    reminders = d.get("reminders")
    if not isinstance(reminders, list) or not reminders:
        return None
    r = reminders[0]
    if not isinstance(r, dict):
        return None

    def first_str(keys, limit):
        for k in keys:
            v = r.get(k)
            if v not in (None, ""):
                return sanitize(v, limit)
        return ""

    text = first_str(("message", "label", "text"), 64)
    if not text:
        return None
    remaining = first_str(("remaining", "in"), 24)
    at = first_str(("at", "time", "formattedTime"), 10)
    if not at:
        for k in ("timestamp", "next"):
            v = r.get(k)
            if isinstance(v, (int, float)) and v > 0:
                at = time.strftime("%H:%M", time.localtime(v))
                break
    return {"text": text, "remaining": remaining, "at": at[:10], "count": count}


# ---------------------------------------------------------------------------
# Dev / Agent Pulse
# ---------------------------------------------------------------------------

def detect_agents():
    """Processos de dev/agentes ativos -> rótulos curtos deduplicados (máx 4)."""
    out = run_cmd(["ps", "-eo", "comm="], timeout=1.0)
    labels = []
    if not out:
        return labels
    for comm in out.splitlines():
        c = comm.strip().lower()
        if not c:
            continue
        for needle, label in AGENT_LABELS:
            if needle in c and label not in labels:
                labels.append(label)
                break
        if len(labels) >= 4:
            break
    return labels


def _in_dev_port_range(port: int) -> bool:
    if port in DEV_PORT_SINGLE:
        return True
    return any(lo <= port <= hi for lo, hi in DEV_PORT_RANGES)


def list_dev_ports():
    """Portas TCP em escuta dentro de faixas típicas de dev, formatadas ':3000'."""
    out = run_cmd(["ss", "-tlnp"], timeout=1.0)
    ports = set()
    if not out:
        return []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 4 or parts[0] != "LISTEN":
            continue
        low = line.lower()
        if "users:" in low and any(x in low for x in PORT_EXCLUDE_PROCS):
            continue
        try:
            port = int(parts[3].rsplit(":", 1)[-1])
        except (ValueError, IndexError):
            continue
        if _in_dev_port_range(port):
            ports.add(port)
    return [f":{p}" for p in sorted(ports)][:4]


def count_docker() -> int:
    if not os.path.exists("/var/run/docker.sock"):
        return 0
    out = run_cmd(["docker", "ps", "-q"], timeout=0.8)
    if not out:
        return 0
    return len([l for l in out.splitlines() if l.strip()])


def _proc_cwd(pid) -> str:
    try:
        return os.readlink(f"/proc/{int(pid)}/cwd")
    except Exception:
        return ""


def _child_pids(pid, limit=8):
    try:
        raw = Path(f"/proc/{int(pid)}/task/{int(pid)}/children").read_text(encoding="utf-8")
        return raw.split()[:limit]
    except Exception:
        return []


def _find_git_root(start, depth=4):
    cur = Path(start).resolve()
    for _ in range(depth):
        if (cur / ".git").exists():
            return cur
        if cur.parent == cur:
            break
        cur = cur.parent
    return None


def _git_info(root):
    out = run_cmd(["git", "-C", str(root), "status", "--porcelain", "--branch"], timeout=0.8)
    if not out:
        return None
    branch = ""
    dirty = 0
    for line in out.splitlines():
        if line.startswith("##"):
            body = line[2:].strip()
            if body.startswith("No commits yet on"):
                branch = body.rsplit(" ", 1)[-1]
            else:
                m = re.match(r"^(\S+?)(?:\.\.\.|\s|$)", body)
                branch = m.group(1) if m else body
        else:
            dirty += 1
    return {
        "repo": sanitize(root.name, 40),
        "branch": sanitize(branch, 48),
        "dirty": dirty,
    }


def inspect_git_from_clients(clients):
    """Acha o repo git do terminal/editor em foco usando clientes Hyprland já coletados."""
    pids = []
    for c in clients:
        if not isinstance(c, dict):
            continue
        cls = str(c.get("class") or "").lower()
        pid = c.get("pid")
        if cls in GIT_TERMINAL_CLASSES and pid:
            pids.append(int(pid))
    checked = set()
    for pid in pids[:6]:
        candidates = []
        own = _proc_cwd(pid)
        if own:
            candidates.append(own)
        for cp in _child_pids(pid):
            cwd = _proc_cwd(cp)
            if cwd:
                candidates.append(cwd)
        for cwd in candidates:
            if cwd in checked:
                continue
            checked.add(cwd)
            root = _find_git_root(cwd)
            if root:
                info = _git_info(root)
                if info:
                    return info
    return None


def find_dev_alert(notif_items):
    """Notificação não lida (últimos 15 min) de app/agent/build -> texto de alerta."""
    now = time.time()
    for it in notif_items:
        if not it["unread"]:
            continue
        if it["ts"] <= 0 or (now - it["ts"]) > 900:
            continue
        hay = f"{it['app']} {it['summary']} {it['body']}".lower()
        if any(p in hay for p in ALERT_PATTERNS):
            return f"{it['app']}: {it['summary']}"[:68]
    return ""


def build_dev_pulse(agents, ports, docker_count, git, alert_text):
    return {
        "visible": bool(alert_text or git or ports or docker_count > 0 or agents),
        "agents": agents,
        "ports": ports,
        "dockerCount": docker_count,
        "git": git,
        "alertText": alert_text,
    }


# ---------------------------------------------------------------------------
# Energia / Night light / Cena ativa
# ---------------------------------------------------------------------------

def read_power_profile() -> str:
    return run_cmd(["powerprofilesctl", "get"], timeout=0.8)


def read_night_light() -> bool:
    return bool(run_cmd(["pgrep", "-x", "hyprsunset"], timeout=0.5))


def read_active_scene() -> str:
    try:
        return ACTIVE_SCENE_FILE.read_text(encoding="utf-8").strip()[:24]
    except Exception:
        return ""


def read_night_mode_pref() -> str:
    """Preferência persistida do modo noturno; "auto" se ausente/inválida."""
    try:
        val = NIGHT_PREF_FILE.read_text(encoding="utf-8").strip()
    except Exception:
        return "auto"
    return val if val in ("auto", "on", "off") else "auto"


def main():
    mic_muted, sink_muted, sink_vol, sink_label, streams = read_audio()
    clients = fetch_clients()
    game = detect_active_game(clients)
    # Modo Genérico carrega notes/<slug>.md (Dawnwalker incluso via slug "dawnwalker").
    game_notes = read_note_text(game["slug"]) if game["id"] == "generic" else ""

    notif_items, notif_unread = build_notifications()

    # Sondas independentes em paralelo (wall = max, não soma); timeouts por comando.
    with ThreadPoolExecutor(max_workers=7) as pool:
        f_recording = pool.submit(is_recording)
        f_agents = pool.submit(detect_agents)
        f_ports = pool.submit(list_dev_ports)
        f_docker = pool.submit(count_docker)
        f_reminder = pool.submit(read_next_reminder)
        f_power = pool.submit(read_power_profile)
        f_night = pool.submit(read_night_light)
        recording = f_recording.result()
        agents = f_agents.result()
        ports = f_ports.result()
        docker_count = f_docker.result()
        next_reminder = f_reminder.result()
        power_profile = f_power.result()
        night_light = f_night.result()

    git = inspect_git_from_clients(clients)
    alert_text = find_dev_alert(notif_items)

    out = {
        "micMuted": mic_muted,
        "sinkMuted": sink_muted,
        "sinkVol": sink_vol,
        "sinkLabel": sink_label,
        "dnd": read_dnd(),
        "recording": recording,
        "streams": streams,
        "activeGame": game,
        "tasks": read_tasks(),
        "bpbState": read_bpb_state(),
        "genericNotes": game_notes,
        "notifUnreadCount": notif_unread,
        "notifItems": notif_items,
        "nextReminder": next_reminder,
        "devPulse": build_dev_pulse(agents, ports, docker_count, git, alert_text),
        "powerProfile": power_profile,
        "nightLight": night_light,
        "activeScene": read_active_scene(),
        "nightModePref": read_night_mode_pref(),
    }
    print(json.dumps(out, ensure_ascii=False))


if __name__ == "__main__":
    main()
