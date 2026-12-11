#!/usr/bin/env python3
"""Lê o estado ao vivo do Path of Exile 2 (Client.txt + zoneNotes + Hyprland + EE2)."""
import json
import os
import re
import subprocess
import time
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

HOME = Path.home()
CLIENT_TXT_CANDIDATES = [
    HOME / ".local/share/Steam/steamapps/common/Path of Exile 2/logs/Client.txt",
    HOME / ".steam/steam/steamapps/common/Path of Exile 2/logs/Client.txt",
    Path("/data/SteamLibrary/steamapps/common/Path of Exile 2/logs/Client.txt"),
]
REF_DIR = HOME / ".local/share/poe2-tools/referenceData"
ZONE_NOTES_PATH = REF_DIR / "zoneNotes.json"
ZONE_REF_PATH = REF_DIR / "zoneReferenceData.json"

STATE_DIR = Path(os.environ.get("XDG_STATE_HOME") or (HOME / ".local/state")) / "vz-tablet-idle"
RATES_CACHE_FILE = STATE_DIR / "poe2-rates.json"
BONUSES_FILE = STATE_DIR / "poe2-bonuses.json"
EE2_CONFIG_PATH = HOME / ".config/exiled-exchange-2/apt-data/config.json"
RATES_TTL_SEC = 600
RATES_TIMEOUT_SEC = 2.5
SESSION_READ_BYTES = 262144
SESSION_GAP_SEC = 2 * 3600
SESSION_FALLBACK_SEC = 4 * 3600
ZONE_INTERVAL_MIN_SEC = 5
ZONE_INTERVAL_MAX_SEC = 1800

# Checklist persistente de bônus permanentes da campanha (PoE 2)
CAMPAIGN_BONUSES = [
    ("a1_cold", "Act 1", "Clearfell", "Beira", "+10% Cold Res"),
    ("a1_crow", "Act 1", "Hunting Grounds", "Crowbell", "+2 Passives"),
    ("a1_spirit", "Act 1", "Freythorn", "King in the Mists", "+30 Spirit"),
    ("a1_lute", "Act 1", "Ogham Farmlands", "Una's Lute", "+2 Passives"),
    ("a1_life", "Act 1", "Ogham Manor", "Candlemass", "+20 Life"),
    ("a2_asc", "Act 2", "Traitor's Passage", "Balbala", "Ascendancy"),
    ("a2_kabala", "Act 2", "Keth", "Kabala", "+2 Passives"),
    ("a2_vows", "Act 2", "Valley of the Titans", "Ancient Vows", "Relic Choice"),
    ("a2_letter", "Act 2", "Deshar", "Final Letter", "+2 Passives"),
    ("a2_light", "Act 2", "Spires of Deshar", "Sisters", "+10% Light Res"),
    ("a3_jewel", "Act 3", "Sandswept Marsh", "Orok Campfire", "Lesser Jeweller's"),
    ("a3_ape", "Act 3", "Jungle Ruins", "Mighty Silverfist", "+2 Passives"),
    ("a3_venom", "Act 3", "Venom Crypts", "Venom Draught", "Venom Choice"),
    ("a3_spirit", "Act 3", "Azak Bog", "Ignagduk", "+30 Spirit"),
    ("a3_fire", "Act 3", "Jiquani's Machinarium", "Blackjaw", "+10% Fire Res"),
    ("a3_blood", "Act 3", "Aggorat", "Blood Sacrifice", "+2 Passives"),
    ("a4_je", "Act 4", "Journey's End", "Quest", "+2 Passives"),
    ("a4_res", "Act 4", "Halls of the Dead", "Trial", "+5 Res / Stat"),
    ("a4_mana", "Act 4", "Halls of the Dead", "Trial", "+5% Max Mana"),
    ("a4_tota", "Act 4", "Trials of the Ancestors", "Boss", "+2 Passives"),
    ("a4_flask", "Act 4", "Abandoned Prison", "Shrine", "Flask Recovery"),
    ("int_pass", "Interludes", "All Interludes", "—", "+2 Passives"),
]


def run_cmd(args):
    try:
        res = subprocess.run(args, capture_output=True, text=True, timeout=1.5)
        return res.stdout if res.returncode == 0 else ""
    except Exception:
        return ""


