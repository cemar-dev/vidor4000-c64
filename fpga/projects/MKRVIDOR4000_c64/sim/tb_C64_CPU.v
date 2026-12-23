`timescale 1ns/1ps

// Esegue due passate del programma di prova
module tb_C64_CPU;

    reg clk = 0;
    reg reset = 1;

    always #20 clk = ~clk;

    wire toggle, pass, fail, tx, line;
    reg hold = 1;

    C64_CPU_TEST #(.CPU_DIV(4), .CLKS_PER_BIT(8)) dut (
        .iCLK(clk), .iRESET(reset), .iHOLD(hold), .oLINE(line), .oTOGGLE(toggle),
        .oPASS(pass), .oFAIL(fail), .oTX(tx));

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

        $display("RISULTATO: CPU SUPERATA");
        $finish;
    end

    initial begin
        #600_000_000;
        $fatal(1, "ERRORE: timeout, test %0d", dut.rRAM[2]);
    end

endmodule
