# Vidor4000 C64

Hardware emulator of the Commodore 64 for the **Arduino MKR Vidor 4000**, implemented in the board's Intel Cyclone 10 LP FPGA (10CL016).

The goal is a Commodore 64 that can be used on an HDMI TV, with a USB keyboard, a PlayStation 4 controller and programs loaded from a microSD card.

> **Work in progress:** BASIC works with a USB keyboard, programs load from microSD and some games run with sound over HDMI, using the keyboard as a joystick. The controller and the disk drive are still missing, so many programs do not work yet.

## Project status

| Component | Status |
|---|---|
| 8 MB SDRAM with self-test | works on the board |
| 6510 CPU (T65 core) | works on the board |
| HDMI output, 720×576 at 50 Hz | works on the board |
| 64 KB RAM in SDRAM and RAM/ROM/I-O banking | works on the board |
| Loading the BASIC, KERNAL and character ROMs from microSD | works on the board |
| BASIC V2 startup (`READY.`) | works on the board |
| CIA 6526: ports, timers A and B, interrupts (IRQ and NMI), time-of-day clock, serial output | works on the board |
| Keyboard from the serial monitor | works on the board |
| USB keyboard (including wireless with receiver) | works on the board |
| Program menu for `.prg`, `.d64` and `.t64` files on microSD | works on the board |
| `.p00` files in the program menu | tested on a PC only |
| Sync between the C64 raster and the HDMI video | works on the board |
| VIC-II: 40×25 text mode, custom character sets, video banks | works on the board |
| VIC-II: multicolor text and extended background color | tested in simulation |
| Joystick emulated with the keyboard | works on the board |
| VIC-II: sprites and collisions | works on the board |
| VIC-II: smooth scrolling, also changed in the middle of the screen (split under a status bar) | works on the board |
| VIC-II: bitmap modes | works on the board |
| VIC-II: 38 columns and 24 rows | tested in simulation |
| VIC-II: CPU cycle stealing (badlines and sprites) | works on the board |
| CIA 6526: time-of-day alarm, timer outputs on port B | tested in simulation |
| CIA 6526: serial input, CNT and FLAG pins (needed for disk and tape) | to do |
| HDMI audio, 48 kHz | works on the board |
| SID: three voices, four waveforms, ADSR envelopes, volume | works on the board |
| SID: sync, ring modulation, combined waveforms (approximated), oscillator and envelope readback | implemented, not checked on the board |
| SID: low-pass, band-pass and high-pass filter with resonance (approximation of the analog one) | works on the board |
| PS4 controller | to do |
| Disk drive (`LOAD` from BASIC, multi-file games) | to do |

At power-on the board tests the SDRAM once, reads the ROMs from the microSD card and boots the C64 up to the BASIC `READY.` prompt.

## What you need

- Arduino MKR Vidor 4000
- a micro HDMI cable and a TV or monitor that accepts 576p at 50 Hz (sound needs speakers on the TV or monitor)
- a USB cable to upload the sketch
- for the USB keyboard: a wired keyboard or one with a receiver, a Y (OTG) cable and a power supply
- Arduino MKR MEM Shield and a FAT32-formatted microSD card
- the three C64 ROMs (see below)
- Arduino IDE with the SAMD boards package and the SD and **USB Host Library SAMD** libraries

## Building

**With GitHub Actions:** in the *Actions* tab, run **Compila FPGA Vidor 4000 C64** manually. The workflow downloads Quartus from a private repository and needs the `BUILD_TOOLS_TOKEN` secret: if you fork the project you have to adapt that step.

**Locally:** with Quartus Prime Lite 18.1, open `fpga/projects/MKRVIDOR4000_c64/project/MKRVIDOR4000_c64.qpf`, compile, then run:

```sh
python3 tools/make_bitstream.py fpga/projects/MKRVIDOR4000_c64/project/output_files/MKRVIDOR4000_c64.ttf arduino/sdram_selftest
```

## Uploading to the board

1. Download the `sdram-selftest-sketch` artifact and extract it into a folder named `sdram_selftest`. It contains everything the sketch needs: the source, `app.h`, `signature.h` and the Vidor library files.
2. Open the sketch in Arduino IDE, select the MKR Vidor 4000 board and upload it.

## ROMs on the microSD card

Create the folder `/roms/c64` on the card and copy these files into it:

| File | Content | Size |
|---|---|---|
| `basic.rom` | BASIC V2 (901226-01) | 8192 bytes |
| `kernal.rom` | KERNAL (tested with 901227-03) | 8192 bytes |
| `chargen.rom` | character set (901225-01) | 4096 bytes |

Mount the MKR MEM Shield on the Vidor **with the board powered off**, and only with this version or a later one: earlier versions drove the same pins the shield uses.

## Keyboard

`#define TASTIERA_USB` at the top of the sketch selects the mode.

### USB keyboard (`1`, default)

After uploading the sketch, unplug the PC and connect the Y cable to the board: the keyboard (or its receiver) on one end, the power supply on the other. The layout is Italian: you get the symbol printed on the key.

| Key | On the C64 |
|---|---|
| Esc | RUN/STOP |
| F9 | RUN/STOP + RESTORE |
| F10 | program menu |
| F11, Shift + F11 | joystick in port 2 or port 1 (see below) |
| F12 | reset |
| Left Ctrl | CTRL |
| Left Alt, Tab | Commodore key |
| Home, Shift + Home | HOME, clear screen |

In this mode the serial monitor is not available. To upload the sketch again, reconnect the PC and, if the port does not show up, press the board's reset button twice.

### Joystick from the keyboard

**F11** turns the joystick on in port 2, the one most games use; **Shift + F11** uses port 1. Press F11 again to turn it off.

