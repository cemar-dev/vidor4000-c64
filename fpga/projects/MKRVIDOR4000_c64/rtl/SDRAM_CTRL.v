
/*
 * Commodore 64 - Arduino MKR Vidor 4000
 *
 * SDRAM controller - Alliance Memory AS4C4M16SA
 * Clock: 100 MHz
 * Data bus: 16 bit
 * Capacity: 4M x 16 bit = 8 MB
 *
 * Address mapping:
 * [21:20] = Bank
 * [19:8]  = Row
 * [7:0]   = Column
 *
 * Single-word access, burst length 1, CAS latency 2.
 *
 * IMPORTANT:
 * This is the first controller implementation.
 * It must be simulated and timing-verified before hardware use.
 */

module SDRAM_CTRL
(
    input             iCLK,
    input             iRESET,

    // User interface
    input             iREQ,
    input             iWRITE,
    input      [21:0] iADDR,
    input      [15:0] iDATA,
    input      [1:0]  iBYTE_ENABLE,

    output reg [15:0] oDATA,
    output reg        oDONE,
    output            oREADY,
    output reg        oINIT_DONE,

    // SDRAM interface
    output reg [11:0] oSDRAM_ADDR,
    output reg [1:0]  oSDRAM_BA,
    output reg        oSDRAM_CKE,
    output reg        oSDRAM_CS_n,
    output reg        oSDRAM_RAS_n,
    output reg        oSDRAM_CAS_n,
    output reg        oSDRAM_WE_n,
    output reg [1:0]  oSDRAM_DQM,

    inout      [15:0] bSDRAM_DQ
);

    // --------------------------------------------------------
    // Timing parameters at 100 MHz (10 ns per clock)
    // Conservative cycle counts for the -7 device.
    // --------------------------------------------------------

    localparam [15:0] INIT_WAIT_CYCLES = 16'd20000; // 200 us

    localparam [15:0] T_RP_CYCLES      = 16'd3;     // 21 ns
    localparam [15:0] T_RCD_CYCLES     = 16'd3;     // 21 ns
    localparam [15:0] T_RFC_CYCLES     = 16'd7;     // >= 63 ns
    localparam [15:0] T_MRD_CYCLES     = 16'd2;
    localparam [15:0] T_RECOVERY       = 16'd8;

    localparam [10:0] REFRESH_INTERVAL = 11'd1560;

    // --------------------------------------------------------
    // SDRAM commands
    // --------------------------------------------------------

    localparam [3:0] CMD_LOAD_MODE = 4'b0000;
    localparam [3:0] CMD_REFRESH  = 4'b0001;
    localparam [3:0] CMD_PRECHARGE= 4'b0010;
    localparam [3:0] CMD_ACTIVE   = 4'b0011;
    localparam [3:0] CMD_READ     = 4'b0101;
    localparam [3:0] CMD_WRITE    = 4'b0100;
    localparam [3:0] CMD_NOP      = 4'b0111;

    // --------------------------------------------------------
    // State machine
    // --------------------------------------------------------

    localparam [3:0]
        ST_POWER_WAIT = 4'd0,
        ST_CKE_WAIT   = 4'd1,
        ST_PRECHARGE  = 4'd2,
        ST_PRE_WAIT   = 4'd3,
        ST_EMR        = 4'd4,
        ST_EMR_WAIT   = 4'd5,
        ST_MRS        = 4'd6,
        ST_MRS_WAIT   = 4'd7,
        ST_INIT_REF1  = 4'd8,
        ST_REF1_WAIT  = 4'd9,
        ST_INIT_REF2  = 4'd10,
        ST_REF2_WAIT  = 4'd11,
        ST_IDLE       = 4'd12,
        ST_ACTIVE     = 4'd13,
        ST_RCD_WAIT   = 4'd14,
        ST_ACCESS     = 4'd15;

    localparam [2:0]
        OP_NONE     = 3'd0,
        OP_READ     = 3'd1,
        OP_WRITE    = 3'd2,
        OP_READ_WAIT= 3'd3,
        OP_WRITE_DATA=3'd4,
        OP_RECOVER  = 3'd5,
        OP_REFRESH  = 3'd6,
        OP_REFRESH_WAIT=3'd7;

    reg [3:0] rSTATE;
    reg [2:0] rOP_STATE;

    reg [15:0] rTIMER;
    reg [10:0] rREFRESH_TIMER;

    reg [21:0] rADDR;
    reg [15:0] rWRITE_DATA;
    reg [1:0]  rBYTE_ENABLE;
    reg        rWRITE;

    reg [15:0] rDQ_OUT;
    reg        rDQ_OE;

    wire [15:0] wDQ_IN;

    assign bSDRAM_DQ = rDQ_OE ? rDQ_OUT : 16'hzzzz;
    assign wDQ_IN = bSDRAM_DQ;

    assign oREADY = oINIT_DONE &&
                    (rSTATE == ST_IDLE) &&
                    (rOP_STATE == OP_NONE);

    // --------------------------------------------------------
    // Command output helper
    // --------------------------------------------------------

    task set_command;
        input [3:0] command;
        begin
            {oSDRAM_CS_n,
             oSDRAM_RAS_n,
             oSDRAM_CAS_n,
             oSDRAM_WE_n} <= command;
        end
    endtask

    // --------------------------------------------------------
    // Main controller
    // --------------------------------------------------------

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rSTATE         <= ST_POWER_WAIT;
            rOP_STATE      <= OP_NONE;

            rTIMER         <= INIT_WAIT_CYCLES;
            rREFRESH_TIMER <= 11'd0;

            rADDR           <= 22'd0;
            rWRITE_DATA     <= 16'd0;
            rBYTE_ENABLE    <= 2'b11;
            rWRITE          <= 1'b0;

            rDQ_OUT         <= 16'd0;
            rDQ_OE          <= 1'b0;

            oDATA           <= 16'd0;
            oDONE           <= 1'b0;
            oINIT_DONE      <= 1'b0;

            oSDRAM_ADDR     <= 12'd0;
            oSDRAM_BA       <= 2'b00;
            oSDRAM_CKE      <= 1'b0;
            oSDRAM_CS_n     <= 1'b0;
            oSDRAM_RAS_n    <= 1'b1;
            oSDRAM_CAS_n    <= 1'b1;
            oSDRAM_WE_n     <= 1'b1;
            oSDRAM_DQM      <= 2'b11;
        end
        else
        begin
            oDONE <= 1'b0;

            // Default command: NOP
            set_command(CMD_NOP);

            // Default: FPGA releases the data bus
            rDQ_OE <= 1'b0;

            // ------------------------------------------------
            // Initialization sequence
            // ------------------------------------------------

            case (rSTATE)

                ST_POWER_WAIT:
                begin
                    oSDRAM_CKE <= 1'b0;
                    oSDRAM_DQM <= 2'b11;

                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oSDRAM_CKE <= 1'b1;
                        rTIMER <= 16'd2;
                        rSTATE <= ST_CKE_WAIT;
                    end
                end

                ST_CKE_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        rSTATE <= ST_PRECHARGE;
                    end
                end

                ST_PRECHARGE:
                begin
                    set_command(CMD_PRECHARGE);
                    oSDRAM_ADDR <= 12'b000001000000;
                    oSDRAM_BA <= 2'b00;

                    rTIMER <= T_RP_CYCLES;
                    rSTATE <= ST_PRE_WAIT;
                end

                ST_PRE_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_EMR;
                end

                // Extended Mode Register:
                // BA=01, full drive strength.
                ST_EMR:
                begin
                    set_command(CMD_LOAD_MODE);
                    oSDRAM_BA <= 2'b01;
                    oSDRAM_ADDR <= 12'b0;

                    rTIMER <= T_MRD_CYCLES;
                    rSTATE <= ST_EMR_WAIT;
                end

                ST_EMR_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_MRS;
                end

                // Mode Register:
                // Burst length 1
                // Sequential burst
                // CAS latency 2
                // Write burst single
                ST_MRS:
                begin
                    set_command(CMD_LOAD_MODE);
                    oSDRAM_BA <= 2'b00;
                    oSDRAM_ADDR <= 12'h220;

                    rTIMER <= T_MRD_CYCLES;
                    rSTATE <= ST_MRS_WAIT;
                end

                ST_MRS_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_INIT_REF1;
                end

                ST_INIT_REF1:
                begin
                    set_command(CMD_REFRESH);
                    rTIMER <= T_RFC_CYCLES;
                    rSTATE <= ST_REF1_WAIT;
                end

                ST_REF1_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_INIT_REF2;
                end

                ST_INIT_REF2:
                begin
                    set_command(CMD_REFRESH);
                    rTIMER <= T_RFC_CYCLES;
                    rSTATE <= ST_REF2_WAIT;
                end

                ST_REF2_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oSDRAM_DQM <= 2'b00;
                        oINIT_DONE <= 1'b1;
                        rREFRESH_TIMER <= 11'd0;
                        rSTATE <= ST_IDLE;
                    end
                end

                // ------------------------------------------------
                // Normal operation
                // ------------------------------------------------

                ST_IDLE:
                begin
                    if (rREFRESH_TIMER < REFRESH_INTERVAL)
                        rREFRESH_TIMER <= rREFRESH_TIMER + 1'b1;

                    if (rREFRESH_TIMER >= REFRESH_INTERVAL)
                    begin
                        set_command(CMD_REFRESH);
                        rTIMER <= T_RFC_CYCLES;
                        rOP_STATE <= OP_REFRESH_WAIT;
                    end
                    else if (iREQ)
                    begin
                        rADDR        <= iADDR;
                        rWRITE_DATA  <= iDATA;
                        rBYTE_ENABLE <= iBYTE_ENABLE;
                        rWRITE       <= iWRITE;

                        rSTATE <= ST_ACTIVE;
                    end
                end

                ST_ACTIVE:
                begin
                    set_command(CMD_ACTIVE);

                    oSDRAM_BA <= rADDR[21:20];
                    oSDRAM_ADDR <= rADDR[19:8];

                    rTIMER <= T_RCD_CYCLES;
                    rSTATE <= ST_RCD_WAIT;
                end

                ST_RCD_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_ACCESS;
                end

                ST_ACCESS:
                begin
                    if (rWRITE)
                    begin
                        set_command(CMD_WRITE);

                        oSDRAM_BA <= rADDR[21:20];
                        oSDRAM_ADDR <= {1'b1, 1'b0, 2'b00,
                                        rADDR[7:0]};

                        rOP_STATE <= OP_WRITE_DATA;
                    end
                    else
                    begin
                        set_command(CMD_READ);

                        oSDRAM_BA <= rADDR[21:20];
                        oSDRAM_ADDR <= {1'b1, 1'b0, 2'b00,
                                        rADDR[7:0]};

                        rTIMER <= 16'd2;
                        rOP_STATE <= OP_READ_WAIT;
                    end

                    rSTATE <= ST_IDLE;
                end

                default:
                begin
                    rSTATE <= ST_POWER_WAIT;
                    oINIT_DONE <= 1'b0;
                end

            endcase

            // ------------------------------------------------
            // Access operation sequencer
            // ------------------------------------------------

            case (rOP_STATE)

                OP_NONE:
                begin
                end

                OP_READ_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oDATA <= wDQ_IN;
                        oDONE <= 1'b1;

                        rTIMER <= T_RECOVERY;
                        rOP_STATE <= OP_RECOVER;
                    end
                end

                OP_WRITE_DATA:
                begin
                    rDQ_OUT <= rWRITE_DATA;
                    rDQ_OE <= 1'b1;

                    oSDRAM_DQM <= ~rBYTE_ENABLE;

                    rTIMER <= T_RECOVERY;
                    rOP_STATE <= OP_RECOVER;
                end

                OP_RECOVER:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oSDRAM_DQM <= 2'b00;
                        oDONE <= 1'b1;
                        rOP_STATE <= OP_NONE;
                    end
                end

                OP_REFRESH_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        rREFRESH_TIMER <= 11'd0;
                        rOP_STATE <= OP_NONE;
                    end
                end

                default:
                begin
                    rOP_STATE <= OP_NONE;
                end

            endcase
        end
    end

endmodule