def load_reference():
    acts = []
    zone_notes_by_code = {}
    zone_notes_by_name = {}
    zone_ref_by_code = {}
    zone_ref_by_name = {}

    if ZONE_REF_PATH.exists():
        try:
            ref = json.loads(ZONE_REF_PATH.read_text(encoding="utf-8", errors="ignore"))
            for code, info in ref.items():
                zname = info.get("zoneName", "")
                act = info.get("act", "")
                zone_ref_by_code[code] = {"act": act, "zoneName": zname, "code": code}
                if zname:
                    zone_ref_by_name[zname.lower()] = {"act": act, "zoneName": zname, "code": code}
        except Exception:
            pass

    if ZONE_NOTES_PATH.exists():
        try:
            zn = json.loads(ZONE_NOTES_PATH.read_text(encoding="utf-8", errors="ignore"))
            for a in zn.get("actNotes", []):
                name = str(a.get("actName", "")).strip()
                notes = str(a.get("notes", "")).strip()
                # Remove linhas de dica específica do app Windows (Ctrl+Alt+S / largura)
                cleaned = "\n".join(
                    line for line in notes.splitlines()
                    if "Ctrl+Alt+S" not in line and "Act and Zone Notes are this wide" not in line
                ).strip()
                if name:
                    acts.append({"actName": name, "notes": cleaned})
            for z in zn.get("zoneNotes", []):
                code = str(z.get("zoneCode", "")).strip()
                zname = str(z.get("zoneName", "")).strip()
                notes = str(z.get("notes", "")).strip()
                cleaned = "\n".join(
                    line for line in notes.splitlines()
                    if "Thank you for using Path Of Levelling" not in line
                ).strip()
                if code:
                    zone_notes_by_code[code] = cleaned
                if zname:
                    zone_notes_by_name[zname.lower()] = cleaned
        except Exception:
            pass

    return acts, zone_notes_by_code, zone_notes_by_name, zone_ref_by_code, zone_ref_by_name


def inspect_hyprland():
    poe2_running = False
    pricecheck_open = False
    raw = run_cmd(["hyprctl", "clients", "-j"])
    if raw:
        try:
            clients = json.loads(raw)
            for c in clients:
                cls = str(c.get("class") or "")
                title = str(c.get("title") or "")
                low = f"{cls} {title}".lower()
                if "path of exile 2" in low or "steam_app_2694490" in low:
                    poe2_running = True
                if cls == "poe2-hero-pricecheck" or cls.startswith("chrome-127.0.0.1"):
                    pricecheck_open = True
        except Exception:
            pass

    ee2_running = False
    ss_out = run_cmd(["ss", "-tlnp"])
    if "exiled-exchange" in ss_out:
        ee2_running = True

    return poe2_running, pricecheck_open, ee2_running


