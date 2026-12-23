// Carica il bitstream, legge le ROM del C64 dalla microSD della MKR MEM
// Shield (cartella /c64) e le invia alla FPGA.
// Poi legge i tasti e li passa al C64, in uno di due modi:
//   TASTIERA_USB 1  tastiera USB (anche wireless con ricevitore) collegata
//                   alla Vidor con un cavo a Y alimentato. Layout italiano.
//                   Esc = RUN/STOP, F9 = RUN/STOP+RESTORE, F12 = reset,
//                   Ctrl sinistro = CTRL, Alt sinistro = tasto Commodore.
//                   Serve la libreria "USB Host Library SAMD".
//                   Il monitor seriale non c'e'. Per ricaricare lo sketch
//                   premere due volte il tasto reset della scheda.
//   TASTIERA_USB 0  monitor seriale (115200, fine riga "Nuova riga"):
//                   {stop} {restore} {reset} {clr} {home} {del} {inst}
//                   {up} {down} {left} {right} {f1} ... {f8}
// app.h e signature.h sono generati dal workflow di compilazione.
// Vidor*, jtag_host*, libxsvf.h e tap.c vengono da VidorPeripherals (LGPL 2.1).

#include <SPI.h>
#include <SD.h>
#include "VidorMailbox.h"

#define TASTIERA_USB 1

#if TASTIERA_USB
#include <hidboot.h>
#endif

__attribute__((used, section(".fpga_bitstream_signature")))
const unsigned char signatures[4096] = {
#include "signature.h"
};

__attribute__((used, section(".fpga_bitstream")))
const unsigned char bitstream[] = {
#include "app.h"
};

extern void enableFpgaClock();

const int PIN_SD_CS = 4;
const int PIN_FLASH_CS = 5;    // flash della MEM Shield: non usata

const int PIN_PASSATA = 0;     // pilotati dalla FPGA
const int PIN_OK = 1;
const int PIN_ERRORE = 2;
const int PIN_ROM_OK = 3;
const int PIN_MOSI_SHIELD = 8;

struct Rom {
  const char *nome;
  unsigned int dimensione;
};

// l'ordine e' quello che si aspetta la FPGA
const Rom ROM[] = {
  { "/c64/basic.rom", 8192 },
  { "/c64/kernal.rom", 8192 },
  { "/c64/chargen.rom", 4096 },
};

// La FPGA parte con l'immagine di fabbrica: via JTAG le si dice
// di passare al nostro bitstream
bool avviaProgetto() {
  if (!VidorMailbox.begin()) return false;
  uint32_t comando = 3;
  VidorMailbox.sendEvent(&comando, 1);
  delay(1000);
  VidorMailbox.end();
  return true;
}

bool avviato = false;
bool d8Libero = false;
String statoRom = "in attesa";

// controlla che i tre file ci siano e abbiano la dimensione giusta
bool controllaRom() {
  if (!SD.begin(PIN_SD_CS)) {
    statoRom = "microSD non trovata";
    return false;
  }
  for (const Rom &r : ROM) {
    File f = SD.open(r.nome);
    if (!f) {
      statoRom = String("manca ") + r.nome;
      return false;
    }
    unsigned long n = f.size();
    f.close();
    if (n != r.dimensione) {
      statoRom = String(r.nome) + ": " + n + " byte invece di " + r.dimensione;
      return false;
    }
  }
  return true;
}

// "C64R", 20480 byte di ROM, somma a 16 bit
bool inviaRom() {
  if (!controllaRom()) return false;

  uint16_t somma = 0;
  uint8_t blocco[256];

  Serial1.print("C64R");
  for (const Rom &r : ROM) {
    File f = SD.open(r.nome);
    if (!f) {
      statoRom = String("errore di lettura ") + r.nome;
      return false;
    }
    unsigned int resto = r.dimensione;
    while (resto > 0) {
      int n = f.read(blocco, min(resto, (unsigned int)sizeof(blocco)));
      if (n <= 0) {
        f.close();
        statoRom = String("errore di lettura ") + r.nome;
        return false;
      }
      for (int i = 0; i < n; i++) somma += blocco[i];
      Serial1.write(blocco, n);
      resto -= n;
    }
    f.close();
  }
  Serial1.write(somma & 0xFF);
  Serial1.write(somma >> 8);
  Serial1.flush();
  delay(50);

  if (!digitalRead(PIN_ROM_OK)) {
    statoRom = "la FPGA non le ha accettate";
    return false;
  }
  statoRom = "OK";
  return true;
}

