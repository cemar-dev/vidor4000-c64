; Programma di prova della CPU 6510. Per rigenerare la ROM:
;   64tass --nostart -o cpu_test.bin cpu_test.asm
;   od -An -v -tx1 -w1 cpu_test.bin | tr -d ' ' > cpu_test.hex

tx      = $d000
esito   = $d001
irqline = $d002
nmiline = $d003
sdram   = $d004
bordo   = $d020
sfondo  = $d021
schermo = $0400
colore  = $d800
riga    = 40

test    = $02           ; numero del test in corso
tmp     = $03
ptr     = $04           ; 2 byte
irqs    = $06
nmis    = $07
brks    = $08
passate = $09           ; 2 byte
sdpass  = $0b           ; 2 byte
sdprec  = $0d
scr     = $0e           ; 2 byte
col     = $10           ; 2 byte
tinta   = $12

        * = $f000

check   .macro          ; errore se A diverso dal valore
        cmp #\1
        beq +
        jmp errore
+
        .endm

reset   sei
        cld
        ldx #$ff
        txs
        lda #0
        sta irqline
        sta nmiline
        sta passate
        sta passate+1
        sta sdpass
        sta sdpass+1
        sta sdprec
        jsr disegna

passata
; 1: pagina zero e indirizzamento indicizzato
        lda #1
        sta test
        ldx #0
-       txa
        sta $0200,x
        inx
        bne -
        ldy #$7f
        lda $0200,y
        #check $7f

; 2: RAM da $0800 a $3fff, valore = indirizzo basso xor alto xor passata
        lda #2
        sta test
        lda #0
        sta ptr
        lda #$08
        sta ptr+1
        ldy #0
-       tya
        eor ptr+1
        eor passate
        sta (ptr),y
        iny
        bne -
        inc ptr+1
        lda ptr+1
        cmp #$40
        bne -
        lda #$08
        sta ptr+1
-       tya
        eor ptr+1
        eor passate
        cmp (ptr),y
        beq +
        jmp errore
+       iny
        bne -
        inc ptr+1
        lda ptr+1
        cmp #$40
        bne -

; 3: stack e sottoprogrammi
        lda #3
        sta test
        lda #$5a
        pha
        lda #0
        jsr incrementa
        jsr incrementa
        #check 2
        pla
        #check $5a

; 4: somma, sottrazione, flag e modo decimale
        lda #4
        sta test
        clc
        lda #$7f
        adc #1
        bvs +
        jmp errore
+       #check $80
        sec
        lda #$10
        sbc #$20
        bcc +
        jmp errore
+       #check $f0
        sed
        clc
        lda #$19
        adc #$28
        cld
        #check $47

; 5: porta del 6510 (i pin in ingresso valgono $37)
        lda #5
        sta test
        lda #$00
        sta $00
        lda $01
        #check $37
        lda #$2f
        sta $00
        lda #$35
        sta $01
        lda $00
        #check $2f
        lda $01
        #check $35
        lda #$07
        sta $01
        lda $01
        #check $17      ; bit 4 in ingresso, gli altri dalla porta

; 6: IRQ, NMI e BRK
        lda #6
        sta test
        lda #0
        sta irqs
        sta nmis
        sta brks
        lda #1
        sta irqline
        nop
        nop
        lda irqs
        #check 0        ; mascherato
        cli
        nop
        nop
        sei
        lda irqs
        #check 1
        lda #1
        sta nmiline
        nop
        nop
        nop
        lda nmis
        #check 1
        lda #0
        sta nmiline
        brk
        .byte 0
        lda brks
        #check 1

; 7: codici non documentati (usati da diversi giochi)
        lda #7
        sta test
        lda #$c3
        sta tmp
        .byte $a7, tmp  ; LAX: carica A e X
        cpx #$c3
        beq +
        jmp errore
+       ldx #$0f
        .byte $87, tmp  ; SAX: memorizza A and X
        lda tmp
        #check $03
        .byte $c7, tmp  ; DCP: decrementa e confronta
        lda tmp
        #check $02

; 8: modi indiretti e difetto del JMP a fine pagina
        lda #8
        sta test
        lda #<dato
        sta ptr
        lda #>dato
        sta ptr+1
        ldx #2
        lda (ptr-2,x)
        #check $a5
        lda #<buono
        sta $02ff
        lda #>buono
        sta $0200       ; il 6502 legge il byte alto da $0200
        lda #>cattivo
        sta $0300
        jmp ($02ff)
cattivo = $ee00
buono

; tutto superato
        ldx #msg_ok - messaggi
        jsr stampa
        lda #1
        sta esito
        inc passate
        bne +
        inc passate+1
+       jsr stato
        ldx #0          ; pausa di circa mezzo secondo
        ldy #0
        lda #2
        sta tmp
-       dex
        bne -
        dey
        bne -
        dec tmp
        bne -
        jmp passata

errore  sei
        lda #2
        sta bordo
        jsr mostraerr
        ldx #msg_err - messaggi
        jsr stampa
        lda test
        ora #"0"
        jsr carattere
        lda #13
        jsr carattere
        lda #10
        jsr carattere
        lda #2
        sta esito
        ldx #0
        ldy #0
