
`timescale 1ns/1ps

module tb_gbc_sdram_dma;

    localparam BASE_ADDR = 22'h001234;
    localparam MAX_BURST = 63;

    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 1;
    reg start = 0;
    reg [21:0] base_address = BASE_ADDR;
    reg [15:0] word_count = 0;

    wire [21:0] avl_address;
    wire avl_read;
    wire [5:0] avl_burst_count;
    wire [1:0] avl_byte_enable;

    reg wait_request = 0;
    reg [15:0] read_data = 0;
    reg read_data_valid = 0;

    wire [15:0] data_out;
    wire data_valid;
    wire busy;
    wire done;

    integer cycle_count = 0;
    integer accepted_bursts = 0;
    integer received_words = 0;
    integer model_remaining = 0;
    integer case_words = 0;
    integer expected_bursts = 0;
    integer burst_words_issued = 0;
    integer expected_len;

    reg [21:0] model_address = 0;
    reg case_done = 0;

    gbc_sdram_dma dut (
        .iCLK(clk),
        .iRESET(reset),
        .iSTART(start),
        .iBASE_ADDRESS(base_address),
        .iWORD_COUNT(word_count),

        .oAVL_ADDRESS(avl_address),
        .oAVL_READ(avl_read),
        .oAVL_BURST_COUNT(avl_burst_count),
        .oAVL_BYTE_ENABLE(avl_byte_enable),

        .iAVL_WAIT_REQUEST(wait_request),
        .iAVL_READ_DATA(read_data),
        .iAVL_READ_DATA_VALID(read_data_valid),

        .oDATA(data_out),
        .oDATA_VALID(data_valid),
        .oBUSY(busy),
        .oDONE(done)
    );

    function [15:0] make_data;
        input [21:0] address;
        begin
            make_data = 16'hA500 ^ address[15:0];
        end
    endfunction

    // Modello SDRAM.
    always @(posedge clk) begin
        if (reset) begin
            read_data_valid <= 0;
            read_data <= 0;
            model_remaining <= 0;
            model_address <= 0;
        end else begin
            read_data_valid <= 0;

            if (model_remaining > 0) begin
                read_data <= make_data(model_address);
                read_data_valid <= 1;
                model_address <= model_address + 1'b1;
                model_remaining <= model_remaining - 1;
            end

            if (avl_read && !wait_request) begin
                if (model_remaining != 0)
                    $fatal(1, "Nuovo burst prima della fine del precedente");

                if (avl_byte_enable !== 2'b11)
                    $fatal(1, "Byte enable errato");

                expected_len = case_words - burst_words_issued;

                if (expected_len > MAX_BURST)
                    expected_len = MAX_BURST;

                if (avl_burst_count !== expected_len)
                    $fatal(1, "Burst errato: atteso %0d, ricevuto %0d",
                           expected_len, avl_burst_count);

                if (avl_address !== (BASE_ADDR + burst_words_issued))
                    $fatal(1, "Indirizzo burst errato");

                model_address <= avl_address;
                model_remaining <= avl_burst_count;

                burst_words_issued =
                    burst_words_issued + expected_len;

                accepted_bursts = accepted_bursts + 1;
            end
        end
    end

    // Waitrequest e controllo dati.
    always @(negedge clk) begin
        if (reset) begin
            wait_request = 0;
        end else begin
            wait_request =
                ((cycle_count % 7) == 0) ||
                ((cycle_count % 7) == 1);

            cycle_count = cycle_count + 1;

            if (data_valid) begin
                if (data_out !==
                    make_data(BASE_ADDR + received_words))
                    $fatal(1, "Dato errato alla parola %0d",
                           received_words);

                received_words = received_words + 1;
            end

            if (done && !case_done) begin
                if (received_words != case_words)
                    $fatal(1, "Ricevute %0d parole invece di %0d",
                           received_words, case_words);

                if (accepted_bursts != expected_bursts)
                    $fatal(1, "Burst: attesi %0d, ricevuti %0d",
                           expected_bursts, accepted_bursts);

                if (burst_words_issued != case_words)
                    $fatal(1, "Numero totale parole nei burst errato");

                if (busy)
                    $fatal(1, "BUSY ancora attivo al completamento");

                if (model_remaining != 0)
                    $fatal(1, "Modello SDRAM non ha terminato");

                $display("PASS: %0d parole, %0d burst",
                         case_words, accepted_bursts);

                case_done = 1;
            end
        end
    end

    // Trasferimento normale.
    task run_case;
        input integer words;
        input integer bursts;
        input integer apply_reset;
        begin
            @(negedge clk);
            start = 0;

            if (apply_reset)
                reset = 1;

            wait_request = 0;

            repeat (3) @(posedge clk);

            @(negedge clk);

            case_words = words;
            expected_bursts = bursts;
            word_count = words;

            accepted_bursts = 0;
            received_words = 0;
            burst_words_issued = 0;
            case_done = 0;

            reset = 0;
            start = 1;

            @(negedge clk);
            start = 0;

            wait (case_done == 1);
            @(posedge clk);
        end
    endtask

    // Avvia un trasferimento e lo interrompe con reset.
    task run_reset_case;
        begin
            @(negedge clk);

            reset = 1;
            start = 0;

            repeat (3) @(posedge clk);

            @(negedge clk);

            case_words = 130;
            expected_bursts = 3;
            word_count = 130;

            accepted_bursts = 0;
            received_words = 0;
            burst_words_issued = 0;
            case_done = 0;

            reset = 0;
            start = 1;

            @(negedge clk);
            start = 0;

            // Attende almeno 8 parole ricevute.
            wait (received_words >= 8);

            @(negedge clk);
            reset = 1;

            // Attende che il reset sia acquisito.
            repeat (3) @(posedge clk);
            #1;

            if (busy)
                $fatal(1, "RESET: BUSY ancora attivo");

            if (done)
                $fatal(1, "RESET: DONE attivo");

            if (avl_read)
                $fatal(1, "RESET: READ ancora attivo");

            if (data_valid)
                $fatal(1, "RESET: DATA_VALID ancora attivo");

            if (model_remaining != 0)
                $fatal(1, "RESET: modello SDRAM non azzerato");

            if (read_data_valid)
                $fatal(1, "RESET: READ_DATA_VALID ancora attivo");

            $display("PASS: reset durante trasferimento");
            $display("Parole ricevute prima del reset: %0d",
                     received_words);

            @(negedge clk);
            reset = 0;
        end
    endtask

    initial begin

        // Casi limite e trasferimenti consecutivi.
        run_case(1, 1, 1);
        run_case(63, 1, 0);
        run_case(64, 2, 0);

        // Reset durante un trasferimento da 130 parole.
        run_reset_case();

        // Verifica che il DMA riparta dopo il reset.
        run_case(64, 2, 0);

        $display("--------------------------------");
        $display("PASS: TUTTI I TEST DMA SUPERATI");
        $display("Burst, trasferimenti consecutivi, reset e ripartenza");
        $display("--------------------------------");

        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "TIMEOUT: simulazione DMA");
    end

endmodule