// ---------------------------------------------------------------
// Tastiera: il codice di un tasto e' colonna*8 + riga nella matrice
// del C64. MAIUSC aggiunto = si preme anche SHIFT.
// ---------------------------------------------------------------
const uint16_t MAIUSC = 0x100;
const uint16_t COMANDO_RESTORE = 0x200;
const uint16_t COMANDO_RESET = 0x400;
const uint16_t NESSUNO = 0xFFFF;
const int TASTO_SHIFT = 15;

#if !TASTIERA_USB
const char CARATTERI[] = "3WA4ZSE5RD6CFTX7YG8BHUV9IJ0MKON+PL-.:@,*;=^/1_2 Q\r";
const uint8_t CODICI[] = {
   8,  9, 10, 11, 12, 13, 14,
  16, 17, 18, 19, 20, 21, 22, 23,
  24, 25, 26, 27, 28, 29, 30, 31,
  32, 33, 34, 35, 36, 37, 38, 39,
  40, 41, 42, 43, 44, 45, 46, 47,
  49, 50, 53, 54, 55,
  56, 57, 59, 60, 62, 1
};

// caratteri che sul C64 si fanno con SHIFT, e il tasto corrispondente
const char CON_SHIFT[] = "!\"#$%&'()<>?[]";
const char TASTO_BASE[] = "123456789,./:;";

struct Speciale {
  const char *nome;
  uint16_t tasto;
};

const Speciale SPECIALI[] = {
  { "stop", 63 },  { "restore", COMANDO_RESTORE },  { "reset", COMANDO_RESET },
  { "home", 51 },  { "clr", 51 | MAIUSC },
  { "del", 0 },    { "inst", 0 | MAIUSC },
  { "down", 7 },   { "up", 7 | MAIUSC },
  { "right", 2 },  { "left", 2 | MAIUSC },
  { "f1", 4 },     { "f2", 4 | MAIUSC },  { "f3", 5 },  { "f4", 5 | MAIUSC },
  { "f5", 6 },     { "f6", 6 | MAIUSC },  { "f7", 3 },  { "f8", 3 | MAIUSC },
};

uint16_t tastoDi(char c) {
  c = toupper(c);
  if (c == '\0') return NESSUNO;
  const char *p = strchr(CON_SHIFT, c);
  uint16_t extra = 0;
  if (p) {
    c = TASTO_BASE[p - CON_SHIFT];
    extra = MAIUSC;
  }
  p = strchr(CARATTERI, c);
  return p ? (CODICI[p - CARATTERI] | extra) : NESSUNO;
}

// $A5, 8 byte di matrice, comandi, somma
void inviaStato(uint16_t tasto) {
  uint8_t m[11] = { 0xA5 };
  if (tasto != NESSUNO) {
    if (tasto & COMANDO_RESTORE) {
      m[9] = 1;
      m[8] = 0x80;             // insieme a RUN/STOP (tasto 63)
    }
    else if (tasto & COMANDO_RESET) m[9] = 2;
    else {
      int codice = tasto & 0xFF;
      m[1 + codice / 8] |= 1 << (codice % 8);
      if (tasto & MAIUSC) m[1 + TASTO_SHIFT / 8] |= 1 << (TASTO_SHIFT % 8);
    }
  }
  for (int i = 1; i <= 9; i++) m[10] += m[i];
  Serial1.write(m, sizeof(m));
}

// il KERNAL legge la tastiera 60 volte al secondo
void premi(uint16_t tasto) {
  if (tasto == NESSUNO) return;
  if (tasto & COMANDO_RESTORE) {
    inviaStato(63);            // STOP gia' giu' quando arriva l'NMI
    delay(50);
  }
  inviaStato(tasto);
  delay(tasto & COMANDO_RESET ? 200 : 35);
  inviaStato(NESSUNO);
  delay(35);
}

