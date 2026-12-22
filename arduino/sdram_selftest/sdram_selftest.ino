// Carica il bitstream e riporta l'esito dell'autotest SDRAM.
// app.h e signature.h sono generati dal workflow di compilazione.
// Vidor*, jtag_host*, libxsvf.h e tap.c vengono da VidorPeripherals (LGPL 2.1).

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

const int PIN_PASSATA = 0;
const int PIN_OK = 1;
const int PIN_ERRORE = 2;

int ultima = LOW;
unsigned long passate = 0;

void setup() {
  // i pin sono pilotati dalla FPGA: devono restare ingressi
  pinMode(PIN_PASSATA, INPUT);
  pinMode(PIN_OK, INPUT);
  pinMode(PIN_ERRORE, INPUT);
  pinMode(LED_BUILTIN, OUTPUT);

  Serial.begin(115200);
  Serial1.begin(115200);   // diagnostica dalla FPGA (D13)
  enableFpgaClock();
  avviato = avviaProgetto();
}

void loop() {
  // inoltra solo righe intere, per non mescolarle allo stato
  static String riga;
  while (Serial1.available()) {
    char c = Serial1.read();
    if (c == '\n') { Serial.println(riga); riga = ""; }
    else if (c != '\r' && riga.length() < 60) riga += c;
  }

  int p = digitalRead(PIN_PASSATA);
  if (p != ultima) {
    ultima = p;
    passate++;
  }

  bool errore = digitalRead(PIN_ERRORE);
  bool ok = digitalRead(PIN_OK) && !errore && passate > 0;

  // LED: fisso = OK, lampeggio veloce = errore, lento = in attesa
  if (ok) digitalWrite(LED_BUILTIN, HIGH);
  else digitalWrite(LED_BUILTIN, (millis() / (errore ? 100 : 1000)) % 2);

  static unsigned long t = 0;
  if (millis() - t >= 1000) {
    t = millis();
    if (!avviato) Serial.print("(JTAG non risponde) ");
    Serial.print(errore ? "ERRORE" : ok ? "OK" : "in attesa");
    Serial.print("  cambi passata: ");
    Serial.println(passate);
  }
}