def parse_client_txt(zone_ref_by_code, zone_ref_by_name, zone_notes_by_code, zone_notes_by_name):
    client_path = next((p for p in CLIENT_TXT_CANDIDATES if p.exists()), None)
    if not client_path:
        return "", "", "", "", 0, []

    try:
        size = client_path.stat().st_size
        read_bytes = min(size, 65536)
        with client_path.open("rb") as f:
            f.seek(max(0, size - read_bytes))
            chunk = f.read().decode("utf-8", errors="ignore")
    except Exception:
        return "", "", "", "", 0, []

    lines = chunk.splitlines()
    zone_code = ""
    zone_name = ""
    zone_ts = 0
    whispers = []

    re_ts = re.compile(r"^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2})")
    re_gen = re.compile(r'Generating level \d+ area "([^"]+)"')
    re_scene = re.compile(r'\[SCENE\] Set Source \[([^\]]+)\]')
    re_entered = re.compile(r'You have entered ([^.\r\n]+)\.?')
    re_whisper = re.compile(r'@From\s+(?:<[^>]+>\s+)?([^:]+):\s*(.+)$')

    for line in lines:
        m_ts = re_ts.match(line)
        ts_epoch = 0
        time_hm = ""
        if m_ts:
            try:
                dt = datetime.strptime(m_ts.group(1), "%Y/%m/%d %H:%M:%S")
                ts_epoch = int(dt.timestamp())
                time_hm = dt.strftime("%H:%M")
            except Exception:
                pass

        m_gen = re_gen.search(line)
        if m_gen:
            code = m_gen.group(1).strip()
            zone_code = code
            if code in zone_ref_by_code:
                zone_name = zone_ref_by_code[code]["zoneName"]
            else:
                zone_name = code
            zone_ts = ts_epoch
            continue

        m_scene = re_scene.search(line)
        if m_scene:
            sc = m_scene.group(1).strip()
            if sc and sc.lower() not in ("(unknown)", "(null)", "null", "login", "character select"):
                zone_name = sc
                if sc.lower() in zone_ref_by_name:
                    zone_code = zone_ref_by_name[sc.lower()]["code"]
                zone_ts = ts_epoch
            continue

        m_ent = re_entered.search(line)
        if m_ent:
            zn = m_ent.group(1).strip()
            if zn and zn.lower() not in ("(null)", "null", "(unknown)"):
                zone_name = zn
                if zn.lower() in zone_ref_by_name:
                    zone_code = zone_ref_by_name[zn.lower()]["code"]
                zone_ts = ts_epoch
            continue

        m_w = re_whisper.search(line)
        if m_w:
            whispers.append({
                "time": time_hm,
                "from": m_w.group(1).strip()[:32],
                "text": m_w.group(2).strip()[:140],
            })

    act_name = ""
    zone_note = ""
    if zone_code in zone_ref_by_code:
        act_name = zone_ref_by_code[zone_code]["act"]
    elif zone_name.lower() in zone_ref_by_name:
        act_name = zone_ref_by_name[zone_name.lower()]["act"]

    if zone_code in zone_notes_by_code:
        zone_note = zone_notes_by_code[zone_code]
    elif zone_name.lower() in zone_notes_by_name:
        zone_note = zone_notes_by_name[zone_name.lower()]

    return zone_name, zone_code, act_name, zone_note, zone_ts, whispers[-3:][::-1]


def read_league():
    """Liga atual configurada no Exiled Exchange 2 (fallback: Standard)."""
    try:
        cfg = json.loads(EE2_CONFIG_PATH.read_text(encoding="utf-8", errors="ignore"))
        league = str(cfg.get("leagueId") or "").strip()
        if league:
            return league
    except Exception:
        pass
    return "Standard"


def _rates_from_cache(cache, league):
    if not isinstance(cache, dict) or cache.get("league") != league:
        return {"league": league, "exalted": 0, "chaos": 0, "ready": False}
    return {
        "league": league,
        "exalted": cache.get("exalted", 0),
        "chaos": cache.get("chaos", 0),
        "ready": bool(cache.get("ready", False)),
    }


def fetch_divine_rates():
    """Taxa Divine↔Exalted/Chaos do poe.ninja (cache em disco, TTL 600s)."""
    league = read_league()
    now = time.time()

    cache = None
    try:
        cache = json.loads(RATES_CACHE_FILE.read_text(encoding="utf-8", errors="ignore"))
    except Exception:
        cache = None
    if isinstance(cache, dict) and cache.get("league") == league:
        try:
            if now - float(cache.get("ts") or 0) < RATES_TTL_SEC:
                fresh = _rates_from_cache(cache, league)
                fresh["ready"] = bool(cache.get("ready", False))
                return fresh
        except (TypeError, ValueError):
            pass

    def _stale():
        return _rates_from_cache(cache, league)

    try:
        url = (
            "https://poe.ninja/poe2/api/economy/exchange/current/overview"
            "?league=" + urllib.parse.quote(league) + "&type=Currency"
        )
        req = urllib.request.Request(url, headers={"User-Agent": "vz-tablet-idle/1.0"})
        with urllib.request.urlopen(req, timeout=RATES_TIMEOUT_SEC) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="ignore"))
        core = data.get("core") if isinstance(data, dict) else None
        rates = (core or {}).get("rates") or {}
        if str((core or {}).get("primary") or "") != "divine":
            return _stale()
        exalted = rates.get("exalted", 0)
        chaos = rates.get("chaos", 0)
        exalted = float(exalted) if isinstance(exalted, (int, float)) else 0
        chaos = float(chaos) if isinstance(chaos, (int, float)) else 0
        if exalted.is_integer():
            exalted = int(exalted)
        record = {
            "league": league,
            "exalted": exalted,
            "chaos": round(chaos, 4),
            "ready": True,
            "ts": now,
        }
        try:
            STATE_DIR.mkdir(parents=True, exist_ok=True)
            RATES_CACHE_FILE.write_text(json.dumps(record) + "\n", encoding="utf-8")
        except Exception:
            pass
        return {k: record[k] for k in ("league", "exalted", "chaos", "ready")}
    except Exception:
        return _stale()


