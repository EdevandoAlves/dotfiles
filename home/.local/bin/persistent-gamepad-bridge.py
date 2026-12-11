#!/usr/bin/env python3
"""
Persistent Virtual Xbox 360 Controller Bridge (/dev/uinput -> GameSir Cyclone 2).
Mantém um controle Xbox 360 virtual permanentemente conectado no kernel enquanto o
serviço estiver rodando. Quando o GameSir Cyclone 2 (3537:100b) entra em sleep ou
desconecta, os botões/eixos voltam a 0 mas o dispositivo virtual NUNCA desconecta —
impedindo que Steam, Proton (winebus/winexinput) e Unreal Engine 5 percam o controle.
"""

import fcntl
import os
import re
import select
import signal
import struct
import sys
import time

# Linux input/uinput ioctl constants (x86_64)
EV_SYN = 0x00
EV_KEY = 0x01
EV_ABS = 0x03
SYN_REPORT = 0x00

BUS_USB = 0x03
VIRTUAL_VENDOR = 0x045E
VIRTUAL_PRODUCT = 0x028E
VIRTUAL_VERSION = 0x0110
VIRTUAL_NAME = b"Microsoft X-Box 360 pad"

# Target physical controller: GameSir Cyclone 2 (XInput mode via 2.4GHz dongle or USB)
TARGET_VIDS = {"3537"}
TARGET_PIDS = {"100b"}

UI_DEV_CREATE = (ord("U") << 8) | 1
UI_DEV_DESTROY = (ord("U") << 8) | 2
UI_DEV_SETUP = (1 << 30) | (92 << 16) | (ord("U") << 8) | 3
UI_ABS_SETUP = (1 << 30) | (28 << 16) | (ord("U") << 8) | 4
UI_SET_EVBIT = (1 << 30) | (4 << 16) | (ord("U") << 8) | 100
UI_SET_KEYBIT = (1 << 30) | (4 << 16) | (ord("U") << 8) | 101
UI_SET_ABSBIT = (1 << 30) | (4 << 16) | (ord("U") << 8) | 103
EVIOCGRAB = (1 << 30) | (4 << 16) | (ord("E") << 8) | 0x90

XBOX_KEYS = [
    0x130,  # BTN_SOUTH (A)
    0x131,  # BTN_EAST (B)
    0x133,  # BTN_NORTH (X)
    0x134,  # BTN_WEST (Y)
    0x136,  # BTN_TL (LB)
    0x137,  # BTN_TR (RB)
    0x13A,  # BTN_SELECT (Back)
    0x13B,  # BTN_START (Start)
    0x13C,  # BTN_MODE (Guide)
    0x13D,  # BTN_THUMBL (L3)
    0x13E,  # BTN_THUMBR (R3)
]

# (code, min, max, fuzz, flat)
XBOX_ABS = [
    (0x00, -32768, 32767, 16, 128),  # ABS_X
    (0x01, -32768, 32767, 16, 128),  # ABS_Y
    (0x02, 0, 255, 0, 0),            # ABS_Z (LT)
    (0x03, -32768, 32767, 16, 128),  # ABS_RX
    (0x04, -32768, 32767, 16, 128),  # ABS_RY
    (0x05, 0, 255, 0, 0),            # ABS_RZ (RT)
    (0x10, -1, 1, 0, 0),             # ABS_HAT0X
    (0x11, -1, 1, 0, 0),             # ABS_HAT0Y
]

EVENT_FMT = "qqHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)
VALID_KEYS = set(XBOX_KEYS)
VALID_ABS = {a[0] for a in XBOX_ABS}

RUNNING = True


def log(msg: str):
    sys.stdout.write(f"[persistent-gamepad] {msg}\n")
    sys.stdout.flush()


def handle_sig(_sig, _frame):
    global RUNNING
    RUNNING = False


signal.signal(signal.SIGTERM, handle_sig)
signal.signal(signal.SIGINT, handle_sig)


def pack_event(ev_type: int, code: int, value: int) -> bytes:
    now = time.time()
    sec = int(now)
    usec = int((now - sec) * 1_000_000)
    return struct.pack(EVENT_FMT, sec, usec, ev_type, code, value)


