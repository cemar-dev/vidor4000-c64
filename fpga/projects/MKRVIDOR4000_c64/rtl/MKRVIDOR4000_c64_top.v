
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

// iRESETn non e' usato: il SAM D21 non lo pilota
always @(posedge wMEM_CLK or negedge wPLL_LOCKED)
begin
    if (!wPLL_LOCKED)
        rRESET_PIPE <= 4'b1111;
    else
        rRESET_PIPE <= {rRESET_PIPE[2:0], 1'b0};
end

wire wSYSTEM_RESET = rRESET_PIPE[3];

// ============================================================
// SDRAM SELF TEST
// Esito su D0 (passata), D1 (OK), D2 (errore)
// Dettagli in seriale su D13 (RX del SAM D21)
// ============================================================

wire [15:0] wSDRAM_DATA_OUT;
wire        wSDRAM_DONE;
wire        wSDRAM_READY;
wire        wSDRAM_INIT_DONE;

wire        wTEST_REQ;
wire        wTEST_WRITE;
wire [21:0] wTEST_ADDR;
wire [15:0] wTEST_DATA;
wire        wTEST_TOGGLE;
wire        wTEST_PASS;
wire        wTEST_FAIL;
wire [31:0] wTEST_ERRORS;
wire [15:0] wTEST_BAD_BITS;
wire [21:0] wTEST_ERR_ADDR;
wire [15:0] wTEST_ERR_EXP;
wire [15:0] wTEST_ERR_GOT;
wire [15:0] wTEST_ERR_AGAIN;
wire [31:0] wTEST_FIRST_ERRORS;

SDRAM_SELFTEST SELFTEST_inst
(
    .iCLK    (wMEM_CLK),
    .iRESET  (wSYSTEM_RESET),
    .oREQ    (wTEST_REQ),
    .oWRITE  (wTEST_WRITE),
    .oADDR   (wTEST_ADDR),
    .oDATA   (wTEST_DATA),
    .iDATA   (wSDRAM_DATA_OUT),
    .iREADY  (wSDRAM_READY & ~wTEST_TOGGLE),   // una sola passata
    .iDONE   (wSDRAM_DONE),
    .oTOGGLE (wTEST_TOGGLE),
    .oPASS   (wTEST_PASS),
    .oFAIL   (wTEST_FAIL),
    .oERRORS   (wTEST_ERRORS),
    .oBAD_BITS (wTEST_BAD_BITS),
    .oERR_ADDR (wTEST_ERR_ADDR),
    .oERR_EXP  (wTEST_ERR_EXP),
    .oERR_GOT  (wTEST_ERR_GOT),
    .oERR_AGAIN    (wTEST_ERR_AGAIN),
    .oFIRST_ERRORS (wTEST_FIRST_ERRORS)
);

// collegamenti CPU <-> RAM
wire        wM_TOGGLE, wM_WRITE, wM_ACK;
wire [15:0] wM_ADDR;
wire [7:0]  wM_WDATA, wM_RDATA;

wire wREPORT_TX;
wire wREPORT_BUSY;
wire wCPU_TX;
wire wCPU_LINE;

SDRAM_REPORT REPORT_inst
(
    .iCLK      (wMEM_CLK),
    .iRESET    (wSYSTEM_RESET),
    .iTOGGLE   (wTEST_TOGGLE),
    .iERRORS   (wTEST_ERRORS),
    .iBAD_BITS (wTEST_BAD_BITS),
    .iERR_ADDR (wTEST_ERR_ADDR),
    .iERR_EXP  (wTEST_ERR_EXP),
    .iERR_GOT  (wTEST_ERR_GOT),
    .iERR_AGAIN    (wTEST_ERR_AGAIN),
    .iFIRST_ERRORS (wTEST_FIRST_ERRORS),
    .iHOLD     (wCPU_LINE),
    .oTX       (wREPORT_TX),
    .oBUSY     (wREPORT_BUSY)
);

assign bMKR_D[0] = wTEST_TOGGLE;
assign bMKR_D[1] = wTEST_PASS;
assign bMKR_D[2] = wTEST_FAIL;

// ============================================================
// CPU 6510 DI PROVA (1 MHz, clock a 24 MHz)
// Esito su D3 (passata), D4 (OK), D5 (errore)
// Seriale condivisa con la SDRAM su D13
// ============================================================

reg [3:0] rCPU_RESET_PIPE;

always @(posedge wCLK24 or negedge wPLL_LOCKED)
begin
    if (!wPLL_LOCKED)
        rCPU_RESET_PIPE <= 4'b1111;
    else
        rCPU_RESET_PIPE <= {rCPU_RESET_PIPE[2:0], 1'b0};
end

// la CPU aspetta che la SDRAM sia stata provata
reg [1:0] rRAM_FREE;

always @(posedge wCLK24)
    rRAM_FREE <= {rRAM_FREE[0], wTEST_TOGGLE};

wire       wWR_SCREEN, wWR_COLOR;
wire [9:0] wWR_ADDR;
wire [7:0] wWR_DATA;
wire [3:0] wBORDER, wBACK;

C64_CPU_TEST CPU_TEST_inst
(
    .iCLK    (wCLK24),
    .iRESET  (rCPU_RESET_PIPE[3] | ~rRAM_FREE[1]),
    .iHOLD   (wREPORT_BUSY),
    .oLINE   (wCPU_LINE),
    .oTOGGLE (bMKR_D[3]),
    .oPASS   (bMKR_D[4]),
    .oFAIL   (bMKR_D[5]),
    .oTX     (wCPU_TX),
    .iSDRAM     ({wTEST_TOGGLE, wTEST_FAIL, wTEST_PASS}),
    .oWR_SCREEN (wWR_SCREEN),
    .oWR_COLOR  (wWR_COLOR),
    .oWR_ADDR   (wWR_ADDR),
    .oWR_DATA   (wWR_DATA),
    .oBORDER    (wBORDER),
    .oBACK      (wBACK),
    .oM_TOGGLE  (wM_TOGGLE),
    .oM_WRITE   (wM_WRITE),
    .oM_ADDR    (wM_ADDR),
    .oM_DATA    (wM_WDATA),
    .iM_ACK     (wM_ACK),
    .iM_DATA    (wM_RDATA)
);

// le due linee a riposo valgono 1
assign bMKR_D[13] = wREPORT_TX & wCPU_TX;

// ============================================================
// SDRAM CONTROLLER
// ============================================================

// ------------------------------------------------------------
// Dopo la prima passata dell'autotest la SDRAM passa alla CPU
// ------------------------------------------------------------

wire        wRAM_REQ;
wire        wRAM_WRITE;
wire [21:0] wRAM_ADDR;
wire [15:0] wRAM_DATA;

C64_RAM RAM_inst
(
    .iCLK        (wMEM_CLK),
    .iRESET      (wSYSTEM_RESET),
    .iTEST_DONE  (wTEST_TOGGLE),
    .iTEST_REQ   (wTEST_REQ),
    .iTEST_WRITE (wTEST_WRITE),
    .iTEST_ADDR  (wTEST_ADDR),
    .iTEST_DATA  (wTEST_DATA),
    .iM_TOGGLE   (wM_TOGGLE),
    .iM_WRITE    (wM_WRITE),
    .iM_ADDR     (wM_ADDR),
    .iM_DATA     (wM_WDATA),
    .oM_ACK      (wM_ACK),
    .oM_DATA     (wM_RDATA),
    .oREQ        (wRAM_REQ),
    .oWRITE      (wRAM_WRITE),
    .oADDR       (wRAM_ADDR),
    .oDATA       (wRAM_DATA),
    .iREADY      (wSDRAM_READY),
    .iDONE       (wSDRAM_DONE),
    .iDATA       (wSDRAM_DATA_OUT)
);

SDRAM_CTRL SDRAM_inst
(
    // Clock e reset
    .iCLK         (wMEM_CLK),
    .iRESET       (wSYSTEM_RESET),

    // Interfaccia utente: autotest, poi CPU
    .iREQ         (wRAM_REQ),
    .iWRITE       (wRAM_WRITE),
    .iADDR        (wRAM_ADDR),
    .iDATA        (wRAM_DATA),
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
// VIDEO: VIC IN MODO TESTO, HDMI 720x576 a 50 Hz
// ============================================================

wire wCLK_PIXEL;
wire wCLK_BIT;
wire wVIDEO_LOCKED;

HDMI_PLL HDMI_PLL_inst
(
    .iCLK       (iCLK),
    .oCLK_PIXEL (wCLK_PIXEL),
    .oCLK_BIT   (wCLK_BIT),
    .oLOCKED    (wVIDEO_LOCKED)
);

reg [3:0] rVIDEO_RESET_PIPE;

always @(posedge wCLK_PIXEL or negedge wVIDEO_LOCKED)
begin
    if (!wVIDEO_LOCKED)
        rVIDEO_RESET_PIPE <= 4'b1111;
    else
        rVIDEO_RESET_PIPE <= {rVIDEO_RESET_PIPE[2:0], 1'b0};
end

wire [7:0] wRED, wGREEN, wBLUE;
wire       wHSYNC, wVSYNC, wDE;

VIC_TEXT VIC_inst
(
    .iCPU_CLK   (wCLK24),
    .iWR_SCREEN (wWR_SCREEN),
    .iWR_COLOR  (wWR_COLOR),
    .iWR_ADDR   (wWR_ADDR),
    .iWR_DATA   (wWR_DATA),
    .iBORDER    (wBORDER),
    .iBACK      (wBACK),
    .iCLK   (wCLK_PIXEL),
    .iRESET (rVIDEO_RESET_PIPE[3]),
    .oRED   (wRED),
    .oGREEN (wGREEN),
    .oBLUE  (wBLUE),
    .oHSYNC (wHSYNC),
    .oVSYNC (wVSYNC),
    .oDE    (wDE)
);

HDMI_TX HDMI_TX_inst
(
    .iCLK_PIXEL (wCLK_PIXEL),
    .iCLK_BIT   (wCLK_BIT),
    .iRESET     (rVIDEO_RESET_PIPE[3]),
    .iRED       (wRED),
    .iGREEN     (wGREEN),
    .iBLUE      (wBLUE),
    .iHSYNC     (wHSYNC),
    .iVSYNC     (wVSYNC),
    .iDE        (wDE),
    .oTMDS      (oHDMI_TX),
    .oTMDS_CLK  (oHDMI_CLK)
);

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
