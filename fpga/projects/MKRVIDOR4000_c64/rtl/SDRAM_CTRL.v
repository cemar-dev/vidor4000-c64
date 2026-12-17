
/*
 * Commodore 64 - Arduino MKR Vidor 4000
 *
 * SDRAM Controller
 * Device: Alliance Memory AS4C4M16SA-7BCN
 * Clock: 100 MHz
 * Capacity: 4M x 16 bit = 8 MB
 *
 * Single word access
 * Burst length: 1
 * CAS latency: 2
 * Auto-precharge after each access
 *
 * Address mapping:
 * [21:20] Bank
 * [19:8]  Row
 * [7:0]   Column
 *
 * This module requires simulation and hardware timing
 * verification before being connected to the top-level.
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
    // Timing: 100 MHz = 10 ns
    // Conservative cycle counts for the -7 device.
    // --------------------------------------------------------

    localparam [15:0] INIT_WAIT = 16'd20000; // 200 us
    localparam [15:0] T_RP      = 16'd3;
    localparam [15:0] T_RCD     = 16'd3;
    localparam [15:0] T_RFC     = 16'd7;
    localparam [15:0] T_MRD     = 16'd2;

    // 15.6 us at 100 MHz
    localparam [10:0] REFRESH_INTERVAL = 11'd1560;

    // --------------------------------------------------------
    // SDRAM commands
    // {CS#, RAS#, CAS#, WE#}
    // --------------------------------------------------------

    localparam [3:0] CMD_NOP       = 4'b0111;
    localparam [3:0] CMD_PRECHARGE = 4'b0010;
    localparam [3:0] CMD_REFRESH   = 4'b0001;
    localparam [3:0] CMD_MODE      = 4'b0000;
    localparam [3:0] CMD_ACTIVE    = 4'b0011;
    localparam [3:0] CMD_READ      = 4'b0101;
    localparam [3:0] CMD_WRITE     = 4'b0100;

    // --------------------------------------------------------
    // State machine
    // --------------------------------------------------------

    localparam [4:0]
        ST_POWER_WAIT  = 5'd0,
        ST_PRECHARGE   = 5'd1,
        ST_PRE_WAIT    = 5'd2,
        ST_EMRS        = 5'd3,
        ST_EMRS_WAIT   = 5'd4,
        ST_MRS         = 5'd5,
        ST_MRS_WAIT    = 5'd6,
        ST_REFRESH1    = 5'd7,
        ST_REFRESH1_WAIT = 5'd8,
        ST_REFRESH2    = 5'd9,
        ST_REFRESH2_WAIT = 5'd10,
        ST_IDLE        = 5'd11,
        ST_ACTIVE      = 5'd12,
        ST_RCD_WAIT    = 5'd13,
        ST_READ_CMD    = 5'd14,
        ST_READ_WAIT   = 5'd15,
        ST_WRITE_SETUP = 5'd16,
        ST_WRITE_CMD   = 5'd17,
        ST_RECOVER     = 5'd18,
        ST_REFRESH_CMD = 5'd19,
        ST_REFRESH_WAIT = 5'd20;

    reg [4:0]  rSTATE;
    reg [15:0] rTIMER;

    reg [10:0] rREFRESH_COUNT;

    reg [21:0] rADDR;
    reg [15:0] rWRITE_DATA;
    reg [1:0]  rBYTE_ENABLE;
    reg        rWRITE;

    reg        rREQ_ARMED;

    reg [15:0] rDQ_OUT;
    reg        rDQ_OE;

    wire [15:0] wDQ_IN;

    assign bSDRAM_DQ = rDQ_OE ? rDQ_OUT : 16'hzzzz;
    assign wDQ_IN = bSDRAM_DQ;

    assign oREADY =
        oINIT_DONE &&
        (rSTATE == ST_IDLE) &&
        (rREFRESH_COUNT < REFRESH_INTERVAL) &&
        rREQ_ARMED;

    // --------------------------------------------------------
    // SDRAM command and bus outputs
    // --------------------------------------------------------

    always @*
    begin
        // Default: NOP
        {oSDRAM_CS_n,
         oSDRAM_RAS_n,
         oSDRAM_CAS_n,
         oSDRAM_WE_n} = CMD_NOP;

        oSDRAM_ADDR = 12'd0;
        oSDRAM_BA   = 2'b00;
        oSDRAM_CKE  = 1'b1;
        oSDRAM_DQM  = oINIT_DONE ? 2'b00 : 2'b11;

        rDQ_OUT = rWRITE_DATA;
        rDQ_OE  = 1'b0;

        case (rSTATE)

            ST_POWER_WAIT:
            begin
                oSDRAM_CKE = 1'b0;
                oSDRAM_DQM = 2'b11;
            end

            ST_PRECHARGE:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_PRECHARGE;

                // A10 = 1: Precharge All
                oSDRAM_ADDR[10] = 1'b1;
            end

            ST_EMRS:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_MODE;

                // Extended Mode Register
                oSDRAM_BA = 2'b01;
                oSDRAM_ADDR = 12'h000;
            end

            ST_MRS:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_MODE;

                // BL=1, sequential, CL=2,
                // single-location write burst
                oSDRAM_BA = 2'b00;
                oSDRAM_ADDR = 12'h220;
            end

            ST_REFRESH1,
            ST_REFRESH2,
            ST_REFRESH_CMD:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_REFRESH;
            end

            ST_ACTIVE:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_ACTIVE;

                oSDRAM_BA   = rADDR[21:20];
                oSDRAM_ADDR = rADDR[19:8];
            end

            ST_READ_CMD:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_READ;

                oSDRAM_BA = rADDR[21:20];

                // A10 = 1: Auto-precharge
                oSDRAM_ADDR = {1'b0, 1'b1, 2'b00, rADDR[7:0]};
            end

            ST_WRITE_SETUP:
            begin
                rDQ_OE = 1'b1;
                oSDRAM_DQM = ~rBYTE_ENABLE;
            end

            ST_WRITE_CMD:
            begin
                {oSDRAM_CS_n,
                 oSDRAM_RAS_n,
                 oSDRAM_CAS_n,
                 oSDRAM_WE_n} = CMD_WRITE;

                oSDRAM_BA = rADDR[21:20];

                // A10 = 1: Auto-precharge
                oSDRAM_ADDR = {1'b0, 1'b1, 2'b00, rADDR[7:0]};

                rDQ_OE = 1'b1;
                oSDRAM_DQM = ~rBYTE_ENABLE;
            end

            default:
            begin
            end

        endcase
    end

    // --------------------------------------------------------
    // Sequential controller
    // --------------------------------------------------------

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rSTATE         <= ST_POWER_WAIT;
            rTIMER         <= INIT_WAIT;

            rREFRESH_COUNT <= 11'd0;

            rADDR          <= 22'd0;
            rWRITE_DATA    <= 16'd0;
            rBYTE_ENABLE   <= 2'b11;
            rWRITE         <= 1'b0;

            rREQ_ARMED     <= 1'b1;

            oDATA          <= 16'd0;
            oDONE          <= 1'b0;
            oINIT_DONE     <= 1'b0;
        end
        else
        begin
            oDONE <= 1'b0;

            // ------------------------------------------------
            // Refresh interval counter
            // ------------------------------------------------

            if (oINIT_DONE &&
                (rSTATE != ST_REFRESH_CMD) &&
                (rSTATE != ST_REFRESH_WAIT) &&
                (rREFRESH_COUNT < REFRESH_INTERVAL))
            begin
                rREFRESH_COUNT <= rREFRESH_COUNT + 1'b1;
            end

            // Rearm request input after it returns LOW
            if (!iREQ)
                rREQ_ARMED <= 1'b1;

            // ------------------------------------------------
            // State machine
            // ------------------------------------------------

            case (rSTATE)

                // --------------------------------------------
                // Power-up wait: 200 us
                // --------------------------------------------

                ST_POWER_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_PRECHARGE;
                end

                // --------------------------------------------
                // Precharge all banks
                // --------------------------------------------

                ST_PRECHARGE:
                begin
                    rTIMER <= T_RP;
                    rSTATE <= ST_PRE_WAIT;
                end

                ST_PRE_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        rTIMER <= T_MRD;
                        rSTATE <= ST_EMRS;
                    end
                end

                // --------------------------------------------
                // Extended Mode Register
                // --------------------------------------------

                ST_EMRS:
                begin
                    rTIMER <= T_MRD;
                    rSTATE <= ST_EMRS_WAIT;
                end

                ST_EMRS_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_MRS;
                end

                // --------------------------------------------
                // Mode Register
                // --------------------------------------------

                ST_MRS:
                begin
                    rTIMER <= T_MRD;
                    rSTATE <= ST_MRS_WAIT;
                end

                ST_MRS_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_REFRESH1;
                end

                // --------------------------------------------
                // Two initialization refresh cycles
                // --------------------------------------------

                ST_REFRESH1:
                begin
                    rTIMER <= T_RFC;
                    rSTATE <= ST_REFRESH1_WAIT;
                end

                ST_REFRESH1_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_REFRESH2;
                end

                ST_REFRESH2:
                begin
                    rTIMER <= T_RFC;
                    rSTATE <= ST_REFRESH2_WAIT;
                end

                ST_REFRESH2_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oINIT_DONE <= 1'b1;
                        rREFRESH_COUNT <= 11'd0;
                        rSTATE <= ST_IDLE;
                    end
                end

                // --------------------------------------------
                // Idle and request acceptance
                // --------------------------------------------

                ST_IDLE:
                begin
                    if (rREFRESH_COUNT >= REFRESH_INTERVAL)
                    begin
                        rSTATE <= ST_REFRESH_CMD;
                    end
                    else if (iREQ && rREQ_ARMED)
                    begin
                        rADDR        <= iADDR;
                        rWRITE_DATA  <= iDATA;
                        rBYTE_ENABLE <= iBYTE_ENABLE;
                        rWRITE       <= iWRITE;

                        rREQ_ARMED <= 1'b0;
                        rSTATE <= ST_ACTIVE;
                    end
                end

                // --------------------------------------------
                // Activate row
                // --------------------------------------------

                ST_ACTIVE:
                begin
                    rTIMER <= T_RCD;
                    rSTATE <= ST_RCD_WAIT;
                end

                ST_RCD_WAIT:
                begin
                    if (rTIMER > 1)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        if (rWRITE)
                            rSTATE <= ST_WRITE_SETUP;
                        else
                            rSTATE <= ST_READ_CMD;
                    end
                end

                // --------------------------------------------
                // Read
                // --------------------------------------------

                ST_READ_CMD:
                begin
                    // CAS latency = 2
                    // Campionamento FPGA un ciclo dopo la disponibilità del dato
                    rTIMER <= 16'd2;
                    rSTATE <= ST_READ_WAIT;
                end

                ST_READ_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oDATA <= wDQ_IN;
                        rTIMER <= 16'd6;
                        rSTATE <= ST_RECOVER;
                    end
                end

                // --------------------------------------------
                // Write
                // Data is driven one full cycle before
                // the WRITE command is sampled.
                // --------------------------------------------

                ST_WRITE_SETUP:
                begin
                    rSTATE <= ST_WRITE_CMD;
                end

                ST_WRITE_CMD:
                begin
                    rTIMER <= 16'd8;
                    rSTATE <= ST_RECOVER;
                end

                // --------------------------------------------
                // Wait for auto-precharge and recovery
                // --------------------------------------------

                ST_RECOVER:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                    begin
                        oDONE <= 1'b1;
                        rSTATE <= ST_IDLE;
                    end
                end

                // --------------------------------------------
                // Periodic auto-refresh
                // --------------------------------------------

                ST_REFRESH_CMD:
                begin
                    rTIMER <= T_RFC;
                    rREFRESH_COUNT <= 11'd0;
                    rSTATE <= ST_REFRESH_WAIT;
                end

                ST_REFRESH_WAIT:
                begin
                    if (rTIMER != 0)
                        rTIMER <= rTIMER - 1'b1;
                    else
                        rSTATE <= ST_IDLE;
                end

                default:
                begin
                    rSTATE <= ST_POWER_WAIT;
                    rTIMER <= INIT_WAIT;
                    oINIT_DONE <= 1'b0;
                end

            endcase
        end
    end

endmodule
