"""Live pressure heatmap for the glove chip, from the ESP32 Bluetooth bridge.

    pip install pyserial matplotlib numpy
    python glove_heatmap.py --port COM7      Bluetooth Classic (the "Outgoing" COM port)
    python glove_heatmap.py --ble            BLE (also: pip install bleak)
    python glove_heatmap.py --demo           made-up data, to try the window without hardware

Keys in the window:  + / -  change the color scale,  b  re-zero the 16x16 view,  q  quit.

What it reads (the same bytes glove_viewer.py reads):
  Chip result packet, 27 bytes:  B0 18, 24 payload bytes, XOR of the first 26 bytes.
      payload words 0-7  4x4 pressure map (biggest drop per 4x4 area, area 0 first)
      word 8             press point {row, col} and its ADC value (FF FF = no press)
      word 9             frame counter
      word 10            pixels in the frame (256 = all)
      word 11            5AA5
  Full frame (only if the FPGA build sends it), 259 bytes:  F0 5A, 256 raw ADC values, XOR of the first 258.
      When full frames arrive, the heatmap switches to 16x16 automatically.
"""
import argparse
import asyncio
import collections
import math
import random
import threading
import time

import numpy as np

NAME = "Zeroscatter-Glove"
NUS_TX = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"


class Glove:
    """Parses the byte stream and keeps the latest state. Thread-safe enough for one reader."""

    def __init__(self):
        self.buf = bytearray()
        self.lock = threading.Lock()
        self.area = np.zeros((4, 4))          # 4x4 map from the chip packets
        self.full = None                      # 16x16 drop map from full frames, if any
        self.base = None                      # untouched 16x16 frame (for the drop map)
        self.base_frames = []
        self.press = None                     # (row, col, adc) or None
        self.frame = 0
        self.pixels = 0
        self.good = self.bad = 0
        self.times = collections.deque()      # arrival times of good chip packets
        self.history = collections.deque()    # (time, strongest drop)
        self.booted = False
        self.last_full = 0.0

    def rebase(self):
        with self.lock:
            self.base, self.base_frames = None, []

    def feed(self, data):
        with self.lock:
            if b"BOOT OK" in bytes(self.buf[-8:]) + data:
                self.booted = True
            self.buf += data
            while True:
                i_b = self.buf.find(b"\xB0\x18")
                i_f = self.buf.find(b"\xF0\x5A")
                starts = [i for i in (i_b, i_f) if i >= 0]
                if not starts:
                    del self.buf[:-1]
                    return
                i = min(starts)
                size = 27 if i == i_b else 259
                if len(self.buf) < i + size:
                    del self.buf[:i]
                    return
                pkt = bytes(self.buf[i:i + size])
                x = 0
                for b in pkt[:-1]:
                    x ^= b
                if x != pkt[-1] or (size == 27 and pkt[24:26] != b"\x5A\xA5"):
                    self.bad += 1
                    del self.buf[:i + 1]
                    continue
                del self.buf[:i + size]
                if size == 27:
                    self._chip_packet(pkt[2:26])
                else:
                    self._full_frame(pkt[2:258])

    def _chip_packet(self, p):
        now = time.time()
        self.good += 1
        self.area = np.array(list(p[0:16]), dtype=float).reshape(4, 4)
        pos, adc = p[16], p[17]
        self.press = None if (pos == 0xFF and adc == 0xFF) else (pos >> 4, pos & 15, adc)
        self.frame = (p[18] << 8) | p[19]
        self.pixels = (p[20] << 8) | p[21]
        self.times.append(now)
        while self.times and now - self.times[0] > 1.0:
            self.times.popleft()
        strongest = self.area.max() if self.full is None else self.full.max()
        self.history.append((now, strongest))
        while self.history and now - self.history[0][0] > 10.0:
            self.history.popleft()

    def _full_frame(self, raw):
        frame = np.array(list(raw), dtype=float).reshape(16, 16)
        if self.base is None:
            self.base_frames.append(frame)
            if len(self.base_frames) >= 8:            # untouched = average of the first 8 frames
                self.base = np.mean(self.base_frames, axis=0)
            return
        self.full = np.clip(self.base - frame, 0, None)  # pressing makes the ADC value drop
        self.last_full = time.time()

    def snapshot(self):
        with self.lock:
            use_full = self.full is not None and time.time() - self.last_full < 2.0
            return dict(map=(self.full.copy() if use_full else self.area.copy()), full=use_full,
                        press=self.press, frame=self.frame, pixels=self.pixels, good=self.good,
                        bad=self.bad, rate=len(self.times), booted=self.booted,
                        history=list(self.history))


# ---------- data sources ----------

def read_serial(port, glove):
    import serial  # pip install pyserial
    with serial.Serial(port, 115200, timeout=0.05) as s:
        while True:
            data = s.read(512)
            if data:
                glove.feed(data)


def read_ble(glove):
    async def run():
        from bleak import BleakClient, BleakScanner  # pip install bleak
        dev = await BleakScanner.find_device_by_name(NAME, timeout=15)
        if dev is None:
            print("Zeroscatter-Glove not found. Is the ESP32 on, with USE_BLE 1?")
            return
        async with BleakClient(dev) as client:
            await client.start_notify(NUS_TX, lambda _, d: glove.feed(bytes(d)))
            while True:
                await asyncio.sleep(1)
    asyncio.run(run())


def make_packet(area, press, frame):
    body = bytes(int(v) for v in area.flatten())
    pos, adc = (0xFF, 0xFF) if press is None else ((press[0] << 4) | press[1], press[2])
    body += bytes([pos, adc, frame >> 8, frame & 255, 1, 0, 0x5A, 0xA5])
    p = b"\xB0\x18" + body
    x = 0
    for b in p:
        x ^= b
    return p + bytes([x])


