; Programma di prova della CPU 6510. Per rigenerare la ROM:
;   64tass --nostart -o cpu_test.bin cpu_test.asm
;   od -An -v -tx1 -w1 cpu_test.bin | tr -d ' ' > cpu_test.hex

tx      = $d000
esito   = $d001
irqline = $d002
nmiline = $d003

test    = $02           ; numero del test in corso
tmp     = $03
ptr     = $04           ; 2 byte
irqs    = $06
nmis    = $07
brks    = $08
passate = $09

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

; 2: RAM da $0300 a $3fff, valore = indirizzo basso xor alto xor passata
        lda #2
        sta test
        lda #0
        sta ptr
        lda #$03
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
        lda #$03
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

dato    .byte $a5
messaggi
msg_ok  .text "CPU 6510 OK", 13, 10, 0
msg_err .text "CPU ERRORE nel test ", 0

        * = $fffa
        .word nmi, reset, irq
