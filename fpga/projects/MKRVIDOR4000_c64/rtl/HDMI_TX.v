/*
 * Trasmettitore DVI/HDMI (solo video): tre canali TMDS piu' il clock,
 * serializzati a doppio fronte con il clock a 5 x pixel.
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
    output [2:0] oTMDS,
    output       oTMDS_CLK
);

    wire [9:0] wBLUE, wGREEN, wRED;

    TMDS_ENCODER enc_blue  (.iCLK(iCLK_PIXEL), .iRESET(iRESET), .iDATA(iBLUE),
                            .iCTRL({iVSYNC, iHSYNC}), .iDE(iDE), .oTMDS(wBLUE));
    TMDS_ENCODER enc_green (.iCLK(iCLK_PIXEL), .iRESET(iRESET), .iDATA(iGREEN),
                            .iCTRL(2'b00), .iDE(iDE), .oTMDS(wGREEN));
    TMDS_ENCODER enc_red   (.iCLK(iCLK_PIXEL), .iRESET(iRESET), .iDATA(iRED),
                            .iCTRL(2'b00), .iDE(iDE), .oTMDS(wRED));

    // 10 bit per pixel = 5 cicli da 2 bit, bit 0 per primo
    reg [2:0] rPHASE = 3'd0;
    reg       rLOAD  = 1'b0;
    reg [9:0] rSH0, rSH1, rSH2, rSHC;

    always @(posedge iCLK_BIT)
    begin
        rPHASE <= (rPHASE == 3'd4) ? 3'd0 : rPHASE + 1'b1;
        rLOAD  <= (rPHASE == 3'd4);

        rSH0 <= rLOAD ? wBLUE          : {2'b00, rSH0[9:2]};
        rSH1 <= rLOAD ? wGREEN         : {2'b00, rSH1[9:2]};
        rSH2 <= rLOAD ? wRED           : {2'b00, rSH2[9:2]};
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
