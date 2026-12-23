/*
 * Banco di prova della CPU 6510
 *
 * $0000-$3FFF  16 KB di RAM interna ($0400-$07FF = schermo)
 * $D000        scrittura: carattere sulla seriale; lettura: bit 0 = occupata
 * $D001        esito di una passata: 1 = superata, altro = errore
 * $D002/$D003  bit 0 attiva IRQ / NMI
 * $D004        lettura: stato SDRAM (bit 0 OK, 1 errore, 2 passata)
 * $D020/$D021  colore del bordo e dello sfondo
 * $D800-$DBFF  RAM colore
 * $F000-$FFFF  ROM con il programma di prova
 */

module C64_CPU_TEST
#(
    parameter CPU_DIV      = 24,    // 24 MHz / 24 = 1 MHz
    parameter CLKS_PER_BIT = 208    // 24 MHz / 115200
)
(
    input      iCLK,
    input      iRESET,
    input      iHOLD,     // 1 = seriale occupata da altri (altro clock)
    output reg oLINE,     // 1 = riga della CPU in corso
    output reg oTOGGLE,   // cambia a ogni passata
    output reg oPASS,
    output reg oFAIL,     // resta attivo
    output reg oTX,

    input      [2:0] iSDRAM,     // stato della prova SDRAM (altro clock)

    // verso il VIC
    output           oWR_SCREEN,
    output           oWR_COLOR,
    output     [9:0] oWR_ADDR,
    output     [7:0] oWR_DATA,
    output reg [3:0] oBORDER,
    output reg [3:0] oBACK
);

    reg [7:0] rDIV;
    reg       rENABLE;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rDIV    <= 8'd0;
            rENABLE <= 1'b0;
        end
        else
        begin
            rENABLE <= (rDIV == CPU_DIV - 1);
            rDIV    <= (rDIV == CPU_DIV - 1) ? 8'd0 : rDIV + 1'b1;
        end
    end

    wire [15:0] wADDR;
    wire [7:0]  wDOUT;
    wire        wWE;
    reg         rIRQ, rNMI;
    wire [7:0]  wDIN;

    CPU_6510 cpu_inst
    (
        .iCLK    (iCLK),
        .iENABLE (rENABLE),
        .iRESET  (iRESET),
        .iIRQ_n  (~rIRQ),
        .iNMI_n  (~rNMI),
        .iDATA   (wDIN),
        .oDATA   (wDOUT),
        .oADDR   (wADDR),
        .oWE     (wWE),
        .iPORT   (8'h37),
        .oPORT   ()
    );

    wire wSEL_RAM = (wADDR[15:14] == 2'b00);
    wire wSEL_IO  = (wADDR[15:8]  == 8'hD0);
    wire wSEL_ROM = (wADDR[15:12] == 4'hF);
    wire wWRITE   = rENABLE && wWE;
    wire wSEL_COL = (wADDR[15:10] == 6'b110110);

    assign oWR_SCREEN = wWRITE && (wADDR[15:10] == 6'b000001);
    assign oWR_COLOR  = wWRITE && wSEL_COL;
    assign oWR_ADDR   = wADDR[9:0];
    assign oWR_DATA   = wDOUT;

    reg [3:0] rCOL [0:1023];
    reg [3:0] rCOL_Q;

    reg [2:0] rSD1, rSD2;

    always @(posedge iCLK)
    begin
        if (wWRITE && wSEL_COL)
            rCOL[wADDR[9:0]] <= wDOUT[3:0];

        rCOL_Q <= rCOL[wADDR[9:0]];

        rSD1 <= iSDRAM;
        rSD2 <= rSD1;
    end

    // Memorie sincrone: l'indirizzo resta fermo per tutto il ciclo CPU
    reg [7:0] rRAM [0:16383];
    reg [7:0] rROM [0:4095];
    reg [7:0] rRAM_Q, rROM_Q;

    initial $readmemh("cpu_test.hex", rROM);

    always @(posedge iCLK)
    begin
        if (wWRITE && wSEL_RAM)
            rRAM[wADDR[13:0]] <= wDOUT;

        rRAM_Q <= rRAM[wADDR[13:0]];
        rROM_Q <= rROM[wADDR[11:0]];
    end

    // Seriale 8N1
    reg       rBUSY;
    reg       rSTARTED;
    reg       rNEWLINE;
    reg [1:0] rHOLD;

    always @(posedge iCLK)
        rHOLD <= {rHOLD[0], iHOLD};

    reg [9:0] rSHIFT;
    reg [3:0] rBITS;
    reg [9:0] rCOUNT;

    assign wDIN = wSEL_RAM ? rRAM_Q :
                  wSEL_ROM ? rROM_Q :
                  wSEL_COL ? {4'hF, rCOL_Q} :
                  !wSEL_IO ? 8'hFF :
                  wADDR[7:0] == 8'h00 ? {7'd0, rBUSY} :
                  wADDR[7:0] == 8'h04 ? {5'd0, rSD2} :
                  wADDR[7:0] == 8'h20 ? {4'hF, oBORDER} :
                  wADDR[7:0] == 8'h21 ? {4'hF, oBACK} : 8'hFF;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rBUSY   <= 1'b0;
            oTX     <= 1'b1;
            oLINE    <= 1'b0;
            rSTARTED <= 1'b0;
            rIRQ    <= 1'b0;
            rNMI    <= 1'b0;
            oTOGGLE <= 1'b0;
            oPASS   <= 1'b0;
            oFAIL   <= 1'b0;
            oBORDER <= 4'd14;
            oBACK   <= 4'd6;
        end
        else
        begin
            // il primo bit parte solo se la linea e' libera
            if (rBUSY && (rSTARTED || !rHOLD[1]))
            begin
                rSTARTED <= 1'b1;
                oTX      <= rSHIFT[0];

                if (rCOUNT != CLKS_PER_BIT - 1)
                    rCOUNT <= rCOUNT + 1'b1;
                else
                begin
                    rCOUNT <= 10'd0;
                    rSHIFT <= {1'b1, rSHIFT[9:1]};
                    rBITS  <= rBITS - 1'b1;

                    if (rBITS == 4'd1)
                    begin
                        rBUSY    <= 1'b0;
                        rSTARTED <= 1'b0;

                        if (rNEWLINE)
                            oLINE <= 1'b0;
                    end
                end
            end

            if (wWRITE && wSEL_IO)
            begin
                case (wADDR[7:0])
                    8'h00:
                        if (!rBUSY)
                        begin
                            rSHIFT <= {1'b1, wDOUT, 1'b0};
                            rBITS  <= 4'd10;
                            rCOUNT <= 10'd0;
                            rBUSY  <= 1'b1;
                            oLINE    <= 1'b1;
                            rNEWLINE <= (wDOUT == 8'h0A);
                        end
                    8'h01:
                    begin
                        oTOGGLE <= ~oTOGGLE;

                        if (wDOUT != 8'd1)
                            oFAIL <= 1'b1;

                        oPASS <= (wDOUT == 8'd1) && !oFAIL;
                    end
                    8'h02: rIRQ <= wDOUT[0];
                    8'h03: rNMI <= wDOUT[0];
                    8'h20: oBORDER <= wDOUT[3:0];
                    8'h21: oBACK <= wDOUT[3:0];
                    default: ;
                endcase
            end
        end
    end

endmodule
