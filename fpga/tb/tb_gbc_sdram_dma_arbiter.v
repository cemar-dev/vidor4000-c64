
`timescale 1ns/1ps

module tb_gbc_sdram_dma_arbiter;

    localparam BASE_ADDR = 22'h001234;
    localparam MAX_BURST = 63;
    localparam TOTAL_WORDS = 130;

    localparam M_IDLE     = 2'd0;
    localparam M_ARB      = 2'd1;
    localparam M_ACCEPTED = 2'd2;
    localparam M_SEND     = 2'd3;

    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 1;
    reg start = 0;

    wire [21:0] avl_address;
    wire avl_read;
    wire [5:0] avl_burst_count;
    wire [1:0] avl_byte_enable;

    reg arbiter_wait = 1;
    reg sdram_wait = 0;

    wire wait_request = arbiter_wait | sdram_wait;

    reg [15:0] read_data = 0;
    reg read_data_valid = 0;

    wire [15:0] data_out;
    wire data_valid;
    wire busy;
    wire done;

    reg [1:0] model_state = M_IDLE;

    integer arbitration_delay = 0;
    integer response_delay = 0;
    integer model_remaining = 0;

    reg [21:0] model_address = 0;

    integer accepted_bursts = 0;
    integer received_words = 0;
    integer burst_words_issued = 0;

    integer expected_len;

    function [15:0] make_data;
        input [21:0] address;
        begin
            make_data = 16'hA500 ^ address[15:0];
        end
    endfunction

    gbc_sdram_dma dut (
        .iCLK(clk),
        .iRESET(reset),
        .iSTART(start),
        .iBASE_ADDRESS(BASE_ADDR),
        .iWORD_COUNT(TOTAL_WORDS),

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

    // Modello dell'handshake SDRAM_ARBITER.
    always @(posedge clk) begin
        if (reset) begin
            model_state <= M_IDLE;

            arbiter_wait <= 1;
            sdram_wait <= 0;

            read_data_valid <= 0;
            read_data <= 0;

            model_remaining <= 0;
            model_address <= 0;

            arbitration_delay <= 0;
            response_delay <= 0;

        end else begin

            read_data_valid <= 0;

            case (model_state)

                M_IDLE: begin
                    arbiter_wait <= 1;
                    sdram_wait <= 0;

                    if (avl_read) begin
                        arbitration_delay <= 3;
                        model_state <= M_ARB;
                    end
                end

                M_ARB: begin
                    arbiter_wait <= 1;
                    sdram_wait <= 0;

                    if (arbitration_delay > 0) begin
                        arbitration_delay <= arbitration_delay - 1;

                    end else begin

                        if (!avl_read)
                            $fatal(1,
                                "READ scomparso durante arbitraggio");

                        if (avl_byte_enable !== 2'b11)
                            $fatal(1,
                                "BYTE ENABLE errato");

                        expected_len =
                            TOTAL_WORDS - burst_words_issued;

                        if (expected_len > MAX_BURST)
                            expected_len = MAX_BURST;

                        if (avl_burst_count !== expected_len)
                            $fatal(1,
                                "Burst errato: atteso %0d, ricevuto %0d",
                                expected_len, avl_burst_count);

                        if (avl_address !==
                            (BASE_ADDR + burst_words_issued))
                            $fatal(1,
                                "Indirizzo burst errato");

                        if (model_remaining != 0)
                            $fatal(1,
                                "Burst precedente non terminato");

                        model_address <= avl_address;
                        model_remaining <= avl_burst_count;

                        burst_words_issued <=
                            burst_words_issued + avl_burst_count;

                        accepted_bursts <= accepted_bursts + 1;

                        // L'arbiter acquisisce internamente la richiesta,
                        // ma la SDRAM è ancora occupata.
                        // WAIT_REQUEST rimane quindi alto.
                        sdram_wait <= 1;
                        arbiter_wait <= 0;

                        model_state <= M_ACCEPTED;
                    end
                end

                M_ACCEPTED: begin
                    // rAVL_WAIT torna alto.
                    // La SDRAM rimane occupata.
                    arbiter_wait <= 1;
                    sdram_wait <= 1;

                    response_delay <= 2;
                    model_state <= M_SEND;
                end

                M_SEND: begin
                    arbiter_wait <= 1;

                    if (response_delay > 0) begin
                        sdram_wait <= 1;
                        response_delay <= response_delay - 1;

                    end else begin
                        sdram_wait <= 0;

                        if (model_remaining > 0) begin
                            read_data <= make_data(model_address);
                            read_data_valid <= 1;

                            model_address <= model_address + 1'b1;
                            model_remaining <= model_remaining - 1;

                        end else begin
                            model_state <= M_IDLE;
                            sdram_wait <= 0;
                        end
                    end
                end

                default: begin
                    model_state <= M_IDLE;
                end

            endcase
        end
    end

    // Controllo dei dati ricevuti dal DMA.
    always @(negedge clk) begin
        if (!reset) begin

            if (data_valid) begin
                if (data_out !==
                    make_data(BASE_ADDR + received_words))
                    $fatal(1,
                        "Dato errato alla parola %0d: %h",
                        received_words, data_out);

                received_words = received_words + 1;
            end

            if (done) begin

                if (received_words != TOTAL_WORDS)
                    $fatal(1,
                        "Parole ricevute: %0d, attese: %0d",
                        received_words, TOTAL_WORDS);

                if (accepted_bursts != 3)
                    $fatal(1,
                        "Burst accettati: %0d, attesi: 3",
                        accepted_bursts);

                if (burst_words_issued != TOTAL_WORDS)
                    $fatal(1,
                        "Totale parole richieste errato");

                if (busy)
                    $fatal(1,
                        "BUSY ancora attivo");

                if (model_remaining != 0)
                    $fatal(1,
                        "Modello SDRAM ancora occupato");

                $display("--------------------------------");
                $display("PASS: TEST DMA + SDRAM_ARBITER");
                $display("Parole ricevute: %0d", received_words);
                $display("Burst accettati: %0d", accepted_bursts);
                $display("Handshake con attesa verificato");
                $display("--------------------------------");

                $finish;
            end
        end
    end

    // Avvio del test.
    initial begin

        repeat (4) @(negedge clk);

        reset = 0;

        repeat (3) @(negedge clk);

        start = 1;

        @(negedge clk);
        start = 0;

    end

    // Timeout.
    initial begin
        #100000;
        $fatal(1,
            "TIMEOUT: test DMA + SDRAM_ARBITER");
    end

endmodule
