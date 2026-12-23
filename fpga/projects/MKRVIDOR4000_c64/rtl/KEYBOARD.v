/*
 * Tastiera e tasti speciali dal SAM D21, sulla stessa seriale delle ROM.
 * Messaggio di 11 byte: $A5, 8 byte di matrice (colonne PA0..PA7 del
 * CIA1, bit = riga PB, 1 = premuto), comandi, somma dei 9 byte.
 * Comandi: bit 0 = RESTORE, bit 1 = reset del C64.
 */
module KEYBOARD
(
    input             iCLK,
    input             iRESET,
    input             iVALID,       // byte ricevuto fuori dalle ROM
    input      [7:0]  iBYTE,
    output reg [63:0] oMATRIX,
    output reg        oRESTORE,
    output reg        oC64_RESET
);

    reg [3:0]  rCOUNT;              // 0 = attesa di $A5
    reg [71:0] rDATA;
    reg [7:0]  rSUM;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rCOUNT     <= 4'd0;
            oMATRIX    <= 64'd0;
            oRESTORE   <= 1'b0;
            oC64_RESET <= 1'b0;
        end
        else if (iVALID)
        begin
            if (rCOUNT == 4'd0)
            begin
                if (iBYTE == 8'hA5)
                begin
                    rCOUNT <= 4'd1;
                    rSUM   <= 8'd0;
                end
            end
            else if (rCOUNT <= 4'd9)
            begin
                rDATA  <= {iBYTE, rDATA[71:8]};
                rSUM   <= rSUM + iBYTE;
                rCOUNT <= rCOUNT + 1'b1;
            end
            else
            begin
                rCOUNT <= 4'd0;

                if (iBYTE == rSUM)
                begin
                    oMATRIX    <= rDATA[63:0];
                    oRESTORE   <= rDATA[64];
                    oC64_RESET <= rDATA[65];
                end
            end
        end
    end

endmodule
