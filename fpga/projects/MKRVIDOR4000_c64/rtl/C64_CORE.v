/*
 * Cuore del C64 (24 MHz): CPU 6510, mappa di memoria, ROM e il minimo
 * di I/O che serve al KERNAL per partire.
 *
 * $0000-$FFFF  64 KB di RAM nella SDRAM (le scritture vanno sempre li')
 * $A000-$BFFF  BASIC
 * $D000-$DFFF  I/O oppure ROM caratteri
 * $E000-$FFFF  KERNAL
 *
 * I/O presente:
 *   VIC   registri, raster ($D011/$D012), interrupt raster ($D019/$D01A)
 *         (lo schermo lo disegnano VIC_FETCH e VIC_TEXT)
 *   RAM colore
 *   CIA1  porte con matrice della tastiera, timer A e B, seriale in
 *         uscita, interrupt (IRQ)
 *   CIA2  porte, timer A e B, seriale in uscita, interrupt (NMI)
 * Anche RESTORE genera l'NMI. Mancano: SID, orologio TOD, bus seriale.
 */
module C64_CORE
#(
    parameter CPU_DIV = 24,         // 24 MHz / 24 = 1 MHz
    parameter LINE_CLKS = 1536,     // riga raster = 64 us, due righe video
    parameter FRAME_TIMEOUT = 600000, // senza video si va avanti lo stesso
    parameter TOD_DIV = 480000      // 24 MHz / 480000 = 50 Hz, come la rete
)
(
    input             iCLK,
    input             iRESET,       // tiene ferma la CPU

    // tastiera: 8 byte, uno per colonna (PA), bit = riga (PB)
    input      [63:0] iKEYS,
    input             iRESTORE,
    input      [4:0]  iJOY1,        // joystick: su, giu', sx, dx, fuoco
    input      [4:0]  iJOY2,

    input             iFRAME,       // dal video: inizia un quadro

    // accesso dall'esterno, a CPU ferma (menu e caricamento programmi)
    input             iPAUSE,
    input             iDMA_WR,
    input             iDMA_VIDEO,   // 1 = solo video, 0 = RAM
    input      [15:0] iDMA_ADDR,
    input      [7:0]  iDMA_DATA,
    input             iREDRAW,      // ricopia RAM $0400 e colori sul video

    // caricamento delle ROM (con la CPU ferma)
    input             iROM_WR,
    input      [14:0] iROM_ADDR,    // 0 BASIC, 8192 KERNAL, 16384 caratteri
    input      [7:0]  iROM_DATA,

    // verso il VIC
    output            oWR_SCREEN,
    output            oWR_COLOR,
    output     [9:0]  oWR_ADDR,
    output     [7:0]  oWR_DATA,
    output reg [3:0]  oBORDER,
    output reg [3:0]  oBACK,
    output reg        oCHARSET,     // 0 = maiuscole, 1 = minuscole

    // registri che servono a chi legge la RAM per il video
    output reg [7:0]  oD011,
    output reg [7:0]  oD016,
    output reg [7:0]  oD018,
    output     [1:0]  oBANK,        // banco del VIC, da CIA2
    output reg [3:0]  oBACK1,       // $D022-$D024
    output reg [3:0]  oBACK2,
    output reg [3:0]  oBACK3,

    // sprite
    output reg [71:0] oSPR_X,       // 8 posizioni da 9 bit
    output reg [63:0] oSPR_Y,
    output reg [7:0]  oSPR_EN,      // $D015
    output reg [7:0]  oSPR_YEXP,    // $D017
    output reg [7:0]  oSPR_PRIO,    // $D01B
    output reg [7:0]  oSPR_MC,      // $D01C
    output reg [7:0]  oSPR_XEXP,    // $D01D
    output reg [3:0]  oSPR_MC0,     // $D025
    output reg [3:0]  oSPR_MC1,     // $D026
    output reg [31:0] oSPR_COL,     // $D027-$D02E

    // collisioni dal video: valide quando iCOLL cambia
    input             iCOLL,
    input      [7:0]  iCOLL_SS,
    input      [7:0]  iCOLL_SB,

    // RAM del C64 (C64_RAM, altro clock)
    output reg        oM_TOGGLE,
    output reg        oM_WRITE,
    output reg [15:0] oM_ADDR,
    output reg [7:0]  oM_DATA,
    input             iM_ACK,
    input      [7:0]  iM_DATA,

    // suono del SID
    output     [15:0] oAUDIO,
    output            oAUDIO_TOGGLE
);

    // ------------------------------------------------------------
    // Ciclo CPU: CPU_DIV clock, di piu' se la RAM non ha risposto
    // ------------------------------------------------------------
    reg [7:0] rDIV;
    reg       rENABLE;
    reg [1:0] rACK;
    reg       rSEEN;
    reg [7:0] rRAM_Q;

    wire        wPENDING = (oM_TOGGLE != rSEEN);
    wire        wRAM_ACCESS;
    wire [15:0] wADDR;
    wire [7:0]  wDOUT;
    wire        wWE;
    wire [7:0]  wPORT;

    // la CPU si ferma a fine ciclo, quando la RAM ha risposto
    reg  rPARKED;
    reg  rDMA_BUSY;                 // richiesta RAM del DMA in corso
    reg  [7:0] rDMA_Q;
    reg  [3:0] rCOL_Q;              // uscita della RAM colore
    reg        rDW;                 // scrittura in RAM in attesa
    reg        rREDRAWING;
    reg  [1:0] rSTEP;
    reg  [9:0] rINDEX, rDMA_ADDR;
    reg  [7:0] rDMA_DATA;
    reg        oDMA_SCREEN, oDMA_COLOR;
    wire [7:0]  wDIN;

    // ------------------------------------------------------------
    // Sincronismo con il video: senza, gli effetti raster (colori che
    // cambiano a meta' schermo) scorrono. La CPU aspetta a fine riga
    // fino a 64 us, e a fine quadro il segnale del video
    // ------------------------------------------------------------
    reg [5:0]  rCYCLE;
    reg [8:0]  rRASTER;
    reg [15:0] rLINE_T;             // clock dall'inizio della riga
    reg [19:0] rSINCE;              // clock dall'ultimo quadro video
    reg [19:0] rWAIT;
    reg [2:0]  rFRAME;

    wire wFRAME_END = (rRASTER == 9'd311);
    wire wLINE_WAIT = ({1'b0, rLINE_T} + 1'b1 < LINE_CLKS);
    wire wFRAME_WAIT = wFRAME_END && (rSINCE >= 4 * LINE_CLKS) &&
                       (rWAIT < FRAME_TIMEOUT);
    wire wHOLD = (rCYCLE == 6'd62) && (wLINE_WAIT || wFRAME_WAIT);

    always @(posedge iCLK)
    begin
        rFRAME <= {rFRAME[1:0], iFRAME};

        if (rFRAME[2] != rFRAME[1])
            rSINCE <= 20'd0;
        else if (rSINCE != 20'hFFFFF)
            rSINCE <= rSINCE + 1'b1;

        if (iRESET || (rENABLE && rCYCLE == 6'd62))
            rLINE_T <= 16'd0;
        else if (rLINE_T != 16'hFFFF)
            rLINE_T <= rLINE_T + 1'b1;

        if (iRESET || !(wFRAME_END && rCYCLE == 6'd62))
            rWAIT <= 20'd0;
        else if (rWAIT != 20'hFFFFF)
            rWAIT <= rWAIT + 1'b1;
    end

    always @(posedge iCLK)
    begin
        rACK <= {rACK[0], iM_ACK};

        if (iRESET)
        begin
            rDIV    <= 8'd0;
            rENABLE <= 1'b0;
            rPARKED <= 1'b0;
        end
        else
        begin
            rENABLE <= 1'b0;

            if (rDIV != CPU_DIV - 1)
                rDIV <= rDIV + 1'b1;
            else if (iPAUSE || rDMA_BUSY || rDW || rREDRAWING)
                rPARKED <= 1'b1;
            else if (rPARKED)
            begin
                // si riparte un po' indietro: le uscite di ROM e RAM
                // colore hanno il tempo di tornare all'indirizzo CPU
                rPARKED <= 1'b0;
                rDIV    <= 8'd3;
            end
            else if (!wPENDING && !wHOLD)
            begin
                rDIV    <= 8'd0;
                rENABLE <= 1'b1;
            end

            if (rDIV == 8'd2 && wRAM_ACCESS && !wPENDING)
            begin
                oM_TOGGLE <= ~oM_TOGGLE;
                oM_WRITE  <= wWE;
                oM_ADDR   <= wADDR;
                oM_DATA   <= wDOUT;
            end
        end

        // la risposta si raccoglie anche con la CPU ferma, cosi' un
        // nuovo caricamento delle ROM non lascia richieste a meta'
        if (wPENDING && rACK[1] == oM_TOGGLE)
        begin
            rSEEN <= oM_TOGGLE;

            if (rDMA_BUSY)
                rDMA_Q <= iM_DATA;
            else
                rRAM_Q <= iM_DATA;
        end

        // ------------------------------------------------------
        // DMA: solo a CPU parcheggiata
        // ------------------------------------------------------
        oDMA_SCREEN <= 1'b0;
        oDMA_COLOR  <= 1'b0;

        if (iRESET)
        begin
            rDW        <= 1'b0;
            rREDRAWING <= 1'b0;
            rDMA_BUSY  <= 1'b0;
        end
        else
        begin
            if (iDMA_WR && !iDMA_VIDEO)
                rDW <= 1'b1;

            if (iDMA_WR && iDMA_VIDEO)          // menu: solo sul video
            begin
                oDMA_SCREEN <= !iDMA_ADDR[11];
                oDMA_COLOR  <= iDMA_ADDR[11];
                rDMA_ADDR   <= iDMA_ADDR[9:0];
                rDMA_DATA   <= iDMA_DATA;
            end

            if (iREDRAW)
            begin
                rREDRAWING <= 1'b1;
                rINDEX     <= 10'd0;
                rSTEP      <= 2'd0;
            end

            if (rDMA_BUSY)
            begin
                if (!wPENDING)
                begin
                    rDMA_BUSY <= 1'b0;

                    if (rREDRAWING)             // carattere letto
                    begin
                        oDMA_SCREEN <= 1'b1;
                        rDMA_ADDR   <= rINDEX;
                        rDMA_DATA   <= rDMA_Q;
                        rSTEP       <= 2'd1;
                    end
                end
            end
            else if (rREDRAWING && rSTEP == 2'd1)
            begin
                oDMA_COLOR <= 1'b1;             // poi il suo colore
                rDMA_DATA  <= {4'd0, rCOL_Q};
                rSTEP      <= 2'd2;
            end
            else if (rREDRAWING && rSTEP == 2'd2)
            begin
                rSTEP  <= 2'd0;
                rINDEX <= rINDEX + 1'b1;

                if (rINDEX == 10'd1023)
                    rREDRAWING <= 1'b0;
            end
            else if (rPARKED && !wPENDING && (rDW || rREDRAWING))
            begin
                oM_TOGGLE <= ~oM_TOGGLE;
                oM_WRITE  <= rDW;
                oM_ADDR   <= rDW ? iDMA_ADDR : {6'b000001, rINDEX};
                oM_DATA   <= iDMA_DATA;
                rDMA_BUSY <= 1'b1;
                rDW       <= 1'b0;

                // scrivendo in $0400-$07FF si aggiorna anche il video
                if (rDW && iDMA_ADDR[15:10] == 6'b000001)
                begin
                    oDMA_SCREEN <= 1'b1;
                    rDMA_ADDR   <= iDMA_ADDR[9:0];
                    rDMA_DATA   <= iDMA_DATA;
                end
            end
        end
    end

    initial
    begin
        oM_TOGGLE = 1'b0;
        rSEEN     = 1'b0;
    end

    // tiene la CPU in reset per qualche ciclo anche dopo il rilascio
    reg [3:0] rHOLD = 4'd0;
    wire      wCPU_RESET = (rHOLD != 4'd8);

    always @(posedge iCLK)
    begin
        if (iRESET)
            rHOLD <= 4'd0;
        else if (rENABLE && wCPU_RESET)
            rHOLD <= rHOLD + 1'b1;
    end

    // ------------------------------------------------------------
    // Cicli rubati dal VIC-II (linea BA): il processore si ferma al
    // primo ciclo di lettura, le scritture passano. rENABLE resta il
    // ciclo di clock del C64 (raster e timer non si fermano mai)
    // ------------------------------------------------------------
    reg       rDEN_OK;              // schermo acceso alla riga 48
    reg [5:0] rSDMA [0:7];          // righe di sprite ancora da leggere
    integer   p, q;

    // riga "cattiva": il VIC rilegge 40 caratteri, cicli 12 - 54
    wire wBADLINE = rDEN_OK && rRASTER >= 9'd48 && rRASTER <= 9'd247 &&
                    rRASTER[2:0] == oD011[2:0];
    wire wBA_CHAR = wBADLINE && rCYCLE >= 6'd11 && rCYCLE <= 6'd53;

    // ogni sprite visibile toglie 2 cicli a riga, piu' 3 di preavviso:
    // lo sprite 0 ai cicli 55-59, ognuno 2 cicli dopo il precedente
    // (dallo sprite 3 in poi si va sulla riga seguente)
    reg wBA_SPR;
    reg [6:0] wFROM;

    always @*
    begin
        wBA_SPR = 1'b0;

        for (p = 0; p < 8; p = p + 1)
        begin
            // cicli passati dall'inizio della finestra dello sprite p
            wFROM = {1'b0, rCYCLE} + 7'd63 - 7'd54 - (p << 1);

            if (wFROM >= 7'd63)
                wFROM = wFROM - 7'd63;

            if (rSDMA[p] != 6'd0 && wFROM < 7'd5)
                wBA_SPR = 1'b1;
        end
    end

    wire wSTALL  = (wBA_CHAR || wBA_SPR) && !wWE;
    wire wCPU_EN = rENABLE && !wSTALL;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rDEN_OK <= 1'b0;

            for (q = 0; q < 8; q = q + 1)
                rSDMA[q] <= 6'd0;
        end
        else if (rENABLE)
        begin
            if (rRASTER == 9'd0)
                rDEN_OK <= 1'b0;
            else if (rRASTER == 9'd48 && oD011[4])
                rDEN_OK <= 1'b1;

            // una volta a riga, prima della finestra dello sprite 0
            if (rCYCLE == 6'd53)
                for (q = 0; q < 8; q = q + 1)
                begin
                    if (rSDMA[q] != 6'd0)
                        rSDMA[q] <= rSDMA[q] - 1'b1;
                    else if (oSPR_EN[q] && oSPR_Y[8*q +: 8] == rRASTER[7:0])
                        rSDMA[q] <= oSPR_YEXP[q] ? 6'd42 : 6'd21;
                end
        end
    end

    wire wIRQ;
    wire wIRQ1, wIRQ2;              // richieste dei due CIA

    CPU_6510 cpu_inst
    (
        .iCLK    (iCLK),
        .iENABLE (wCPU_EN),
        .iRESET  (iRESET | wCPU_RESET),
        .iIRQ_n  (~wIRQ),
        .iNMI_n  (~(iRESTORE || wIRQ2)),
        .iDATA   (wDIN),
        .oDATA   (wDOUT),
        .oADDR   (wADDR),
        .oWE     (wWE),
        .iPORT   (8'h37),
        .oPORT   (wPORT)
    );

    // ------------------------------------------------------------
    // Mappa di memoria (senza cartuccia)
    // ------------------------------------------------------------
    wire wLORAM  = wPORT[0];
    wire wHIRAM  = wPORT[1];
    wire wCHAREN = wPORT[2];

    wire wD_PAGE  = (wADDR[15:12] == 4'hD) && (wHIRAM || wLORAM);
    wire wSEL_IOA = wD_PAGE && wCHAREN;
    wire wSEL_CHR = wD_PAGE && !wCHAREN;
    wire wSEL_BAS = (wADDR[15:13] == 3'b101) && wLORAM && wHIRAM;
    wire wSEL_KER = (wADDR[15:13] == 3'b111) && wHIRAM;
    wire wSEL_CPU = (wADDR[15:1] == 15'd0);
    wire wSEL_RAM = !(wSEL_IOA || wSEL_CHR || wSEL_BAS || wSEL_KER);

    assign wRAM_ACCESS = !wCPU_RESET && !wSEL_CPU &&
                         (wWE ? !wSEL_IOA : wSEL_RAM);

    wire wSEL_VIC  = wSEL_IOA && (wADDR[11:10] == 2'b00);   // $D000
    wire wSEL_SID  = wSEL_IOA && (wADDR[11:10] == 2'b01);   // $D400
    wire wSEL_COL  = wSEL_IOA && (wADDR[11:10] == 2'b10);   // $D800
    wire wSEL_CIA1 = wSEL_IOA && (wADDR[11:8] == 4'hC);
    wire wSEL_CIA2 = wSEL_IOA && (wADDR[11:8] == 4'hD);

    wire wRUN   = rENABLE && !wCPU_RESET;
    wire wWRITE = wRUN && wWE;

    wire [7:0] wSID_Q;

    SID sid_inst
    (
        .iCLK    (iCLK),
        .iRESET  (iRESET | wCPU_RESET),
        .iENABLE (rENABLE),
        .iWR     (wWRITE && wSEL_SID),
        .iADDR   (wADDR[4:0]),
        .iDATA   (wDOUT),
        .oDATA   (wSID_Q),
        .oAUDIO  (oAUDIO),
        .oTOGGLE (oAUDIO_TOGGLE)
    );

    wire wDMA_VIC = oDMA_SCREEN || oDMA_COLOR;

    assign oWR_SCREEN = oDMA_SCREEN ||
                        (wWRITE && (wADDR[15:10] == 6'b000001));
    assign oWR_COLOR  = oDMA_COLOR || (wWRITE && wSEL_COL);
    assign oWR_ADDR   = wDMA_VIC ? rDMA_ADDR : wADDR[9:0];
    assign oWR_DATA   = wDMA_VIC ? rDMA_DATA : wDOUT;

    // ------------------------------------------------------------
    // ROM e RAM colore
    // ------------------------------------------------------------
    reg [7:0] rBAS [0:8191];
    reg [7:0] rKER [0:8191];
    reg [7:0] rCHR [0:4095];
    reg [3:0] rCOL [0:1023];
    reg [7:0] rVREG [0:63];
    reg [7:0] rBAS_Q, rKER_Q, rCHR_Q, rVREG_Q;

    always @(posedge iCLK)
    begin
        if (iROM_WR && iROM_ADDR[14:13] == 2'b00)
            rBAS[iROM_ADDR[12:0]] <= iROM_DATA;

        rBAS_Q <= rBAS[wADDR[12:0]];
    end

    always @(posedge iCLK)
    begin
        if (iROM_WR && iROM_ADDR[14:13] == 2'b01)
            rKER[iROM_ADDR[12:0]] <= iROM_DATA;

        rKER_Q <= rKER[wADDR[12:0]];
    end

    always @(posedge iCLK)
    begin
        if (iROM_WR && iROM_ADDR[14:12] == 3'b100)
            rCHR[iROM_ADDR[11:0]] <= iROM_DATA;

        rCHR_Q <= rCHR[wADDR[11:0]];
    end

    always @(posedge iCLK)
    begin
        if (wWRITE && wSEL_COL)
            rCOL[wADDR[9:0]] <= wDOUT[3:0];

        rCOL_Q <= rCOL[rREDRAWING ? rINDEX : wADDR[9:0]];
    end

    always @(posedge iCLK)
    begin
        if (wWRITE && wSEL_VIC)
            rVREG[wADDR[5:0]] <= wDOUT;

        rVREG_Q <= rVREG[wADDR[5:0]];
    end

    // ------------------------------------------------------------
    // VIC: raster PAL (312 righe da 63 cicli) e interrupt raster
    // ------------------------------------------------------------
    reg [8:0] rCOMPARE;
    reg       rRFLAG, rRMASK;
    integer   s;

    wire       wLINE_END = (rCYCLE == 6'd62);
    wire [8:0] wNEXT     = (rRASTER == 9'd311) ? 9'd0 : rRASTER + 1'b1;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rCYCLE   <= 6'd0;
            rRASTER  <= 9'd0;
            rCOMPARE <= 9'd0;
            rRFLAG   <= 1'b0;
            rRMASK   <= 1'b0;
            oBORDER  <= 4'd0;
            oBACK    <= 4'd0;
            oCHARSET <= 1'b0;
            oD011    <= 8'h1B;
            oD016    <= 8'hC8;
            oD018    <= 8'h14;
            oBACK1   <= 4'd0;
            oBACK2   <= 4'd0;
            oBACK3   <= 4'd0;
            oSPR_X    <= 72'd0;
            oSPR_Y    <= 64'd0;
            oSPR_EN   <= 8'd0;
            oSPR_YEXP <= 8'd0;
            oSPR_PRIO <= 8'd0;
            oSPR_MC   <= 8'd0;
            oSPR_XEXP <= 8'd0;
            oSPR_MC0  <= 4'd0;
            oSPR_MC1  <= 4'd0;
            oSPR_COL  <= 32'd0;
        end
        else if (rENABLE)
        begin
            rCYCLE <= wLINE_END ? 6'd0 : rCYCLE + 1'b1;

            if (wWE && wSEL_VIC)
            begin
                for (s = 0; s < 8; s = s + 1)
                begin
                    if (wADDR[5:0] == 2*s)
                        oSPR_X[9*s +: 8] <= wDOUT;
                    if (wADDR[5:0] == 2*s + 1)
                        oSPR_Y[8*s +: 8] <= wDOUT;
                    if (wADDR[5:0] == 6'h10)
                        oSPR_X[9*s + 8] <= wDOUT[s];
                    if (wADDR[5:0] == 6'h27 + s)
                        oSPR_COL[4*s +: 4] <= wDOUT[3:0];
                end

                case (wADDR[5:0])
                    6'h15: oSPR_EN   <= wDOUT;
                    6'h17: oSPR_YEXP <= wDOUT;
                    6'h1B: oSPR_PRIO <= wDOUT;
                    6'h1C: oSPR_MC   <= wDOUT;
                    6'h1D: oSPR_XEXP <= wDOUT;
                    6'h25: oSPR_MC0  <= wDOUT[3:0];
                    6'h26: oSPR_MC1  <= wDOUT[3:0];
                    6'h11:
                    begin
                        rCOMPARE[8] <= wDOUT[7];
                        oD011       <= wDOUT;
                    end
                    6'h16: oD016         <= wDOUT;
                    6'h12: rCOMPARE[7:0] <= wDOUT;
                    6'h18:
                    begin
                        oCHARSET <= wDOUT[1];
                        oD018    <= wDOUT;
                    end
                    6'h19: if (wDOUT[0]) rRFLAG <= 1'b0;
                    6'h1A: rRMASK        <= wDOUT[0];
                    6'h20: oBORDER       <= wDOUT[3:0];
                    6'h21: oBACK         <= wDOUT[3:0];
                    6'h22: oBACK1        <= wDOUT[3:0];
                    6'h23: oBACK2        <= wDOUT[3:0];
                    6'h24: oBACK3        <= wDOUT[3:0];
                    default: ;
                endcase
            end

            if (wLINE_END)
            begin
                rRASTER <= wNEXT;

                if (wNEXT == rCOMPARE)
                    rRFLAG <= 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // collisioni degli sprite: si sommano fino alla lettura
    // ------------------------------------------------------------
    reg [2:0] rCOLL;
    reg [7:0] rD01E, rD01F;
    reg       rSSFLAG, rSBFLAG, rSSMASK, rSBMASK;

    wire wCOLL  = rCOLL[2] != rCOLL[1];
    wire wRD_SS = wCPU_EN && !wWE && wSEL_VIC && wADDR[5:0] == 6'h1E;
    wire wRD_SB = wCPU_EN && !wWE && wSEL_VIC && wADDR[5:0] == 6'h1F;

    always @(posedge iCLK)
    begin
        rCOLL <= {rCOLL[1:0], iCOLL};

        if (iRESET)
        begin
            rD01E   <= 8'd0;
            rD01F   <= 8'd0;
            rSSFLAG <= 1'b0;
            rSBFLAG <= 1'b0;
            rSSMASK <= 1'b0;
            rSBMASK <= 1'b0;
        end
        else
        begin
            rD01E <= (wRD_SS ? 8'd0 : rD01E) | (wCOLL ? iCOLL_SS : 8'd0);
            rD01F <= (wRD_SB ? 8'd0 : rD01F) | (wCOLL ? iCOLL_SB : 8'd0);

            if (rENABLE && wWE && wSEL_VIC && wADDR[5:0] == 6'h19)
            begin
                if (wDOUT[1]) rSBFLAG <= 1'b0;
                if (wDOUT[2]) rSSFLAG <= 1'b0;
            end

            if (rENABLE && wWE && wSEL_VIC && wADDR[5:0] == 6'h1A)
            begin
                rSBMASK <= wDOUT[1];
                rSSMASK <= wDOUT[2];
            end

            // l'interrupt scatta alla prima collisione
            if (wCOLL && iCOLL_SS != 8'd0 && rD01E == 8'd0)
                rSSFLAG <= 1'b1;

            if (wCOLL && iCOLL_SB != 8'd0 && rD01F == 8'd0)
                rSBFLAG <= 1'b1;
        end
    end

    wire wVIC_IRQ = (rRFLAG && rRMASK) || (rSBFLAG && rSBMASK) ||
                    (rSSFLAG && rSSMASK);

    // ------------------------------------------------------------
    // CIA1 e CIA2: qui le porte, timer e interrupt in CIA_TIMERS
    // ------------------------------------------------------------
    reg [7:0]  rPRA1, rDDRA1, rPRB1, rDDRB1;
    reg [7:0]  rPRA2, rDDRA2, rPRB2, rDDRB2;

    wire [7:0] wT1_Q, wT2_Q;
    wire [1:0] wPB1_ON, wPB1_T, wPB2_ON, wPB2_T;  // timer sui PB6 e PB7

    // impulsi a 50 Hz per gli orologi TOD (sul C64 vengono dalla rete)
    reg [18:0] rTOD_DIV = 19'd0;
    reg        rTOD_TICK = 1'b0;

    always @(posedge iCLK)
    begin
        rTOD_TICK <= (rTOD_DIV == TOD_DIV - 1);
        rTOD_DIV  <= (rTOD_DIV == TOD_DIV - 1) ? 19'd0 : rTOD_DIV + 1'b1;
    end

    CIA_TIMERS cia1_timers
    (
        .iCLK    (iCLK),
        .iRESET  (iRESET),
        .iENABLE (rENABLE),
        .iCPU    (wCPU_EN),
        .iSEL    (wSEL_CIA1),
        .iWE     (wWE),
        .iADDR   (wADDR[3:0]),
        .iDATA   (wDOUT),
        .oDATA   (wT1_Q),
        .oIRQ    (wIRQ1),
        .iTOD    (rTOD_TICK),
        .oPB_ON  (wPB1_ON),
        .oPB     (wPB1_T)
    );

    CIA_TIMERS cia2_timers
    (
        .iCLK    (iCLK),
        .iRESET  (iRESET),
        .iENABLE (rENABLE),
        .iCPU    (wCPU_EN),
        .iSEL    (wSEL_CIA2),
        .iWE     (wWE),
        .iADDR   (wADDR[3:0]),
        .iDATA   (wDOUT),
        .oDATA   (wT2_Q),
        .oIRQ    (wIRQ2),
        .iTOD    (rTOD_TICK),
        .oPB_ON  (wPB2_ON),
        .oPB     (wPB2_T)
    );

    wire wCIA_WR = rENABLE && wWE && wSEL_CIA1;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            {rPRA1, rDDRA1, rPRB1, rDDRB1} <= 32'd0;
            {rPRA2, rDDRA2, rPRB2, rDDRB2} <= 32'd0;
        end
        else if (rENABLE)
        begin
            if (wCIA_WR)
            begin
                case (wADDR[3:0])
                    4'h0: rPRA1  <= wDOUT;
                    4'h1: rPRB1  <= wDOUT;
                    4'h2: rDDRA1 <= wDOUT;
                    4'h3: rDDRB1 <= wDOUT;
                    default: ;
                endcase
            end

            if (wWE && wSEL_CIA2)
            begin
                case (wADDR[3:0])
                    4'h0: rPRA2  <= wDOUT;
                    4'h1: rPRB2  <= wDOUT;
                    4'h2: rDDRA2 <= wDOUT;
                    4'h3: rDDRB2 <= wDOUT;
                    default: ;
                endcase
            end
        end
    end

    // bit 0-1 della porta A, invertiti; come ingressi valgono 1
    assign oBANK = ~(rPRA2[1:0] | ~rDDRA2[1:0]);

    assign wIRQ = wIRQ1 || wVIC_IRQ;

    reg [7:0] wVIC_Q, wCIA1_Q, wCIA2_Q;

    // matrice della tastiera: un tasto premuto unisce una linea di PA
    // e una di PB; le linee sono attive basse
    wire [7:0] wPA_OUT = rPRA1 | ~rDDRA1;
    // un timer collegato a PB6/PB7 comanda il piedino al posto della porta
    wire [7:0] wPB_PORT = rPRB1 | ~rDDRB1;
    wire [7:0] wPB_OUT  = {(wPB_PORT[7:6] & ~wPB1_ON) | (wPB1_T & wPB1_ON),
                           wPB_PORT[5:0]};
    wire [7:0] wPB2_PORT = rPRB2 | ~rDDRB2;
    wire [7:0] wPA2_OUT  = rPRA2 | ~rDDRA2;
    reg  [7:0] wPA_IN, wPB_IN;
    integer    k;

    // il joystick tira a massa le stesse linee: porta 2 su PA, 1 su PB
    wire [7:0] wPA_LOW = wPA_OUT & ~{3'd0, iJOY2};
    wire [7:0] wPB_LOW = wPB_OUT & ~{3'd0, iJOY1};

    always @*
    begin
        wPA_IN = wPA_LOW;
        wPB_IN = wPB_LOW;

        for (k = 0; k < 8; k = k + 1)
        begin
            if (!wPA_LOW[k])
                wPB_IN = wPB_IN & ~iKEYS[8*k +: 8];

            if ((iKEYS[8*k +: 8] & ~wPB_LOW) != 8'd0)
                wPA_IN[k] = 1'b0;
        end
    end

    always @*
    begin
        case (wADDR[5:0])
            6'h11:   wVIC_Q = {rRASTER[8], rVREG_Q[6:0]};
            6'h12:   wVIC_Q = rRASTER[7:0];
            6'h19:   wVIC_Q = {wVIC_IRQ, 4'b1110, rSSFLAG, rSBFLAG, rRFLAG};
            6'h1E:   wVIC_Q = rD01E;
            6'h1F:   wVIC_Q = rD01F;
            default: wVIC_Q = rVREG_Q;
        endcase

        case (wADDR[3:0])
            4'h0:    wCIA1_Q = wPA_IN;
            4'h1:    wCIA1_Q = wPB_IN;
            4'h2:    wCIA1_Q = rDDRA1;
            4'h3:    wCIA1_Q = rDDRB1;
            default: wCIA1_Q = wT1_Q;
        endcase

        case (wADDR[3:0])
            // bit 6-7: linee CLOCK e DATA del bus seriale; senza unita'
            // collegate sono basse solo se le tira il C64 (bit 4-5)
            4'h0:    wCIA2_Q = {~wPA2_OUT[5:4], wPA2_OUT[5:0]};
            4'h1:    wCIA2_Q = {(wPB2_PORT[7:6] & ~wPB2_ON) |
                                (wPB2_T & wPB2_ON), wPB2_PORT[5:0]};
            4'h2:    wCIA2_Q = rDDRA2;
            4'h3:    wCIA2_Q = rDDRB2;
            default: wCIA2_Q = wT2_Q;
        endcase
    end

    assign wDIN =
        wSEL_RAM  ? rRAM_Q :
        wSEL_KER  ? rKER_Q :
        wSEL_BAS  ? rBAS_Q :
        wSEL_CHR  ? rCHR_Q :
        wSEL_VIC  ? wVIC_Q :
        wSEL_SID  ? wSID_Q :
        wSEL_COL  ? {4'hF, rCOL_Q} :
        wSEL_CIA1 ? wCIA1_Q :
        wSEL_CIA2 ? wCIA2_Q : 8'hFF;

endmodule

/*
 * Parte comune dei due CIA 6526: timer A e B, orologio TOD con sveglia,
 * porta seriale in uscita e registro degli interrupt (registri 4-F).
 *
 * Il timer B puo' contare i cicli o le scadenze del timer A.
 * La seriale serve ad alcuni giochi (Arkanoid) come temporizzatore:
 * con CRA bit 6 il byte scritto in SDR esce in 16 scadenze del timer A
 * e poi si alza il bit 3 di ICR.
 * TOD: ore, minuti, secondi e decimi in BCD. Scrivere le ore lo ferma,
 * scrivere i decimi lo riavvia; leggere le ore congela la lettura fino
 * a quella dei decimi. CRB bit 7 = si scrive la sveglia (bit 2 di ICR).
 *
 * Al bus seriale, al piedino CNT e al FLAG non e' collegato nulla.
 */
module CIA_TIMERS
(
    input            iCLK,
    input            iRESET,
    input            iENABLE,      // un impulso per ciclo di clock del C64
    input            iCPU,         // ... in cui anche la CPU va avanti
    input            iSEL,         // la CPU sta indirizzando questo CIA
    input            iWE,
    input      [3:0] iADDR,
    input      [7:0] iDATA,
    output reg [7:0] oDATA,
    output           oIRQ,
    input            iTOD,         // un impulso a 50 Hz
    output     [1:0] oPB_ON,       // timer B e A collegati a PB7 e PB6
    output     [1:0] oPB           // e il loro livello
);
    reg [15:0] rTA, rTA_LATCH, rTB, rTB_LATCH;
    reg        rA_START, rA_ONE, rB_START, rB_ONE;
    reg [1:0]  rB_IN;              // cosa conta il timer B
    reg [7:0]  rSDR;
    reg [3:0]  rSP_CNT;
    reg        rSP_OUT, rSP_PEND, rSP_BUSY;
    reg        rA_FLAG, rB_FLAG, rSP_FLAG;
    reg        rA_MASK, rB_MASK, rSP_MASK;

    reg        rA_PBON, rA_TOG, rA_CNT, rB_PBON, rB_TOG;
    reg        rA_FF, rB_FF, rA_PULSE, rB_PULSE;

    // orologio, sveglia e copia congelata: {ore, minuti, secondi, decimi}
    // ore = {pomeriggio, 5 bit BCD}
    reg [5:0]  rTOD_H, rAL_H, rLT_H;
    reg [6:0]  rTOD_M, rTOD_S, rAL_M, rAL_S, rLT_M, rLT_S;
    reg [3:0]  rTOD_T, rAL_T, rLT_T;
    reg        rTOD_STOP, rTOD_LATCHED, rTOD_50, rTOD_ALSEL;
    reg        rTOD_PEND, rTOD_EQ, rTOD_FLAG, rTOD_MASK;
    reg [2:0]  rTOD_CNT;

    function [6:0] bcd60(input [6:0] v);   // 00 - 59
        bcd60 = (v[3:0] != 4'd9) ? {v[6:4], v[3:0] + 4'd1} :
                (v[6:4] == 3'd5) ? 7'h00 : {v[6:4] + 3'd1, 4'd0};
    endfunction

    function [5:0] ora_dopo(input [5:0] v);  // 1 - 12, PM cambia a 12
        case (v[4:0])
            5'h11:   ora_dopo = {~v[5], 5'h12};
            5'h12:   ora_dopo = {v[5], 5'h01};
            5'h09:   ora_dopo = {v[5], 5'h10};
            default: ora_dopo = {v[5], v[4:0] + 5'd1};
        endcase
    endfunction

    wire [23:0] wTOD_NOW = {rTOD_H, rTOD_M, rTOD_S, rTOD_T};
    wire        wTOD_EQ  = wTOD_NOW == {rAL_H, rAL_M, rAL_S, rAL_T};
    wire [23:0] wTOD_RD  = rTOD_LATCHED ? {rLT_H, rLT_M, rLT_S, rLT_T}
                                        : wTOD_NOW;

    assign oPB_ON = {rB_PBON, rA_PBON};
    assign oPB    = {rB_TOG ? rB_FF : rB_PULSE, rA_TOG ? rA_FF : rA_PULSE};

    wire wWR = iENABLE && iSEL && iWE;
    // una lettura conta una volta sola, anche se il VIC ferma la CPU
    wire wRD = iCPU && iSEL && !iWE;

    // con CRA bit 5 il timer A conta il piedino CNT, che non si muove
    wire wA_STEP  = rA_START && !rA_CNT;
    wire wA_UNDER = wA_STEP && rTA == 16'd0;
    // 00 = cicli, 10 o 11 = scadenze del timer A, 01 = piedino CNT
    wire wB_STEP  = rB_START &&
                    (rB_IN == 2'd0 || (rB_IN[1] && wA_UNDER));
    wire wB_UNDER = wB_STEP && rTB == 16'd0;

    assign oIRQ = (rA_FLAG && rA_MASK) || (rB_FLAG && rB_MASK) ||
                  (rSP_FLAG && rSP_MASK) || (rTOD_FLAG && rTOD_MASK);

    always @(*)
    begin
        case (iADDR)
            4'h4:    oDATA = rTA[7:0];
            4'h5:    oDATA = rTA[15:8];
            4'h6:    oDATA = rTB[7:0];
            4'h7:    oDATA = rTB[15:8];
            4'h8:    oDATA = {4'd0, wTOD_RD[3:0]};
            4'h9:    oDATA = {1'b0, wTOD_RD[10:4]};
            4'hA:    oDATA = {1'b0, wTOD_RD[17:11]};
            4'hB:    oDATA = {wTOD_RD[23], 2'd0, wTOD_RD[22:18]};
            4'hC:    oDATA = rSDR;
            4'hD:    oDATA = {oIRQ, 3'd0, rSP_FLAG, rTOD_FLAG, rB_FLAG,
                              rA_FLAG};
            4'hE:    oDATA = {rTOD_50, rSP_OUT, rA_CNT, 1'b0, rA_ONE,
                              rA_TOG, rA_PBON, rA_START};
            4'hF:    oDATA = {rTOD_ALSEL, rB_IN, 1'b0, rB_ONE,
                              rB_TOG, rB_PBON, rB_START};
            default: oDATA = 8'h00;
        endcase
    end

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rTA       <= 16'hFFFF;
            rTA_LATCH <= 16'hFFFF;
            rTB       <= 16'hFFFF;
            rTB_LATCH <= 16'hFFFF;
            {rA_START, rA_ONE, rB_START, rB_ONE} <= 4'd0;
            rB_IN     <= 2'd0;
            rSDR      <= 8'd0;
            rSP_CNT   <= 4'd0;
            {rSP_OUT, rSP_PEND, rSP_BUSY} <= 3'd0;
            {rA_FLAG, rB_FLAG, rSP_FLAG} <= 3'd0;
            {rA_MASK, rB_MASK, rSP_MASK} <= 3'd0;
            {rA_PBON, rA_TOG, rA_CNT, rB_PBON, rB_TOG} <= 5'd0;
            {rA_FF, rB_FF, rA_PULSE, rB_PULSE} <= 4'd0;
            // l'orologio parte da 1:00:00.0, fermo
            rTOD_H    <= 6'h01;
            {rTOD_M, rTOD_S, rTOD_T} <= 18'd0;
            {rAL_H, rAL_M, rAL_S, rAL_T} <= 24'd0;
            {rLT_H, rLT_M, rLT_S, rLT_T} <= 24'd0;
            rTOD_STOP <= 1'b1;
            {rTOD_LATCHED, rTOD_50, rTOD_ALSEL} <= 3'd0;
            {rTOD_PEND, rTOD_EQ, rTOD_FLAG, rTOD_MASK} <= 4'd0;
            rTOD_CNT  <= 3'd0;
        end
        else
        begin
        // l'impulso a 50 Hz dura un solo clock e di solito cade fra due
        // cicli della CPU: resta in attesa fino al ciclo successivo
        if (iTOD)
            rTOD_PEND <= 1'b1;
        else if (iENABLE)
            rTOD_PEND <= 1'b0;

        if (iENABLE)
        begin
            // la lettura di ICR azzera le richieste; una scadenza
            // nello stesso ciclo vince e resta segnata
            if (wRD && iADDR == 4'hD)
                {rA_FLAG, rB_FLAG, rSP_FLAG, rTOD_FLAG} <= 4'd0;

            // orologio: un decimo ogni 5 (CRA bit 7) o 6 impulsi
            if (rTOD_PEND && !rTOD_STOP)
            begin
                if (rTOD_CNT >= (rTOD_50 ? 3'd4 : 3'd5))
                begin
                    rTOD_CNT <= 3'd0;
                    rTOD_T   <= (rTOD_T == 4'd9) ? 4'd0 : rTOD_T + 1'b1;

                    if (rTOD_T == 4'd9)
                    begin
                        rTOD_S <= bcd60(rTOD_S);

                        if (rTOD_S == 7'h59)
                        begin
                            rTOD_M <= bcd60(rTOD_M);

                            if (rTOD_M == 7'h59)
                                rTOD_H <= ora_dopo(rTOD_H);
                        end
                    end
                end
                else
                    rTOD_CNT <= rTOD_CNT + 1'b1;
            end

            // la sveglia scatta quando l'ora diventa uguale
            rTOD_EQ <= wTOD_EQ;

            if (wTOD_EQ && !rTOD_EQ)
                rTOD_FLAG <= 1'b1;

            if (wRD && iADDR == 4'hB && !rTOD_LATCHED)
            begin
                {rLT_H, rLT_M, rLT_S, rLT_T} <= wTOD_NOW;
                rTOD_LATCHED <= 1'b1;
            end

            if (wRD && iADDR == 4'h8)
                rTOD_LATCHED <= 1'b0;

            rA_PULSE <= wA_UNDER;
            rB_PULSE <= wB_UNDER;

            if (wA_UNDER)
                rA_FF <= ~rA_FF;

            if (wB_UNDER)
                rB_FF <= ~rB_FF;

            if (wA_STEP)
            begin
                if (wA_UNDER)
                begin
                    rTA     <= rTA_LATCH;
                    rA_FLAG <= 1'b1;

                    if (rA_ONE)
                        rA_START <= 1'b0;
                end
                else
                    rTA <= rTA - 1'b1;
            end

            if (wB_STEP)
            begin
                if (wB_UNDER)
                begin
                    rTB     <= rTB_LATCH;
                    rB_FLAG <= 1'b1;

                    if (rB_ONE)
                        rB_START <= 1'b0;
                end
                else
                    rTB <= rTB - 1'b1;
            end

            if (wA_UNDER && rSP_BUSY)
            begin
                rSP_CNT <= rSP_CNT + 1'b1;

                if (rSP_CNT == 4'd15)
                begin
                    rSP_FLAG <= 1'b1;
                    // un byte in attesa parte subito dopo
                    rSP_BUSY <= rSP_PEND;
                    rSP_PEND <= 1'b0;
                end
            end
            else if (wA_UNDER && rSP_PEND)
            begin
                rSP_BUSY <= 1'b1;
                rSP_PEND <= 1'b0;
                rSP_CNT  <= 4'd1;
            end

            if (wWR)
            begin
                case (iADDR)
                    4'h4: rTA_LATCH[7:0] <= iDATA;
                    4'h5:
                    begin
                        rTA_LATCH[15:8] <= iDATA;

                        // a timer fermo si carica, ma non parte
                        if (!rA_START)
                            rTA <= {iDATA, rTA_LATCH[7:0]};
                    end
                    4'h6: rTB_LATCH[7:0] <= iDATA;
                    4'h7:
                    begin
                        rTB_LATCH[15:8] <= iDATA;

                        if (!rB_START)
                            rTB <= {iDATA, rTB_LATCH[7:0]};
                    end
                    4'h8:
                        if (rTOD_ALSEL)
                            rAL_T <= iDATA[3:0];
                        else
                        begin
                            rTOD_T    <= iDATA[3:0];
                            rTOD_STOP <= 1'b0;
                        end
                    4'h9:
                        if (rTOD_ALSEL)
                            rAL_S <= iDATA[6:0];
                        else
                            rTOD_S <= iDATA[6:0];
                    4'hA:
                        if (rTOD_ALSEL)
                            rAL_M <= iDATA[6:0];
                        else
                            rTOD_M <= iDATA[6:0];
                    4'hB:
                        if (rTOD_ALSEL)
                            rAL_H <= {iDATA[7], iDATA[4:0]};
                        else
                        begin
                            // sul 6526 scrivendo le 12 si inverte AM/PM
                            rTOD_H    <= {iDATA[7] ^ (iDATA[4:0] == 5'h12),
                                          iDATA[4:0]};
                            rTOD_STOP <= 1'b1;
                            rTOD_CNT  <= 3'd0;
                        end
                    4'hC:
                    begin
                        rSDR <= iDATA;

                        if (rSP_OUT)
                            rSP_PEND <= 1'b1;
                    end
                    4'hD:
                    begin
                        // il bit 7 dice se abilitare o disabilitare
                        if (iDATA[0])
                            rA_MASK <= iDATA[7];

                        if (iDATA[1])
                            rB_MASK <= iDATA[7];

                        if (iDATA[2])
                            rTOD_MASK <= iDATA[7];

                        if (iDATA[3])
                            rSP_MASK <= iDATA[7];
                    end
                    4'hE:
                    begin
                        rA_START <= iDATA[0];
                        rA_ONE   <= iDATA[3];
                        rSP_OUT  <= iDATA[6];
                        rA_PBON  <= iDATA[1];
                        rA_TOG   <= iDATA[2];
                        rA_CNT   <= iDATA[5];
                        rTOD_50  <= iDATA[7];

                        if (iDATA[0] && !rA_START)
                            rA_FF <= 1'b1;

                        // tornando in ingresso l'invio si interrompe
                        if (!iDATA[6])
                        begin
                            rSP_PEND <= 1'b0;
                            rSP_BUSY <= 1'b0;
                        end

                        if (iDATA[4])
                            rTA <= rTA_LATCH;
                    end
                    4'hF:
                    begin
                        rB_START <= iDATA[0];
                        rB_ONE   <= iDATA[3];
                        rB_IN    <= iDATA[6:5];
                        rB_PBON  <= iDATA[1];
                        rB_TOG   <= iDATA[2];
                        rTOD_ALSEL <= iDATA[7];

                        if (iDATA[0] && !rB_START)
                            rB_FF <= 1'b1;

                        if (iDATA[4])
                            rTB <= rTB_LATCH;
                    end
                    default: ;
                endcase
            end
        end
        end
    end

endmodule

/*
 * SID 6581: tre voci (triangolo, dente di sega, impulso, rumore) con
 * sincronismo, modulazione ad anello e inviluppo ADSR; volume generale.
 * Filtro passa-basso, passa-banda e passa-alto con risonanza: imitazione
 * numerica di quello analogico del 6581. Lavora al ritmo di clock del C64.
 *
 * Il volume ($D418) somma anche una piccola tensione fissa, come nel
 * 6581: e' quella che rende udibili i campioni suonati cambiandolo.
 */
module SID
(
    input               iCLK,
    input               iRESET,
    input               iENABLE,   // un impulso per ciclo di clock del C64
    input               iWR,       // scrittura della CPU (dura un clock)
    input        [4:0]  iADDR,
    input        [7:0]  iDATA,
    output       [7:0]  oDATA,
    output reg   [15:0] oAUDIO,    // campione con segno, leggermente filtrato
    output reg          oTOGGLE    // cambia a ogni nuovo campione
);
    wire [2:0]  wMSB;               // bit alto degli oscillatori
    wire [2:0]  wRISE;              // ... che sta per passare da 0 a 1
    wire [11:0] wWAVE0, wWAVE1, wWAVE2;
    wire [7:0]  wENV0, wENV1, wENV2;

    // ogni voce e' sincronizzata e modulata da quella precedente
    SID_VOICE voice1 (.iCLK(iCLK), .iRESET(iRESET), .iENABLE(iENABLE),
        .iWR(iWR && iADDR < 5'd7), .iREG(iADDR[2:0]), .iDATA(iDATA),
        .iSRC_MSB(wMSB[2]), .iSRC_RISE(wRISE[2]),
        .oMSB(wMSB[0]), .oRISE(wRISE[0]), .oWAVE(wWAVE0), .oENV(wENV0));

    wire [4:0] wREG2 = iADDR - 5'd7;
    wire [4:0] wREG3 = iADDR - 5'd14;

    SID_VOICE voice2 (.iCLK(iCLK), .iRESET(iRESET), .iENABLE(iENABLE),
        .iWR(iWR && iADDR >= 5'd7 && iADDR < 5'd14), .iREG(wREG2[2:0]),
        .iDATA(iDATA), .iSRC_MSB(wMSB[0]), .iSRC_RISE(wRISE[0]),
        .oMSB(wMSB[1]), .oRISE(wRISE[1]), .oWAVE(wWAVE1), .oENV(wENV1));

    SID_VOICE voice3 (.iCLK(iCLK), .iRESET(iRESET), .iENABLE(iENABLE),
        .iWR(iWR && iADDR >= 5'd14 && iADDR < 5'd21), .iREG(wREG3[2:0]),
        .iDATA(iDATA), .iSRC_MSB(wMSB[1]), .iSRC_RISE(wRISE[1]),
        .oMSB(wMSB[2]), .oRISE(wRISE[2]), .oWAVE(wWAVE2), .oENV(wENV2));

    reg [3:0] rVOL;
    reg       rOFF3;                // $D418 bit 7: voce 3 muta
    reg [2:0] rMODE;                // bit 0 basso, 1 banda, 2 alto
    reg [10:0] rFC;                 // $D415-$D416: frequenza di taglio
    reg [3:0] rRES;                 // $D417 bit 4-7: risonanza
    reg [2:0] rFILT;                // $D417 bit 0-2: voci nel filtro

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rVOL  <= 4'd0;
            rOFF3 <= 1'b0;
            rMODE <= 3'd0;
            rFC   <= 11'd0;
            rRES  <= 4'd0;
            rFILT <= 3'd0;
        end
        else if (iWR)
        begin
            case (iADDR)
                5'h15: rFC[2:0]  <= iDATA[2:0];
                5'h16: rFC[10:3] <= iDATA;
                5'h17: {rRES, rFILT} <= {iDATA[7:4], iDATA[2:0]};
                5'h18: {rOFF3, rMODE, rVOL} <= iDATA;
                default: ;
            endcase
        end
    end

    // $D41B e $D41C: oscillatore e inviluppo della voce 3
    assign oDATA = (iADDR == 5'h1B) ? wWAVE2[11:4] :
                   (iADDR == 5'h1C) ? wENV2 : 8'h00;

    // forma d'onda con segno per il suo inviluppo, poi filtro e volume
    reg signed [20:0] rV0 = 0, rV1 = 0, rV2 = 0;
    reg signed [25:0] rDIRECT = 0;  // voci fuori dal filtro
    reg signed [25:0] rIN = 0;      // voci dentro il filtro
    reg signed [25:0] rHP = 0, rBP = 0, rLP = 0;
    reg signed [26:0] rSUM = 0;
    reg signed [31:0] rOUT = 0;
    reg signed [19:0] rLOW;         // passa-basso, 4 bit di frazione

    // frequenza di taglio: curva del 6581, da 220 Hz a 18 kHz, a tratti
    // dritti; il coefficiente e' 2*pi*f/985248 in unita' di 1/2^20
    function [16:0] cutoff(input [3:0] v);
        case (v)
            4'd0: cutoff = 17'd1471;
            4'd1: cutoff = 17'd1538;
            4'd2: cutoff = 17'd1672;
            4'd3: cutoff = 17'd2006;
            4'd4: cutoff = 17'd2809;
            4'd5: cutoff = 17'd5216;
            4'd6: cutoff = 17'd10699;
            4'd7: cutoff = 17'd21399;
            4'd8: cutoff = 17'd30760;
            4'd9: cutoff = 17'd40122;
            4'd10: cutoff = 17'd44134;
            4'd11: cutoff = 17'd48147;
            4'd12: cutoff = 17'd63527;
            4'd13: cutoff = 17'd80245;
            4'd14: cutoff = 17'd100306;
            default: cutoff = 17'd110336;
        endcase
    endfunction

    wire [16:0] wFA = cutoff(rFC[10:7]);
    wire [16:0] wFB = (rFC[10:7] == 4'd15) ? 17'd120367 : cutoff(rFC[10:7] + 4'd1);
    wire [23:0] wFSTEP = (wFB - wFA) * rFC[6:0];
    reg  [16:0] rW = 0;

    // smorzamento 1/Q in unita' di 1/1024, con Q da 0,7 a 1,7
    function [10:0] damping(input [3:0] v);
        case (v)
            4'd0: damping = 11'd1448;
            4'd1: damping = 11'd1324;
            4'd2: damping = 11'd1219;
            4'd3: damping = 11'd1129;
            4'd4: damping = 11'd1052;
            4'd5: damping = 11'd984;
            4'd6: damping = 11'd925;
            4'd7: damping = 11'd872;
            4'd8: damping = 11'd826;
            4'd9: damping = 11'd783;
            4'd10: damping = 11'd745;
            4'd11: damping = 11'd711;
            4'd12: damping = 11'd679;
            4'd13: damping = 11'd651;
            4'd14: damping = 11'd624;
            default: damping = 11'd600;
        endcase
    endfunction

    reg  [10:0] rQ = 0;

    wire signed [37:0] wQBP = rBP * $signed({1'b0, rQ});
    wire signed [43:0] wWHP = rHP * $signed({1'b0, rW});
    wire signed [43:0] wWBP = rBP * $signed({1'b0, rW});

    wire signed [25:0] wS0 = {{5{rV0[20]}}, rV0};
    wire signed [25:0] wS1 = {{5{rV1[20]}}, rV1};
    wire signed [25:0] wS2 = {{5{rV2[20]}}, rV2};

    // il volume puo' portare fuori scala con la risonanza: si satura
    wire signed [21:0] wBIG = rOUT >>> 10;
    wire signed [15:0] wNOW = (wBIG >  22'sd32767) ? 16'sh7FFF :
                              (wBIG < -22'sd32768) ? 16'sh8000 : wBIG[15:0];
    wire signed [20:0] wDIFF = $signed({wNOW[15], wNOW, 4'd0}) - rLOW;

    always @(posedge iCLK)
    begin
        rV0  <= $signed({~wWAVE0[11], wWAVE0[10:0]}) * $signed({1'b0, wENV0});
        rV1  <= $signed({~wWAVE1[11], wWAVE1[10:0]}) * $signed({1'b0, wENV1});
        rV2  <= $signed({~wWAVE2[11], wWAVE2[10:0]}) * $signed({1'b0, wENV2});

        // $D418 bit 7 zittisce la voce 3 solo se non passa dal filtro
        rIN     <= iRESET ? 26'sd0 :
                   (rFILT[0] ? wS0 : 26'sd0) + (rFILT[1] ? wS1 : 26'sd0) +
                   (rFILT[2] ? wS2 : 26'sd0);
        rDIRECT <= iRESET ? 26'sd0 :
                   (rFILT[0] ? 26'sd0 : wS0) + (rFILT[1] ? 26'sd0 : wS1) +
                   ((rFILT[2] || rOFF3) ? 26'sd0 : wS2) + 26'sd262144;

        rW <= wFA + wFSTEP[23:7];
        rQ <= damping(rRES);

        // filtro a variabili di stato, un passo per ciclo del C64
        if (iRESET)
        begin
            rHP <= 26'sd0;
            rBP <= 26'sd0;
            rLP <= 26'sd0;
        end
        else
        begin
            rHP <= rIN - rLP - $signed(wQBP[35:10]);
            if (iENABLE)
            begin
                rBP <= rBP + $signed(wWHP[43:20]);
                rLP <= rLP + $signed(wWBP[43:20]);
            end
        end

        rSUM <= iRESET ? 27'sd0 : rDIRECT + (rMODE[0] ? rLP : 26'sd0) +
                (rMODE[1] ? rBP : 26'sd0) + (rMODE[2] ? rHP : 26'sd0);
        rOUT <= iRESET ? 32'sd0 : rSUM * $signed({1'b0, rVOL});

        if (iRESET)
        begin
            rLOW    <= 20'sd0;
            oAUDIO  <= 16'd0;
            oTOGGLE <= 1'b0;
        end
        else if (iENABLE)
        begin
            rLOW    <= rLOW + (wDIFF >>> 4);
            oAUDIO  <= rLOW[19:4];
            oTOGGLE <= ~oTOGGLE;
        end
    end

endmodule

/*
 * Una voce del SID: oscillatore a 24 bit, forme d'onda e inviluppo
 */
module SID_VOICE
(
    input             iCLK,
    input             iRESET,
    input             iENABLE,
    input             iWR,
    input      [2:0]  iREG,
    input      [7:0]  iDATA,
    input             iSRC_MSB,
    input             iSRC_RISE,
    output            oMSB,
    output            oRISE,
    output reg [11:0] oWAVE,
    output reg [7:0]  oENV
);
    reg [15:0] rFREQ;
    reg [11:0] rPW;
    reg [7:0]  rCTRL;               // rumore impulso sega tri test anello sync gate
    reg [3:0]  rATT, rDEC, rSUS, rREL;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rFREQ <= 16'd0;
            rPW   <= 12'd0;
            rCTRL <= 8'd0;
            {rATT, rDEC, rSUS, rREL} <= 16'd0;
        end
        else if (iWR)
        begin
            case (iREG)
                3'd0: rFREQ[7:0]   <= iDATA;
                3'd1: rFREQ[15:8]  <= iDATA;
                3'd2: rPW[7:0]     <= iDATA;
                3'd3: rPW[11:8]    <= iDATA[3:0];
                3'd4: rCTRL        <= iDATA;
                3'd5: {rATT, rDEC} <= iDATA;
                3'd6: {rSUS, rREL} <= iDATA;
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Oscillatore e rumore
    // ------------------------------------------------------------
    reg [23:0] rACC;
    reg [22:0] rLFSR;

    wire [23:0] wNEXT = rACC + {8'd0, rFREQ};

    assign oMSB  = rACC[23];
    assign oRISE = !rCTRL[3] && !rACC[23] && wNEXT[23];

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rACC  <= 24'd0;
            rLFSR <= 23'h7FFFF8;
        end
        else if (iENABLE)
        begin
            if (rCTRL[3])                       // test
            begin
                rACC  <= 24'd0;
                rLFSR <= 23'h7FFFF8;
            end
            else
            begin
                rACC <= (rCTRL[1] && iSRC_RISE) ? 24'd0 : wNEXT;

                if (!rACC[19] && wNEXT[19])
                    rLFSR <= {rLFSR[21:0], rLFSR[22] ^ rLFSR[17]};
            end
        end
    end

    // piu' forme insieme: qui approssimate con un AND
    wire        wFOLD  = rACC[23] ^ (rCTRL[2] & iSRC_MSB);
    wire [11:0] wTRI   = {rACC[22:12] ^ {11{wFOLD}}, 1'b0};
    wire [11:0] wSAW   = rACC[23:12];
    wire [11:0] wPULSE = (rCTRL[3] || rACC[23:12] >= rPW) ? 12'hFFF : 12'h000;
    wire [11:0] wNOISE = {rLFSR[20], rLFSR[18], rLFSR[14], rLFSR[11],
                          rLFSR[9], rLFSR[5], rLFSR[2], rLFSR[0], 4'h0};

    always @(posedge iCLK)
    begin
        if (rCTRL[7:4] == 4'd0)
            oWAVE <= 12'h800;                   // nessuna: silenzio
        else
            oWAVE <= (rCTRL[4] ? wTRI   : 12'hFFF) &
                     (rCTRL[5] ? wSAW   : 12'hFFF) &
                     (rCTRL[6] ? wPULSE : 12'hFFF) &
                     (rCTRL[7] ? wNOISE : 12'hFFF);
    end

    // ------------------------------------------------------------
    // Inviluppo ADSR, con i tempi del chip vero
    // ------------------------------------------------------------
    localparam ATTACK = 2'd0, DECAY = 2'd1, RELEASE = 2'd2;

    reg [1:0]  rSTATE;
    reg        rGATE;
    reg [14:0] rRATE;
    reg [4:0]  rEXP;

    function [14:0] period(input [3:0] v);      // cicli per passo, meno 1
        case (v)
            4'd0:  period = 15'd8;     4'd1:  period = 15'd31;
            4'd2:  period = 15'd62;    4'd3:  period = 15'd94;
            4'd4:  period = 15'd148;   4'd5:  period = 15'd219;
            4'd6:  period = 15'd266;   4'd7:  period = 15'd312;
            4'd8:  period = 15'd391;   4'd9:  period = 15'd976;
            4'd10: period = 15'd1953;  4'd11: period = 15'd3125;
            4'd12: period = 15'd3906;  4'd13: period = 15'd11719;
            4'd14: period = 15'd19531; default: period = 15'd31250;
        endcase
    endfunction

    // discesa esponenziale: piu' basso il livello, piu' lenti i passi
    wire [4:0] wEXP_MAX = (oENV > 8'd93) ? 5'd0  : (oENV > 8'd54) ? 5'd1 :
                          (oENV > 8'd26) ? 5'd3  : (oENV > 8'd14) ? 5'd7 :
                          (oENV > 8'd6)  ? 5'd15 : 5'd29;

    wire [3:0] wSEL  = (rSTATE == ATTACK) ? rATT :
                       (rSTATE == DECAY)  ? rDEC : rREL;
    // confronto di uguaglianza, come nell'originale
    wire       wSTEP = (rRATE == period(wSEL));

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rSTATE <= RELEASE;
            rGATE  <= 1'b0;
            rRATE  <= 15'd0;
            rEXP   <= 5'd0;
            oENV   <= 8'd0;
        end
        else if (iENABLE)
        begin
            rRATE <= wSTEP ? 15'd0 : rRATE + 1'b1;

            if (wSTEP)
            begin
                if (rSTATE == ATTACK)
                begin
                    rEXP <= 5'd0;
                    oENV <= oENV + 1'b1;

                    if (oENV >= 8'hFE)
                    begin
                        oENV   <= 8'hFF;
                        rSTATE <= DECAY;
                    end
                end
                else if (rEXP >= wEXP_MAX)
                begin
                    rEXP <= 5'd0;

                    if (oENV != 8'd0 &&
                        (rSTATE == RELEASE || oENV > {rSUS, rSUS}))
                        oENV <= oENV - 1'b1;
                end
                else
                    rEXP <= rEXP + 1'b1;
            end

            rGATE <= rCTRL[0];

            if (rCTRL[0] && !rGATE)
                rSTATE <= ATTACK;
            else if (!rCTRL[0] && rGATE)
                rSTATE <= RELEASE;
        end
    end

endmodule
