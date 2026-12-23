// Carica il bitstream, legge le ROM del C64 dalla microSD della MKR MEM
// Shield (cartella /c64) e le invia alla FPGA.
// Poi il monitor seriale (115200, fine riga "Nuova riga") fa da tastiera:
//   {restore} = RUN/STOP + RESTORE
//   {stop} {restore} {reset} {clr} {home} {del} {inst}
//   {up} {down} {left} {right} {f1} ... {f8}
// app.h e signature.h sono generati dal workflow di compilazione.
// Vidor*, jtag_host*, libxsvf.h e tap.c vengono da VidorPeripherals (LGPL 2.1).

#include <SPI.h>
#include <SD.h>
#include "VidorMailbox.h"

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

void setup() {
  // i pin pilotati dalla FPGA devono restare ingressi
  pinMode(PIN_PASSATA, INPUT);
  pinMode(PIN_OK, INPUT);
  pinMode(PIN_ERRORE, INPUT);
  pinMode(PIN_ROM_OK, INPUT);
  pinMode(LED_BUILTIN, OUTPUT);

  pinMode(PIN_FLASH_CS, OUTPUT);
  digitalWrite(PIN_FLASH_CS, HIGH);

  Serial.begin(115200);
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
}

void loop() {
  // inoltra solo righe intere, per non mescolarle allo stato
  static String riga;
  while (Serial1.available()) {
    char c = Serial1.read();
    if (c == '\n') { Serial.println(riga); riga = ""; }
    else if (c != '\r' && riga.length() < 60) riga += c;
  }

  // se l'invio non riesce (per esempio manca la scheda) riprova
  static bool inviate = false;
  static unsigned long ultimoTentativo = 0;
  if (avviato && d8Libero && !inviate && millis() - ultimoTentativo >= 2000) {
    inviate = inviaRom();
    ultimoTentativo = millis();
  }

  if (inviate) leggiTastiera();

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
  if (ok && inviate) digitalWrite(LED_BUILTIN, HIGH);
  else digitalWrite(LED_BUILTIN, (millis() / (errore ? 100 : 1000)) % 2);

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
}
