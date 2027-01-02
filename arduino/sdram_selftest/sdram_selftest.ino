// Carica il bitstream, legge le ROM del C64 dalla microSD della MKR MEM
// Shield (cartella /roms/c64) e le invia alla FPGA.
// Poi legge i tasti e li passa al C64, in uno di due modi:
//   TASTIERA_USB 1  tastiera USB (anche wireless con ricevitore) collegata
//                   alla Vidor con un cavo a Y alimentato. Layout italiano.
//                   Esc = RUN/STOP, F9 = RUN/STOP+RESTORE, F12 = reset,
//                   Ctrl sinistro = CTRL, Alt sinistro = tasto Commodore.
//                   F10 = menu dei programmi (.PRG, .P00, .D64 e .T64 in /roms/c64).
//                   F11 = joystick in porta 2 (Maiusc+F11 = porta 1),
//                   di nuovo F11 per tornare alle frecce. Con il joystick:
//                   frecce = direzioni, Ctrl destro o AltGr = fuoco.
//                   Serve la libreria "USB Host Library SAMD".
//                   Il monitor seriale non c'e'. Per ricaricare lo sketch
//                   premere due volte il tasto reset della scheda.
//   TASTIERA_USB 0  monitor seriale (115200, fine riga "Nuova riga"):
//                   {stop} {restore} {reset} {clr} {home} {del} {inst}
//                   {up} {down} {left} {right} {f1} ... {f8}
//                   {menu}, poi {up} {down}, Invio carica, {stop} esce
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
  { "/roms/c64/basic.rom", 8192 },
  { "/roms/c64/kernal.rom", 8192 },
  { "/roms/c64/chargen.rom", 4096 },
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
// Comandi alla FPGA
// ---------------------------------------------------------------
const uint8_t F_RESTORE = 1;
const uint8_t F_RESET = 2;
const uint8_t F_FERMA = 4;     // CPU ferma: menu e caricamento

// $A5, 8 byte di matrice, comandi, somma
void invia(uint64_t tasti, uint8_t comandi) {
  uint8_t m[11] = { 0xA5 };
  for (int i = 0; i < 8; i++) m[1 + i] = tasti >> (8 * i);
  m[9] = comandi;
  for (int i = 1; i <= 9; i++) m[10] += m[i];
  Serial1.write(m, sizeof(m));
}

// $A6 scrive nella RAM del C64, $A7 solo sul video
void scrivi(uint8_t comando, uint16_t indirizzo, const uint8_t *dati, int n) {
  while (n > 0) {
    uint8_t pezzo = n > 255 ? 255 : n;
    uint8_t testa[4] = { comando, (uint8_t)indirizzo,
                         (uint8_t)(indirizzo >> 8), pezzo };
    Serial1.write(testa, sizeof(testa));
    Serial1.write(dati, pezzo);
    dati += pezzo;
    indirizzo += pezzo;
    n -= pezzo;
  }
}

// preme e rilascia un tasto del C64
void batti(int codice) {
  invia((uint64_t)1 << codice, 0);
  delay(35);
  invia(0, 0);
  delay(35);
}

// ---------------------------------------------------------------
// Menu dei programmi
// ---------------------------------------------------------------
enum { M_NIENTE, M_APRI, M_SU, M_GIU, M_SX, M_DX, M_INVIO, M_ESCI };

const int MAX_VOCI = 144;      // quante ne contiene un dischetto
const int RIGHE = 20;

struct Programma {
  char nome[17];
  uint8_t traccia, settore;    // solo dentro un .D64
  uint16_t indirizzo, lungo;   // solo dentro un .T64
  uint32_t inizio;
};

Programma elenco[MAX_VOCI];
int quanti = 0, scelto = 0;
bool menuAperto = false;
bool nelDisco = false;
char disco[13];                // nome del .D64 o .T64 aperto
volatile int comandoMenu = M_NIENTE;

String percorso(const char *nome) {
  return String("/roms/c64/") + nome;
}

bool finisceCon(const char *nome, const char *fine) {
  int n = strlen(nome), m = strlen(fine);
  return n > m && strcasecmp(nome + n - m, fine) == 0;
}

// .D64 e .T64 contengono un elenco di programmi
bool contenitore(const char *nome) {
  return finisceCon(nome, ".D64") || finisceCon(nome, ".T64");
}