def read_demo(glove):
    """Made-up data: a fingertip moving around in a circle, pressing and releasing."""
    frame, t0 = 0, time.time()
    rows, cols = np.mgrid[0:16, 0:16]
    while True:
        t = time.time() - t0
        r0, c0 = 7.5 + 5 * math.sin(t * 0.7), 7.5 + 5 * math.cos(t * 0.7)
        depth = max(0.0, math.sin(t * 1.3)) * 60
        drop = depth * np.exp(-((rows - r0) ** 2 + (cols - c0) ** 2) / 4.0)
        drop += np.random.rand(16, 16) * 2
        area = drop.reshape(4, 4, 4, 4).max(axis=(1, 3)).clip(0, 255)
        press = None
        if depth > 10:
            r, c = int(round(r0)) % 16, int(round(c0)) % 16
            press = (r, c, int(0xC0 - depth))
        frame = (frame + 1) & 0xFFFF
        glove.feed(make_packet(area, press, frame))
        time.sleep(1 / 60)


# ---------- the window ----------

def run_window(glove, source):
    import matplotlib.pyplot as plt
    from matplotlib.animation import FuncAnimation

    plt.rcParams.update({"font.size": 10})
    fig = plt.figure("Zeroscatter glove", figsize=(10, 5.6))
    gs = fig.add_gridspec(2, 2, width_ratios=[1.15, 1], height_ratios=[1, 0.55], hspace=0.45, wspace=0.28)
    ax_map = fig.add_subplot(gs[:, 0])
    ax_hist = fig.add_subplot(gs[0, 1])
    ax_info = fig.add_subplot(gs[1, 1])
    ax_info.axis("off")

    scale = {"vmax": 60.0}
    img = ax_map.imshow(np.zeros((4, 4)), cmap="inferno", vmin=0, vmax=scale["vmax"],
                        interpolation="bicubic", extent=(-0.5, 15.5, 15.5, -0.5))
    cbar = fig.colorbar(img, ax=ax_map, fraction=0.046, pad=0.04)
    cbar.set_label("pressure (ADC drop from untouched)")
    ax_map.set_xticks(range(0, 16, 3))
    ax_map.set_yticks(range(0, 16, 3))
    ax_map.set_xlabel("column")
    ax_map.set_ylabel("row")
    marker, = ax_map.plot([], [], marker="o", markersize=14, markerfacecolor="none",
                          markeredgecolor="#36d1ff", markeredgewidth=2.2)
    title = ax_map.set_title("waiting for packets...")

    line, = ax_hist.plot([], [], color="#e8623a", lw=1.8)
    ax_hist.set_title("strongest press, last 10 s")
    ax_hist.set_xlim(-10, 0)
    ax_hist.set_ylim(0, scale["vmax"])
    ax_hist.set_xlabel("seconds")
    ax_hist.grid(alpha=0.3)
    info = ax_info.text(0, 1, "", va="top", family="monospace", fontsize=10)

    def on_key(ev):
        if ev.key in ("+", "="):
            scale["vmax"] = max(5.0, scale["vmax"] * 0.8)
        elif ev.key in ("-", "_"):
            scale["vmax"] = min(255.0, scale["vmax"] * 1.25)
        elif ev.key == "b":
            glove.rebase()
        img.set_clim(0, scale["vmax"])
        ax_hist.set_ylim(0, scale["vmax"])
    fig.canvas.mpl_connect("key_press_event", on_key)

    def update(_):
        s = glove.snapshot()
        m = s["map"]
        img.set_data(m)
        img.set_interpolation("nearest" if s["full"] else "bicubic")
        if s["press"]:
            marker.set_data([s["press"][1]], [s["press"][0]])
        else:
            marker.set_data([], [])
        if s["good"]:
            title.set_text(("16x16 full frames" if s["full"] else "4x4 map from the chip")
                           + f"    {s['rate']} packets/s")
        if s["history"]:
            now = time.time()
            line.set_data([t - now for t, _ in s["history"]], [v for _, v in s["history"]])
        press = (f"row {s['press'][0]}, col {s['press'][1]}, ADC 0x{s['press'][2]:02X}"
                 if s["press"] else "none")
        info.set_text(f"source   {source}\n"
                      f"frame    {s['frame']}   pixels {s['pixels']}\n"
                      f"packets  good {s['good']}   bad {s['bad']}\n"
                      f"chip     {'booted' if s['booted'] else '-'}\n"
                      f"press    {press}\n"
                      f"scale    0-{scale['vmax']:.0f}   (+/- keys)")
        return img, marker, line, info, title

    anim = FuncAnimation(fig, update, interval=50, blit=False, cache_frame_data=False)
    fig._anim = anim  # keep a reference
    plt.show()


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Live pressure heatmap for the glove chip")
    ap.add_argument("--port", help="Bluetooth COM port, for example COM7")
    ap.add_argument("--ble", action="store_true", help="connect over BLE")
    ap.add_argument("--demo", action="store_true", help="made-up data, no hardware needed")
    a = ap.parse_args()
    g = Glove()
    if a.demo:
        src, target, args = "demo data", read_demo, (g,)
    elif a.ble:
        src, target, args = "BLE", read_ble, (g,)
    elif a.port:
        src, target, args = a.port, read_serial, (a.port, g)
    else:
        ap.print_help()
        raise SystemExit
    threading.Thread(target=target, args=args, daemon=True).start()
    run_window(g, src)
