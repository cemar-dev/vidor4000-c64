#!/usr/bin/env python3
"""Converte il .ttf di Quartus in app.h e signature.h per lo sketch."""
import hashlib, re, struct, sys

ttf, out = sys.argv[1], sys.argv[2]

# la flash vuole i bit di ogni byte in ordine inverso
data = bytes(int(f"{int(v):08b}"[::-1], 2)
             for v in re.findall(r"\d+", open(ttf).read()))

lines = (", ".join(f"{b:3d}" for b in data[i:i + 16]) + ","
         for i in range(0, len(data), 16))
text = "\n".join(lines) + "\n"
open(f"{out}/app.h", "w").write(text)

empty = [0xFF] * 44 + [0] * 4            # sezione assente
app = (struct.pack("<II", 512 * 1024, len(data))
       + hashlib.sha256(text.encode()).digest()
       + struct.pack("<II", 1, 0))       # tipo app, niente force
sig = empty + list(app) + empty          # bootloader, app, user data
open(f"{out}/signature.h", "w").write(
    ", ".join(f"0x{b:02x}" for b in sig) + "\n")
