`timescale 1ns/1ps

// Autotest + controller + modello SDRAM, su una zona ridotta
module tb_SDRAM_SELFTEST;

    reg clk = 0;
    reg sdram_clk = 0;
    reg reset = 1;

    always #6.25 clk = ~clk;
    initial begin
        #6.25;
        forever #6.25 sdram_clk = ~sdram_clk;
    end

    wire req, write_enable, done, ready, init_done, toggle, pass, fail;
    wire [21:0] addr;
    wire [15:0] data_in, data_out, dq;
    wire [11:0] sa;
    wire [1:0] ba, dqm;
    wire cke, cs_n, ras_n, cas_n, we_n;

    SDRAM_SELFTEST #(.ADDR_BITS(10)) test_i (
        .iCLK(clk), .iRESET(reset), .oREQ(req), .oWRITE(write_enable),
        .oADDR(addr), .oDATA(data_in), .iDATA(data_out), .iREADY(ready),
        .iDONE(done), .oTOGGLE(toggle), .oPASS(pass), .oFAIL(fail));

    SDRAM_CTRL ctrl_i (
        .iCLK(clk), .iRESET(reset), .iREQ(req), .iWRITE(write_enable),
        .iADDR(addr), .iDATA(data_in), .iBYTE_ENABLE(2'b11),
        .oDATA(data_out), .oDONE(done), .oREADY(ready), .oINIT_DONE(init_done),
        .oSDRAM_ADDR(sa), .oSDRAM_BA(ba), .oSDRAM_CKE(cke), .oSDRAM_CS_n(cs_n),
        .oSDRAM_RAS_n(ras_n), .oSDRAM_CAS_n(cas_n), .oSDRAM_WE_n(we_n),
        .oSDRAM_DQM(dqm), .bSDRAM_DQ(dq));

    SDRAM_MODEL mem_i (
        .clk(sdram_clk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n),
        .we_n(we_n), .addr(sa), .ba(ba), .dqm(dqm), .dq(dq));

    initial begin
        #100 reset = 0;

        // due passate pulite (dato normale e invertito)
        @(posedge toggle);
        @(negedge toggle);
        if (!pass || fail) $fatal(1, "ERRORE: passate pulite non superate");

        // guasto: si altera una cella dopo la scrittura
        @(negedge write_enable);
        mem_i.mem[22'h000155] = mem_i.mem[22'h000155] ^ 16'h0010;
        @(posedge toggle);
        #20;
        if (!fail || pass) $fatal(1, "ERRORE: guasto non rilevato");

        $display("RISULTATO: AUTOTEST SUPERATO");
        $finish;
    end

    initial begin
        #5_000_000;
        $fatal(1, "ERRORE: timeout");
    end

endmodule
