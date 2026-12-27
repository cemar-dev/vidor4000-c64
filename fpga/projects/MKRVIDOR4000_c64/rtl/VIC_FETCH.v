/*
 * Lettura video dalla RAM del C64, clock a 80 MHz.
 * Per ogni riga di testo il video chiede i dati con una riga di
 * anticipo: qui si leggono dalla SDRAM i 40 codici dello schermo e,
 * se i caratteri stanno in RAM, anche i 40 byte del loro disegno.
 * Se invece sono quelli della ROM li pesca il video dalla sua copia.
 * In modo bitmap i 40 byte del disegno vengono dalla bitmap, e i
 * codici dello schermo diventano i colori.
 * Poi, per ogni sprite che passa sulla riga, si leggono il puntatore
 * (in coda allo schermo, da +$3F8) e i 3 byte del disegno.
 */
module VIC_FETCH
(
    input             iCLK,
    input             iRESET,

    // richiesta dal video: cambia a ogni riga del C64 (0-199)
    input             iLINE_REQ,
    input      [7:0]  iLINE,

    // registri del C64 (cambiano di rado)
    input      [7:0]  iD011,
    input      [7:0]  iD016,
    input      [7:0]  iD018,
    input      [1:0]  iBANK,        // 0 = $0000 ... 3 = $C000

    // sprite: 8 posizioni X da 9 bit, 8 Y, poi un bit per sprite
    input      [71:0] iSPR_X,
    input      [63:0] iSPR_Y,
    input      [7:0]  iSPR_EN,
    input      [7:0]  iSPR_YEXP,
    input      [7:0]  iSPR_XEXP,
    input      [7:0]  iSPR_MC,
    input      [7:0]  iSPR_PRIO,
    input      [31:0] iSPR_COL,

    // RAM, attraverso C64_RAM
    output reg        oREQ,
    output reg [15:0] oADDR,
    input             iDONE,
    input      [7:0]  iDATA,

    // buffer di riga nel video: {banco, colonna} = {codice, disegno}
    output reg        oLB_WE,
    output reg [6:0]  oLB_ADDR,
    output reg [15:0] oLB_DATA,

    // modo di ciascuno dei due buffer:
    // {bitmap, scorrimento X (3), 40 colonne, 25 righe, riga vuota,
    //  riga di testo (5), riga del carattere (3), schermo acceso,
    //  sfondo esteso, multicolore, ROM, meta' della ROM}
    output reg [19:0] oMODE0,
    output reg [19:0] oMODE1,

    // sprite delle due righe: {banco, numero} =
    // {X, colore, multicolore, largo, dietro, 24 punti}
    output reg        oSP_WE,
    output reg [3:0]  oSP_ADDR,
    output reg [39:0] oSP_DATA,
    output reg [7:0]  oSP_ACT0,     // sprite presenti sulla riga
    output reg [7:0]  oSP_ACT1
);

    localparam [2:0] S_IDLE = 3'd0, S_NEXT = 3'd1,
                     S_CODE = 3'd2, S_GLYPH = 3'd3,
                     S_SPR = 3'd4, S_PTR = 3'd5, S_DATA = 3'd6;

    reg [2:0] rSTATE;

    reg [71:0] rSXA, rSX;
    reg [63:0] rSYA, rSY;
    reg [7:0]  rENA, rEN, rYEA, rYE, rXEA, rXE, rMCA, rMC, rPRA, rPR;
    reg [31:0] rSCA, rSC;
    reg [3:0]  rN;                  // sprite in esame
    reg [1:0]  rBYTE;
    reg [7:0]  rPTR;
    reg [15:0] rDOTS;

    // riga dello sprite: la sua prima riga compare a Y+1
    wire [9:0] wDY = {2'b00, rLINE} + 10'd50 -
                     {2'b00, rSY[8*rN[2:0] +: 8]};
    wire       wHIT = rEN[rN[2:0]] && wDEN &&
                      wDY < (rYE[rN[2:0]] ? 10'd42 : 10'd21);
    wire [4:0] wSROW = rYE[rN[2:0]] ? wDY[5:1] : wDY[4:0];
    wire [5:0] wOFFSET = {wSROW, 1'b0} + {1'b0, wSROW};     // riga*3
    reg [2:0] rSYNC;
    reg [7:0] rD011A, rD011, rD016A, rD016, rD018A, rD018;
    reg [1:0] rBANKA, rBANK;
    reg [7:0] rLINE;
    reg [5:0] rCOL;
    reg [7:0] rCODE;

    wire       wNEW = rSYNC[2] != rSYNC[1];
    wire       wDEN = rD011[4];
    wire       wECM = rD011[6];
    wire       wBMM = rD011[5];

    // Come nel VIC-II, le righe di testo si contano: una nuova riga
    // parte quando i tre bit bassi del raster (51 + riga della
    // finestra) sono uguali allo scorrimento verticale. Calcolare la
    // riga dalla posizione sullo schermo non basta: molti giochi
    // cambiano lo scorrimento a meta' quadro, sotto il punteggio.
    reg [4:0] rROW;                 // riga di testo
    reg [2:0] rRC;                  // riga dentro il carattere
    reg       rACT;                 // 0 = fra una riga e l'altra

    wire [2:0] wYS = rD011A[2:0];
    wire       wFIRST = iLINE == 8'd0;
    wire       wDONE = rACT && rRC == 3'd7;     // riga precedente finita
    wire       wBAD = iLINE <= 8'd196 && iLINE[2:0] + 3'd3 == wYS;

    wire       wBLANK = !rACT || rROW >= 5'd25;

    // nei banchi 0 e 2 a $1000-$1FFF il VIC vede la ROM caratteri
    wire       wROM = !wBMM && !rBANK[0] && rD018[3:2] == 2'b01;

    wire [9:0] wCELL = {rROW, 5'd0} + {2'd0, rROW, 3'd0} +
                       {4'd0, rCOL};                       // riga*40
    wire [7:0] wCHAR = wECM ? {2'b00, iDATA[5:0]} : iDATA;

    always @(posedge iCLK)
    begin
        rSYNC  <= {rSYNC[1:0], iLINE_REQ};
        rD011A <= iD011;
        rD016A <= iD016;
        rD018A <= iD018;
        rBANKA <= iBANK;
        oLB_WE <= 1'b0;
        oSP_WE <= 1'b0;
        rSXA <= iSPR_X;
        rSYA <= iSPR_Y;
        rENA <= iSPR_EN;
        rYEA <= iSPR_YEXP;
        rXEA <= iSPR_XEXP;
        rMCA <= iSPR_MC;
        rPRA <= iSPR_PRIO;
        rSCA <= iSPR_COL;

        if (iRESET)
        begin
            rSTATE <= S_IDLE;
            oREQ   <= 1'b0;
            oMODE0 <= 20'd0;
            oMODE1 <= 20'd0;
            rROW   <= 5'd0;
            rRC    <= 3'd0;
            rACT   <= 1'b0;
            oSP_ACT0 <= 8'd0;
            oSP_ACT1 <= 8'd0;
        end
        else
            case (rSTATE)
                S_IDLE:
                    if (wNEW)
                    begin
                        rLINE  <= iLINE;
                        rD011  <= rD011A;
                        rD016  <= rD016A;
                        rD018  <= rD018A;
                        rBANK  <= rBANKA;
                        rSX    <= rSXA;
                        rSY    <= rSYA;
                        rEN    <= rENA;
                        rYE    <= rYEA;
                        rXE    <= rXEA;
                        rMC    <= rMCA;
                        rPR    <= rPRA;
                        rSC    <= rSCA;
                        rCOL   <= 6'd0;
                        rN     <= 4'd0;
                        rSTATE <= S_NEXT;

                        if (wFIRST)
                        begin
                            // con scorrimento 0-3 la prima riga e'
                            // partita nei raster sopra la finestra
                            rROW <= 5'd0;
                            rACT <= wYS <= 3'd3;
                            rRC  <= wYS <= 3'd3 ? 3'd3 - wYS : 3'd0;
                        end
                        else
                        begin
                            if (wDONE)
                                rROW <= rROW + 1'b1;

                            if (wBAD)
                            begin
                                rACT <= 1'b1;
                                rRC  <= 3'd0;
                            end
                            else if (wDONE)
                                rACT <= 1'b0;
                            else if (rACT)
                                rRC <= rRC + 1'b1;
                        end

                        if (iLINE[0])
                            oSP_ACT1 <= 8'd0;
                        else
                            oSP_ACT0 <= 8'd0;
                    end

                S_NEXT:
                begin
                    if (rCOL == 6'd0)
                    begin
                        if (rLINE[0])
                            oMODE1 <= {wBMM, rD016[2:0], rD016[3], rD011[3],
                                       wBLANK, rROW, rRC, wDEN, wECM,
                                       rD016[4], wROM, rD018[1]};
                        else
                            oMODE0 <= {wBMM, rD016[2:0], rD016[3], rD011[3],
                                       wBLANK, rROW, rRC, wDEN, wECM,
                                       rD016[4], wROM, rD018[1]};
                    end

                    if (rCOL == 6'd40 || !wDEN || wBLANK)
                        rSTATE <= S_SPR;
                    else
                    begin
                        oADDR  <= {rBANK, rD018[7:4], wCELL};
                        oREQ   <= 1'b1;
                        rSTATE <= S_CODE;
                    end
                end

                S_CODE:
                    if (iDONE)
                    begin
                        rCODE <= iDATA;

                        if (wROM)
                        begin
                            oREQ     <= 1'b0;
                            oLB_WE   <= 1'b1;
                            oLB_ADDR <= {rLINE[0], rCOL};
                            oLB_DATA <= {iDATA, 8'h00};
                            rCOL     <= rCOL + 1'b1;
                            rSTATE   <= S_NEXT;
                        end
                        else
                        begin
                            oADDR  <= wBMM ? {rBANK, rD018[3], wCELL, rRC}
                                          : {rBANK, rD018[3:1], wCHAR,
                                             rRC};
                            rSTATE <= S_GLYPH;
                        end
                    end

                S_GLYPH:
                    if (iDONE)
                    begin
                        oREQ     <= 1'b0;
                        oLB_WE   <= 1'b1;
                        oLB_ADDR <= {rLINE[0], rCOL};
                        oLB_DATA <= {rCODE, iDATA};
                        rCOL     <= rCOL + 1'b1;
                        rSTATE   <= S_NEXT;
                    end

                S_SPR:
                    if (rN == 4'd8)
                        rSTATE <= S_IDLE;
                    else if (wHIT)
                    begin
                        oADDR  <= {rBANK, rD018[7:4], 7'h7F, rN[2:0]};
                        oREQ   <= 1'b1;
                        rSTATE <= S_PTR;
                    end
                    else
                        rN <= rN + 1'b1;

                S_PTR:
                    if (iDONE)
                    begin
                        rPTR   <= iDATA;
                        rBYTE  <= 2'd0;
                        oADDR  <= {rBANK, iDATA, wOFFSET};
                        rSTATE <= S_DATA;
                    end

                S_DATA:
                    if (iDONE)
                    begin
                        rDOTS <= {rDOTS[7:0], iDATA};

                        if (rBYTE == 2'd2)
                        begin
                            oREQ     <= 1'b0;
                            oSP_WE   <= 1'b1;
                            oSP_ADDR <= {rLINE[0], rN[2:0]};
                            oSP_DATA <= {rSX[9*rN[2:0] +: 9],
                                         rSC[4*rN[2:0] +: 4],
                                         rMC[rN[2:0]], rXE[rN[2:0]],
                                         rPR[rN[2:0]], rDOTS, iDATA};

                            if (rLINE[0])
                                oSP_ACT1[rN[2:0]] <= 1'b1;
                            else
                                oSP_ACT0[rN[2:0]] <= 1'b1;

                            rN     <= rN + 1'b1;
                            rSTATE <= S_SPR;
                        end
                        else
                        begin
                            rBYTE <= rBYTE + 1'b1;
                            oADDR <= {rBANK, rPTR, wOFFSET + rBYTE + 6'd1};
                        end
                    end

                default: rSTATE <= S_IDLE;
            endcase
    end

endmodule
