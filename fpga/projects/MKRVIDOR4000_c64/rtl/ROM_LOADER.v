/*
 * Riceve dal SAM D21 le ROM del C64 (seriale 8N1 su D14).
 * Formato: "C64R", 20480 byte (BASIC, KERNAL, caratteri),
 * somma a 16 bit dei dati (prima il byte basso).
 */
module ROM_LOADER
#(
    parameter CLKS_PER_BIT = 208    // 24 MHz / 115200
)
(
    input             iCLK,
    input             iRESET,
    input             iRX,
    output reg        oWR,
    output reg [14:0] oADDR,
    output reg [7:0]  oDATA,
    output reg        oLOADED,
    output            oVALID,       // byte che non fa parte delle ROM
    output     [7:0]  oBYTE
);

    localparam [14:0] LAST = 15'd20479;

    reg [1:0] rSYNC = 2'b11;

    always @(posedge iCLK)
        rSYNC <= {rSYNC[0], iRX};

    wire wRX = rSYNC[1];

    // Ricevitore seriale
    reg        rACTIVE;
    reg [15:0] rCOUNT;
    reg [3:0]  rBIT;
    reg [7:0]  rSHIFT;
    reg        rVALID;

    always @(posedge iCLK)
    begin
        rVALID <= 1'b0;

        if (iRESET)
            rACTIVE <= 1'b0;
        else if (!rACTIVE)
        begin
            if (!wRX)
            begin
                rACTIVE <= 1'b1;
                rCOUNT  <= CLKS_PER_BIT / 2;    // meta' del bit di start
                rBIT    <= 4'd0;
            end
        end
        else if (rCOUNT != 0)
            rCOUNT <= rCOUNT - 1'b1;
        else
        begin
            rCOUNT <= CLKS_PER_BIT - 1;
            rBIT   <= rBIT + 1'b1;

            if (rBIT == 4'd0)
                rACTIVE <= !wRX;                // falso start
            else if (rBIT <= 4'd8)
                rSHIFT <= {wRX, rSHIFT[7:1]};
            else
            begin
                rACTIVE <= 1'b0;
                rVALID  <= wRX;                 // bit di stop
            end
        end
    end

    // Protocollo
    localparam [1:0] S_MAGIC = 2'd0, S_DATA = 2'd1, S_SUM0 = 2'd2, S_SUM1 = 2'd3;

    reg [1:0]  rSTATE;

    assign oVALID = rVALID && (rSTATE == S_MAGIC);
    assign oBYTE  = rSHIFT;

    reg [31:0] rLAST4;
    reg [14:0] rNEXT;
    reg [15:0] rSUM;
    reg [7:0]  rLOW;

    always @(posedge iCLK)
    begin
        oWR <= 1'b0;

        if (iRESET)
        begin
            rSTATE  <= S_MAGIC;
            rLAST4  <= 32'd0;
            oLOADED <= 1'b0;
        end
        else if (rVALID)
        begin
            case (rSTATE)
                S_MAGIC:
                begin
                    rLAST4 <= {rLAST4[23:0], rSHIFT};

                    if ({rLAST4[23:0], rSHIFT} == "C64R")
                    begin
                        rSTATE  <= S_DATA;
                        rNEXT   <= 15'd0;
                        rSUM    <= 16'd0;
                        oLOADED <= 1'b0;
                    end
                end

                S_DATA:
                begin
                    oWR   <= 1'b1;
                    oADDR <= rNEXT;
                    oDATA <= rSHIFT;
                    rSUM  <= rSUM + rSHIFT;
                    rNEXT <= rNEXT + 1'b1;

                    if (rNEXT == LAST)
                        rSTATE <= S_SUM0;
                end

                S_SUM0:
                begin
                    rLOW   <= rSHIFT;
                    rSTATE <= S_SUM1;
                end

                default:
                begin
                    oLOADED <= ({rSHIFT, rLOW} == rSUM);
                    rLAST4  <= 32'd0;
                    rSTATE  <= S_MAGIC;
                end
            endcase
        end
    end

endmodule
