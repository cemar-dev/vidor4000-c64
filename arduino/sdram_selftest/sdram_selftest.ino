// Carica il bitstream e riporta l'esito dell'autotest SDRAM.
// app.h e signature.h sono generati dal workflow di compilazione.

__attribute__((used, section(".fpga_bitstream_signature")))
const unsigned char signatures[4096] = {
#include "signature.h"
};

__attribute__((used, section(".fpga_bitstream")))
const unsigned char bitstream[] = {
#include "app.h"
};

extern void enableFpgaClock();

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

  enableFpgaClock();
  Serial.begin(115200);
}

void loop() {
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
    Serial.print(errore ? "ERRORE" : ok ? "OK" : "in attesa");
    Serial.print("  cambi passata: ");
    Serial.println(passate);
  }
}
