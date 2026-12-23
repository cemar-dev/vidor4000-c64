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

    wire [31:0] errors;
    wire [15:0] bad_bits, err_exp, err_got, err_again;
    wire [31:0] first_errors;
    wire [21:0] err_addr;
    wire tx;

    SDRAM_REPORT #(.CLKS_PER_BIT(4)) report_i (
        .iCLK(clk), .iRESET(reset), .iTOGGLE(toggle), .iERRORS(errors),
        .iBAD_BITS(bad_bits), .iERR_ADDR(err_addr), .iERR_EXP(err_exp),
        .iERR_GOT(err_got), .iERR_AGAIN(err_again),
        .iFIRST_ERRORS(first_errors), .iHOLD(1'b0), .oTX(tx), .oBUSY());

    // ricevitore seriale: 4 clock per bit
    reg [8*60-1:0] line = 0;
    reg [7:0] rx;
    integer i;

    always begin
        @(negedge tx);
        repeat (6) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) begin
            rx[i] = tx;
            repeat (4) @(posedge clk);
        end
        line = {line[8*59-1:0], rx};
    end

    SDRAM_SELFTEST #(.ADDR_BITS(10)) test_i (
        .iCLK(clk), .iRESET(reset), .oREQ(req), .oWRITE(write_enable),
        .oADDR(addr), .oDATA(data_in), .iDATA(data_out), .iREADY(ready),
        .iDONE(done), .oTOGGLE(toggle), .oPASS(pass), .oFAIL(fail),
        .oERRORS(errors), .oBAD_BITS(bad_bits), .oERR_ADDR(err_addr),
        .oERR_EXP(err_exp), .oERR_GOT(err_got),
        .oERR_AGAIN(err_again), .oFIRST_ERRORS(first_errors));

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
        // guasto transitorio: ripristinato prima della rilettura
        @(posedge fail);
        mem_i.mem[22'h000155] = mem_i.mem[22'h000155] ^ 16'h0010;
        @(posedge toggle);
        #20;
        if (!fail || pass) $fatal(1, "ERRORE: guasto non rilevato");

        if (errors != 1 || bad_bits != 16'h0010 || err_addr != 22'h155 ||
            (err_exp ^ err_got) != 16'h0010 ||
            err_again != err_exp || first_errors != 0)
            $fatal(1, "ERRORE: diagnostica sbagliata");

        repeat (3000) @(posedge clk);
        $write("SERIALE: %s", line);

        $display("RISULTATO: AUTOTEST SUPERATO");
        $finish;
    end

    initial begin
        #5_000_000;
        $fatal(1, "ERRORE: timeout");
    end

endmodule
