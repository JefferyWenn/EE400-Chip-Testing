"""Glove viewer: shows the chip's result packets arriving over Bluetooth from the ESP32 bridge.

Bluetooth Classic (default sketch setting):
    1. Pair "Zeroscatter-Glove" in Windows Bluetooth settings.
    2. Find its COM port: Settings > Bluetooth & devices > More Bluetooth settings > COM Ports
       (use the "Outgoing" one).
    3. pip install pyserial
       python glove_viewer.py --port COM7
BLE (sketch with USE_BLE 1):
    pip install bleak
    python glove_viewer.py --ble

Each packet from the chip is 27 bytes: B0 18, 24 payload bytes, then the XOR of the first 26.
The payload is 12 words (high byte first), filled in by the FPGA's stand-in for the CNN:
    words 0-7  4x4 pressure map, 2 areas per word: the biggest drop in each 4x4-pixel area
    word 8     press point {row, col} and its ADC value (FF FF = no press)
    word 9     frame counter
    word 10    pixels in the frame (256 = all)
    word 11    5AA5
"""
import argparse
import asyncio
import sys
import time

NAME = "Zeroscatter-Glove"
NUS_TX = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"
SHADES = " .:-=+*#%@"


class Viewer:
    def __init__(self, raw=False):
        self.buf = bytearray()
        self.good = self.bad = 0
        self.times = []
        self.last = None
        self.booted = False
        self.raw = raw
        self.shown = 0.0

    def feed(self, data):
        if self.raw:
            print(data.hex(" "))
        if b"BOOT OK" in data or b"BOOT OK" in self.buf[-8:] + data:
            self.booted = True
        self.buf += data
        while True:
            i = self.buf.find(b"\xB0\x18")
            if i < 0:
                del self.buf[:-1]          # keep one byte in case B0 is at the end
                break
            if len(self.buf) < i + 27:
                del self.buf[:i]
                break
            pkt = self.buf[i:i + 27]
            x = 0
            for b in pkt[:26]:
                x ^= b
            if x == pkt[26] and pkt[24:26] == b"\x5A\xA5":
                self.good += 1
                self.last = pkt[2:26]
                self.times.append(time.time())
                del self.buf[:i + 27]
            else:
                self.bad += 1
                del self.buf[:i + 1]       # not a real packet start; look again
        if time.time() - self.shown > 0.1:  # redraw 10 times a second
            self.show()

    def show(self):
        self.shown = time.time()
        now = self.shown
        self.times = [t for t in self.times if now - t < 1.0]
        out = ["\033[H\033[2J",
               f"Zeroscatter glove over Bluetooth    packets/s {len(self.times):4d}"
               f"    good {self.good}    bad {self.bad}" + ("    (chip booted)" if self.booted else ""), ""]
        if self.last is None:
            out.append("waiting for packets... (is the chip running the full firmware?)")
        else:
            p = self.last
            area = list(p[0:16])
            pos, adc = p[16], p[17]
            frame = (p[18] << 8) | p[19]
            pixels = (p[20] << 8) | p[21]
            out.append(f"frame {frame:5d}    pixels {pixels}" + ("" if pixels == 256 else "  (short frame!)"))
            out.append("")
            out.append("4x4 pressure map: biggest drop in each area (0 = untouched)")
            out.append("             cols 0-3   cols 4-7   cols 8-11  cols 12-15")
            for r in range(4):
                cells = []
                for c in range(4):
                    v = area[r * 4 + c]
                    shade = SHADES[min(len(SHADES) - 1, v * len(SHADES) // 80)]
                    cells.append(f"{shade * 3} {v:3d}  ")
                out.append(f"rows {4*r:2d}-{4*r+3:2d}   " + "".join(cells))
            out.append("")
            if pos == 0xFF and adc == 0xFF:
                out.append("press: none")
            else:
                out.append(f"press: row {pos >> 4}, col {pos & 15}, ADC value 0x{adc:02X} ({adc})")
        sys.stdout.write("\n".join(out) + "\n")
        sys.stdout.flush()


def run_serial(port, viewer):
    import serial  # pip install pyserial
    with serial.Serial(port, 115200, timeout=0.05) as s:
        print(f"Listening on {port} ...")
        while True:
            data = s.read(512)
            if data:
                viewer.feed(data)
            elif time.time() - viewer.shown > 0.5:
                viewer.show()


async def run_ble(viewer):
    from bleak import BleakClient, BleakScanner  # pip install bleak
    print(f"Looking for {NAME} ...")
    dev = await BleakScanner.find_device_by_name(NAME, timeout=15)
    if dev is None:
        print("Not found. Is the ESP32 on, with USE_BLE 1?")
        return
    async with BleakClient(dev) as client:
        await client.start_notify(NUS_TX, lambda _, data: viewer.feed(bytes(data)))
        while True:
            await asyncio.sleep(0.5)
            if time.time() - viewer.shown > 0.5:
                viewer.show()


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Show the glove chip's packets from the ESP32 Bluetooth bridge")
    ap.add_argument("--port", help="Bluetooth COM port, for example COM7 (Bluetooth Classic)")
    ap.add_argument("--ble", action="store_true", help="connect over BLE instead")
    ap.add_argument("--raw", action="store_true", help="also print the raw bytes")
    a = ap.parse_args()
    v = Viewer(raw=a.raw)
    try:
        if a.ble:
            asyncio.run(run_ble(v))
        elif a.port:
            run_serial(a.port, v)
        else:
            ap.print_help()
    except KeyboardInterrupt:
        pass
