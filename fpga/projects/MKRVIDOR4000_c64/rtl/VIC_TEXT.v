/*
 * VIC-II, prima versione: modo testo 40x25 su 720x576 a 50 Hz.
 * Ogni punto del C64 occupa 2x2 pixel. Tiene una copia della RAM video
 * ($0400), della RAM colore ($D800) e della ROM caratteri.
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

    // finestra di testo 640x400
    wire       wWINDOW = rX >= 10'd40 && rX < 10'd680 &&
                         rY >= 10'd88 && rY < 10'd488;
    wire [9:0] wPX = rX - 10'd40;
    wire [9:0] wPY = rY - 10'd88;
    wire [5:0] wCOL = wPX[9:4];
    wire [4:0] wROW = wPY[8:4];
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

    // stadio 2: copia del codice. Senza questo registro Quartus usa
    // rCODE come indirizzo della ROM caratteri e la RAM dello schermo,
    // rimasta a lettura asincrona, finisce nei registri
    reg [7:0] rCODEB;
    reg [3:0] rFGB;
    reg       rWINB, rDEB, rHSB, rVSB;
    reg [2:0] rBITXB, rLINEB;

    // stadio 3: riga del carattere
    reg [7:0] rBITS;
    reg [3:0] rFG2;
    reg       rWIN2, rDE2, rHS2, rVS2;
    reg [2:0] rBITX2;

    // colori scritti dalla CPU, risincronizzati
    reg [3:0] rBORDER1, rBORDER2, rBACK1, rBACK2;
    reg       rCHARSET1, rCHARSET2;

    always @(posedge iCLK)
    begin
        rCODE  <= rSCREEN[wCELL];
        rFG    <= rCOLOR[wCELL];
        rWIN1  <= wWINDOW;
        rDE1   <= !iRESET && rX < 10'd720 && rY < 10'd576;
        rHS1   <= !(rX >= 10'd732 && rX < 10'd796);
        rVS1   <= !(rY >= 10'd581 && rY < 10'd586);
        rBITX1 <= wPX[3:1];
        rLINE1 <= wPY[3:1];

        rCODEB <= rCODE;
        rFGB   <= rFG;
        rWINB  <= rWIN1;
        rDEB   <= rDE1;
        rHSB   <= rHS1;
        rVSB   <= rVS1;
        rBITXB <= rBITX1;
        rLINEB <= rLINE1;

        rBITS  <= rFONT[{rCHARSET2, rCODEB, rLINEB}];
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
        rCHARSET1 <= iCHARSET;
        rCHARSET2 <= rCHARSET1;
    end

    wire       wDOT = rBITS[3'd7 - rBITX2];
    wire [3:0] wINDEX = !rWIN2 ? rBORDER2 : wDOT ? rFG2 : rBACK2;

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