def create_virtual_xbox360() -> int:
    fd = os.open("/dev/uinput", os.O_RDWR | os.O_NONBLOCK)
    try:
        fcntl.ioctl(fd, UI_SET_EVBIT, EV_KEY)
        fcntl.ioctl(fd, UI_SET_EVBIT, EV_ABS)
        for k in XBOX_KEYS:
            fcntl.ioctl(fd, UI_SET_KEYBIT, k)
        for code, mn, mx, fuzz, flat in XBOX_ABS:
            fcntl.ioctl(fd, UI_SET_ABSBIT, code)
            abs_setup = struct.pack("H2xiiiiii", code, 0, mn, mx, fuzz, flat, 0)
            fcntl.ioctl(fd, UI_ABS_SETUP, abs_setup)

        name_padded = VIRTUAL_NAME[:79].ljust(80, b"\x00")
        usetup = struct.pack("HHHH80sI", BUS_USB, VIRTUAL_VENDOR, VIRTUAL_PRODUCT, VIRTUAL_VERSION, name_padded, 0)
        fcntl.ioctl(fd, UI_DEV_SETUP, usetup)
        fcntl.ioctl(fd, UI_DEV_CREATE)
        return fd
    except Exception:
        os.close(fd)
        raise


def reset_neutral(ufd: int):
    buf = bytearray()
    for k in XBOX_KEYS:
        buf.extend(pack_event(EV_KEY, k, 0))
    for code, *_ in XBOX_ABS:
        buf.extend(pack_event(EV_ABS, code, 0))
    buf.extend(pack_event(EV_SYN, SYN_REPORT, 0))
    try:
        os.write(ufd, bytes(buf))
    except OSError:
        pass


def find_physical_gamepad():
    """Procura o /dev/input/event* do GameSir Cyclone 2 (3537:100b) em modo XInput."""
    try:
        txt = open("/proc/bus/input/devices", "r", encoding="utf-8", errors="ignore").read()
    except OSError:
        return None

    for blk in txt.split("\n\n"):
        if "/devices/virtual/" in blk:
            continue
        m_id = re.search(r"Vendor=([0-9a-fA-F]+)\s+Product=([0-9a-fA-F]+)", blk)
        if not m_id:
            continue
        vid = m_id.group(1).lower()
        pid = m_id.group(2).lower()
        if vid not in TARGET_VIDS or pid not in TARGET_PIDS:
            continue
        # Exige interface gamepad (EV_ABS + BTN_SOUTH / xpad, ignorando Keyboard/Mouse auxiliares)
        if "Keyboard" in blk or "Mouse" in blk:
            continue
        m_ev = re.search(r"H: Handlers=.*\b(event\d+)\b", blk)
        if m_ev:
            return "/dev/input/" + m_ev.group(1)
    return None


def main():
    ufd = create_virtual_xbox360()
    log("Controle virtual permanente Xbox 360 criado (/dev/uinput).")
    try:
        while RUNNING:
            dev_path = find_physical_gamepad()
            if not dev_path:
                time.sleep(0.4)
                continue

            src_fd = -1
            try:
                src_fd = os.open(dev_path, os.O_RDONLY | os.O_NONBLOCK)
                fcntl.ioctl(src_fd, EVIOCGRAB, 1)
                log(f"Conectado e travado exclusivamente em {dev_path} (GameSir Cyclone 2).")
            except OSError as e:
                if src_fd >= 0:
                    try:
                        os.close(src_fd)
                    except OSError:
                        pass
                log(f"Aguardando permissão/dispositivo em {dev_path}: {e}")
                time.sleep(0.5)
                continue

            try:
                while RUNNING:
                    rlist, _, _ = select.select([src_fd], [], [], 0.5)
                    if not rlist:
                        continue
                    data = os.read(src_fd, EVENT_SIZE * 64)
                    if not data:
                        break
                    out = bytearray()
                    count = len(data) // EVENT_SIZE
                    for i in range(count):
                        chunk = data[i * EVENT_SIZE : (i + 1) * EVENT_SIZE]
                        _sec, _usec, ev_type, code, value = struct.unpack(EVENT_FMT, chunk)
                        if (
                            (ev_type == EV_KEY and code in VALID_KEYS)
                            or (ev_type == EV_ABS and code in VALID_ABS)
                            or (ev_type == EV_SYN and code == SYN_REPORT)
                        ):
                            out.extend(chunk)
                    if out:
                        try:
                            os.write(ufd, bytes(out))
                        except OSError:
                            pass
            except OSError:
                pass
            finally:
                try:
                    fcntl.ioctl(src_fd, EVIOCGRAB, 0)
                except OSError:
                    pass
                try:
                    os.close(src_fd)
                except OSError:
                    pass
                reset_neutral(ufd)
                log("Controle físico desconectou — mantendo Xbox 360 virtual vivo e centralizado.")
                time.sleep(0.4)
    finally:
        reset_neutral(ufd)
        try:
            fcntl.ioctl(ufd, UI_DEV_DESTROY)
        except OSError:
            pass
        os.close(ufd)
        log("Controle virtual encerrado.")


if __name__ == "__main__":
    main()
