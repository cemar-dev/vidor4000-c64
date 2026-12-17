
`timescale 1ns/1ps

module tb_SDRAM_CTRL;

    reg clk = 0;
    reg reset = 1;

    reg req = 0;
    reg write_enable = 0;
    reg [21:0] addr = 0;
    reg [15:0] data_in = 0;
    reg [1:0] byte_enable = 2'b11;

    wire [15:0] data_out;
    wire done;
    wire ready;
    wire init_done;

    wire [11:0] sdram_addr;
    wire [1:0] sdram_ba;
    wire sdram_cke;
    wire sdram_cs_n;
    wire sdram_ras_n;
    wire sdram_cas_n;
    wire sdram_we_n;
    wire [1:0] sdram_dqm;
    wire [15:0] sdram_dq;

    integer timeout;
    integer errors = 0;

    always #5 clk = ~clk;

    SDRAM_CTRL dut (
        .iCLK(clk),
        .iRESET(reset),

        .iREQ(req),
        .iWRITE(write_enable),
        .iADDR(addr),
        .iDATA(data_in),
        .iBYTE_ENABLE(byte_enable),

        .oDATA(data_out),
        .oDONE(done),
        .oREADY(ready),
        .oINIT_DONE(init_done),

        .oSDRAM_ADDR(sdram_addr),
        .oSDRAM_BA(sdram_ba),
        .oSDRAM_CKE(sdram_cke),
        .oSDRAM_CS_n(sdram_cs_n),
        .oSDRAM_RAS_n(sdram_ras_n),
        .oSDRAM_CAS_n(sdram_cas_n),
        .oSDRAM_WE_n(sdram_we_n),
        .oSDRAM_DQM(sdram_dqm),
        .bSDRAM_DQ(sdram_dq)
    );

    SDRAM_MODEL memory (
        .clk(clk),
        .cke(sdram_cke),
        .cs_n(sdram_cs_n),
        .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n),
        .we_n(sdram_we_n),
        .addr(sdram_addr),
        .ba(sdram_ba),
        .dqm(sdram_dqm),
        .dq(sdram_dq)
    );

    task wait_ready;
        begin
            timeout = 0;
            while (ready !== 1'b1 && timeout < 100) begin
                @(negedge clk);
                timeout = timeout + 1;
            end

            if (ready !== 1'b1) begin
                $display("ERRORE: timeout attesa READY");
                errors = errors + 1;
                $fatal(1, "TEST FALLITO");
            end
        end
    endtask

    task write_word;
        input [21:0] address;
        input [15:0] value;
        input [1:0] enables;
        begin
            wait_ready();

            @(negedge clk);
            addr = address;
            data_in = value;
            byte_enable = enables;
            write_enable = 1'b1;
            req = 1'b1;

            @(negedge clk);
            req = 1'b0;

            timeout = 0;
            while (done !== 1'b1 && timeout < 100) begin
                @(negedge clk);
                timeout = timeout + 1;
            end

            if (done !== 1'b1) begin
                $display("ERRORE: timeout scrittura");
                errors = errors + 1;
                $fatal(1, "TEST FALLITO");
            end
        end
    endtask

    task read_word;
        input [21:0] address;
        input [15:0] expected;
        begin
            wait_ready();

            @(negedge clk);
            addr = address;
            write_enable = 1'b0;
            byte_enable = 2'b11;
            req = 1'b1;

            @(negedge clk);
            req = 1'b0;

            timeout = 0;
            while (done !== 1'b1 && timeout < 100) begin
                @(negedge clk);
                timeout = timeout + 1;
            end

            if (done !== 1'b1) begin
                $display("ERRORE: timeout lettura");
                errors = errors + 1;
                $fatal(1, "TEST FALLITO");
            end

            if (data_out !== expected) begin
                $display(
                    "ERRORE LETTURA: indirizzo=%h atteso=%h ricevuto=%h",
                    address, expected, data_out
                );
                errors = errors + 1;
            end
            else begin
                $display(
                    "OK LETTURA: indirizzo=%h dato=%h",
                    address, data_out
                );
            end
        end
    endtask

    initial begin
        $display("----------------------------------------");
        $display(" TEST SDRAM_CTRL - Vidor 4000");
        $display("----------------------------------------");

        repeat (10) @(negedge clk);
        reset = 0;

        $display("Attesa inizializzazione SDRAM...");

        timeout = 0;
        while (init_done !== 1'b1 && timeout < 22000) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (init_done !== 1'b1) begin
            $display("ERRORE: inizializzazione non completata");
            $fatal(1, "TEST FALLITO");
        end

        $display("OK: inizializzazione completata");

        // Scrittura e lettura completa
        write_word(22'h000123, 16'hA55A, 2'b11);
        read_word(22'h000123, 16'hA55A);

        // Scrittura del solo byte basso
        write_word(22'h000123, 16'h12C3, 2'b01);
        read_word(22'h000123, 16'hA5C3);

        // Attesa del refresh periodico
        $display("Attesa refresh periodico...");

        timeout = 0;
        while (memory.refresh_count < 3 && timeout < 2000) begin
            @(negedge clk);
            timeout = timeout + 1;
        end

        if (memory.refresh_count < 3) begin
            $display("ERRORE: refresh periodico non rilevato");
            errors = errors + 1;
        end
        else begin
            $display(
                "OK: refresh rilevati (%0d)",
                memory.refresh_count
            );
        end

        if (errors == 0) begin
            $display("----------------------------------------");
            $display(" RISULTATO: TEST SUPERATO");
            $display("----------------------------------------");
        end
        else begin
            $display("----------------------------------------");
            $display(" RISULTATO: %0d ERRORI", errors);
            $display("----------------------------------------");
            $fatal(1, "SIMULAZIONE FALLITA");
        end

        $finish;
    end

endmodule


// ============================================================
// Modello comportamentale SDRAM
// Alliance Memory AS4C4M16SA
//
// Modello funzionale per test di lettura/scrittura.
// Non sostituisce una verifica elettrica o temporale completa.
// ============================================================

module SDRAM_MODEL (
    input clk,
    input cke,
    input cs_n,
    input ras_n,
    input cas_n,
    input we_n,
    input [11:0] addr,
    input [1:0] ba,
    input [1:0] dqm,
    inout [15:0] dq
);

    reg [15:0] mem [0:4194303];

    reg [11:0] active_row [0:3];
    reg [3:0] bank_active;

    reg [15:0] mode_register;
    reg [15:0] ext_mode_register;

    reg [15:0] dq_out;
    reg dq_oe;

    reg [21:0] read_index;
    reg [1:0] read_count;

    integer refresh_count;
    integer k;

    wire [15:0] dq_in = dq;

    assign dq = dq_oe ? dq_out : 16'hzzzz;

    initial begin
        bank_active = 4'b0000;
        mode_register = 0;
        ext_mode_register = 0;
        dq_out = 0;
        dq_oe = 0;
        read_index = 0;
        read_count = 0;
        refresh_count = 0;

        for (k = 0; k < 4; k = k + 1)
            active_row[k] = 0;
    end

    always @(posedge clk) begin
        if (!cke || cs_n) begin
            dq_oe <= 0;
        end
        else begin

            // Gestione risposta READ con CAS latency 2
            if (dq_oe)
                dq_oe <= 0;

            if (read_count != 0) begin
                if (read_count == 1) begin
                    dq_out <= mem[read_index];
                    dq_oe <= 1;
                    read_count <= 0;
                end
                else begin
                    read_count <= read_count - 1'b1;
                end
            end

            // Decodifica comando SDRAM
            case ({ras_n, cas_n, we_n})

                // ACTIVE
                3'b011: begin
                    active_row[ba] <= addr;
                    bank_active[ba] <= 1'b1;
                end

                // READ
                3'b101: begin
                    if (!bank_active[ba]) begin
                        $display("ERRORE MODELLO: READ senza ACTIVE");
                    end
                    else begin
                        read_index <= {
                            ba,
                            active_row[ba],
                            addr[7:0]
                        };
                        read_count <= 2;
                        bank_active[ba] <= 1'b0;
                    end
                end

                // WRITE
                3'b100: begin
                    if (!bank_active[ba]) begin
                        $display("ERRORE MODELLO: WRITE senza ACTIVE");
                    end
                    else begin
                        if (!dqm[0])
                            mem[{ba, active_row[ba], addr[7:0]}][7:0]
                                <= dq_in[7:0];

                        if (!dqm[1])
                            mem[{ba, active_row[ba], addr[7:0]}][15:8]
                                <= dq_in[15:8];

                        bank_active[ba] <= 1'b0;
                    end
                end

                // PRECHARGE
                3'b010: begin
                    if (addr[10])
                        bank_active <= 4'b0000;
                    else
                        bank_active[ba] <= 1'b0;
                end

                // AUTO REFRESH
                3'b001: begin
                    refresh_count <= refresh_count + 1;
                end

                // LOAD MODE REGISTER
                3'b000: begin
                    if (ba == 2'b00)
                        mode_register <= addr;
                    else if (ba == 2'b01)
                        ext_mode_register <= addr;
                end

                default: begin
                end

            endcase
        end
    end

endmodule