void elencaFile() {
  quanti = 0;
  scelto = 0;
  nelDisco = false;
  File cartella = SD.open("/roms/c64");
  if (!cartella) return;
  while (quanti < MAX_VOCI) {
    File f = cartella.openNextFile();
    if (!f) break;
    if (!f.isDirectory() &&
        (finisceCon(f.name(), ".PRG") || finisceCon(f.name(), ".P00") ||
         contenitore(f.name()))) {
      strncpy(elenco[quanti].nome, f.name(), 16);
      elenco[quanti].nome[16] = 0;
      quanti++;
    }
    f.close();
  }
  cartella.close();
}

// dischetto 1541: le tracce esterne hanno piu' settori
int settoriDi(int traccia) {
  return traccia <= 17 ? 21 : traccia <= 24 ? 19 : traccia <= 30 ? 18 : 17;
}

bool leggiSettore(File &f, int traccia, int settore, uint8_t *dati) {
  if (traccia < 1 || traccia > 40 || settore >= settoriDi(traccia))
    return false;
  uint32_t n = settore;
  for (int t = 1; t < traccia; t++) n += settoriDi(t);
  return f.seek(n * 256) && f.read(dati, 256) == 256;
}

uint32_t numero(const uint8_t *p, int byte) {
  uint32_t n = 0;
  while (byte--) n = (n << 8) | p[byte];
  return n;
}

// .T64: 64 byte di intestazione, poi 32 byte per ogni programma
void elencaNastro(File &f) {
  uint8_t e[32];
  uint32_t totale = f.size();
  if (!f.seek(32) || f.read(e, 32) != 32) return;
  int voci = numero(e + 2, 2);             // posti nell'elenco
  if (voci < 1) voci = 1;                  // certi file scrivono 0
  if (voci > MAX_VOCI) voci = MAX_VOCI;

  for (int i = 0; i < voci && quanti < MAX_VOCI; i++) {
    if (!f.seek(64 + i * 32) || f.read(e, 32) != 32) break;
    uint32_t inizio = numero(e + 8, 4);
    if (e[0] == 0 || inizio < 64 || inizio >= totale) continue;

    // l'indirizzo finale e' spesso sbagliato: non si va oltre il
    // programma seguente o la fine del file
    uint32_t limite = totale;
    for (int k = 0; k < voci; k++) {
      uint8_t a[4];
      if (!f.seek(64 + k * 32 + 8) || f.read(a, 4) != 4) break;
      uint32_t altro = numero(a, 4);
      if (altro > inizio && altro < limite) limite = altro;
    }
    uint32_t da = numero(e + 2, 2), fino = numero(e + 4, 2);
    uint32_t lungo = limite - inizio;
    if (fino > da && fino - da < lungo) lungo = fino - da;
    if (lungo > 0xFFFF) lungo = 0xFFFF;

    Programma &p = elenco[quanti++];
    p.indirizzo = da;
    p.lungo = lungo;
    p.inizio = inizio;
    int n = 16;
    while (n > 0 && (e[15 + n] == 0x20 || e[15 + n] == 0xA0 || !e[15 + n]))
      n--;
    memcpy(p.nome, e + 16, n);
    p.nome[n] = 0;
  }
}

void elencaDisco() {
  quanti = 0;
  scelto = 0;
  nelDisco = true;
  File f = SD.open(percorso(disco).c_str());
  if (!f) return;
  if (finisceCon(disco, ".T64")) {
    elencaNastro(f);
    f.close();
    return;
  }
  uint8_t s[256];
  int traccia = 18, settore = 1;
  for (int giro = 0; giro < 19 && leggiSettore(f, traccia, settore, s); giro++) {
    for (int v = 0; v < 8 && quanti < MAX_VOCI; v++) {
      const uint8_t *e = s + v * 32;
      if ((e[2] & 0x87) != 0x82) continue;       // solo file PRG chiusi
      Programma &p = elenco[quanti++];
      p.traccia = e[3];
      p.settore = e[4];
      int n = 0;
      while (n < 16 && e[5 + n] != 0xA0) {
        p.nome[n] = e[5 + n];
        n++;
      }
      p.nome[n] = 0;
    }
    if (s[0] == 0) break;
    traccia = s[0];
    settore = s[1];
  }
  f.close();
}

