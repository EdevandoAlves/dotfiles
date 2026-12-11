#!/usr/bin/env python3
"""
Native PoE 2 Price Check daemon for vz.tablet-idle.
- Connects to Exiled Exchange 2's local WebSocket (ws://127.0.0.1:<port>/events)
  using pure Python stdlib (zero pip dependencies).
- Registers itself as the active client (isOverlay: false), so pressing Ctrl+D
  inside Path of Exile 2 routes item text straight here without popping an overlay
  over the game.
- Queries PoE 2 Trade API via EE2's local proxy and emits single-line JSON updates
  to stdout for TabletIdleSurface.qml.
"""

import base64
import datetime
import json
import os
import re
import secrets
import signal
import socket
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

HOME = os.path.expanduser("~")
STATE_DIR = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"), "poe2-tools")
TOOLS_DIR = os.path.join(HOME, ".local", "share", "poe2-tools")
EE2_BIN = os.path.join(TOOLS_DIR, "exiled-exchange-2.AppImage")
EE2_PID_FILE = os.path.join(STATE_DIR, "ee2.pid")
EE2_LOG = os.path.join(STATE_DIR, "ee2.log")
EE2_CONFIG = os.path.join(HOME, ".config", "exiled-exchange-2", "apt-data", "config.json")
CMD_FILE = os.path.join(STATE_DIR, "native-pc-cmd.txt")

CURRENCY_LABELS = {
    "exalted": "ex",
    "divine": "div",
    "chaos": "chaos",
    "alchemy": "alch",
    "regal": "regal",
    "vaal": "vaal",
    "annul": "annul",
    "chance": "chance",
    "mirror": "mirror",
    "aug": "aug",
    "transmute": "trans",
    "gold": "gold",
}

RARITY_COLORS = {
    "Unique": "#AF6025",
    "Rare": "#E3C770",
    "Magic": "#8888FF",
    "Normal": "#ECEEEB",
    "Currency": "#AA9E82",
    "Gem": "#1BA29B",
}

os.makedirs(STATE_DIR, exist_ok=True)
RUNNING = True


def handle_sig(_sig, _frame):
    global RUNNING
    RUNNING = False


signal.signal(signal.SIGTERM, handle_sig)
signal.signal(signal.SIGINT, handle_sig)


def emit(payload: dict):
    try:
        sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
        sys.stdout.flush()
    except BrokenPipeError:
        global RUNNING
        RUNNING = False


def is_poe2_running() -> bool:
    try:
        out = subprocess.check_output(["ps", "-eo", "args"], text=True, stderr=subprocess.DEVNULL)
        for line in out.splitlines():
            low = line.lower()
            if "pathofexilesteam.exe" in low or "pathofexile_x64steam.exe" in low or "pathofexile.exe" in low:
                return True
    except Exception:
        pass
    return False


def find_ee2_port() -> int:
    try:
        out = subprocess.check_output(["ss", "-tlnp"], text=True, stderr=subprocess.DEVNULL)
        for line in out.splitlines():
            if '"exiled-exchange"' not in line:
                continue
            m_pid = re.search(r"pid=(\d+)", line)
            if m_pid:
                pid = m_pid.group(1)
                try:
                    cmdline = open(f"/proc/{pid}/cmdline", "rb").read().decode("utf-8", errors="ignore")
                    if "--no-overlay" in cmdline:
                        # --no-overlay nunca registra Ctrl+D; deixa o ensure_ee2 reiniciar se necessário
                        continue
                except Exception:
                    pass
            parts = line.split()
            if len(parts) >= 4:
                addr = parts[3]
                if ":" in addr:
                    p = addr.rsplit(":", 1)[1]
                    if p.isdigit():
                        return int(p)
    except Exception:
        pass
    return 0