def compute_session_stats(client_path):
    """Stats passivas da sessão atual via Client.txt (últimos 256 KiB)."""
    result = {"deaths": 0, "zones": 0, "avgZoneSec": 0}
    if not client_path:
        return result
    try:
        size = client_path.stat().st_size
        read_bytes = min(size, SESSION_READ_BYTES)
        with client_path.open("rb") as f:
            f.seek(max(0, size - read_bytes))
            chunk = f.read().decode("utf-8", errors="ignore")
    except Exception:
        return result

    re_ts = re.compile(r"^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2})")
    re_zone = re.compile(r'(?:Generating level \d+ area "|\[SCENE\] Set Source \[|You have entered )')

    events = []  # (epoch, is_marker, is_zone, is_death)
    for line in chunk.splitlines():
        m = re_ts.match(line)
        if not m:
            continue
        try:
            epoch = int(datetime.strptime(m.group(1), "%Y/%m/%d %H:%M:%S").timestamp())
        except Exception:
            continue
        marker = "LOG FILE OPENING" in line or "Connecting to instance server" in line
        events.append((epoch, marker, bool(re_zone.search(line)), "has been slain." in line))

    if not events:
        return result

    # Início da sessão: último marcador LOG FILE OPENING / Connecting to instance
    # server precedido de um gap > 2h (ou o primeiro evento da janela).
    start_idx = -1
    for i in range(len(events) - 1, -1, -1):
        ep, marker, _, _ = events[i]
        if not marker:
            continue
        if i == 0 or (ep - events[i - 1][0]) > SESSION_GAP_SEC:
            start_idx = i
            break
    if start_idx >= 0:
        session = events[start_idx:]
    else:
        cutoff = time.time() - SESSION_FALLBACK_SEC
        session = [e for e in events if e[0] >= cutoff]

    result["deaths"] = sum(1 for e in session if e[3])
    zone_ts = [e[0] for e in session if e[2]]
    result["zones"] = len(zone_ts)

    intervals = [
        b - a for a, b in zip(zone_ts, zone_ts[1:])
        if ZONE_INTERVAL_MIN_SEC < (b - a) <= ZONE_INTERVAL_MAX_SEC
    ]
    if len(intervals) >= 2:
        result["avgZoneSec"] = int(round(sum(intervals) / len(intervals)))
    return result


def read_bonuses():
    """Checklist de bônus permanentes, com estado feito/not-done persistido."""
    done = set()
    try:
        d = json.loads(BONUSES_FILE.read_text(encoding="utf-8", errors="ignore"))
        raw = d.get("done")
        if isinstance(raw, list):
            done = {str(x) for x in raw}
    except Exception:
        pass
    return [
        {
            "id": bid,
            "act": act,
            "zone": zone,
            "boss": boss,
            "reward": reward,
            "done": bid in done,
        }
        for bid, act, zone, boss, reward in CAMPAIGN_BONUSES
    ]


def main():
    acts, zn_code, zn_name, zr_code, zr_name = load_reference()
    poe2_running, pricecheck_open, ee2_running = inspect_hyprland()
    client_path = next((p for p in CLIENT_TXT_CANDIDATES if p.exists()), None)
    zone_name, zone_code, act_name, zone_note, zone_ts, whispers = parse_client_txt(
        zr_code, zr_name, zn_code, zn_name
    )
    session_stats = compute_session_stats(client_path)
    divine_rates = fetch_divine_rates()

    out = {
        "poe2Running": poe2_running,
        "priceCheckOpen": pricecheck_open,
        "ee2Running": ee2_running,
        "zoneName": zone_name or "Aguardando área",
        "zoneCode": zone_code,
        "actName": act_name or "Act 1",
        "zoneNote": zone_note,
        "zoneEnteredAt": zone_ts,
        "nowEpoch": int(time.time()),
        "whispers": whispers,
        "acts": acts,
        "divineRates": divine_rates,
        "sessionStats": session_stats,
        "bonuses": read_bonuses(),
    }
    print(json.dumps(out, ensure_ascii=False))


if __name__ == "__main__":
    main()
