/*
 * Immagine di prova 720x576 a 50 Hz (CEA 576p, sincronismi negativi)
 * Bordo e schermo come il C64 (320x200 raddoppiati), 16 colori,
 * cornice bianca sul margine estremo e un quadratino in movimento.
 */
module VIDEO_TEST
(
    input            iCLK,     // 27 MHz
    input            iRESET,
    output reg [7:0] oRED,
    output reg [7:0] oGREEN,
    output reg [7:0] oBLUE,
    output reg       oHSYNC,
    output reg       oVSYNC,
    output reg       oDE
);

    reg [9:0] rX, rY;
    reg [9:0] rPOS_X, rPOS_Y;
    reg       rDIR_X, rDIR_Y;

    wire wLINE_END  = (rX == 10'd863);
    wire wFRAME_END = wLINE_END && (rY == 10'd624);

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rX     <= 10'd0;
            rY     <= 10'd0;
            rPOS_X <= 10'd40;
            rPOS_Y <= 10'd400;
            rDIR_X <= 1'b0;
            rDIR_Y <= 1'b0;
        end
        else
        begin
            rX <= wLINE_END ? 10'd0 : rX + 1'b1;

            if (wLINE_END)
                rY <= wFRAME_END ? 10'd0 : rY + 1'b1;

            // il quadratino rimbalza nella parte bassa dello schermo
            if (wFRAME_END)
            begin
                rPOS_X <= rDIR_X ? rPOS_X - 10'd4 : rPOS_X + 10'd4;
                rPOS_Y <= rDIR_Y ? rPOS_Y - 10'd2 : rPOS_Y + 10'd2;

                if (!rDIR_X && rPOS_X >= 10'd660) rDIR_X <= 1'b1;
                if ( rDIR_X && rPOS_X <= 10'd44)  rDIR_X <= 1'b0;
                if (!rDIR_Y && rPOS_Y >= 10'd468) rDIR_Y <= 1'b1;
                if ( rDIR_Y && rPOS_Y <= 10'd380) rDIR_Y <= 1'b0;
            end
        end
    end

    wire wFRAME  = rX < 10'd2 || rX >= 10'd718 || rY < 10'd2 || rY >= 10'd574;
    wire wSCREEN = rX >= 10'd40 && rX < 10'd680 && rY >= 10'd88 && rY < 10'd488;
    wire wBARS   = wSCREEN && rY >= 10'd200 && rY < 10'd360;
    wire wSPRITE = rX >= rPOS_X && rX < rPOS_X + 10'd16 &&
                   rY >= rPOS_Y && rY < rPOS_Y + 10'd16;

    wire [9:0] wBAR_X = rX - 10'd40;

    // indice della barra: (x - 40) / 40
    reg [3:0] rBAR;
    integer i;

    always @*
    begin
        rBAR = 4'd0;
        for (i = 1; i < 16; i = i + 1)
            if (wBAR_X >= i * 40)
                rBAR = i[3:0];
    end

    wire [3:0] wCOLOR = wSPRITE ? 4'd1 :
                        wBARS   ? rBAR :
                        wSCREEN ? 4'd6 :
                        wFRAME  ? 4'd1 : 4'd14;

    // palette del C64 (valori di Pepto)
    reg [23:0] rRGB;

    always @*
    begin
        case (wCOLOR)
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
        oDE    <= !iRESET && rX < 10'd720 && rY < 10'd576;
        oHSYNC <= !(rX >= 10'd732 && rX < 10'd796);
        oVSYNC <= !(rY >= 10'd581 && rY < 10'd586);

        {oRED, oGREEN, oBLUE} <= rRGB;
    end

endmodule
