# Vidor4000 C64

Emulatore hardware del Commodore 64 per **Arduino MKR Vidor 4000**, realizzato nella FPGA Intel Cyclone 10 LP (10CL016) della scheda.

L'obiettivo è un Commodore 64 utilizzabile su un televisore HDMI, con tastiera USB, controller PlayStation 4 e caricamento dei programmi da microSD.

> **Progetto in sviluppo:** non esegue ancora il BASIC né i giochi.

## Stato del progetto

| Componente | Stato |
|---|---|
| SDRAM da 8 MB con autotest | funziona sulla scheda |
| CPU 6510 (core T65) | funziona sulla scheda |
| Uscita HDMI 720×576 a 50 Hz | funziona sulla scheda |
| VIC-II, solo modo testo 40×25 | funziona sulla scheda |
| 64 KB di RAM in SDRAM e commutazione RAM/ROM/I-O | superata la simulazione e la compilazione, da confermare sulla scheda |
| Caricamento delle ROM BASIC, KERNAL e caratteri | da fare |
| CIA 6526 e tastiera USB | da fare |
| VIC-II completo (bitmap, sprite, raster) | da fare |
| SID (audio) | da fare |
| Caricamento da microSD e controller PS4 | da fare |

Oggi all'avvio la scheda prova una volta la SDRAM, poi il 6510 esegue un programma di prova che controlla CPU, memoria e commutazione delle ROM, e mostra l'esito sullo schermo.

## Cosa serve

- Arduino MKR Vidor 4000
- cavo micro HDMI e un televisore o monitor che accetti 576p a 50 Hz
- cavo USB per caricare lo sketch
- Arduino IDE con il pacchetto delle schede SAMD

## Compilazione

**Con GitHub Actions:** nella scheda *Actions* avviare a mano **Compila FPGA Vidor 4000 C64**. Il workflow scarica Quartus da un repository privato e richiede il secret `BUILD_TOOLS_TOKEN`: chi fa un fork deve adattare quel passaggio.

**In locale:** con Quartus Prime Lite 18.1, aprire `fpga/projects/MKRVIDOR4000_c64/project/MKRVIDOR4000_c64.qpf`, compilare e poi eseguire:

```sh
python3 tools/make_bitstream.py fpga/projects/MKRVIDOR4000_c64/project/output_files/MKRVIDOR4000_c64.ttf arduino/sdram_selftest
```

## Caricamento sulla scheda

1. Scaricare l'artefatto `sdram-selftest-sketch` (contiene lo sketch, `app.h` e `signature.h`) ed estrarlo in una cartella chiamata `sdram_selftest`.
2. Copiare nella stessa cartella questi file, presi dalla libreria VidorPeripherals di Arduino, correggendo solo i percorsi degli `#include`: `VidorJTAG.cpp`, `VidorJTAG.h`, `VidorMailbox.cpp`, `VidorMailbox.h`, `jtag_host.cpp`, `jtag_host.h`, `libxsvf.h`, `tap.c`.
3. Aprire lo sketch con Arduino IDE, scegliere la scheda MKR Vidor 4000 e caricarlo.

## Cosa si vede

- **Sullo schermo:** l'esito di CPU, SDRAM e RAM. Il bordo rosso indica un errore.
- **LED della scheda:** fisso se le prove sono superate, lampeggio veloce in caso di errore, lento in attesa.
- **Monitor seriale (115200):** il dettaglio delle prove.

## Simulazioni

Il workflow **SDRAM Controller Simulation** prova controller SDRAM, autotest, uscita video e CPU con la sua memoria. L'ultima usa GHDL e Verilator (`sh tools/sim_cpu.sh`) e richiede diversi minuti.

## Struttura

| Cartella | Contenuto |
|---|---|
| `arduino/` | sketch per il SAM D21 |
| `fpga/projects/MKRVIDOR4000_c64/` | progetto Quartus, sorgenti (`rtl/`) e testbench (`sim/`) |
| `fpga/ip/` | PLL e core T65 |
| `fpga/constraints/` | pin e vincoli di timing |
| `tools/` | script per bitstream, caratteri e simulazione |

## ROM del Commodore 64

Il repository **non contiene le ROM originali** (BASIC, KERNAL, caratteri), che sono protette da copyright: non vanno caricate qui. I caratteri usati ora sono stati disegnati per questo progetto.

## Uso dell'intelligenza artificiale

Gran parte del codice di questo progetto è stata scritta con l'assistenza di un'intelligenza artificiale. La compilazione e le prove sulla scheda sono state eseguite dall'autore.

## Licenza e crediti

Il progetto è distribuito con licenza **GPL v3** (vedi `LICENSE`). I file di terzi mantengono le proprie condizioni:

- **T65**, core 6502 in `fpga/ip/T65/`, nella versione usata dal core C64 di MiSTer: licenza di tipo BSD, riportata sotto.
- **File Vidor dello sketch**, presi da VidorPeripherals (da copiare a mano, non sono nel repository): `VidorJTAG`, `VidorMailbox` e `jtag_host` sono di Arduino, LGPL 2.1 o successiva; `libxsvf.h` e `tap.c` vengono da libxsvf (Clifford Wolf e RIEGL), licenza di tipo ISC.
- **Assegnazione dei pin** (`vidor_s_pins.qsf`): derivata da VidorBitstream di Arduino, GPL v3.
- **Porta di I/O del 6510** (`CPU_6510.vhd`): scritta per questo progetto seguendo come riferimento `cpu_6510.vhd` di Peter Wendrich (FPGA64), incluso nel core C64 di MiSTer.
- **PLL** in `fpga/ip/SYSTEM_PLL/`: generata con gli strumenti Intel e soggetta alle relative condizioni.

Commodore 64 è un marchio dei rispettivi proprietari. Questo è un progetto amatoriale, non affiliato a loro né ad Arduino o Intel.

### Licenza del core T65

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
