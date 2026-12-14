
`timescale 1ns/1ps

module tb_gbc_sdram_dma_arbiter;

    localparam BASE_ADDR = 22'h001234;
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

    integer accepted_requests = 0;
    integer received_words = 0;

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
        .iWORD_COUNT(16'd130),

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

    // Modello semplificato dell'handshake SDRAM_ARBITER.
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
                        arbitration_delay <=
                            arbitration_delay - 1;

                    end else begin

                        if (!avl_read)
                            $fatal(1,
                                "READ scomparso durante arbitraggio");

                        if (avl_address !== BASE_ADDR)
                            $fatal(1,
                                "Indirizzo iniziale errato");

                        if (avl_burst_count !== 6'd63)
                            $fatal(1,
                                "Lunghezza primo burst errata");

                        if (avl_byte_enable !== 2'b11)
                            $fatal(1,
                                "BYTE ENABLE errato");

                        // L'arbiter acquisisce internamente
                        // la richiesta del DMA.
                        model_address <= avl_address;
                        model_remaining <= avl_burst_count;

                        accepted_requests <=
                            accepted_requests + 1;

                        // rAVL_WAIT diventa zero,
                        // ma iSDRAM_WAIT_REQUEST resta alto.
                        // WAIT_REQUEST esterno resta quindi alto.
                        arbiter_wait <= 0;
                        sdram_wait <= 1;

                        model_state <= M_ACCEPTED;
                    end
                end

                M_ACCEPTED: begin

                    // L'arbiter riporta rAVL_WAIT a uno.
                    // La SDRAM è ancora occupata.
                    arbiter_wait <= 1;
                    sdram_wait <= 1;

                    response_delay <= 2;
                    model_state <= M_SEND;

                end

                M_SEND: begin

                    arbiter_wait <= 1;

                    if (response_delay > 0) begin

                        sdram_wait <= 1;
                        response_delay <=
                            response_delay - 1;

                    end else begin

                        sdram_wait <= 0;

                        if (model_remaining > 0) begin

                            read_data <= make_data(model_address);
                            read_data_valid <= 1;

                            model_address <=
                                model_address + 1'b1;

                            model_remaining <=
                                model_remaining - 1;

                        end
                    end
                end

                default: begin
                    model_state <= M_IDLE;
                end

            endcase
        end
    end

    // Verifica del comportamento del DMA.
    always @(negedge clk) begin

        if (!reset) begin

            if (read_data_valid) begin

                if (accepted_requests != 1)
                    $fatal(1,
                        "Numero richieste accettate errato");

                if (read_data !== make_data(BASE_ADDR))
                    $fatal(1,
                        "Primo dato SDRAM errato");

                if (wait_request !== 1'b1)
                    $fatal(1,
                        "WAIT_REQUEST non risulta alto");

                if (avl_read !== 1'b1)
                    $fatal(1,
                        "READ non e' rimasto attivo");

                if (data_valid !== 1'b0)
                    $fatal(1,
                        "Il DMA ha accettato il dato inaspettatamente");

                if (done)
                    $fatal(1,
                        "DONE inatteso");

                $display("----------------------------------------");
                $display("TEST DIAGNOSTICO COMPLETATO");
                $display("Richiesta acquisita dall'arbiter: SI");
                $display("Primo dato SDRAM restituito: SI");
                $display("WAIT_REQUEST esterno: ALTO");
                $display("DMA ancora in ISSUE: SI");
                $display("Dato perso dal DMA: SI");
                $display("----------------------------------------");
                $display("PROBLEMA HANDSHAKE CONFERMATO");
                $display("----------------------------------------");

                $finish;
            end

        end
    end

    // Avvio.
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
            "TIMEOUT: nessun dato SDRAM restituito");
    end

endmodule
