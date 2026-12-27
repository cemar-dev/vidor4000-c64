/*
 * Trasmettitore HDMI: video 720x576 a 50 Hz (pixel clock 27 MHz) e audio
 * a 48 kHz. Tre canali TMDS piu' il clock, serializzati a doppio fronte
 * con il clock a 5 x pixel.
 *
 * L'audio viaggia nei "data island", durante i sincronismi: a ogni riga
 * due pacchetti (i campioni, piu' uno fra temporizzazione audio,
 * InfoFrame o vuoto). Il video esce in ritardo di 10 pixel, per avere il
 * tempo di annunciarlo con preambolo e banda di guardia.
 *
 * I campioni arrivano dal SID, che lavora su un altro clock: a ogni
 * cambio di iAUDIO_TOGGLE il valore e' stabile e si puo' copiare.
 */
module HDMI_TX
(
    input        iCLK_PIXEL,
    input        iCLK_BIT,
    input        iRESET,
    input  [7:0] iRED,
    input  [7:0] iGREEN,
    input  [7:0] iBLUE,
    input        iHSYNC,
    input        iVSYNC,
    input        iDE,
    input [15:0] iAUDIO,          // campione con segno
    input        iAUDIO_TOGGLE,   // cambia a ogni nuovo campione
    output [2:0] oTMDS,
    output       oTMDS_CLK
);

    // 4 bit -> 10 bit, usato dentro i data island
    function [9:0] terc4(input [3:0] d);
        case (d)
            4'h0: terc4 = 10'b1010011100;  4'h1: terc4 = 10'b1001100011;
            4'h2: terc4 = 10'b1011100100;  4'h3: terc4 = 10'b1011100010;
            4'h4: terc4 = 10'b0101110001;  4'h5: terc4 = 10'b0100011110;
            4'h6: terc4 = 10'b0110001110;  4'h7: terc4 = 10'b0100111100;
            4'h8: terc4 = 10'b1011001100;  4'h9: terc4 = 10'b0100111001;
            4'hA: terc4 = 10'b0110011100;  4'hB: terc4 = 10'b1011000110;
            4'hC: terc4 = 10'b1010001110;  4'hD: terc4 = 10'b1001110001;
            4'hE: terc4 = 10'b0101100011;  default: terc4 = 10'b1011000011;
        endcase
    endfunction

    // un passo del codice di correzione dei pacchetti (BCH)
    function [7:0] ecc_step(input [7:0] e, input b);
        ecc_step = (e >> 1) ^ ((e[0] ^ b) ? 8'h83 : 8'h00);
    endfunction

    // ------------------------------------------------------------
    // Ritardo del video di 10 pixel: {de, vsync, hsync, r, g, b}
    // ------------------------------------------------------------
    reg [26:0] rPIPE [0:9];
    integer    k;

    always @(posedge iCLK_PIXEL)
    begin
        rPIPE[0] <= {iDE, iVSYNC, iHSYNC, iRED, iGREEN, iBLUE};

        for (k = 1; k < 10; k = k + 1)
            rPIPE[k] <= rPIPE[k-1];
    end

    wire       wDE = rPIPE[9][26];
    wire       wVS = rPIPE[9][25];
    wire       wHS = rPIPE[9][24];

    // 8 pixel di preambolo e 2 di guardia prima di ogni riga visibile
    reg  [3:0] rVCNT;
    wire       wRISE   = iDE && !rPIPE[0][26];
    wire       wV_PRE  = wRISE || rVCNT < 4'd8;
    wire       wV_GRD  = !wRISE && (rVCNT == 4'd8 || rVCNT == 4'd9);

    always @(posedge iCLK_PIXEL)
    begin
        if (iRESET)
            rVCNT <= 4'd15;
        else if (wRISE)
            rVCNT <= 4'd1;
        else if (rVCNT != 4'd15)
            rVCNT <= rVCNT + 1'b1;
    end

    // ------------------------------------------------------------
    // Data island: parte all'inizio del sincronismo di riga
    //   0-3 controllo, 4-11 preambolo, 12-13 guardia,
    //   14-45 primo pacchetto, 46-77 secondo, 78-79 guardia
    // ------------------------------------------------------------
    reg        rHS_PREV;
    reg  [6:0] rI;
    wire       wSTART = rHS_PREV && !wHS;

    wire wI_PRE  = rI >= 7'd4  && rI < 7'd12;
    wire wI_GRD  = rI == 7'd12 || rI == 7'd13 || rI == 7'd78 || rI == 7'd79;
    wire wI_PKT  = rI >= 7'd14 && rI < 7'd78;
    wire wLOAD0  = rI == 7'd13;
    wire wLOAD1  = rI == 7'd45;
    wire [4:0] wK = rI - 7'd14;             // pixel dentro il pacchetto

    always @(posedge iCLK_PIXEL)
    begin
        rHS_PREV <= wHS;

        if (iRESET)
            rI <= 7'd127;
        else if (wSTART)
            rI <= 7'd1;
        else if (rI != 7'd127)
            rI <= rI + 1'b1;
    end

    // ------------------------------------------------------------
    // Campioni a 48 kHz esatti dal clock a 27 MHz (uno ogni 562,5
    // pixel), presi dall'ultimo valore arrivato dal SID
    // ------------------------------------------------------------
    reg  [10:0] rACC;
    wire        wTICK = rACC >= 11'd1123;
    reg  [2:0]  rTGL;
    reg  [15:0] rAUDIO;

    always @(posedge iCLK_PIXEL)
    begin
        rTGL <= {rTGL[1:0], iAUDIO_TOGGLE};

        if (iRESET)
            rAUDIO <= 16'd0;
        else if (rTGL[2] != rTGL[1])
            rAUDIO <= iAUDIO;
    end

    reg  [2:0]  rN;                 // campioni in attesa di partire
    reg  [15:0] rS0, rS1, rS2, rS3;
    reg  [7:0]  rFRAME;             // blocco di "channel status": 0-191

    always @(posedge iCLK_PIXEL)
    begin
        if (iRESET)
        begin
            rACC   <= 11'd0;
            rN     <= 3'd0;
            {rS0, rS1, rS2, rS3} <= 64'd0;
        end
        else
        begin
            rACC <= wTICK ? rACC - 11'd1123 : rACC + 11'd2;

            if (wLOAD0)             // i campioni partono ora
            begin
                rN <= wTICK ? 3'd1 : 3'd0;

                if (wTICK)
                    rS0 <= rAUDIO;
            end
            else if (wTICK && rN != 3'd4)
            begin
                rN <= rN + 1'b1;

                case (rN)
                    3'd0:    rS0 <= rAUDIO;
                    3'd1:    rS1 <= rAUDIO;
                    3'd2:    rS2 <= rAUDIO;
                    default: rS3 <= rAUDIO;
                endcase
            end
        end
    end

    // pacchetto dei campioni: canale sinistro e destro uguali
    function [7:0] frame_of(input [7:0] f, input [1:0] n);
        reg [8:0] s;
        begin
            s = {1'b0, f} + n;
            frame_of = (s >= 9'd192) ? s - 9'd192 : s[7:0];
        end
    endfunction

    // bit di "channel status": uso domestico, copia libera, canale,
    // 48 kHz, campioni di 16 bit
    function status_bit(input [7:0] f, input right);
        status_bit = f == 8'd2 || f == (right ? 8'd21 : 8'd20) ||
                     f == 8'd25 || f == 8'd33;
    endfunction

    function [55:0] sample_sub(input [15:0] s, input [7:0] f);
        reg cl, cr;
        begin
            cl = status_bit(f, 1'b0);
            cr = status_bit(f, 1'b1);
            sample_sub = {(^s) ^ cr, cr, 2'b00, (^s) ^ cl, cl, 2'b00,
                          s, 8'h00, s, 8'h00};
        end
    endfunction

    wire [3:0] wPRESENT = {rN > 3'd3, rN > 3'd2, rN > 3'd1, rN > 3'd0};
    wire [7:0] wF0 = rFRAME;
    wire [7:0] wF1 = frame_of(rFRAME, 2'd1);
    wire [7:0] wF2 = frame_of(rFRAME, 2'd2);
    wire [7:0] wF3 = frame_of(rFRAME, 2'd3);
    wire [3:0] wBLOCK = wPRESENT & {wF3 == 8'd0, wF2 == 8'd0,
                                    wF1 == 8'd0, wF0 == 8'd0};
    wire [8:0] wF_NEXT = {1'b0, rFRAME} + rN;

    always @(posedge iCLK_PIXEL)
    begin
        if (iRESET)
            rFRAME <= 8'd0;
        else if (wLOAD0)
            rFRAME <= (wF_NEXT >= 9'd192) ? wF_NEXT - 9'd192 : wF_NEXT[7:0];
    end

    // ------------------------------------------------------------
    // Il secondo pacchetto della riga
    // ------------------------------------------------------------
    reg       rVS_LINE;
    reg [3:0] rFLINE;               // righe dall'inizio del quadro
    reg [4:0] rACR;

    always @(posedge iCLK_PIXEL)
    begin
        if (iRESET)
        begin
            rVS_LINE <= 1'b1;
            rFLINE   <= 4'd15;
            rACR     <= 5'd0;
        end
        else if (wSTART)
        begin
            rVS_LINE <= wVS;
            rACR     <= rACR + 1'b1;

            if (rVS_LINE && !wVS)
                rFLINE <= 4'd0;
            else if (rFLINE != 4'd15)
                rFLINE <= rFLINE + 1'b1;
        end
    end

    // N = 6144 e CTS = 27000: 27 MHz x 6144 / 27000 = 128 x 48 kHz
    localparam [55:0] ACR_SUB = 56'h00_18_00_78_69_00_00;

    reg [23:0] wNEW_HDR;
    reg [55:0] wNEW0, wNEW1, wNEW2, wNEW3;

    always @*
    begin
        wNEW_HDR = 24'd0;                   // pacchetto vuoto
        wNEW0    = 56'd0;
        wNEW1    = 56'd0;
        wNEW2    = 56'd0;
        wNEW3    = 56'd0;

        if (wLOAD0)
        begin
            if (rN != 3'd0)                 // campioni audio
            begin
                wNEW_HDR = {wBLOCK, 4'd0, 4'd0, wPRESENT, 8'h02};

                if (wPRESENT[0]) wNEW0 = sample_sub(rS0, wF0);
                if (wPRESENT[1]) wNEW1 = sample_sub(rS1, wF1);
                if (wPRESENT[2]) wNEW2 = sample_sub(rS2, wF2);
                if (wPRESENT[3]) wNEW3 = sample_sub(rS3, wF3);
            end
        end
        else if (rFLINE == 4'd1)            // InfoFrame audio: 2 canali
        begin
            wNEW_HDR = 24'h0A0184;
            wNEW0    = 56'h00_00_00_00_00_01_70;
        end
        else if (rFLINE == 4'd2)            // InfoFrame video: RGB pieno
        begin
            wNEW_HDR = 24'h0D0282;
            wNEW0    = 56'h00_00_00_08_00_00_67;
        end
        else if (rACR == 5'd0)              // temporizzazione audio
        begin
            wNEW_HDR = 24'h000001;
            wNEW0    = ACR_SUB;
            wNEW1    = ACR_SUB;
            wNEW2    = ACR_SUB;
            wNEW3    = ACR_SUB;
        end
    end

    // ------------------------------------------------------------
    // Pacchetto in uscita: un bit di intestazione e due bit per
    // ciascuna delle quattro parti a ogni pixel, poi i bit di controllo
    // ------------------------------------------------------------
    reg [23:0] rHDR;
    reg [55:0] rSUB0, rSUB1, rSUB2, rSUB3;
    reg [7:0]  rEH, rE0, rE1, rE2, rE3;

    wire       wHB = (wK < 5'd24) ? rHDR[0] : rEH[0];
    wire       wSUBDATA = wK < 5'd28;
    wire [1:0] wB0 = wSUBDATA ? rSUB0[1:0] : rE0[1:0];
    wire [1:0] wB1 = wSUBDATA ? rSUB1[1:0] : rE1[1:0];
    wire [1:0] wB2 = wSUBDATA ? rSUB2[1:0] : rE2[1:0];
    wire [1:0] wB3 = wSUBDATA ? rSUB3[1:0] : rE3[1:0];

    always @(posedge iCLK_PIXEL)
    begin
        if (wI_PKT)
        begin
            rHDR  <= rHDR >> 1;
            rEH   <= (wK < 5'd24) ? ecc_step(rEH, rHDR[0]) : rEH >> 1;
            rSUB0 <= rSUB0 >> 2;
            rSUB1 <= rSUB1 >> 2;
            rSUB2 <= rSUB2 >> 2;
            rSUB3 <= rSUB3 >> 2;
            rE0 <= wSUBDATA ? ecc_step(ecc_step(rE0, rSUB0[0]), rSUB0[1])
                            : rE0 >> 2;
            rE1 <= wSUBDATA ? ecc_step(ecc_step(rE1, rSUB1[0]), rSUB1[1])
                            : rE1 >> 2;
            rE2 <= wSUBDATA ? ecc_step(ecc_step(rE2, rSUB2[0]), rSUB2[1])
                            : rE2 >> 2;
            rE3 <= wSUBDATA ? ecc_step(ecc_step(rE3, rSUB3[0]), rSUB3[1])
                            : rE3 >> 2;
        end

        if (wLOAD0 || wLOAD1)
        begin
            rHDR  <= wNEW_HDR;
            rSUB0 <= wNEW0;
            rSUB1 <= wNEW1;
            rSUB2 <= wNEW2;
            rSUB3 <= wNEW3;
            {rEH, rE0, rE1, rE2, rE3} <= 40'd0;
        end
    end

    // ------------------------------------------------------------
    // Simboli
    // ------------------------------------------------------------
    wire [9:0] wBLUE, wGREEN, wRED;
    wire [1:0] wCTL1 = (wV_PRE || wI_PRE) ? 2'b01 : 2'b00;
    wire [1:0] wCTL2 = wI_PRE ? 2'b01 : 2'b00;

    TMDS_ENCODER enc_blue  (.iCLK(iCLK_PIXEL), .iRESET(iRESET),
                            .iDATA(rPIPE[9][7:0]), .iCTRL({wVS, wHS}),
                            .iDE(wDE), .oTMDS(wBLUE));
    TMDS_ENCODER enc_green (.iCLK(iCLK_PIXEL), .iRESET(iRESET),
                            .iDATA(rPIPE[9][15:8]), .iCTRL(wCTL1),
                            .iDE(wDE), .oTMDS(wGREEN));
    TMDS_ENCODER enc_red   (.iCLK(iCLK_PIXEL), .iRESET(iRESET),
                            .iDATA(rPIPE[9][23:16]), .iCTRL(wCTL2),
                            .iDE(wDE), .oTMDS(wRED));

    // simboli che non escono dai codificatori
    reg       rSPECIAL;
    reg [9:0] rSP0, rSP1, rSP2;

    always @(posedge iCLK_PIXEL)
    begin
        rSPECIAL <= !iRESET && (wV_GRD || wI_GRD || wI_PKT);

        if (wV_GRD)
        begin
            rSP0 <= 10'b1011001100;
            rSP1 <= 10'b0100110011;
            rSP2 <= 10'b1011001100;
        end
        else if (wI_GRD)
        begin
            rSP0 <= terc4({2'b11, wVS, wHS});
            rSP1 <= 10'b0100110011;
            rSP2 <= 10'b0100110011;
        end
        else
        begin
            // il bit 3 del canale 0 e' 0 solo sul primo pixel
            rSP0 <= terc4({rI != 7'd14, wHB, wVS, wHS});
            rSP1 <= terc4({wB3[0], wB2[0], wB1[0], wB0[0]});
            rSP2 <= terc4({wB3[1], wB2[1], wB1[1], wB0[1]});
        end
    end

    // un registro in piu' prima di passare al clock veloce
    reg [9:0] rOUT0, rOUT1, rOUT2;

    always @(posedge iCLK_PIXEL)
    begin
        rOUT0 <= rSPECIAL ? rSP0 : wBLUE;
        rOUT1 <= rSPECIAL ? rSP1 : wGREEN;
        rOUT2 <= rSPECIAL ? rSP2 : wRED;
    end

    // 10 bit per pixel = 5 cicli da 2 bit, bit 0 per primo
    reg [2:0] rPHASE_BIT = 3'd0;
    reg       rLOAD      = 1'b0;
    reg [9:0] rSH0, rSH1, rSH2, rSHC;

    always @(posedge iCLK_BIT)
    begin
        rPHASE_BIT <= (rPHASE_BIT == 3'd4) ? 3'd0 : rPHASE_BIT + 1'b1;
        rLOAD      <= (rPHASE_BIT == 3'd4);

        rSH0 <= rLOAD ? rOUT0          : {2'b00, rSH0[9:2]};
        rSH1 <= rLOAD ? rOUT1          : {2'b00, rSH1[9:2]};
        rSH2 <= rLOAD ? rOUT2          : {2'b00, rSH2[9:2]};
        rSHC <= rLOAD ? 10'b0000011111 : {2'b00, rSHC[9:2]};
    end

    altddio_out #(
        .width                  (4),
        .intended_device_family ("Cyclone 10 LP"),
        .lpm_type               ("altddio_out")
    ) ddio_inst (
        .outclock (iCLK_BIT),
        .datain_h ({rSHC[0], rSH2[0], rSH1[0], rSH0[0]}),
        .datain_l ({rSHC[1], rSH2[1], rSH1[1], rSH0[1]}),
        .dataout  ({oTMDS_CLK, oTMDS})
    );

endmodule