-       dex
        bne -
        dey
        bne -
        jmp errore

incrementa
        clc
        adc #1
        rts

stampa  lda messaggi,x
        beq +
        jsr carattere
        inx
        bne stampa
+       rts

carattere
        pha
-       lda tx
        and #1
        bne -
        pla
        sta tx
        rts

irq     pha
        txa
        pha
        tsx
        lda $0103,x     ; registro di stato salvato
        and #$10
        bne +
        inc irqs
        lda #0
        sta irqline
        beq fine
+       inc brks
fine    pla
        tax
        pla
        rti

nmi     inc nmis
        rti

; schermata fissa
disegna lda #14
        sta bordo
        lda #6
        sta sfondo
        ldx #0
-       lda #$20
        sta schermo,x
        sta schermo+$100,x
        sta schermo+$200,x
        sta schermo+$2e8,x
        lda #14
        sta colore,x
        sta colore+$100,x
        sta colore+$200,x
        sta colore+$2e8,x
        inx
        bne -

        ldx #0
-       lda titolo,x
        sta schermo+1*riga+4,x
        inx
        cpx #32
        bne -
        ldx #0
-       lda etich_cpu,x
        sta schermo+5*riga+2,x
        lda etich_sd,x
        sta schermo+7*riga+2,x
        inx
        cpx #11
        bne -

        ldx #0          ; i 16 colori, due celle ciascuno
-       txa
        lsr
        sta colore+12*riga+4,x
        sta colore+13*riga+4,x
        lda #$a0
        sta schermo+12*riga+4,x
        sta schermo+13*riga+4,x
        inx
        cpx #32
        bne -

        ldx #0          ; i primi 64 caratteri
-       txa
        sta schermo+16*riga+4,x
        lda #1
        sta colore+16*riga+4,x
        inx
        cpx #32
        bne -
-       txa
        sta schermo+17*riga+4-32,x
        lda #1
        sta colore+17*riga+4-32,x
        inx
        cpx #64
        bne -

        ldx #0
-       lda pronto,x
        sta schermo+20*riga,x
        inx
        cpx #6
        bne -
        lda #$a0        ; cursore
        sta schermo+21*riga
        rts

; esito di CPU e SDRAM, contatori e cursore lampeggiante
stato   lda #<(schermo+5*riga+14)
        ldx #>(schermo+5*riga+14)
        jsr posiziona
        ldx #msg_si - testi
        lda #13
        jsr scrivi
        ldy #10
        lda passate+1
        jsr hex
        lda passate
        jsr hex

        lda sdram       ; il bit 2 cambia a ogni passata
        and #4
        cmp sdprec
        beq +
        sta sdprec
        inc sdpass
        bne +
        inc sdpass+1
+       lda #<(schermo+7*riga+14)
        ldx #>(schermo+7*riga+14)
        jsr posiziona
        lda sdram
        and #2
        beq +
        lda #2
        sta bordo
        ldx #msg_no - testi
        lda #10
        bne sdfine
+       lda sdram
        and #1
        beq +
        ldx #msg_si - testi
        lda #13
        bne sdfine
+       ldx #msg_att - testi
        lda #7
sdfine  jsr scrivi
        ldy #10
        lda sdpass+1
        jsr hex
        lda sdpass
        jsr hex

        lda schermo+21*riga
        eor #$80
        sta schermo+21*riga
        rts

mostraerr
        lda #<(schermo+5*riga+14)
        ldx #>(schermo+5*riga+14)
        jsr posiziona
        ldx #msg_no - testi
        lda #10
        jsr scrivi
        lda test
        ora #$30
        ldy #7
        sta (scr),y
        lda #10
        sta (col),y
        rts

; A/X = indirizzo sullo schermo; prepara anche quello del colore
posiziona
        sta scr
        stx scr+1
        sta col
        txa
        clc
        adc #>(colore-schermo)
        sta col+1
        rts

; scrive 8 caratteri dal testo X nel colore A
scrivi  sta tinta
        ldy #0
-       lda testi,x
        sta (scr),y
        lda tinta
        sta (col),y
        inx
        iny
        cpy #8
        bne -
        rts

; scrive il byte A in esadecimale alla colonna Y
hex     pha
        lsr
        lsr
        lsr
        lsr
        jsr cifra
        pla
        and #$0f
cifra   cmp #10
        bcc +
        sbc #9          ; lettere: codici schermo 1-6
        bne ++
+       ora #$30
+       sta (scr),y
        lda #1
        sta (col),y
        iny
        rts

        .enc "video"    ; codici schermo
        .cdef " ?", $20
        .cdef "az", 1
titolo    .text "**** c64 su arduino vidor ****  "
etich_cpu .text "cpu 6510  :"
etich_sd  .text "sdram 8 mb:"
pronto    .text "ready."
testi
msg_si    .text "ok      "
msg_no    .text "errore  "
msg_att   .text "attesa  "
        .enc "none"

dato    .byte $a5
messaggi
msg_ok  .text "CPU 6510 OK", 13, 10, 0
msg_err .text "CPU ERRORE nel test ", 0

        * = $fffa
        .word nmi, reset, irq
