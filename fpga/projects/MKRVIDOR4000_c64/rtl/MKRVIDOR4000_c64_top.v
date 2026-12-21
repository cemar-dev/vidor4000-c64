
/*
 * Commodore 64 - Arduino MKR Vidor 4000
 * FPGA: Intel Cyclone 10 LP 10CL016YU256C8G
 *
 * Initial hardware top-level.
 */

module MKRVIDOR4000_c64_top
(
    // System
    input         iCLK,
    input         iRESETn,
    input         iSAM_INT,
    output        oSAM_INT,

    // SDRAM
    output        oSDRAM_CLK,
    output [11:0] oSDRAM_ADDR,
    output [1:0]  oSDRAM_BA,
    output        oSDRAM_CASn,
    output        oSDRAM_CKE,
    output        oSDRAM_CSn,
    inout  [15:0] bSDRAM_DQ,
    output [1:0]  oSDRAM_DQM,
    output        oSDRAM_RASn,
    output        oSDRAM_WEn,

    // SAM D21
    inout         bMKR_AREF,
    inout  [6:0]  bMKR_A,
    inout  [14:0] bMKR_D,

    // HDMI
    output [2:0]  oHDMI_TX,
    output        oHDMI_CLK,
    inout         bHDMI_SDA,
    inout         bHDMI_SCL,
    input         iHDMI_HPD,

    // QSPI Flash
    output        oFLASH_SCK,
    output        oFLASH_CS,
    inout         oFLASH_MOSI,
    inout         iFLASH_MISO,
    inout         oFLASH_HOLD,
    inout         oFLASH_WP
);

// ============================================================
// CLOCKS
// ============================================================

wire wCLK24;
wire wCLK120;
wire wMEM_CLK;
wire wFLASH_CLK;
wire wPLL_LOCKED;

// ============================================================
// SYSTEM PLL - ORIGINAL VIDOR 4000
// ============================================================

SYSTEM_PLL PLL_inst
(
    .areset (1'b0),
    .inclk0 (iCLK),
    .c0     (wCLK24),
    .c1     (wCLK120),
    .c2     (wMEM_CLK),
    .c3     (oSDRAM_CLK),
    .c4     (wFLASH_CLK),
    .locked (wPLL_LOCKED)
);

// ============================================================
// SYSTEM RESET
// Asynchronous assertion, synchronous release
// ============================================================

reg [3:0] rRESET_PIPE;

always @(posedge wMEM_CLK or negedge iRESETn or negedge wPLL_LOCKED)
begin
    if (!iRESETn || !wPLL_LOCKED)
        rRESET_PIPE <= 4'b1111;
    else
        rRESET_PIPE <= {rRESET_PIPE[2:0], 1'b0};
end

wire wSYSTEM_RESET = rRESET_PIPE[3];

// ============================================================
// SDRAM CONTROLLER
// ============================================================

wire [15:0] wSDRAM_DATA_OUT;
wire        wSDRAM_DONE;
wire        wSDRAM_READY;
wire        wSDRAM_INIT_DONE;

SDRAM_CTRL SDRAM_inst
(
    // Clock e reset
    .iCLK         (wMEM_CLK),
    .iRESET       (wSYSTEM_RESET),

    // Interfaccia utente temporaneamente inattiva
    .iREQ         (1'b0),
    .iWRITE       (1'b0),
    .iADDR        (22'd0),
    .iDATA        (16'd0),
    .iBYTE_ENABLE (2'b11),

    // Segnali di stato
    .oDATA        (wSDRAM_DATA_OUT),
    .oDONE        (wSDRAM_DONE),
    .oREADY       (wSDRAM_READY),
    .oINIT_DONE   (wSDRAM_INIT_DONE),

    // Collegamento fisico SDRAM
    .oSDRAM_ADDR  (oSDRAM_ADDR),
    .oSDRAM_BA    (oSDRAM_BA),
    .oSDRAM_CKE   (oSDRAM_CKE),
    .oSDRAM_CS_n  (oSDRAM_CSn),
    .oSDRAM_RAS_n (oSDRAM_RASn),
    .oSDRAM_CAS_n (oSDRAM_CASn),
    .oSDRAM_WE_n  (oSDRAM_WEn),
    .oSDRAM_DQM   (oSDRAM_DQM),
    .bSDRAM_DQ    (bSDRAM_DQ)
);

// ============================================================
// HDMI - DISABLED UNTIL VIDEO CONTROLLER IMPLEMENTATION
// ============================================================

assign oHDMI_TX  = 3'b000;
assign oHDMI_CLK = 1'b0;

assign bHDMI_SDA = 1'bz;
assign bHDMI_SCL = 1'bz;

// ============================================================
// FLASH - DISABLED UNTIL FLASH CONTROLLER IMPLEMENTATION
// ============================================================

assign oFLASH_SCK  = 1'b0;
assign oFLASH_CS   = 1'b1;
assign oFLASH_MOSI = 1'bz;
assign oFLASH_HOLD = 1'b1;
assign oFLASH_WP   = 1'b1;

// ============================================================
// SAM D21
// ============================================================

assign oSAM_INT = 1'b0;

endmodule