// da PETSCII ai codici video
uint8_t codiceVideo(uint8_t c) {
  c = toupper(c);
  if (c >= 'A' && c <= 'Z') return c - 'A' + 1;
  if (c >= 0x20 && c <= 0x3F) return c;
  if (c >= 0xC1 && c <= 0xDA) return c - 0x80;
  if (c == '_') return 0x64;
  if (c == '~') return 0x2D;
  return 0x2E;
}

void rigaVideo(int riga, const char *testo, bool inversa) {
  uint8_t r[40], colore[40];
  int n = strlen(testo);
  for (int i = 0; i < 40; i++) {
    r[i] = i >= 1 && i - 1 < n ? codiceVideo(testo[i - 1]) : 0x20;
    if (inversa) r[i] |= 0x80;
    colore[i] = inversa ? 1 : 14;
  }
  scrivi(0xA7, riga * 40, r, 40);
  scrivi(0xA7, 0x800 + riga * 40, colore, 40);
}

void disegnaMenu() {
  int primaVoce = (scelto / RIGHE) * RIGHE;
  rigaVideo(0, nelDisco ? disco : "PROGRAMMI IN /ROMS/C64", true);
  rigaVideo(1, "", false);
  for (int i = 0; i < RIGHE; i++) {
    int v = primaVoce + i;
    const char *nome = v < quanti ? elenco[v].nome : "";
    if (quanti == 0 && i == 0) nome = "NESSUN PROGRAMMA";
    rigaVideo(2 + i, nome, v < quanti && v == scelto);
  }
  rigaVideo(22, "", false);
  rigaVideo(23, "FRECCE: SCEGLI   INVIO: CARICA", false);
  rigaVideo(24, nelDisco ? "ESC: TORNA ALL'ELENCO" : "ESC: CHIUDI", false);
}

void apriMenu() {
  menuAperto = true;
  uint8_t joy[2] = { 0xA9, 0 };
  Serial1.write(joy, sizeof(joy));
  invia(0, F_FERMA);
  delay(5);
  elencaFile();
  disegnaMenu();
}

void chiudiMenu() {
  uint8_t ridisegna = 0xA8;
  Serial1.write(&ridisegna, 1);  // rimette lo schermo del C64
  Serial1.flush();
  delay(50);
  invia(0, 0);
  menuAperto = false;
}

// Riavvia il C64, mette il programma in RAM e, se e' BASIC, da' RUN
void carica(int voce) {
  File f = SD.open(percorso(nelDisco ? disco : elenco[voce].nome).c_str());
  if (!f) return;

  invia(0, F_RESET);
  delay(100);
  invia(0, 0);
  delay(3500);                 // il BASIC si avvia
  invia(0, F_FERMA);
  delay(5);

  uint8_t s[256];
  uint32_t indirizzo = 0, fine = 0;
  int traccia = elenco[voce].traccia, settore = elenco[voce].settore;
  bool primo = true;

  bool nastro = nelDisco && finisceCon(disco, ".T64");
  bool dischetto = nelDisco && !nastro;
  uint32_t resto = 0;
  if (nastro) {                // indirizzo e lunghezza sono nell'elenco
    indirizzo = fine = elenco[voce].indirizzo;
    resto = elenco[voce].lungo;
    f.seek(elenco[voce].inizio);
    primo = false;
  } else if (!nelDisco && finisceCon(elenco[voce].nome, ".P00")) {
    f.seek(26);                // intestazione, poi e' un .PRG
  }

  for (int giro = 0; giro < 800; giro++) {
    int inizio = 0, n = 0;
    if (dischetto) {
      // ogni settore: traccia e settore successivi, poi 254 byte
      if (!leggiSettore(f, traccia, settore, s)) break;
      inizio = 2;
      n = s[0] ? 254 : s[1] - 1;
      traccia = s[0];
      settore = s[1];
    } else if (nastro) {
      n = f.read(s, resto < sizeof(s) ? resto : sizeof(s));
      if (n > 0) resto -= n;
    } else {
      n = f.read(s, sizeof(s));
    }
    if (primo) {               // i primi due byte dicono dove va
      if (n < 3) break;
      indirizzo = s[inizio] | (s[inizio + 1] << 8);
      fine = indirizzo;
      inizio += 2;
      n -= 2;
      primo = false;
    }
    if (n <= 0) break;
    if (fine + n > 0x10000) n = 0x10000 - fine;
    scrivi(0xA6, fine, s + inizio, n);
    fine += n;
    if (dischetto ? traccia == 0 : nastro ? resto == 0 : f.available() == 0)
      break;
  }
  f.close();

  bool basic = indirizzo == 0x0801 && fine > indirizzo;
  if (basic) {
    // fine del programma: variabili, matrici e stringhe iniziano li'
    uint8_t p[6] = { (uint8_t)fine, (uint8_t)(fine >> 8),
                     (uint8_t)fine, (uint8_t)(fine >> 8),
                     (uint8_t)fine, (uint8_t)(fine >> 8) };
    scrivi(0xA6, 0x2D, p, 6);
    scrivi(0xA6, 0xAE, p, 2);
  }
  Serial1.flush();
  delay(5);
  invia(0, 0);
  delay(50);

  if (basic) {
    batti(17);                 // R
    batti(30);                 // U
    batti(39);                 // N
    batti(1);                  // RETURN
  }
}

