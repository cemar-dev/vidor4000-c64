/*
 * Invia su seriale (8N1) l'esito di ogni passata:
 * E=errori B=bit errati A=indirizzo W=scritto R=letto
 * S=rilettura F=errori della prima passata (esadecimale)
 */

module SDRAM_REPORT
#(
    parameter CLKS_PER_BIT = 694   // 80 MHz / 115200
)
(
    input             iCLK,
    input             iRESET,
    input             iTOGGLE,     // cambia a fine passata
    input      [31:0] iERRORS,
    input      [15:0] iBAD_BITS,
    input      [21:0] iERR_ADDR,
    input      [15:0] iERR_EXP,
    input      [15:0] iERR_GOT,
    input      [15:0] iERR_AGAIN,
    input      [31:0] iFIRST_ERRORS,
    input             iHOLD,       // 1 = seriale occupata (altro clock)
    output reg        oTX,
    output            oBUSY
);

    localparam [5:0] LAST = 6'd59;

    reg        rTOGGLE;
    reg        rBUSY;
    reg [1:0]  rHOLD;

    assign oBUSY = rBUSY;

    always @(posedge iCLK)
        rHOLD <= {rHOLD[0], iHOLD};
    reg [5:0]  rINDEX;
    reg [3:0]  rBIT;
    reg [9:0]  rCOUNT;

    function [7:0] hex(input [3:0] n);
        hex = (n < 4'd10) ? (8'h30 + n) : (8'h37 + n);
    endfunction

    reg [15:0] rGOT;
    reg [7:0]  rCHAR;

    reg [31:0] rE;
    reg [15:0] rB;
    reg [23:0] rA;
    reg [15:0] rW;
    reg [15:0] rS;
    reg [31:0] rF;

    always @*
    begin
        case (rINDEX)
            6'd0:  rCHAR = "E";
            6'd1:  rCHAR = "=";
            6'd2:  rCHAR = hex(rE[31:28]);
            6'd3:  rCHAR = hex(rE[27:24]);
            6'd4:  rCHAR = hex(rE[23:20]);
            6'd5:  rCHAR = hex(rE[19:16]);
            6'd6:  rCHAR = hex(rE[15:12]);
            6'd7:  rCHAR = hex(rE[11:8]);
            6'd8:  rCHAR = hex(rE[7:4]);
            6'd9:  rCHAR = hex(rE[3:0]);
            6'd10: rCHAR = " ";
            6'd11: rCHAR = "B";
            6'd12: rCHAR = "=";
            6'd13: rCHAR = hex(rB[15:12]);
            6'd14: rCHAR = hex(rB[11:8]);
            6'd15: rCHAR = hex(rB[7:4]);
            6'd16: rCHAR = hex(rB[3:0]);
            6'd17: rCHAR = " ";
            6'd18: rCHAR = "A";
            6'd19: rCHAR = "=";
            6'd20: rCHAR = hex(rA[23:20]);
            6'd21: rCHAR = hex(rA[19:16]);
            6'd22: rCHAR = hex(rA[15:12]);
            6'd23: rCHAR = hex(rA[11:8]);
            6'd24: rCHAR = hex(rA[7:4]);
            6'd25: rCHAR = hex(rA[3:0]);
            6'd26: rCHAR = " ";
            6'd27: rCHAR = "W";
            6'd28: rCHAR = "=";
            6'd29: rCHAR = hex(rW[15:12]);
            6'd30: rCHAR = hex(rW[11:8]);
            6'd31: rCHAR = hex(rW[7:4]);
            6'd32: rCHAR = hex(rW[3:0]);
            6'd33: rCHAR = " ";
            6'd34: rCHAR = "R";
            6'd35: rCHAR = "=";
            6'd36: rCHAR = hex(rGOT[15:12]);
            6'd37: rCHAR = hex(rGOT[11:8]);
            6'd38: rCHAR = hex(rGOT[7:4]);
            6'd39: rCHAR = hex(rGOT[3:0]);
            6'd40: rCHAR = " ";
            6'd41: rCHAR = "S";
            6'd42: rCHAR = "=";
            6'd43: rCHAR = hex(rS[15:12]);
            6'd44: rCHAR = hex(rS[11:8]);
            6'd45: rCHAR = hex(rS[7:4]);
            6'd46: rCHAR = hex(rS[3:0]);
            6'd47: rCHAR = " ";
            6'd48: rCHAR = "F";
            6'd49: rCHAR = "=";
            6'd50: rCHAR = hex(rF[31:28]);
            6'd51: rCHAR = hex(rF[27:24]);
            6'd52: rCHAR = hex(rF[23:20]);
            6'd53: rCHAR = hex(rF[19:16]);
            6'd54: rCHAR = hex(rF[15:12]);
            6'd55: rCHAR = hex(rF[11:8]);
            6'd56: rCHAR = hex(rF[7:4]);
            6'd57: rCHAR = hex(rF[3:0]);
            6'd58: rCHAR = 8'h0D;
            default: rCHAR = 8'h0A;
        endcase
    end

    // start, 8 dati, stop
    wire [9:0] wFRAME = {1'b1, rCHAR, 1'b0};

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rTOGGLE <= 1'b0;
            rBUSY   <= 1'b0;
            oTX     <= 1'b1;
        end
        else if (!rBUSY)
        begin
            oTX <= 1'b1;

            if (iTOGGLE != rTOGGLE && !rHOLD[1])
            begin
                rTOGGLE <= iTOGGLE;
                rBUSY   <= 1'b1;
                rINDEX  <= 6'd0;
                rBIT    <= 4'd0;
                rCOUNT  <= 10'd0;
                rE      <= iERRORS;
                rB      <= iBAD_BITS;
                rA      <= {2'b00, iERR_ADDR};
                rW      <= iERR_EXP;
                rGOT    <= iERR_GOT;
                rS      <= iERR_AGAIN;
                rF      <= iFIRST_ERRORS;
            end
        end
        else
        begin
            oTX <= wFRAME[rBIT];

            if (rCOUNT != CLKS_PER_BIT - 1)
                rCOUNT <= rCOUNT + 1'b1;
            else
            begin
                rCOUNT <= 10'd0;

                if (rBIT != 4'd9)
                    rBIT <= rBIT + 1'b1;
                else
                begin
                    rBIT <= 4'd0;

                    if (rINDEX == LAST)
                        rBUSY <= 1'b0;
                    else
                        rINDEX <= rINDEX + 1'b1;
                end
            end
        end
    end

endmodule
