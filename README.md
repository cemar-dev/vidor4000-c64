Vidor4000 C64

Emulatore Commodore 64 su Arduino MKR Vidor 4000

Il progetto nasce con l'obiettivo di realizzare un emulatore hardware del Commodore 64 utilizzando la FPGA Intel Cyclone 10 LP integrata nella scheda Arduino MKR Vidor 4000.

L'obiettivo è ricreare l'esperienza del Commodore 64 originale, con uscita video HDMI, audio e possibilità di utilizzare sia una tastiera USB sia un controller PlayStation 4.

Hardware

Arduino MKR Vidor 4000

FPGA Intel Cyclone 10 LP

Uscita video HDMI

Scheda microSD per il caricamento di giochi e programmi

Controller PlayStation 4 collegato via USB

Tastiera USB

Architettura dell'emulatore

L'emulazione prevede la realizzazione dei principali componenti hardware del Commodore 64:

MOS 6510 – CPU

VIC-II – gestione video e grafica

SID 6581/8580 – generazione audio

CIA 6526 – interfacce e gestione periferiche

RAM e ROM – memoria del sistema

Periferiche e controlli

Il progetto prevede il supporto di:

Tastiera USB per digitazione e comandi BASIC.

Controller PS4 cablato per il controllo dei giochi.

Caricamento di programmi e giochi da microSD.

Video e audio

Uscita video tramite HDMI.

Ricostruzione delle modalità grafiche del VIC-II.

Emulazione del chip audio SID.

Sviluppo

Il progetto verrà sviluppato progressivamente, verificando ogni componente prima dell'integrazione completa.

Le priorità iniziali sono:

Preparazione dell'ambiente FPGA.

Implementazione e verifica della CPU MOS 6510.

Realizzazione del sistema di memoria.

Implementazione del VIC-II e uscita HDMI.

Gestione della tastiera USB e del controller PS4.

Implementazione del SID.

Caricamento dei giochi da microSD.

Obiettivo finale: ottenere un Commodore 64 funzionante sulla MKR Vidor 4000, utilizzabile tramite HDMI, tastiera USB e controller PS4.