void leggiTastiera() {
  static String comando;       // testo dentro le parentesi graffe
  static bool graffa = false;
  static char precedente = 0;

  if (!Serial.available()) return;
  char c = Serial.read();
  char prima = precedente;
  precedente = c;

  if (graffa) {
    if (c == '}') {
      graffa = false;
      for (const Speciale &s : SPECIALI)
        if (comando.equalsIgnoreCase(s.nome)) premi(s.tasto);
    } else if (c == '\r' || c == '\n' || comando.length() >= 8) {
      graffa = false;
    } else {
      comando += c;
    }
    return;
  }

  if (c == '{') {
    graffa = true;
    comando = "";
  } else if (c == '\r' || c == '\n') {
    if (c == '\n' && prima == '\r') return;
    premi(tastoDi('\r'));
    delay(250);                // il BASIC elabora la riga
  } else {
    premi(tastoDi(c));
  }
}

#else   // tastiera USB

// Codici HID che non sono lettere: tasto del C64 senza SHIFT, con SHIFT e
// con AltGr (layout italiano: esce il simbolo stampato sul tasto)
const uint16_t S = MAIUSC;
const uint16_t NO = NESSUNO;

struct Voce {
  uint8_t hid;
  uint16_t normale, maiusc, altgr;
};

const Voce VOCI[] = {
  { 0x1E, 56, S | 56, NO },          // 1 !
  { 0x1F, 59, S | 59, NO },          // 2 "
  { 0x20, 8, 48, NO },               // 3 sterlina
  { 0x21, 11, S | 11, NO },          // 4 $
  { 0x22, 16, S | 16, NO },          // 5 %
  { 0x23, 19, S | 19, NO },          // 6 &
  { 0x24, 24, 55, NO },              // 7 /
  { 0x25, 27, S | 27, NO },          // 8 (
  { 0x26, 32, S | 32, NO },          // 9 )
  { 0x27, 35, 53, NO },              // 0 =
  { 0x2D, S | 24, S | 55, NO },      // ' ?
  { 0x2E, 54, 54, NO },              // i accentata ^ : freccia in su
  { 0x2F, S | 45, S | 45, S | 45 },  // [
  { 0x30, 40, 49, S | 50 },          // + * ]
  { 0x31, 57, 57, NO },              // u accentata: freccia a sinistra
  { 0x32, 57, 57, NO },
  { 0x33, 46, 46, 46 },              // o accentata, @
  { 0x34, S | 8, S | 8, S | 8 },     // a accentata, #
  { 0x35, 57, 57, NO },              // barra rovesciata
  { 0x36, 47, 50, NO },              // , ;
  { 0x37, 44, 45, NO },              // . :
  { 0x38, 43, 57, NO },              // - _
  { 0x64, S | 47, S | 44, NO },      // < >
  { 0x54, 55, 55, NO },              // tastierino / * - +
  { 0x55, 49, 49, NO },
  { 0x56, 43, 43, NO },
  { 0x57, 40, 40, NO },
  { 0x59, 56, 56, NO },  { 0x5A, 59, 59, NO },  { 0x5B, 8, 8, NO },
  { 0x5C, 11, 11, NO },  { 0x5D, 16, 16, NO },  { 0x5E, 19, 19, NO },
  { 0x5F, 24, 24, NO },  { 0x60, 27, 27, NO },  { 0x61, 32, 32, NO },
  { 0x62, 35, 35, NO },  { 0x63, 44, 44, NO },
  { 0x28, 1, S | 1, NO },            // Invio
  { 0x58, 1, S | 1, NO },
  { 0x29, 63, S | 63, NO },          // Esc = RUN/STOP
  { 0x2A, 0, S | 0, NO },            // Backspace = DEL
  { 0x4C, 0, S | 0, NO },            // Canc
  { 0x49, S | 0, S | 0, NO },        // Ins
  { 0x4A, 51, S | 51, NO },          // Home, con SHIFT pulisce
  { 0x2C, 60, S | 60, NO },          // spazio
  { 0x2B, 61, S | 61, NO },          // Tab = tasto Commodore
  { 0x4F, 2, 2, NO },                // destra
  { 0x50, S | 2, S | 2, NO },        // sinistra
  { 0x51, 7, 7, NO },                // giu'
  { 0x52, S | 7, S | 7, NO },        // su
  { 0x3A, 4, 4, NO },      { 0x3B, S | 4, S | 4, NO },   // F1 F2
  { 0x3C, 5, 5, NO },      { 0x3D, S | 5, S | 5, NO },
  { 0x3E, 6, 6, NO },      { 0x3F, S | 6, S | 6, NO },
  { 0x40, 3, 3, NO },      { 0x41, S | 3, S | 3, NO },   // F7 F8
};

