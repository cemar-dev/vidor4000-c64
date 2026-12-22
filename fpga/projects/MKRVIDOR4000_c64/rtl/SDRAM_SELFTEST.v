/*
 * Autotest SDRAM
 *
 * Scrive in tutta la memoria un valore ricavato dall'indirizzo,
 * poi lo rilegge e lo confronta. Ripete all'infinito, invertendo
 * il dato a ogni passata.
 */

module SDRAM_SELFTEST
#(
    parameter ADDR_BITS = 22
)
(
    input             iCLK,
    input             iRESET,

    // Verso SDRAM_CTRL
    output reg        oREQ,
    output reg        oWRITE,
    output     [21:0] oADDR,
    output     [15:0] oDATA,
    input      [15:0] iDATA,
    input             iREADY,
    input             iDONE,

    // Esito
    output reg        oTOGGLE,   // cambia a ogni passata completata
    output reg        oPASS,     // almeno una passata senza errori
    output reg        oFAIL,     // errore (resta attivo)

    // Diagnostica
    output reg [31:0] oERRORS,   // numero di letture sbagliate
    output reg [15:0] oBAD_BITS, // bit risultati sbagliati almeno una volta
    output reg [21:0] oERR_ADDR, // primo errore: indirizzo,
    output reg [15:0] oERR_EXP,  // valore scritto
    output reg [15:0] oERR_GOT,  // e valore letto
    output reg [15:0] oERR_AGAIN,    // rilettura della stessa cella
    output reg [31:0] oFIRST_ERRORS  // errori della prima passata
);

    reg [ADDR_BITS-1:0] rADDR;
    reg                 rINVERT;
    reg                 rWAIT;
    reg                 rRETRY;      // rilettura dopo il primo errore
    reg                 rFIRST;      // prima passata in corso

    wire [21:0] wFULL_ADDR = {{(22-ADDR_BITS){1'b0}}, rADDR};

    assign oADDR = wFULL_ADDR;
    assign oDATA = wFULL_ADDR[15:0]
                 ^ {wFULL_ADDR[21:16], 4'b0000, wFULL_ADDR[21:16]}
                 ^ {16{rINVERT}};

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            oREQ    <= 1'b0;
            oWRITE  <= 1'b1;
            oTOGGLE <= 1'b0;
            oPASS   <= 1'b0;
            oFAIL   <= 1'b0;
            rADDR   <= {ADDR_BITS{1'b0}};
            rINVERT <= 1'b0;
            rWAIT   <= 1'b0;

            oERRORS   <= 32'd0;
            oBAD_BITS <= 16'd0;
            oERR_ADDR <= 22'd0;
            oERR_EXP  <= 16'd0;
            oERR_GOT  <= 16'd0;

            oERR_AGAIN    <= 16'd0;
            oFIRST_ERRORS <= 32'd0;
            rRETRY        <= 1'b0;
            rFIRST        <= 1'b1;
        end
        else if (!rWAIT)
        begin
            // REQ resta alto finche' la richiesta non e' accettata
            if (oREQ && iREADY)
            begin
                oREQ  <= 1'b0;
                rWAIT <= 1'b1;
            end
            else
                oREQ <= 1'b1;
        end
        else if (iDONE)
        begin
            rWAIT <= 1'b0;

            if (!oWRITE && !rRETRY && (iDATA != oDATA))
            begin
                oFAIL <= 1'b1;
                oPASS <= 1'b0;

                oBAD_BITS <= oBAD_BITS | (iDATA ^ oDATA);

                if (~&oERRORS)
                    oERRORS <= oERRORS + 1'b1;

                if (rFIRST && ~&oFIRST_ERRORS)
                    oFIRST_ERRORS <= oFIRST_ERRORS + 1'b1;
            end

            // Primo errore in assoluto: non si avanza, si rilegge
            if (!oWRITE && !oFAIL && (iDATA != oDATA))
            begin
                oERR_ADDR <= oADDR;
                oERR_EXP  <= oDATA;
                oERR_GOT  <= iDATA;
                rRETRY    <= 1'b1;
            end
            else
            begin
                if (rRETRY)
                begin
                    oERR_AGAIN <= iDATA;
                    rRETRY     <= 1'b0;
                end

                rADDR <= rADDR + 1'b1;

                if (&rADDR)
                begin
                    oWRITE <= ~oWRITE;

                    if (!oWRITE)
                    begin
                        rINVERT <= ~rINVERT;
                        oTOGGLE <= ~oTOGGLE;
                        rFIRST  <= 1'b0;

                        if (!oFAIL && (iDATA == oDATA))
                            oPASS <= 1'b1;
                    end
                end
            end
        end
    end

endmodule
