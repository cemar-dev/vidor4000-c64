
module gbc_sdram_dma #(
    parameter ADDRESS_BITS = 22,
    parameter MAX_BURST = 63
)(
    input  wire                    iCLK,
    input  wire                    iRESET,

    // Comando DMA
    input  wire                    iSTART,
    input  wire [ADDRESS_BITS-1:0] iBASE_ADDRESS,
    input  wire [15:0]             iWORD_COUNT,

    // Master Avalon SDRAM
    output wire [ADDRESS_BITS-1:0] oAVL_ADDRESS,
    output wire                    oAVL_READ,
    output wire [5:0]               oAVL_BURST_COUNT,
    input  wire                    iAVL_WAIT_REQUEST,
    input  wire [15:0]              iAVL_READ_DATA,
    input  wire                    iAVL_READ_DATA_VALID,

    // Stream dati
    output wire [15:0]              oDATA,
    output wire                    oDATA_VALID,
    output reg                     oBUSY,
    output reg                     oDONE
);

    localparam IDLE    = 2'd0;
    localparam ISSUE   = 2'd1;
    localparam RECEIVE = 2'd2;

    reg [1:0] state;

    reg [ADDRESS_BITS-1:0] address;
    reg [15:0] words_remaining;
    reg [15:0] burst_remaining;
    reg [5:0] burst_length;

    assign oAVL_ADDRESS = address;
    assign oAVL_READ = (state == ISSUE);
    assign oAVL_BURST_COUNT = burst_length;

    assign oDATA = iAVL_READ_DATA;
    assign oDATA_VALID =
        (state == RECEIVE) && iAVL_READ_DATA_VALID;

    always @(posedge iCLK) begin

        if (iRESET) begin
            state <= IDLE;
            address <= 0;
            words_remaining <= 0;
            burst_remaining <= 0;
            burst_length <= 0;
            oBUSY <= 0;
            oDONE <= 0;
        end else begin

            oDONE <= 0;

            case (state)

                IDLE: begin
                    oBUSY <= 0;

                    if (iSTART) begin
                        if (iWORD_COUNT == 0) begin
                            oDONE <= 1;
                        end else begin
                            address <= iBASE_ADDRESS;
                            words_remaining <= iWORD_COUNT;
                            oBUSY <= 1;
                            state <= ISSUE;
                        end
                    end
                end

                ISSUE: begin

                    if (!iAVL_WAIT_REQUEST) begin

                        if (words_remaining > MAX_BURST)
                            burst_length <= MAX_BURST;
                        else
                            burst_length <= words_remaining[5:0];

                        if (words_remaining > MAX_BURST)
                            burst_remaining <= MAX_BURST;
                        else
                            burst_remaining <= words_remaining;

                        address <= address +
                            ((words_remaining > MAX_BURST) ?
                             MAX_BURST : words_remaining);

                        state <= RECEIVE;
                    end

                end

                RECEIVE: begin

                    if (iAVL_READ_DATA_VALID) begin

                        words_remaining <= words_remaining - 1'b1;
                        burst_remaining <= burst_remaining - 1'b1;

                        if (burst_remaining == 1) begin

                            if (words_remaining == 1) begin
                                state <= IDLE;
                                oBUSY <= 0;
                                oDONE <= 1;
                            end else begin
                                state <= ISSUE;
                            end

                        end

                    end

                end

                default: begin
                    state <= IDLE;
                    oBUSY <= 0;
                end

            endcase
        end
    end

endmodule