// lettere A..Z
const uint8_t LETTERE[26] = {
  10, 28, 20, 18, 14, 21, 26, 29, 33, 34, 37, 42, 36,
  39, 38, 41, 62, 17, 13, 22, 30, 31,  9, 23, 25, 12
};

// stati della tastiera in attesa di essere inviati
struct Stato {
  uint64_t tasti;
  uint8_t comandi;
};

const int CODA = 16;
Stato coda[CODA];
volatile int primo = 0, ultimo = 0;
bool tastoGiu = false;

void accoda(uint64_t tasti, uint8_t comandi) {
  int dopo = (ultimo + 1) % CODA;
  if (dopo == primo) ultimo = (ultimo + CODA - 1) % CODA;   // piena: sovrascrive
  coda[ultimo] = { tasti, comandi };
  ultimo = (ultimo + 1) % CODA;
}

uint64_t bitTasto(int codice) {
  return (uint64_t)1 << codice;
}

// un rapporto "boot": modificatori, riservato, fino a 6 tasti
class Lettore : public HIDReportParser {
  bool bloccoMaiusc = false;
  bool capsPrima = false;
  bool f9Prima = false;

 public:
  void Parse(HID *hid, uint32_t isRptId, uint32_t len, uint8_t *buf) {
    if (len < 8 || buf[2] == 1) return;      // troppi tasti insieme

    bool shiftSin = buf[0] & 0x02;
    bool shiftDes = buf[0] & 0x20;
    bool maiusc = shiftSin || shiftDes;
    bool altGr = buf[0] & 0x40;

    uint64_t tasti = 0;
    uint8_t comandi = 0;
    bool serveShift = false, altri = false, caps = false, f9 = false;

    for (int i = 2; i < 8; i++) {
      uint8_t k = buf[i];
      uint16_t t = NESSUNO;
      if (k == 0) continue;
      if (k >= 0x04 && k <= 0x1D) {
        t = LETTERE[k - 0x04];
        if (maiusc || bloccoMaiusc) t |= MAIUSC;
      } else if (k == 0x39) {
        caps = true;
      } else if (k == 0x42) {                // F9
        f9 = true;
      } else if (k == 0x45) {                // F12
        comandi |= 2;
      } else {
        for (const Voce &v : VOCI)
          if (v.hid == k) t = altGr ? v.altgr : maiusc ? v.maiusc : v.normale;
      }
      if (t == NESSUNO) continue;
      altri = true;
      tasti |= bitTasto(t & 0xFF);
      if (t & MAIUSC) serveShift = true;
    }

    // con un tasto premuto lo SHIFT lo decide il simbolo; da solo passa
    // cosi' com'e' (serve ai giochi)
    if (serveShift) tasti |= bitTasto(TASTO_SHIFT);
    if (!altri) {
      if (shiftSin) tasti |= bitTasto(TASTO_SHIFT);
      if (shiftDes) tasti |= bitTasto(52);
    }
    if (buf[0] & 0x11) tasti |= bitTasto(58);     // Ctrl = CTRL
    if (buf[0] & 0x04) tasti |= bitTasto(61);     // Alt = tasto Commodore

    if (caps && !capsPrima) bloccoMaiusc = !bloccoMaiusc;
    capsPrima = caps;

    if (f9 && !f9Prima) {                    // RUN/STOP, poi RESTORE
      accoda(tasti | bitTasto(63), 0);
      accoda(tasti | bitTasto(63), 0);
      accoda(tasti | bitTasto(63), 1);
    }
    f9Prima = f9;

    tastoGiu = tasti != 0 || comandi != 0 || f9;
    accoda(tasti, comandi);
  }
};

USBHost usb;
HIDBoot<HID_PROTOCOL_KEYBOARD> tastiera(&usb);
Lettore lettore;

