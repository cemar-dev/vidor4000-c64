// Carica il bitstream, legge le ROM del C64 dalla microSD della MKR MEM
// Shield (cartella /c64) e le invia alla FPGA.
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

  static unsigned long t = 0;
  if (millis() - t >= 1000) {
    t = millis();
    if (!avviato) Serial.print("(JTAG non risponde) ");
    Serial.print("SDRAM ");
    Serial.print(errore ? "ERRORE" : ok ? "OK" : "in attesa");
    Serial.print(d8Libero ? "  D8 libero" : "  D8 BASSO");
    Serial.print("  ROM: ");
    Serial.println(statoRom);
  }
}
