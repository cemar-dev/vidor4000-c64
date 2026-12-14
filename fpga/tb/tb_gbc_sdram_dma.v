
`timescale 1ns/1ps

module tb_gbc_sdram_dma;

    localparam BASE_ADDR = 22'h001234;
    localparam WORDS     = 16'd130;

    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 1;
    reg start = 0;
    reg [21:0] base_address = BASE_ADDR;
    reg [15:0] word_count = WORDS;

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

    reg [21:0] model_address = 0;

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

    // Modello SDRAM: introduce attese e restituisce
    // tutti i dati richiesti dal DMA.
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

                case (accepted_bursts)
                    0: begin
                        if (avl_burst_count !== 6'd63)
                            $fatal(1, "Primo burst non vale 63");
                    end
                    1: begin
                        if (avl_burst_count !== 6'd63)
                            $fatal(1, "Secondo burst non vale 63");
                    end
                    2: begin
                        if (avl_burst_count !== 6'd4)
                            $fatal(1, "Terzo burst non vale 4");
                    end
                    default:
                        $fatal(1, "Burst aggiuntivo inatteso");
                endcase

                if (avl_address !==
                    (BASE_ADDR + accepted_bursts * 63))
                    $fatal(1, "Indirizzo del burst errato");

                model_address <= avl_address;
                model_remaining <= avl_burst_count;
                accepted_bursts <= accepted_bursts + 1;
            end
        end
    end

    // Genera waitrequest e controlla i dati ricevuti.
    always @(negedge clk) begin
        if (!reset) begin
            wait_request =
                ((cycle_count % 7) == 0) ||
                ((cycle_count % 7) == 1);

            cycle_count = cycle_count + 1;

            if (data_valid) begin
                if (data_out !== make_data(BASE_ADDR + received_words))
                    $fatal(1, "Dato errato alla parola %0d",
                           received_words);

                received_words = received_words + 1;
            end

            if (done) begin
                if (received_words != WORDS)
                    $fatal(1, "Ricevute %0d parole invece di %0d",
                           received_words, WORDS);

                if (accepted_bursts != 3)
                    $fatal(1, "Numero burst errato: %0d",
                           accepted_bursts);

                if (busy)
                    $fatal(1, "BUSY ancora attivo al completamento");

                $display("PASS: DMA verificato");
                $display("Parole ricevute: %0d", received_words);
                $display("Burst eseguiti: %0d", accepted_bursts);
                $finish;
            end
        end
    end

    initial begin
        #20000;
        $fatal(1, "TIMEOUT: DMA non ha completato il trasferimento");
    end

    initial begin
        repeat (4) @(posedge clk);

        @(negedge clk);
        reset = 0;
        start = 1;

        @(negedge clk);
        start = 0;
    end

endmodule