// ogni stato resta almeno 25 ms: il KERNAL guarda la tastiera ogni 17
void inviaCoda() {
  static unsigned long quando = 0;
  if (primo == ultimo || millis() - quando < 25) return;
  Stato st = coda[primo];
  primo = (primo + 1) % CODA;

  uint8_t m[11] = { 0xA5 };
  for (int i = 0; i < 8; i++) m[1 + i] = st.tasti >> (8 * i);
  m[9] = st.comandi;
  for (int i = 1; i <= 9; i++) m[10] += m[i];
  Serial1.write(m, sizeof(m));
  quando = millis();
}

#endif  // tastiera

void setup() {
  // i pin pilotati dalla FPGA devono restare ingressi
  pinMode(PIN_PASSATA, INPUT);
  pinMode(PIN_OK, INPUT);
  pinMode(PIN_ERRORE, INPUT);
  pinMode(PIN_ROM_OK, INPUT);
  pinMode(LED_BUILTIN, OUTPUT);

  pinMode(PIN_FLASH_CS, OUTPUT);
  digitalWrite(PIN_FLASH_CS, HIGH);

#if !TASTIERA_USB
  Serial.begin(115200);
#endif
  Serial1.begin(115200);   // ROM verso la FPGA (D14), diagnostica da D13
  enableFpgaClock();
  avviato = avviaProgetto();

  // D8 (MOSI della shield) e' anche il piedino nCEO della FPGA: prima di
  // usarlo si controlla, solo leggendo, che la FPGA non lo tenga basso
  pinMode(PIN_MOSI_SHIELD, INPUT_PULLUP);
  delay(10);
  d8Libero = digitalRead(PIN_MOSI_SHIELD);
  pinMode(PIN_MOSI_SHIELD, INPUT);
  if (!d8Libero) statoRom = "D8 occupato dalla FPGA, microSD non usata";

#if TASTIERA_USB
  usb.Init();
  tastiera.SetReportParser(0, &lettore);
#endif
}

void loop() {
  // inoltra solo righe intere, per non mescolarle allo stato
  static String riga;
  while (Serial1.available()) {
    char c = Serial1.read();
    if (c == '\n') {
#if !TASTIERA_USB
      Serial.println(riga);
#endif
      riga = "";
    }
    else if (c != '\r' && riga.length() < 60) riga += c;
  }

  // se l'invio non riesce (per esempio manca la scheda) riprova
  static bool inviate = false;
  static unsigned long ultimoTentativo = 0;
  if (avviato && d8Libero && !inviate && millis() - ultimoTentativo >= 2000) {
    inviate = inviaRom();
    ultimoTentativo = millis();
  }

#if TASTIERA_USB
  usb.Task();
  if (inviate) inviaCoda();
#else
  if (inviate) leggiTastiera();
#endif

  static int ultima = LOW;
  static unsigned long passate = 0;
  int p = digitalRead(PIN_PASSATA);
  if (p != ultima) {
    ultima = p;
    passate++;
  }

  bool errore = digitalRead(PIN_ERRORE);
  bool ok = digitalRead(PIN_OK) && !errore && passate > 0;

  // LED: fisso = tutto OK, lampeggio veloce = errore, lento = in attesa
#if TASTIERA_USB
  if (ok && inviate) digitalWrite(LED_BUILTIN, !tastoGiu);
#else
  if (ok && inviate) digitalWrite(LED_BUILTIN, HIGH);
#endif
  else digitalWrite(LED_BUILTIN, (millis() / (errore ? 100 : 1000)) % 2);

#if !TASTIERA_USB
  // lo stato si stampa solo quando cambia
  static unsigned long t = 0;
  static String ultimoStato;
  if (millis() - t >= 1000) {
    t = millis();
    String stato = avviato ? "" : "(JTAG non risponde) ";
    stato += "SDRAM ";
    stato += errore ? "ERRORE" : ok ? "OK" : "in attesa";
    stato += d8Libero ? "  D8 libero" : "  D8 BASSO";
    stato += "  ROM: " + statoRom;
    if (stato != ultimoStato || !Serial) {
      Serial.println(stato);
      ultimoStato = Serial ? stato : String();
    }
  }
#endif
}