| Key | Joystick |
|---|---|
| Arrow keys | directions |
| Right Ctrl, AltGr | fire |

While the joystick is on, the arrow keys do not move the cursor and AltGr does not type symbols. The arrows still work normally in the program menu.

Some games ask which input device to use (Arkanoid, for example): choose the joystick (press J in Arkanoid) and start with fire. Paddles and mouse are not emulated.

### Serial monitor (`0`)

Open the serial monitor at 115200 baud with line ending **New Line**: each line you send is typed on the C64 keyboard, followed by RETURN. Uppercase and lowercase letters press the same key.

Special keys are written in curly braces: `{stop}` `{restore}` `{reset}` `{clr}` `{home}` `{del}` `{inst}` `{up}` `{down}` `{left}` `{right}` `{f1}` … `{f8}`. `{restore}` is the same as RUN/STOP + RESTORE. The left arrow is `_`, the up arrow (power) is `^`.

## Loading programs

Copy `.prg`, `.p00`, `.d64` and `.t64` files into the `/roms/c64` folder of the microSD card, with names of **at most 8 characters** (for example `GAME1.D64`). `.tap` files are not supported.

1. Press **F10** (serial monitor: `{menu}`).
2. Choose with the arrow keys and press Enter; left and right change page. Choosing a `.d64` or `.t64` opens the list of programs it contains.
3. Esc (`{stop}`) goes back or closes the menu, and the previous screen returns.

Loading a program restarts the C64. BASIC programs start by themselves with `RUN`; machine-language programs with a different start address must be started with `SYS`.

Current limitations:

- the program must be a single file: programs that load further parts from disk or tape do not work;
- no fast loaders or copy protections (that would require emulating the 1541 drive);
- the SID filter is a digital approximation of the analog one, so some music and effects sound slightly different from a real C64.

## Games tried on the board

Single-file versions of Aztec Challenge, Arkanoid, Boulder Dash and Impossible Mission run with sound. Versions that load further parts from disk do not.

## What you see

- **On screen:** the BASIC startup screen with a blinking cursor. The screen stays empty until the ROMs have arrived.
- **Board LED:** steady if SDRAM and ROMs are fine, fast blinking if the SDRAM fails, slow while waiting. With the USB keyboard it turns off while a key is held down.
- **Serial monitor (115200, only with `TASTIERA_USB 0`):** status of the SDRAM and of the ROMs (for example which file is missing).

## Simulations

The **SDRAM Controller Simulation** workflow tests the SDRAM controller, the self-test, the HDMI video and audio output and the complete system. The last one uses GHDL and Verilator (`sh tools/sim_cpu.sh`) with a small test KERNAL, without any Commodore ROM. If you have the ROMs you can simulate the real boot: `ROMS=folder SALVA=$PWD/screen.ppm sh tools/sim_cpu.sh` (several minutes).

## Layout

| Folder | Content |
|---|---|
| `arduino/` | sketch for the SAM D21, with the Vidor library files it needs |
| `fpga/projects/MKRVIDOR4000_c64/` | Quartus project, sources (`rtl/`) and testbenches (`sim/`) |
| `fpga/ip/` | PLLs and T65 core |
| `fpga/constraints/` | pins and timing constraints |
| `tools/` | bitstream and simulation scripts |

## Commodore 64 ROMs

This repository **does not contain the original ROMs** (BASIC, KERNAL, character set), which are protected by copyright: do not upload them here. Obtain them legitimately and put them on your own microSD card.

## Use of artificial intelligence

Much of the code in this project was written with the assistance of an artificial intelligence. Builds and tests on the board were carried out by the author.

## License and credits

The project is distributed under the **GPL v3** license (see `LICENSE`). Third-party files keep their own terms:

- **T65**, 6502 core in `fpga/ip/T65/`, in the version used by MiSTer's C64 core: BSD-style license, reproduced below.
- **Vidor files for the sketch**, in `arduino/sdram_selftest/`, taken from VidorPeripherals: `VidorJTAG`, `VidorMailbox` and `jtag_host` are by Arduino, LGPL 2.1 or later (see `LICENSE-LGPL-2.1.txt` in the same folder; in `VidorJTAG.cpp` and `VidorJTAG.h` only the `#include` path was changed); `libxsvf.h` and `tap.c` come from libxsvf (Clifford Wolf and RIEGL), ISC-style license.
- **USB Host Library SAMD** (installed from Arduino IDE, not included in the repository): derived from the USB Host Shield library by Circuits At Home, GPL v2.
- **Pin assignment** (`vidor_s_pins.qsf`): derived from Arduino's VidorBitstream, GPL v3.
- **6510 I/O port** (`CPU_6510.vhd`): written for this project using Peter Wendrich's `cpu_6510.vhd` (FPGA64), included in MiSTer's C64 core, as a reference.
- **PLL** in `fpga/ip/SYSTEM_PLL/`: generated with Intel tools and subject to their terms.

Commodore 64 is a trademark of its respective owners. This is a hobby project, not affiliated with them, Arduino or Intel.

### T65 core license

```
Copyright (c) 2002...2015
              Daniel Wallner (jesus <at> opencores <dot> org)
              Mike Johnson   (mikej <at> fpgaarcade <dot> com)
              Wolfgang Scherr (WoS <at> pin4 <dot> at>
              Morten Leikvoll ()

All rights reserved

Redistribution and use in source and synthezised forms, with or without
modification, are permitted provided that the following conditions are met:

Redistributions of source code must retain the above copyright notice,
this list of conditions and the following disclaimer.

Redistributions in synthesized form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.

Neither the name of the author nor the names of other contributors may
be used to endorse or promote products derived from this software without
specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
```