def start_ee2_x11() -> bool:
    if not os.path.isfile(EE2_BIN) or not os.access(EE2_BIN, os.X_OK):
        return False
    env = os.environ.copy()
    env.pop("ELECTRON_RUN_AS_NODE", None)
    env.pop("OZONE_PLATFORM", None)
    env["ELECTRON_OZONE_PLATFORM_HINT"] = "x11"
    try:
        with open(EE2_LOG, "wb") as logf:
            proc = subprocess.Popen(
                [EE2_BIN, "--ozone-platform=x11"],
                stdin=subprocess.DEVNULL,
                stdout=logf,
                stderr=logf,
                env=env,
                start_new_session=True,
            )
        with open(EE2_PID_FILE, "w", encoding="utf-8") as f:
            f.write(str(proc.pid) + "\n")
        return True
    except Exception:
        return False


def read_configured_league() -> str:
    try:
        cfg = json.load(open(EE2_CONFIG, "r", encoding="utf-8"))
        lg = str(cfg.get("leagueId") or "").strip()
        if lg:
            return lg
    except Exception:
        pass
    return "Standard"


def fetch_available_leagues(port: int) -> list:
    url = f"http://127.0.0.1:{port}/proxy/www.pathofexile.com/api/trade2/data/leagues"
    try:
        req = urllib.request.Request(url, headers={"Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=6) as r:
            data = json.loads(r.read().decode("utf-8", errors="replace"))
        leagues = []
        for item in data.get("result") or []:
            if item.get("realm") == "poe2" and item.get("id"):
                leagues.append(str(item["id"]))
        if leagues:
            return leagues
    except Exception:
        pass
    return ["Standard", "Hardcore"]


def parse_poe2_item(raw: str) -> dict:
    text = raw.replace("\r\n", "\n").replace("\r", "\n").strip()
    sections = [s.strip().splitlines() for s in text.split("--------") if s.strip()]
    item = {
        "itemClass": "",
        "rarity": "Normal",
        "name": "",
        "baseType": "",
        "ilvl": 0,
        "gemLevel": 0,
        "waystoneTier": 0,
        "quality": 0,
        "corrupted": False,
        "unidentified": False,
        "mods": [],
    }
    if not sections:
        return item

    # Header section
    hdr = sections[0]
    name_lines = []
    for line in hdr:
        s = line.strip()
        if s.startswith("Item Class:"):
            item["itemClass"] = s.split(":", 1)[1].strip()
        elif s.startswith("Rarity:"):
            item["rarity"] = s.split(":", 1)[1].strip()
        elif s:
            name_lines.append(s)

    if len(name_lines) >= 2:
        item["name"] = name_lines[0]
        item["baseType"] = name_lines[1]
    elif len(name_lines) == 1:
        base = name_lines[0]
        if base.startswith("Superior "):
            base = base[len("Superior "):]
        item["name"] = base
        item["baseType"] = base

    # Scan remaining sections
    for idx, sec in enumerate(sections[1:], start=1):
        sec_mods = []
        is_meta_section = False
        for line in sec:
            s = line.strip()
            if not s:
                continue
            if s == "Corrupted":
                item["corrupted"] = True
                is_meta_section = True
            elif s == "Unidentified":
                item["unidentified"] = True
                is_meta_section = True
            elif s.startswith("Item Level:"):
                m = re.search(r"(\d+)", s)
                if m:
                    item["ilvl"] = int(m.group(1))
                is_meta_section = True
            elif s.startswith("Waystone Tier:"):
                m = re.search(r"(\d+)", s)
                if m:
                    item["waystoneTier"] = int(m.group(1))
                is_meta_section = True
            elif s.startswith("Level:"):
                m = re.search(r"(\d+)", s)
                if m:
                    item["gemLevel"] = int(m.group(1))
                is_meta_section = True
            elif s.startswith("Quality:"):
                m = re.search(r"(\d+)", s)
                if m:
                    item["quality"] = int(m.group(1))
                is_meta_section = True
            elif s.startswith(("Requirements:", "Stack Size:", "Note:", "Place into", "Right click", "Shift click", "Sockets:", "Physical Damage:", "Elemental Damage:", "Critical Hit Chance:", "Attacks per Second:", "Armour:", "Evasion Rating:", "Energy Shield:", "Block chance:", "Spirit:", "Charm Slots:")):
                is_meta_section = True
            else:
                sec_mods.append(s)

        if not is_meta_section and sec_mods:
            # Skip obvious flavor text (long poetic lines on Uniques at very end)
            if item["rarity"] == "Unique" and idx == len(sections) - 1 and not any(re.search(r"\d", l) for l in sec_mods):
                continue
            for mline in sec_mods:
                clean = re.sub(r"\s*\((implicit|enchant|rune|fractured|desecrated)\)\s*$", "", mline).strip()
                if clean and not clean.startswith("{") and len(item["mods"]) < 6:
                    item["mods"].append(clean)

    # Fix unidentified Unique/Rare (only 1 name line = baseType)
    if item["unidentified"] and item["name"] == item["baseType"]:
        item["name"] = ""

    return item


def build_trade2_query(item: dict) -> tuple:
    """Returns (query_dict, search_note)."""
    rarity = item["rarity"]
    name = item["name"]
    base = item["baseType"]
    q = {"status": {"option": "online"}}
    filters = {}
    note = ""

    if rarity == "Unique" and name and not item["unidentified"]:
        q["name"] = name
        q["type"] = base
        note = "Unique exato"
    elif rarity in ("Currency", "Gem") or any(
        k in item["itemClass"] for k in ("Currency", "Stackable", "Rune", "Soul Core", "Omen", "Tablet", "Key", "Pinnacle", "Distilled", "Catalyst", "Essence", "Gem")
    ):
        q["type"] = base
        if rarity == "Gem" and item["gemLevel"] > 1:
            filters.setdefault("misc_filters", {"filters": {}})["filters"]["gem_level"] = {"min": item["gemLevel"]}
            note = f"Gema Lv {item['gemLevel']}"
        else:
            note = rarity or "Item exato"
    elif item["waystoneTier"] > 0:
        q["type"] = base
        filters.setdefault("map_filters", {"filters": {}})["filters"]["map_tier"] = {"min": item["waystoneTier"]}
        note = f"Waystone Tier {item['waystoneTier']}"
    else:
        q["type"] = base
        type_f = {}
        if rarity == "Rare":
            type_f["rarity"] = {"option": "rare"}
        elif rarity == "Unique":
            type_f["rarity"] = {"option": "unique"}
        if item["ilvl"] >= 20:
            type_f["ilvl"] = {"min": max(1, item["ilvl"] - 3)}
        if type_f:
            filters["type_filters"] = {"filters": type_f}
        note = f"Base + iLvl ≥ {max(1, item['ilvl'] - 3)}" if item["ilvl"] >= 20 else "Base semelhante"

    if item["corrupted"]:
        filters.setdefault("misc_filters", {"filters": {}})["filters"]["corrupted"] = {"option": "true"}

    if filters:
        q["filters"] = filters

    return {"query": q, "sort": {"price": "asc"}}, note


def fmt_age(iso_str: str) -> str:
    if not iso_str:
        return ""
    try:
        dt = datetime.datetime.fromisoformat(iso_str.replace("Z", "+00:00"))
        sec = max(0, int((datetime.datetime.now(datetime.timezone.utc) - dt).total_seconds()))
        if sec < 60:
            return f"{sec}s"
        if sec < 3600:
            return f"{sec // 60}m"
        if sec < 86400:
            return f"{sec // 3600}h"
        return f"{sec // 86400}d"
    except Exception:
        return ""


def fmt_num(val) -> str:
    try:
        f = float(val)
        return str(int(f)) if f.is_integer() else f"{f:.1f}"
    except Exception:
        return str(val)


def price_check_item(port: int, league: str, item: dict) -> dict:
    payload, search_note = build_trade2_query(item)
    lg_enc = urllib.parse.quote(league, safe="")
    search_url = f"http://127.0.0.1:{port}/proxy/www.pathofexile.com/api/trade2/search/poe2/{lg_enc}"

    req = urllib.request.Request(
        search_url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "Accept": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=10) as r:
        sdata = json.loads(r.read().decode("utf-8", errors="replace"))

    if sdata.get("error"):
        raise RuntimeError(sdata["error"].get("message") or "Erro na Trade API")

    qid = sdata.get("id") or ""
    total = int(sdata.get("total") or 0)
    all_ids = sdata.get("result") or []
    trade_web_url = f"https://www.pathofexile.com/trade2/search/poe2/{lg_enc}/{qid}" if qid else "https://www.pathofexile.com/trade2"

    listings = []
    seen_accounts = set()
    for offset in (0, 10):
        batch = all_ids[offset:offset + 10]
        if not batch or not qid or len(listings) >= 6:
            break
        fetch_url = f"http://127.0.0.1:{port}/proxy/www.pathofexile.com/api/trade2/fetch/{','.join(batch)}?query={qid}&realm=poe2"
        with urllib.request.urlopen(fetch_url, timeout=10) as fr:
            fdata = json.loads(fr.read().decode("utf-8", errors="replace"))
        for entry in fdata.get("result") or []:
            lst = entry.get("listing") or {}
            price = lst.get("price") or {}
            amt = price.get("amount")
            cur = str(price.get("currency") or "")
            if amt is None or not cur:
                continue
            acc = str((lst.get("account") or {}).get("name") or "")
            if acc and acc in seen_accounts:
                continue
            if acc:
                seen_accounts.add(acc)
            cur_short = CURRENCY_LABELS.get(cur, cur)
            listings.append({
                "amount": float(amt),
                "amountText": fmt_num(amt),
                "currency": cur_short,
                "age": fmt_age(lst.get("indexed") or ""),
                "account": acc,
            })
            if len(listings) >= 6:
                break

    min_text = "—"
    med_text = "—"
    if listings:
        first_cur = listings[0]["currency"]
        same_cur = [x["amount"] for x in listings if x["currency"] == first_cur]
        min_text = f"{fmt_num(same_cur[0])} {first_cur}"
        med_val = same_cur[len(same_cur) // 2]
        med_text = f"{fmt_num(med_val)} {first_cur}"

    display_name = item["name"] or item["baseType"] or "Item"
    subtitle = item["baseType"] if (item["name"] and item["baseType"] and item["name"] != item["baseType"]) else item["itemClass"]

    return {
        "displayName": display_name,
        "subtitle": subtitle,
        "rarity": item["rarity"],
        "rarityColor": RARITY_COLORS.get(item["rarity"], "#ECEEEB"),
        "ilvl": item["ilvl"],
        "corrupted": item["corrupted"],
        "mods": item["mods"][:5],
        "searchNote": search_note,
        "total": total,
        "minPrice": min_text,
        "medianPrice": med_text,
        "listings": listings,
        "tradeUrl": trade_web_url,
    }


# ---------------- Pure-stdlib RFC-6455 WebSocket Client ----------------

class SimpleWS:
    def __init__(self, host: str, port: int, path: str):
        self.sock = socket.create_connection((host, port), timeout=5)
        key = base64.b64encode(secrets.token_bytes(16)).decode("ascii")
        req = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {host}:{port}\r\n"
            f"Upgrade: websocket\r\n"
            f"Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            f"Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(req.encode("ascii"))
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("Handshake closed")
            buf += chunk
        header, rest = buf.split(b"\r\n\r\n", 1)
        if b"101" not in header.splitlines()[0]:
            raise ConnectionError(f"WS upgrade failed: {header.splitlines()[0]!r}")
        self.buf = bytearray(rest)
        self.sock.settimeout(0.4)

    def _recv_exact(self, n: int) -> bytes:
        while len(self.buf) < n:
            chunk = self.sock.recv(max(4096, n - len(self.buf)))
            if not chunk:
                raise ConnectionError("EOF")
            self.buf.extend(chunk)
        out = bytes(self.buf[:n])
        del self.buf[:n]
        return out

    def send_frame(self, opcode: int, data: bytes):
        mask = secrets.token_bytes(4)
        header = bytearray([0x80 | (opcode & 0x0F)])
        ln = len(data)
        if ln < 126:
            header.append(0x80 | ln)
        elif ln < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", ln))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", ln))
        header.extend(mask)
        masked = bytes(b ^ mask[i & 3] for i, b in enumerate(data))
        self.sock.sendall(bytes(header) + masked)

    def send_json(self, obj: dict):
        self.send_frame(0x1, json.dumps(obj, ensure_ascii=False).encode("utf-8"))

    def send_ping(self):
        self.send_frame(0x9, b"ping")

    def recv_text(self):
        """Returns text string, or None on read timeout."""
        msg_chunks = []
        while True:
            try:
                head = self._recv_exact(2)
            except socket.timeout:
                if not msg_chunks:
                    return None
                continue
            b0, b1 = head[0], head[1]
            fin = (b0 & 0x80) != 0
            opcode = b0 & 0x0F
            masked = (b1 & 0x80) != 0
            ln = b1 & 0x7F
            if ln == 126:
                ln = struct.unpack("!H", self._recv_exact(2))[0]
            elif ln == 127:
                ln = struct.unpack("!Q", self._recv_exact(8))[0]
            mask = self._recv_exact(4) if masked else None
            payload = self._recv_exact(ln) if ln else b""
            if mask:
                payload = bytes(b ^ mask[i & 3] for i, b in enumerate(payload))

            if opcode == 0x8:
                raise ConnectionError("WS close")
            if opcode == 0x9:
                self.send_frame(0xA, payload)
                if not msg_chunks:
                    return None
                continue
            if opcode == 0xA:
                if not msg_chunks:
                    return None
                continue
            if opcode in (0x1, 0x0):
                msg_chunks.append(payload)
                if fin:
                    return b"".join(msg_chunks).decode("utf-8", errors="replace")

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass


def read_cmd() -> str:
    if not os.path.exists(CMD_FILE):
        return ""
    try:
        txt = open(CMD_FILE, "r", encoding="utf-8").read().strip()
        os.remove(CMD_FILE)
        return txt
    except Exception:
        return ""


def main():
    league = read_configured_league()
    leagues = [league]
    last_item = None
    last_result = None
    auto_started_ee2 = False

    def emit_state(status: str, connected: bool, error: str = "", item_res=None):
        emit({
            "status": status,
            "connected": connected,
            "league": league,
            "leagues": leagues,
            "error": error,
            "result": item_res,
        })

    emit_state("waiting", False)

    while RUNNING:
        cmd = read_cmd()
        if cmd == "start-ee2":
            start_ee2_x11()
            emit_state("starting_ee2", False)
            time.sleep(1.5)
        elif cmd == "clear":
            last_item = None
            last_result = None
            emit_state("ready" if find_ee2_port() else "waiting", bool(find_ee2_port()))

        port = find_ee2_port()
        if not port:
            # Se PoE 2 está rodando e ainda não tentamos iniciar o EE2 automaticamente, inicia em X11
            if is_poe2_running() and not auto_started_ee2:
                auto_started_ee2 = True
                if start_ee2_x11():
                    emit_state("starting_ee2", False)
                    for _ in range(25):
                        if not RUNNING:
                            return
                        port = find_ee2_port()
                        if port:
                            break
                        time.sleep(0.3)
            if not port:
                emit_state("waiting", False, item_res=last_result)
                time.sleep(2.0)
                continue

        # Conecta no WebSocket do EE2
        ws = None
        try:
            leagues = fetch_available_leagues(port)
            cfg_lg = read_configured_league()
            if cfg_lg in leagues:
                league = cfg_lg
            elif league not in leagues and leagues:
                league = leagues[0]

            ws = SimpleWS("127.0.0.1", port, "/events")
            # Registra este daemon nativo como cliente ativo (isOverlay=false -> não abre overlay sobre o jogo!)
            def claim_active():
                ws.send_json({"name": "CLIENT->MAIN::used-recently", "payload": {"isOverlay": False}})

            claim_active()
            emit_state("result" if last_result else "ready", True, item_res=last_result)

            connected_at = time.monotonic()
            reclaim_marks = [1.5, 3.5, 7.0]
            reclaim_idx = 0
            last_reclaim = connected_at
            last_ping = connected_at
            while RUNNING:
                # Comandos da UI QML
                cmd = read_cmd()
                if cmd == "clear":
                    last_item = None
                    last_result = None
                    emit_state("ready", True)
                elif cmd == "cycle-league" and leagues:
                    idx = (leagues.index(league) + 1) % len(leagues) if league in leagues else 0
                    league = leagues[idx]
                    if last_item:
                        emit_state("searching", True, item_res={
                            "displayName": last_item["name"] or last_item["baseType"],
                            "subtitle": last_item["baseType"],
                            "rarity": last_item["rarity"],
                            "rarityColor": RARITY_COLORS.get(last_item["rarity"], "#ECEEEB"),
                            "ilvl": last_item["ilvl"],
                            "corrupted": last_item["corrupted"],
                            "mods": last_item["mods"][:5],
                        })
                        try:
                            last_result = price_check_item(port, league, last_item)
                            emit_state("result", True, item_res=last_result)
                        except Exception as e:
                            emit_state("error", True, error=str(e), item_res=last_result)
                    else:
                        emit_state("ready", True)
                elif cmd == "claim-active":
                    claim_active()
                    last_reclaim = time.monotonic()

                now = time.monotonic()
                # Re-reivindica foco ativo após o Vue onMounted do overlay do EE2 conectar (e periodicamente a cada 10s)
                if reclaim_idx < len(reclaim_marks) and (now - connected_at) >= reclaim_marks[reclaim_idx]:
                    claim_active()
                    last_reclaim = now
                    reclaim_idx += 1
                elif (now - last_reclaim) >= 10.0:
                    claim_active()
                    last_reclaim = now

                if now - last_ping > 20.0:
                    ws.send_ping()
                    last_ping = now

                msg_txt = ws.recv_text()
                if msg_txt is None:
                    continue

                try:
                    msg = json.loads(msg_txt)
                except Exception:
                    continue

                if msg.get("name") == "MAIN->CLIENT::item-text":
                    payload = msg.get("payload") or {}
                    clip = str(payload.get("clipboard") or "")
                    if not clip.strip():
                        continue
                    item = parse_poe2_item(clip)
                    last_item = item
                    emit_state("searching", True, item_res={
                        "displayName": item["name"] or item["baseType"] or "Item",
                        "subtitle": item["baseType"] if item["name"] != item["baseType"] else item["itemClass"],
                        "rarity": item["rarity"],
                        "rarityColor": RARITY_COLORS.get(item["rarity"], "#ECEEEB"),
                        "ilvl": item["ilvl"],
                        "corrupted": item["corrupted"],
                        "mods": item["mods"][:5],
                    })
                    try:
                        last_result = price_check_item(port, league, item)
                        emit_state("result", True, item_res=last_result)
                    except urllib.error.HTTPError as he:
                        emit_state("error", True, error=f"Trade API HTTP {he.code}", item_res=last_result)
                    except Exception as e:
                        emit_state("error", True, error=str(e)[:120], item_res=last_result)
        except Exception:
            emit_state("waiting", False, item_res=last_result)
            time.sleep(2.0)
        finally:
            if ws:
                ws.close()


if __name__ == "__main__":
    main()
