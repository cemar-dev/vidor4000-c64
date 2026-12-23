`timescale 1ns/1ps

// Esegue due passate del programma di prova e salva la schermata
module tb_C64_CPU;

    reg clk = 0;
    reg reset = 1;

    always #20 clk = ~clk;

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

    C64_CPU_TEST #(.CPU_DIV(4), .CLKS_PER_BIT(8)) dut (
        .iCLK(clk), .iRESET(reset), .iHOLD(hold), .oLINE(line), .oTOGGLE(toggle),
        .oPASS(pass), .oFAIL(fail), .oTX(tx), .iSDRAM(3'b001),
        .oWR_SCREEN(wr_screen), .oWR_COLOR(wr_color), .oWR_ADDR(wr_addr),
        .oWR_DATA(wr_data), .oBORDER(border), .oBACK(back));

    integer fd, n;

    reg [7:0] rx;
    integer i;

    always begin
        @(negedge tx);
        repeat (12) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) begin
            rx[i] = tx;
            repeat (8) @(posedge clk);
        end
        $write("%c", rx);
    end

    // con la linea occupata la CPU deve aspettare prima di trasmettere
    initial begin
        wait (line === 1'b1);
        repeat (2000) @(posedge clk);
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
            border !== 4'd14)
            $fatal(1, "ERRORE: schermata");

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
        #600_000_000;
        $fatal(1, "ERRORE: timeout, test %0d", dut.rRAM[2]);
    end

endmodule