void eseguiMenu(int c) {
  if (c == M_APRI) {
    if (!menuAperto) apriMenu();
    else chiudiMenu();
    return;
  }
  if (!menuAperto) return;

  if (c == M_SU && scelto > 0) scelto--;
  else if (c == M_GIU && scelto < quanti - 1) scelto++;
  else if (c == M_SX) scelto = scelto >= RIGHE ? scelto - RIGHE : 0;
  else if (c == M_DX) scelto = scelto + RIGHE < quanti ? scelto + RIGHE : (quanti ? quanti - 1 : 0);
  else if (c == M_ESCI) {
    if (!nelDisco) { chiudiMenu(); return; }
    elencaFile();
  } else if (c == M_INVIO && quanti > 0) {
    if (!nelDisco && contenitore(elenco[scelto].nome)) {
      strncpy(disco, elenco[scelto].nome, sizeof(disco) - 1);
      elencaDisco();
    } else {
      menuAperto = false;
      carica(scelto);
      return;
    }
  }
  disegnaMenu();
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

void inviaStato(uint16_t tasto) {
  uint64_t tasti = 0;
  uint8_t comandi = 0;
  if (tasto != NESSUNO) {
    if (tasto & COMANDO_RESTORE) {
      comandi = F_RESTORE;
      tasti = (uint64_t)1 << 63;     // insieme a RUN/STOP
    } else if (tasto & COMANDO_RESET) {
      comandi = F_RESET;
    } else {
      tasti = (uint64_t)1 << (tasto & 0xFF);
      if (tasto & MAIUSC) tasti |= (uint64_t)1 << TASTO_SHIFT;
    }
  }
  invia(tasti, comandi);
}

// il KERNAL legge la tastiera 60 volte al secondo
void premi(uint16_t tasto) {
  if (tasto == NESSUNO) return;
  if (menuAperto) {            // i tasti muovono il menu
    if (tasto == (7 | MAIUSC)) eseguiMenu(M_SU);
    else if (tasto == 7) eseguiMenu(M_GIU);
    else if (tasto == 2) eseguiMenu(M_DX);
    else if (tasto == (2 | MAIUSC)) eseguiMenu(M_SX);
    else if (tasto == 1) eseguiMenu(M_INVIO);
    else if (tasto == 63) eseguiMenu(M_ESCI);
    return;
  }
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
  static bool saltaInvio = false;   // riga di soli comandi del menu

  if (!Serial.available()) return;
  char c = Serial.read();
  char prima = precedente;
  precedente = c;

  if (graffa) {
    if (c == '}') {
      graffa = false;
      saltaInvio = menuAperto || comando.equalsIgnoreCase("menu");
      if (comando.equalsIgnoreCase("menu")) eseguiMenu(M_APRI);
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
    if (saltaInvio) {
      saltaInvio = false;
      return;
    }
    premi(tastoDi('\r'));
    delay(250);                // il BASIC elabora la riga
  } else {
    saltaInvio = false;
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
  uint8_t joystick;            // bit 0-4 su giu' sx dx fuoco, 7 = porta 1
};

const int CODA = 16;
Stato coda[CODA];
volatile int primo = 0, ultimo = 0;
bool tastoGiu = false;

void accoda(uint64_t tasti, uint8_t comandi, uint8_t joystick) {
  int dopo = (ultimo + 1) % CODA;
  if (dopo == primo) ultimo = (ultimo + CODA - 1) % CODA;   // piena: sovrascrive
  coda[ultimo] = { tasti, comandi, joystick };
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
  uint8_t porta = 0;           // 0 = niente joystick, 1 o 2
  bool f11Prima = false;
  uint8_t prima[6] = { 0 };
  bool attendiRilascio = false;

  bool appena(uint8_t k) {     // premuto in questo rapporto e non prima
    for (int i = 0; i < 6; i++)
      if (prima[i] == k) return false;
    return true;
  }

  // vero se il rapporto serve al menu e non va al C64
  bool perIlMenu(const uint8_t *buf) {
    bool usato = menuAperto;
    for (int i = 2; i < 8; i++) {
      uint8_t k = buf[i];
      if (k == 0 || !appena(k)) continue;
      int c = M_NIENTE;
      if (k == 0x43) c = M_APRI;             // F10
      else if (!menuAperto) continue;
      else if (k == 0x52) c = M_SU;
      else if (k == 0x51) c = M_GIU;
      else if (k == 0x50) c = M_SX;
      else if (k == 0x4F) c = M_DX;
      else if (k == 0x28 || k == 0x58) c = M_INVIO;
      else if (k == 0x29 || k == 0x2A) c = M_ESCI;
      if (c != M_NIENTE) {
        comandoMenu = c;
        usato = true;
      }
    }
    memcpy(prima, buf + 2, 6);
    return usato;
  }

 public:
  void Parse(HID *hid, uint32_t isRptId, uint32_t len, uint8_t *buf) {
    if (len < 8 || buf[2] == 1) return;      // troppi tasti insieme

    if (perIlMenu(buf)) {
      attendiRilascio = true;
      return;
    }
    // chiuso il menu, i tasti ancora premuti non passano al C64
    if (attendiRilascio) {
      for (int i = 2; i < 8; i++)
        if (buf[i]) return;
      attendiRilascio = false;
    }

    bool shiftSin = buf[0] & 0x02;
    bool shiftDes = buf[0] & 0x20;
    bool maiusc = shiftSin || shiftDes;

    uint64_t tasti = 0;
    uint8_t comandi = 0, joy = 0;
    bool serveShift = false, altri = false, caps = false, f9 = false;
    bool f11 = false;

    for (int i = 2; i < 8; i++)
      if (buf[i] == 0x44) f11 = true;
    if (f11 && !f11Prima) porta = porta ? 0 : maiusc ? 1 : 2;
    f11Prima = f11;
    bool altGr = !porta && (buf[0] & 0x40);

    for (int i = 2; i < 8; i++) {
      uint8_t k = buf[i];
      uint16_t t = NESSUNO;
      if (k == 0 || k == 0x44) continue;
      if (porta && k >= 0x4F && k <= 0x52) {   // frecce = joystick
        joy |= k == 0x52 ? 1 : k == 0x51 ? 2 : k == 0x50 ? 4 : 8;
        continue;
      }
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
    // col joystick il Ctrl destro e AltGr fanno fuoco
    if (porta && (buf[0] & 0x50)) joy |= 16;
    if (buf[0] & (porta ? 0x01 : 0x11)) tasti |= bitTasto(58);   // CTRL
    if (buf[0] & 0x04) tasti |= bitTasto(61);     // Alt = tasto Commodore

    if (caps && !capsPrima) bloccoMaiusc = !bloccoMaiusc;
    capsPrima = caps;

    if (f9 && !f9Prima) {                    // RUN/STOP, poi RESTORE
      accoda(tasti | bitTasto(63), 0, 0);
      accoda(tasti | bitTasto(63), 0, 0);
      accoda(tasti | bitTasto(63), 1, 0);
    }
    f9Prima = f9;

    if (porta == 1) joy |= 0x80;
    tastoGiu = tasti != 0 || comandi != 0 || f9 || (joy & 0x1F);
    accoda(tasti, comandi, joy);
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
  invia(st.tasti, st.comandi);
  uint8_t joy[2] = { 0xA9, st.joystick };
  Serial1.write(joy, sizeof(joy));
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
  if (inviate && comandoMenu != M_NIENTE) {
    int c = comandoMenu;
    comandoMenu = M_NIENTE;
    primo = ultimo;            // niente tasti in attesa
    tastoGiu = false;
    eseguiMenu(c);
  }
  if (inviate && !menuAperto) inviaCoda();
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
