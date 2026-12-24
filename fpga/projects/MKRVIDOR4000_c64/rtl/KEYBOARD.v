/*
 * Comandi dal SAM D21, sulla stessa seriale delle ROM.
 *
 * $A5, 8 byte di matrice (colonne PA0..PA7 del CIA1, bit = riga PB,
 *      1 = premuto), comandi, somma dei 9 byte.
 *      Comandi: bit 0 = RESTORE, bit 1 = reset del C64,
 *               bit 2 = CPU ferma (menu e caricamento programmi).
 * $A6, indirizzo (basso, alto), n, n byte: scrive nella RAM del C64.
 * $A7, indirizzo (basso, alto), n, n byte: scrive solo sul video
 *      (indirizzo 0-999 caratteri, +$800 colori).
 * $A8: ridisegna il video dalla memoria del C64.
 * $A9, joystick: bit 0-4 = su, giu', sinistra, destra, fuoco;
 *      bit 7 = porta 1 (altrimenti porta 2).
 */
module KEYBOARD
(
    input             iCLK,
    input             iRESET,
    input             iVALID,       // byte ricevuto fuori dalle ROM
    input      [7:0]  iBYTE,
    output reg [63:0] oMATRIX,
    output reg        oRESTORE,
    output reg        oC64_RESET,
    output reg        oPAUSE,

    output reg        oWR,          // un byte da scrivere
    output reg        oVIDEO,       // 1 = solo video, 0 = RAM
    output reg [15:0] oADDR,
    output reg [7:0]  oDATA,
    output reg        oREDRAW,
    output reg [4:0]  oJOY1,        // 1 = premuto
    output reg [4:0]  oJOY2
);

    localparam [2:0] S_CMD = 3'd0, S_KEYS = 3'd1, S_ALO = 3'd2,
                     S_AHI = 3'd3, S_LEN = 3'd4, S_DATA = 3'd5,
                     S_JOY = 3'd6;

    reg [2:0]  rSTATE;
    reg [3:0]  rCOUNT;
    reg [71:0] rKEYS;
    reg [7:0]  rSUM, rLEFT;
    reg [15:0] rNEXT;

    always @(posedge iCLK)
    begin
        oWR     <= 1'b0;
        oREDRAW <= 1'b0;

        if (iRESET)
        begin
            rSTATE     <= S_CMD;
            oMATRIX    <= 64'd0;
            oRESTORE   <= 1'b0;
            oC64_RESET <= 1'b0;
            oPAUSE     <= 1'b0;
            oJOY1      <= 5'd0;
            oJOY2      <= 5'd0;
        end
        else if (iVALID)
        begin
            case (rSTATE)
                S_CMD:
                begin
                    rCOUNT <= 4'd0;
                    rSUM   <= 8'd0;

                    if (iBYTE == 8'hA5)
                        rSTATE <= S_KEYS;
                    else if (iBYTE == 8'hA6 || iBYTE == 8'hA7)
                    begin
                        rSTATE <= S_ALO;
                        oVIDEO <= iBYTE[0];
                    end
                    else if (iBYTE == 8'hA8)
                        oREDRAW <= 1'b1;
                    else if (iBYTE == 8'hA9)
                        rSTATE <= S_JOY;
                end

                S_KEYS:
                    if (rCOUNT != 4'd9)
                    begin
                        rKEYS  <= {iBYTE, rKEYS[71:8]};
                        rSUM   <= rSUM + iBYTE;
                        rCOUNT <= rCOUNT + 1'b1;
                    end
                    else
                    begin
                        rSTATE <= S_CMD;

                        if (iBYTE == rSUM)
                        begin
                            oMATRIX    <= rKEYS[63:0];
                            oRESTORE   <= rKEYS[64];
                            oC64_RESET <= rKEYS[65];
                            oPAUSE     <= rKEYS[66];
                        end
                    end

                S_JOY:
                begin
                    oJOY1  <= iBYTE[7] ? iBYTE[4:0] : 5'd0;
                    oJOY2  <= iBYTE[7] ? 5'd0 : iBYTE[4:0];
                    rSTATE <= S_CMD;
                end

                S_ALO:
                begin
                    rNEXT[7:0] <= iBYTE;
                    rSTATE     <= S_AHI;
                end

                S_AHI:
                begin
                    rNEXT[15:8] <= iBYTE;
                    rSTATE      <= S_LEN;
                end

                S_LEN:
                begin
                    rLEFT  <= iBYTE;
                    rSTATE <= (iBYTE == 8'd0) ? S_CMD : S_DATA;
                end

                S_DATA:
                begin
                    oWR   <= 1'b1;
                    oADDR <= rNEXT;
                    oDATA <= iBYTE;
                    rNEXT <= rNEXT + 1'b1;
                    rLEFT <= rLEFT - 1'b1;

                    if (rLEFT == 8'd1)
                        rSTATE <= S_CMD;
                end

                default:
                    rSTATE <= S_CMD;
            endcase
        end
    end

endmodule
