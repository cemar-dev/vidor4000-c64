`timescale 1ns/1ps

// CPU, RAM in SDRAM e video insieme: due passate del programma di prova,
// poi salva la schermata. Usa SDRAM_MODEL di tb_SDRAM_CTRL.v
module tb_C64_CPU;

    reg clk = 0;
    reg reset = 1;

    always #20.833 clk = ~clk;            // 24 MHz

    reg mclk = 0, sclk = 0;              // 80 MHz, SDRAM sfasata di 180 gradi
    always #6.25 mclk = ~mclk;
    initial begin #6.25; forever #6.25 sclk = ~sclk; end

    wire        m_toggle, m_write, m_ack;
    wire [15:0] m_addr;
    wire [7:0]  m_wdata, m_rdata;
    wire        req, write, ready, done, init_done;
    wire [21:0] addr;
    wire [15:0] wdata, rdata;

    wire [11:0] sa;
    wire [1:0]  sba, sdqm;
    wire        scke, scs, sras, scas, swe;
    wire [15:0] sdq;

    C64_RAM ram (.iCLK(mclk), .iRESET(reset), .iTEST_DONE(init_done),
        .iTEST_REQ(1'b0), .iTEST_WRITE(1'b0), .iTEST_ADDR(22'd0), .iTEST_DATA(16'd0),
        .iM_TOGGLE(m_toggle), .iM_WRITE(m_write), .iM_ADDR(m_addr), .iM_DATA(m_wdata),
        .oM_ACK(m_ack), .oM_DATA(m_rdata), .oREQ(req), .oWRITE(write),
        .oADDR(addr), .oDATA(wdata), .iREADY(ready), .iDONE(done), .iDATA(rdata));

    SDRAM_CTRL ctrl (.iCLK(mclk), .iRESET(reset), .iREQ(req), .iWRITE(write),
        .iADDR(addr), .iDATA(wdata), .iBYTE_ENABLE(2'b11), .oDATA(rdata),
        .oDONE(done), .oREADY(ready), .oINIT_DONE(init_done),
        .oSDRAM_ADDR(sa), .oSDRAM_BA(sba), .oSDRAM_CKE(scke), .oSDRAM_CS_n(scs),
        .oSDRAM_RAS_n(sras), .oSDRAM_CAS_n(scas), .oSDRAM_WE_n(swe),
        .oSDRAM_DQM(sdqm), .bSDRAM_DQ(sdq));

    SDRAM_MODEL memory (.clk(sclk), .cke(scke), .cs_n(scs), .ras_n(sras),
        .cas_n(scas), .we_n(swe), .addr(sa), .ba(sba), .dqm(sdqm), .dq(sdq));

    wire toggle, pass, fail, tx, line;
    reg hold = 1;

    wire wr_screen, wr_color;
    wire [9:0] wr_addr;
    wire [7:0] wr_data, r, g, b;
    wire [3:0] border, back;
    wire de, hs, vs;
    reg  vclk = 0, vreset = 1;

    always #18 vclk = ~vclk;

    VIC_TEXT vic (.iCPU_CLK(clk), .iWR_SCREEN(wr_screen), .iWR_COLOR(wr_color),
        .iWR_ADDR(wr_addr), .iWR_DATA(wr_data), .iBORDER(border), .iBACK(back),
        .iCLK(vclk), .iRESET(vreset), .oRED(r), .oGREEN(g), .oBLUE(b),
        .oHSYNC(hs), .oVSYNC(vs), .oDE(de));

    C64_CPU_TEST dut (
        .iCLK(clk), .iRESET(reset | ~init_done), .iHOLD(hold), .oLINE(line), .oTOGGLE(toggle),
        .oPASS(pass), .oFAIL(fail), .oTX(tx), .iSDRAM(3'b001),
        .oWR_SCREEN(wr_screen), .oWR_COLOR(wr_color), .oWR_ADDR(wr_addr),
        .oWR_DATA(wr_data), .oBORDER(border), .oBACK(back),
        .oM_TOGGLE(m_toggle), .oM_WRITE(m_write), .oM_ADDR(m_addr),
        .oM_DATA(m_wdata), .iM_ACK(m_ack), .iM_DATA(m_rdata));

    integer fd, n;

    reg [7:0] rx;
    integer i;

    always begin
        @(negedge tx);
        repeat (312) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) begin
            rx[i] = tx;
            repeat (208) @(posedge clk);
        end
        $write("%c", rx);
    end

    // con la linea occupata la CPU deve aspettare prima di trasmettere
    initial begin
        wait (line === 1'b1);
        repeat (5000) @(posedge clk);
        if (tx !== 1'b1) $fatal(1, "ERRORE: trasmette con linea occupata");
        hold = 0;
    end

    initial begin
        repeat (100) @(posedge clk);
        reset = 0;

        @(toggle);
        if (!pass || fail) $fatal(1, "ERRORE: prima passata");
        @(toggle);
        if (!pass || fail) $fatal(1, "ERRORE: seconda passata");

        // "OK" accanto a CPU (riga 5) e SDRAM (riga 7)
        if (vic.rSCREEN[214] !== 8'h0F || vic.rSCREEN[215] !== 8'h0B ||
            vic.rSCREEN[294] !== 8'h0F || vic.rSCREEN[295] !== 8'h0B ||
            vic.rSCREEN[374] !== 8'h0F || vic.rSCREEN[375] !== 8'h0B ||
            border !== 4'd14)
            $fatal(1, "ERRORE: schermata");

        // la prova ha scritto davvero fino in cima (seconda passata: 1)
        if (memory.mem[16'hFFF0] !== 16'h000E || memory.mem[16'h0800] !== 16'h0009)
            $fatal(1, "ERRORE: RAM %h %h", memory.mem[16'hFFF0], memory.mem[16'h0800]);

        vreset = 0;
        @(negedge vs);
        fd = $fopen("frame.ppm", "wb");
        $fwrite(fd, "P6\n720 576\n255\n");
        for (n = 0; n < 720 * 576; n = n + 1) begin
            @(negedge vclk);
            while (!de) @(negedge vclk);
            $fwrite(fd, "%c%c%c", r, g, b);
        end
        $fclose(fd);

        $display("RISULTATO: CPU SUPERATA");
        $finish;
    end

    initial begin
        #20_000_000_000.0;
        $fatal(1, "ERRORE: timeout, test %0d", memory.mem[2][7:0]);
    end

endmodule
