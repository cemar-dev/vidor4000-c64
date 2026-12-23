/*
 * RAM del C64 nella SDRAM (un byte per parola), clock a 80 MHz.
 * Finche' l'autotest non ha finito la prima passata la SDRAM e' sua,
 * poi passa alla CPU. La CPU (24 MHz) chiede un accesso invertendo
 * iM_TOGGLE; a lavoro finito oM_ACK assume lo stesso valore.
 */
module C64_RAM
(
    input             iCLK,
    input             iRESET,
    input             iTEST_DONE,   // resta a 1

    // autotest
    input             iTEST_REQ,
    input             iTEST_WRITE,
    input      [21:0] iTEST_ADDR,
    input      [15:0] iTEST_DATA,

    // CPU (indirizzo e dati fermi fino alla risposta)
    input             iM_TOGGLE,
    input             iM_WRITE,
    input      [15:0] iM_ADDR,
    input      [7:0]  iM_DATA,
    output reg        oM_ACK,
    output reg [7:0]  oM_DATA,

    // controller SDRAM
    output            oREQ,
    output            oWRITE,
    output     [21:0] oADDR,
    output     [15:0] oDATA,
    input             iREADY,
    input             iDONE,
    input      [15:0] iDATA
);

    reg [2:0]  rSYNC;
    reg        rBUSY;
    reg        rREQ;
    reg        rWRITE;
    reg [15:0] rADDR;
    reg [7:0]  rDATA;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rSYNC  <= 3'b000;
            rBUSY  <= 1'b0;
            rREQ   <= 1'b0;
            oM_ACK <= 1'b0;
        end
        else
        begin
            rSYNC <= {rSYNC[1:0], iM_TOGGLE};

            if (rSYNC[2] != rSYNC[1])
            begin
                rBUSY  <= 1'b1;
                rREQ   <= 1'b1;
                rWRITE <= iM_WRITE;
                rADDR  <= iM_ADDR;
                rDATA  <= iM_DATA;
            end

            if (rREQ && iREADY)
                rREQ <= 1'b0;

            if (rBUSY && !rREQ && iDONE)
            begin
                rBUSY   <= 1'b0;
                oM_DATA <= iDATA[7:0];
                oM_ACK  <= rSYNC[2];
            end
        end
    end

    assign oREQ   = iTEST_DONE ? rREQ   : iTEST_REQ;
    assign oWRITE = iTEST_DONE ? rWRITE : iTEST_WRITE;
    assign oADDR  = iTEST_DONE ? {6'd0, rADDR} : iTEST_ADDR;
    assign oDATA  = iTEST_DONE ? {8'h00, rDATA} : iTEST_DATA;

endmodule
