/*
 * Codifica TMDS 8b/10b (specifica DVI 1.0)
 */
module TMDS_ENCODER
(
    input            iCLK,
    input            iRESET,
    input      [7:0] iDATA,
    input      [1:0] iCTRL,   // {VSYNC, HSYNC}, solo fuori dall'area visibile
    input            iDE,
    output reg [9:0] oTMDS
);

    function [3:0] ones(input [7:0] v);
        integer i;
        begin
            ones = 4'd0;
            for (i = 0; i < 8; i = i + 1)
                ones = ones + v[i];
        end
    endfunction

    // Primo stadio: riduce le transizioni
    wire [3:0] wN1   = ones(iDATA);
    wire       wXNOR = (wN1 > 4'd4) || (wN1 == 4'd4 && !iDATA[0]);

    wire [8:0] wQM;
    assign wQM[0] = iDATA[0];

    genvar g;
    generate
        for (g = 1; g < 8; g = g + 1)
        begin : stadio
            assign wQM[g] = wQM[g-1] ^ iDATA[g] ^ wXNOR;
        end
    endgenerate

    assign wQM[8] = ~wXNOR;

    // Secondo stadio: bilancia la componente continua
    reg  signed [4:0] rDISP;
    wire        [3:0] wQ1   = ones(wQM[7:0]);
    wire signed [4:0] wDIFF = $signed({wQ1, 1'b0}) - 5'sd8;   // uni - zeri

    wire wZERO   = (rDISP == 5'sd0) || (wDIFF == 5'sd0);
    wire wINVERT = wZERO ? ~wQM[8] : (rDISP[4] == wDIFF[4]);

    wire signed [4:0] wSTEP =
        wINVERT ? (wQM[8] ? 5'sd2 : 5'sd0) - wDIFF
                : wDIFF - (wQM[8] ? 5'sd0 : 5'sd2);

    always @(posedge iCLK)
    begin
        if (iRESET || !iDE)
        begin
            rDISP <= 5'sd0;

            case (iCTRL)
                2'b00:   oTMDS <= 10'b1101010100;
                2'b01:   oTMDS <= 10'b0010101011;
                2'b10:   oTMDS <= 10'b0101010100;
                default: oTMDS <= 10'b1010101011;
            endcase
        end
        else
        begin
            oTMDS <= {wINVERT, wQM[8], wINVERT ? ~wQM[7:0] : wQM[7:0]};
            rDISP <= rDISP + wSTEP;
        end
    end

endmodule
