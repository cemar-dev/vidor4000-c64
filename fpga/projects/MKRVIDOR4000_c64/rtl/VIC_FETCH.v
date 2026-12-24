/*
 * Lettura video dalla RAM del C64, clock a 80 MHz.
 * Per ogni riga di testo il video chiede i dati con una riga di
 * anticipo: qui si leggono dalla SDRAM i 40 codici dello schermo e,
 * se i caratteri stanno in RAM, anche i 40 byte del loro disegno.
 * Se invece sono quelli della ROM li pesca il video dalla sua copia.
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
    // {schermo acceso, sfondo esteso, multicolore, ROM, meta' della ROM}
    output reg [4:0]  oMODE0,
    output reg [4:0]  oMODE1
);

    localparam [1:0] S_IDLE = 2'd0, S_NEXT = 2'd1,
                     S_CODE = 2'd2, S_GLYPH = 2'd3;

    reg [1:0] rSTATE;
    reg [2:0] rSYNC;
    reg [7:0] rD011A, rD011, rD016A, rD016, rD018A, rD018;
    reg [1:0] rBANKA, rBANK;
    reg [7:0] rLINE;
    reg [5:0] rCOL;
    reg [7:0] rCODE;

    wire       wNEW = rSYNC[2] != rSYNC[1];
    wire       wDEN = rD011[4];
    wire       wECM = rD011[6];

    // nei banchi 0 e 2 a $1000-$1FFF il VIC vede la ROM caratteri
    wire       wROM = !rBANK[0] && rD018[3:2] == 2'b01;

    wire [9:0] wCELL = {rLINE[7:3], 5'd0} + {2'd0, rLINE[7:3], 3'd0} +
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

        if (iRESET)
        begin
            rSTATE <= S_IDLE;
            oREQ   <= 1'b0;
            oMODE0 <= 5'd0;
            oMODE1 <= 5'd0;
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
                        rCOL   <= 6'd0;
                        rSTATE <= S_NEXT;
                    end

                S_NEXT:
                begin
                    if (rCOL == 6'd0)
                    begin
                        if (rLINE[0])
                            oMODE1 <= {wDEN, wECM, rD016[4], wROM, rD018[1]};
                        else
                            oMODE0 <= {wDEN, wECM, rD016[4], wROM, rD018[1]};
                    end

                    if (rCOL == 6'd40 || !wDEN)
                        rSTATE <= S_IDLE;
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
                            oADDR  <= {rBANK, rD018[3:1], wCHAR, rLINE[2:0]};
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
            endcase
    end

endmodule
