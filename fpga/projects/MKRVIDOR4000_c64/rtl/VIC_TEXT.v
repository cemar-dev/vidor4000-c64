/*
 * VIC-II: testo 40x25 (normale, multicolore, sfondo esteso), bitmap,
 * scorrimento fine e 8 sprite con le loro collisioni, su 720x576 a 50 Hz. Ogni punto del
 * C64 occupa 2x2 pixel.
 * Le righe arrivano dalla RAM del C64 (VIC_FETCH). La copia di $0400
 * tenuta qui serve al menu (iMENU), che scrive solo sul video.
 * La RAM colore e la ROM caratteri sono copie locali.
 */
module VIC_TEXT
(
    // lato CPU
    input            iCPU_CLK,
    input            iWR_SCREEN,
    input            iWR_COLOR,
    input      [9:0] iWR_ADDR,
    input      [7:0] iWR_DATA,
    input      [3:0] iBORDER,
    input      [3:0] iBACK,
    input            iCHARSET,     // $D018 bit 1
    input            iFONT_WR,     // caricamento caratteri
    input     [11:0] iFONT_ADDR,
    input      [7:0] iFONT_DATA,
    output reg       oFRAME,       // cambia a ogni quadro (clock video)
    input      [3:0] iBACK1,       // $D022-$D024
    input      [3:0] iBACK2,
    input      [3:0] iBACK3,
    input            iMENU,        // 1 = mostra la copia di $0400

    // righe lette dalla RAM (VIC_FETCH)
    output reg       oLINE_REQ,
    output reg [7:0] oLINE,
    input            iLB_CLK,
    input            iLB_WE,
    input      [6:0] iLB_ADDR,
    input     [15:0] iLB_DATA,
    input     [19:0] iMODE0,       // vedi VIC_FETCH
    input     [19:0] iMODE1,

    // sprite delle due righe (VIC_FETCH) e i due colori comuni
    input            iSP_WE,
    input      [3:0] iSP_ADDR,
    input     [39:0] iSP_DATA,
    input      [7:0] iSP_ACT0,
    input      [7:0] iSP_ACT1,
    input      [3:0] iSPR_MC0,     // $D025
    input      [3:0] iSPR_MC1,     // $D026

    // collisioni di una riga, per la CPU: valide al cambio di oCOLL
    output reg       oCOLL,
    output reg [7:0] oCOLL_SS,     // $D01E
    output reg [7:0] oCOLL_SB,     // $D01F

    // lato video (27 MHz)
    input            iCLK,
    input            iRESET,
    output reg [7:0] oRED,
    output reg [7:0] oGREEN,
    output reg [7:0] oBLUE,
    output reg       oHSYNC,
    output reg       oVSYNC,
    output reg       oDE
);

    reg [9:0] rX, rY;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rX <= 10'd0;
            rY <= 10'd0;
        end
        else if (rX != 10'd863)
            rX <= rX + 1'b1;
        else
        begin
            rX <= 10'd0;
            rY <= (rY == 10'd624) ? 10'd0 : rY + 1'b1;
        end
    end

    // Segnale di quadro per la CPU. La riga raster 0 del C64 deve
    // iniziare 51 righe prima del testo (riga video 88), e una riga del
    // C64 dura due righe video: 88 - 102 = -14, cioe' la riga 611
    initial oFRAME = 1'b0;

    always @(posedge iCLK)
        if (!iRESET && rX == 10'd0 && rY == 10'd611)
            oFRAME <= ~oFRAME;

    // buffer di due righe: mentre una si vede, l'altra si riempie
    reg [15:0] rLINEBUF [0:127];

    always @(posedge iLB_CLK)
        if (iLB_WE)
            rLINEBUF[iLB_ADDR] <= iLB_DATA;

    // ogni riga del C64 dura due righe video; la richiesta parte una
    // riga video prima di quella in cui si vede, cioe' a meta' della
    // riga raster precedente: i giochi che cambiano i registri
    // all'inizio di una riga vengono visti in tempo
    wire [9:0] wAHEAD = rY - 10'd86;

    initial oLINE_REQ = 1'b0;

    always @(posedge iCLK)
        if (!iRESET && rX == 10'd0 && rY >= 10'd86 && rY < 10'd486 &&
            rY[0])
        begin
            oLINE     <= wAHEAD[8:1];
            oLINE_REQ <= ~oLINE_REQ;
        end

    // finestra di testo 640x400
    wire       wWINDOW = rX >= 10'd40 && rX < 10'd680 &&
                         rY >= 10'd88 && rY < 10'd488;
    wire [9:0] wPX = rX - 10'd40;
    wire [9:0] wPY = rY - 10'd88;
    // scorrimento e bordi della riga in uscita (fermi mentre la si
    // mostra); nel menu lo schermo e' quello normale
    reg        rMENU1, rMENU2;
    wire [19:0] wM0 = wPY[1] ? iMODE1 : iMODE0;
    wire [2:0] wXS = rMENU2 ? 3'd0 : wM0[18:16];
    wire       wCSEL = rMENU2 || wM0[15];
    wire       wRSEL = rMENU2 || wM0[14];
    wire       wBLANK = !rMENU2 && wM0[13];

    // punto del disegno sotto il pixel
    wire [8:0] wX = wPX[9:1];
    wire [8:0] wGX = wX - {6'd0, wXS};
    wire       wLEFT = wX < {6'd0, wXS};           // ancora sfondo
    // riga di testo e riga del carattere, contate da VIC_FETCH
    wire [8:0] wGY = rMENU2 ? {1'b0, wPY[8:1]} : {1'b0, wM0[12:5]};

    // con 38 colonne o 24 righe il bordo si allarga
    wire       wINSIDE = (wCSEL || (wX >= 9'd7 && wX < 9'd311)) &&
                         (wRSEL || (wPY[8:1] >= 8'd4 && wPY[8:1] < 8'd196));

    wire [5:0] wCOL = wGX[8:3];
    wire [4:0] wROW = wGY[7:3];
    wire [9:0] wCELL = {wROW, 5'd0} + {2'd0, wROW, 3'd0} + wCOL;  // riga*40

    reg [7:0] rSCREEN [0:1023];
    reg [3:0] rCOLOR  [0:1023];
    reg [7:0] rFONT   [0:4095];

    // schermo vuoto finche' la CPU non parte
    integer n;
    initial
        for (n = 0; n < 1024; n = n + 1)
            rSCREEN[n] = 8'h20;

    always @(posedge iCPU_CLK)
    begin
        if (iWR_SCREEN)
            rSCREEN[iWR_ADDR] <= iWR_DATA;

        if (iWR_COLOR)
            rCOLOR[iWR_ADDR] <= iWR_DATA[3:0];

        if (iFONT_WR)
            rFONT[iFONT_ADDR] <= iFONT_DATA;
    end

    // stadio 1: codice e colore del carattere
    reg [7:0] rCODE;
    reg [3:0] rFG;
    reg       rWIN1, rDE1, rHS1, rVS1;
    reg [2:0] rBITX1, rLINE1;
    reg       rIDLE1, rIDLEB, rIDLE;    // qui c'e' solo lo sfondo
    reg       rBMM;

    reg [15:0] rLB;
    reg        rBANK1;

    // stadio 2: copia del codice. Senza questo registro Quartus usa
    // rCODE come indirizzo della ROM caratteri e la RAM dello schermo,
    // rimasta a lettura asincrona, finisce nei registri
    reg [7:0] rCODEB;
    reg [3:0] rFGB;
    reg       rWINB, rDEB, rHSB, rVSB;
    reg [2:0] rBITXB, rLINEB;
    reg [15:0] rLBB;
    reg        rBANKB;

    // stadio 3: riga del carattere
    reg [7:0] rBITS, rGLYPH;
    reg [7:0] rCODE3;
    reg       rUSEG, rMCM, rECM, rDEN;
    reg [3:0] rFG2;
    reg       rWIN2, rDE2, rHS2, rVS2;
    reg [2:0] rBITX2;

    // colori scritti dalla CPU, risincronizzati
    reg [3:0] rBORDER1, rBORDER2, rBACK1, rBACK2;
    reg [3:0] rBG1A, rBG1, rBG2A, rBG2, rBG3A, rBG3;
    reg       rCHARSET1, rCHARSET2;

    // modo della riga in uscita (fermo mentre la si mostra)
    wire [19:0] wMODE = rBANKB ? iMODE1 : iMODE0;
    wire       wMROM = wMODE[1], wMHALF = wMODE[0];
    wire       wMECM = wMODE[3];

    wire [7:0]  wLCODE = wMECM ? {2'b00, rLBB[13:8]} : rLBB[15:8];
    wire [11:0] wFADDR = rMENU2 ? {rCHARSET2, rCODEB, rLINEB}
                                : {wMHALF, wLCODE, rLINEB};

    always @(posedge iCLK)
    begin
        rCODE  <= rSCREEN[wCELL];
        rFG    <= rCOLOR[wCELL];
        rLB    <= rLINEBUF[{wPY[1], wCOL}];
        rBANK1 <= wPY[1];
        rWIN1  <= wWINDOW && wINSIDE;
        rDE1   <= !iRESET && rX < 10'd720 && rY < 10'd576;
        rHS1   <= !(rX >= 10'd732 && rX < 10'd796);
        rVS1   <= !(rY >= 10'd581 && rY < 10'd586);
        rBITX1 <= wGX[2:0];
        rLINE1 <= wGY[2:0];
        rIDLE1 <= wLEFT || wBLANK;

        rCODEB <= rCODE;
        rFGB   <= rFG;
        rLBB   <= rLB;
        rBANKB <= rBANK1;
        rWINB  <= rWIN1;
        rDEB   <= rDE1;
        rHSB   <= rHS1;
        rVSB   <= rVS1;
        rBITXB <= rBITX1;
        rIDLEB <= rIDLE1;
        rIDLE  <= rIDLEB;
        rLINEB <= rLINE1;

        rBITS  <= rFONT[wFADDR];
        rGLYPH <= rLBB[7:0];
        rCODE3 <= rLBB[15:8];
        rUSEG  <= !rMENU2 && !wMROM;
        rMCM   <= !rMENU2 && wMODE[2];
        rECM   <= !rMENU2 && wMECM;
        rDEN   <= rMENU2 || wMODE[4];
        rBMM   <= !rMENU2 && wMODE[19];
        rFG2   <= rFGB;
        rWIN2  <= rWINB;
        rDE2   <= rDEB;
        rHS2   <= rHSB;
        rVS2   <= rVSB;
        rBITX2 <= rBITXB;

        rBORDER1 <= iBORDER;
        rBORDER2 <= rBORDER1;
        rBACK1   <= iBACK;
        rBACK2   <= rBACK1;
        rBG1A <= iBACK1;
        rBG1  <= rBG1A;
        rBG2A <= iBACK2;
        rBG2  <= rBG2A;
        rBG3A <= iBACK3;
        rBG3  <= rBG3A;
        rCHARSET1 <= iCHARSET;
        rCHARSET2 <= rCHARSET1;
        rMENU1 <= iMENU;
        rMENU2 <= rMENU1;
    end

    wire [7:0] wBITS = rUSEG ? rGLYPH : rBITS;
    wire       wDOT  = wBITS[3'd7 - rBITX2];

    // multicolore: due punti alla volta, solo se il colore ha il bit 3
    wire       wMULTI = rMCM && (rBMM || rFG2[3]);
    wire [1:0] wPAIR  = {wBITS[{~rBITX2[2:1], 1'b1}],
                         wBITS[{~rBITX2[2:1], 1'b0}]};

    // sfondo esteso: i due bit alti del codice scelgono lo sfondo.
    // In bitmap il codice da' i due colori della casella
    wire [3:0] wPAPER = rIDLE ? rBACK2 :
                        rBMM ? rCODE3[3:0] :
                        !rECM ? rBACK2 :
                        rCODE3[7:6] == 2'd0 ? rBACK2 :
                        rCODE3[7:6] == 2'd1 ? rBG1 :
                        rCODE3[7:6] == 2'd2 ? rBG2 : rBG3;

    wire [3:0] wMC = (rIDLE || wPAIR == 2'd0) ? rBACK2 :
                     wPAIR == 2'd1 ? (rBMM ? rCODE3[7:4] : rBG1) :
                     wPAIR == 2'd2 ? (rBMM ? rCODE3[3:0] : rBG2) :
                     rBMM ? rFG2 : {1'b0, rFG2[2:0]};

    // con il colore senza bit 3, in multicolore restano 8 colori
    wire [3:0] wINK = rBMM ? rCODE3[7:4] :
                      rMCM ? {1'b0, rFG2[2:0]} : rFG2;

    // ------------------------------------------------------------
    // sprite: stesso ritardo del testo (tre stadi)
    // ------------------------------------------------------------
    reg [639:0] rSPD;               // 2 righe x 8 sprite x 40 bit
    reg [8:0]   rPX1;
    reg [3:0]   rSPMC0A, rSPMC0, rSPMC1A, rSPMC1;

    always @(posedge iLB_CLK)
        if (iSP_WE)
            rSPD[iSP_ADDR * 40 +: 40] <= iSP_DATA;

    wire [7:0] wACT = rBANK1 ? iSP_ACT1 : iSP_ACT0;

    wire [15:0] wSPIX;              // 2 bit per sprite, 0 = trasparente
    wire [31:0] wSCOL;
    wire [7:0]  wSPRIO;

    always @(posedge iCLK)
    begin
        rPX1    <= wPX[9:1];
        rSPMC0A <= iSPR_MC0;
        rSPMC0  <= rSPMC0A;
        rSPMC1A <= iSPR_MC1;
        rSPMC1  <= rSPMC1A;
    end

    genvar g;
    generate
        for (g = 0; g < 8; g = g + 1)
        begin : sprite
            wire [39:0] wD = rBANK1 ? rSPD[(8 + g) * 40 +: 40]
                                    : rSPD[g * 40 +: 40];
            // punto dello sprite sotto il pixel: X = 24 e' il bordo
            wire [9:0] wOFF = {1'b0, rPX1} + 10'd24 - {1'b0, wD[39:31]};

            reg        rHIT, rMUL, rPRI;
            reg [4:0]  rIDX;
            reg [23:0] rD;
            reg [3:0]  rC;

            always @(posedge iCLK)
            begin
                rHIT <= wACT[g] && wOFF < (wD[25] ? 10'd48 : 10'd24);
                rIDX <= wD[25] ? wOFF[5:1] : wOFF[4:0];
                rD   <= wD[23:0];
                rC   <= wD[30:27];
                rMUL <= wD[26];
                rPRI <= wD[24];
            end

            wire [4:0] wBIT  = 5'd23 - rIDX;
            wire [1:0] wTWO  = {rD[{wBIT[4:1], 1'b1}], rD[{wBIT[4:1], 1'b0}]};
            wire [1:0] wPIXEL = !rHIT ? 2'd0 :
                                rMUL ? wTWO : {rD[wBIT], 1'b0};

            reg [1:0] rPIXEL;
            reg [3:0] rCOL3;
            reg       rPRI3;

            always @(posedge iCLK)
            begin
                rPIXEL <= wPIXEL;
                rCOL3  <= rC;
                rPRI3  <= rPRI;
            end

            assign wSPIX[2*g +: 2] = rPIXEL;
            assign wSCOL[4*g +: 4] = rCOL3;
            assign wSPRIO[g]       = rPRI3;
        end
    endgenerate

    // vince lo sprite col numero piu' basso
    reg [7:0] wOPAQUE;
    reg       wSANY, wSBEHIND;
    reg [3:0] wSINK;
    integer   k;

    always @*
    begin
        wSANY    = 1'b0;
        wSBEHIND = 1'b0;
        wSINK    = 4'd0;

        for (k = 7; k >= 0; k = k - 1)
        begin
            wOPAQUE[k] = wSPIX[2*k +: 2] != 2'd0;

            if (wOPAQUE[k])
            begin
                wSANY    = 1'b1;
                wSBEHIND = wSPRIO[k];
                wSINK    = wSPIX[2*k +: 2] == 2'd1 ? rSPMC0 :
                           wSPIX[2*k +: 2] == 2'd3 ? rSPMC1 :
                           wSCOL[4*k +: 4];
            end
        end
    end

    // disegno in primo piano (per priorita' e collisioni): in
    // multicolore le coppie 00 e 01 contano come sfondo
    wire wFG   = !rIDLE && (wMULTI ? wPAIR[1] : wDOT);
    wire wVIS  = rWIN2 && rDEN && !rMENU2;
    wire wSHOW = wVIS && wSANY && !(wSBEHIND && wFG);

    wire [3:0] wINDEX = (!rWIN2 || !rDEN) ? rBORDER2 :
                        wSHOW ? wSINK :
                        wMULTI ? wMC : (wDOT && !rIDLE) ? wINK : wPAPER;

    // collisioni: si raccolgono per una riga del C64 (due righe video)
    // e si passano alla CPU dopo l'ultimo punto
    reg [7:0] rHITSS, rHITSB, rACCSS, rACCSB;
    wire      wTWICE = (wOPAQUE & (wOPAQUE - 8'd1)) != 8'd0;

    initial oCOLL = 1'b0;

    always @(posedge iCLK)
    begin
        rHITSS <= (wVIS && wTWICE) ? wOPAQUE : 8'd0;
        rHITSB <= (wVIS && wFG) ? wOPAQUE : 8'd0;

        if (iRESET)
        begin
            rACCSS <= 8'd0;
            rACCSB <= 8'd0;
        end
        else if (rX == 10'd760 && rY[0])
        begin
            if ((rACCSS | rACCSB) != 8'd0)
            begin
                oCOLL_SS <= rACCSS;
                oCOLL_SB <= rACCSB;
                oCOLL    <= ~oCOLL;
            end

            rACCSS <= 8'd0;
            rACCSB <= 8'd0;
        end
        else
        begin
            rACCSS <= rACCSS | rHITSS;
            rACCSB <= rACCSB | rHITSB;
        end
    end

    // palette del C64 (valori di Pepto)
    reg [23:0] rRGB;

    always @*
    begin
        case (wINDEX)
            4'd0:  rRGB = 24'h000000;
            4'd1:  rRGB = 24'hFFFFFF;
            4'd2:  rRGB = 24'h68372B;
            4'd3:  rRGB = 24'h70A4B2;
            4'd4:  rRGB = 24'h6F3D86;
            4'd5:  rRGB = 24'h588D43;
            4'd6:  rRGB = 24'h352879;
            4'd7:  rRGB = 24'hB8C76F;
            4'd8:  rRGB = 24'h6F4F25;
            4'd9:  rRGB = 24'h433900;
            4'd10: rRGB = 24'h9A6759;
            4'd11: rRGB = 24'h444444;
            4'd12: rRGB = 24'h6C6C6C;
            4'd13: rRGB = 24'h9AD284;
            4'd14: rRGB = 24'h6C5EB5;
            default: rRGB = 24'h959595;
        endcase
    end

    always @(posedge iCLK)
    begin
        {oRED, oGREEN, oBLUE} <= rRGB;
        oDE    <= rDE2;
        oHSYNC <= rHS2;
        oVSYNC <= rVS2;
    end

endmodule
