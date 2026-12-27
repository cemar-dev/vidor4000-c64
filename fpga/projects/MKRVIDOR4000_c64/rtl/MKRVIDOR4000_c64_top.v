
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
    .iHOLD     (1'b0),
    .oTX       (bMKR_D[13]),
    .oBUSY     ()
);

assign bMKR_D[0] = wTEST_TOGGLE;
assign bMKR_D[1] = wTEST_PASS;
assign bMKR_D[2] = wTEST_FAIL;

// ============================================================
// C64: ROM dal SAM D21 (seriale su D14), poi parte la CPU
// Sulla stessa seriale arriva poi la tastiera. D3 = ROM caricate. D4, D5, D8-D10 restano liberi per la
// MKR MEM Shield (microSD)
// ============================================================

reg [3:0] rCPU_RESET_PIPE;

always @(posedge wCLK24 or negedge wPLL_LOCKED)
begin
    if (!wPLL_LOCKED)
        rCPU_RESET_PIPE <= 4'b1111;
    else
        rCPU_RESET_PIPE <= {rCPU_RESET_PIPE[2:0], 1'b0};
end

// la CPU aspetta anche la prova della SDRAM
reg [1:0] rRAM_FREE;

always @(posedge wCLK24)
    rRAM_FREE <= {rRAM_FREE[0], wTEST_TOGGLE};

wire        wROM_WR;
wire [14:0] wROM_ADDR;
wire [7:0]  wROM_DATA;
wire        wROM_LOADED;
wire        wRX_VALID;
wire [7:0]  wRX_BYTE;

ROM_LOADER LOADER_inst
(
    .iCLK    (wCLK24),
    .iRESET  (rCPU_RESET_PIPE[3]),
    .iRX     (bMKR_D[14]),
    .oWR     (wROM_WR),
    .oADDR   (wROM_ADDR),
    .oDATA   (wROM_DATA),
    .oLOADED (wROM_LOADED),
    .oVALID  (wRX_VALID),
    .oBYTE   (wRX_BYTE)
);

wire [63:0] wKEYS;
wire        wRESTORE;
wire        wC64_RESET;
wire        wPAUSE;
wire [4:0]  wJOY1, wJOY2;
wire        wFRAME;
wire [7:0]  wD011, wD016, wD018;
wire [1:0]  wVIC_BANK;
wire [3:0]  wBACK1, wBACK2, wBACK3;
wire        wLINE_REQ;
wire [7:0]  wLINE;
wire        wV_REQ, wV_DONE;
wire [15:0] wV_ADDR;
wire [7:0]  wV_DATA;
wire        wLB_WE;
wire [6:0]  wLB_ADDR;
wire [15:0] wLB_DATA;
wire [19:0] wMODE0, wMODE1;
wire [71:0] wSPR_X;
wire [63:0] wSPR_Y;
wire [7:0]  wSPR_EN, wSPR_YEXP, wSPR_PRIO, wSPR_MC, wSPR_XEXP;
wire [3:0]  wSPR_MC0, wSPR_MC1;
wire [31:0] wSPR_COL;
wire        wSP_WE;
wire [3:0]  wSP_ADDR;
wire [39:0] wSP_DATA;
wire [7:0]  wSP_ACT0, wSP_ACT1;
wire        wCOLL;
wire [7:0]  wCOLL_SS, wCOLL_SB;
wire        wDMA_WR, wDMA_VIDEO, wREDRAW;
wire [15:0] wDMA_ADDR;
wire [7:0]  wDMA_DATA;

KEYBOARD KEYBOARD_inst
(
    .iCLK       (wCLK24),
    .iRESET     (rCPU_RESET_PIPE[3]),
    .iVALID     (wRX_VALID),
    .iBYTE      (wRX_BYTE),
    .oMATRIX    (wKEYS),
    .oRESTORE   (wRESTORE),
    .oC64_RESET (wC64_RESET),
    .oPAUSE     (wPAUSE),
    .oWR        (wDMA_WR),
    .oVIDEO     (wDMA_VIDEO),
    .oADDR      (wDMA_ADDR),
    .oDATA      (wDMA_DATA),
    .oREDRAW    (wREDRAW),
    .oJOY1      (wJOY1),
    .oJOY2      (wJOY2)
);

assign bMKR_D[3] = wROM_LOADED;

wire       wWR_SCREEN, wWR_COLOR;
wire [9:0] wWR_ADDR;
wire [7:0] wWR_DATA;
wire [3:0] wBORDER, wBACK;
wire       wCHARSET;

// suono del SID, verso l'HDMI
wire [15:0] wAUDIO;
wire        wAUDIO_TOGGLE;

C64_CORE CORE_inst
(
    .iCLK       (wCLK24),
    .iRESET     (rCPU_RESET_PIPE[3] | ~rRAM_FREE[1] | ~wROM_LOADED |
                 wC64_RESET),
    .iKEYS      (wKEYS),
    .iRESTORE   (wRESTORE),
    .iJOY1      (wJOY1),
    .iJOY2      (wJOY2),
    .iFRAME     (wFRAME),
    .iPAUSE     (wPAUSE),
    .iDMA_WR    (wDMA_WR),
    .iDMA_VIDEO (wDMA_VIDEO),
    .iDMA_ADDR  (wDMA_ADDR),
    .iDMA_DATA  (wDMA_DATA),
    .iREDRAW    (wREDRAW),
    .iROM_WR    (wROM_WR),
    .iROM_ADDR  (wROM_ADDR),
    .iROM_DATA  (wROM_DATA),
    .oWR_SCREEN (wWR_SCREEN),
    .oWR_COLOR  (wWR_COLOR),
    .oWR_ADDR   (wWR_ADDR),
    .oWR_DATA   (wWR_DATA),
    .oBORDER    (wBORDER),
    .oBACK      (wBACK),
    .oCHARSET   (wCHARSET),
    .oD011      (wD011),
    .oD016      (wD016),
    .oD018      (wD018),
    .oBANK      (wVIC_BANK),
    .oBACK1     (wBACK1),
    .oBACK2     (wBACK2),
    .oBACK3     (wBACK3),
    .oSPR_X      (wSPR_X),
    .oSPR_Y      (wSPR_Y),
    .oSPR_EN     (wSPR_EN),
    .oSPR_YEXP   (wSPR_YEXP),
    .oSPR_PRIO   (wSPR_PRIO),
    .oSPR_MC     (wSPR_MC),
    .oSPR_XEXP   (wSPR_XEXP),
    .oSPR_COL    (wSPR_COL),
    .oSPR_MC0    (wSPR_MC0),
    .oSPR_MC1    (wSPR_MC1),
    .iCOLL      (wCOLL),
    .iCOLL_SS   (wCOLL_SS),
    .iCOLL_SB   (wCOLL_SB),
    .oM_TOGGLE  (wM_TOGGLE),
    .oM_WRITE   (wM_WRITE),
    .oM_ADDR    (wM_ADDR),
    .oM_DATA    (wM_WDATA),
    .iM_ACK     (wM_ACK),
    .iM_DATA    (wM_RDATA),
    .oAUDIO     (wAUDIO),
    .oAUDIO_TOGGLE (wAUDIO_TOGGLE)
);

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
    .iV_REQ      (wV_REQ),
    .iV_ADDR     (wV_ADDR),
    .oV_DONE     (wV_DONE),
    .oV_DATA     (wV_DATA),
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

VIC_FETCH FETCH_inst
(
    .iCLK      (wMEM_CLK),
    .iRESET    (wSYSTEM_RESET),
    .iLINE_REQ (wLINE_REQ),
    .iLINE     (wLINE),
    .iD011     (wD011),
    .iD016     (wD016),
    .iD018     (wD018),
    .iBANK     (wVIC_BANK),
    .oREQ      (wV_REQ),
    .oADDR     (wV_ADDR),
    .iDONE     (wV_DONE),
    .iDATA     (wV_DATA),
    .oLB_WE    (wLB_WE),
    .oLB_ADDR  (wLB_ADDR),
    .oLB_DATA  (wLB_DATA),
    .oMODE0    (wMODE0),
    .oMODE1    (wMODE1),
    .iSPR_X     (wSPR_X),
    .iSPR_Y     (wSPR_Y),
    .iSPR_EN    (wSPR_EN),
    .iSPR_YEXP  (wSPR_YEXP),
    .iSPR_PRIO  (wSPR_PRIO),
    .iSPR_MC    (wSPR_MC),
    .iSPR_XEXP  (wSPR_XEXP),
    .iSPR_COL   (wSPR_COL),
    .oSP_WE    (wSP_WE),
    .oSP_ADDR  (wSP_ADDR),
    .oSP_DATA  (wSP_DATA),
    .oSP_ACT0  (wSP_ACT0),
    .oSP_ACT1  (wSP_ACT1)
);

VIC_TEXT VIC_inst
(
    .iCPU_CLK   (wCLK24),
    .iWR_SCREEN (wWR_SCREEN),
    .iWR_COLOR  (wWR_COLOR),
    .iWR_ADDR   (wWR_ADDR),
    .iWR_DATA   (wWR_DATA),
    // a CPU ferma (menu) colori e caratteri sono quelli di partenza
    .iBORDER    (wPAUSE ? 4'd14 : wBORDER),
    .iBACK      (wPAUSE ? 4'd6 : wBACK),
    .iCHARSET   (wCHARSET & ~wPAUSE),
    .iFONT_WR   (wROM_WR && wROM_ADDR[14:12] == 3'b100),
    .iFONT_ADDR (wROM_ADDR[11:0]),
    .iFONT_DATA (wROM_DATA),
    .oFRAME     (wFRAME),
    .iBACK1     (wBACK1),
    .iBACK2     (wBACK2),
    .iBACK3     (wBACK3),
    .iMENU      (wPAUSE),
    .oLINE_REQ  (wLINE_REQ),
    .oLINE      (wLINE),
    .iLB_CLK    (wMEM_CLK),
    .iLB_WE     (wLB_WE),
    .iLB_ADDR   (wLB_ADDR),
    .iLB_DATA   (wLB_DATA),
    .iMODE0     (wMODE0),
    .iMODE1     (wMODE1),
    .iSP_WE     (wSP_WE),
    .iSP_ADDR   (wSP_ADDR),
    .iSP_DATA   (wSP_DATA),
    .iSP_ACT0   (wSP_ACT0),
    .iSP_ACT1   (wSP_ACT1),
    .iSPR_MC0   (wSPR_MC0),
    .iSPR_MC1   (wSPR_MC1),
    .oCOLL      (wCOLL),
    .oCOLL_SS   (wCOLL_SS),
    .oCOLL_SB   (wCOLL_SB),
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
    .iAUDIO     (wAUDIO),
    .iAUDIO_TOGGLE (wAUDIO_TOGGLE),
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
