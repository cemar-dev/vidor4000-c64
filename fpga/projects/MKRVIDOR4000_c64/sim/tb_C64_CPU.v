`timescale 1ns/1ps

// Sistema completo: le ROM arrivano dalla seriale, la CPU parte, la RAM
// sta in SDRAM. Senza argomenti usa un piccolo KERNAL di prova (nessuna
// ROM Commodore). Con +rom=file.hex (20480 byte: BASIC, KERNAL,
// caratteri) aspetta READY. e salva la schermata in frame.ppm.
// Con anche +stream=file.hex invia quello che manderebbe lo sketch:
// 00xx = byte, 1nnn = attesa di nnn ms, 2000 = mostra lo schermo.
// Usa SDRAM_MODEL di tb_SDRAM_CTRL.v
module tb_C64_CPU;

    // 1 = CPU accelerata e senza sincronismo video (avvio con le ROM)
    parameter FAST = 0;

    reg clk = 0;
    reg reset = 1;

    always #20.833 clk = ~clk;            // 24 MHz

    reg mclk = 0, sclk = 0;              // 80 MHz, SDRAM sfasata di 180 gradi
    always #6.25 mclk = ~mclk;
    initial begin #6.25; forever #6.25 sclk = ~sclk; end

    wire        m_toggle, m_write, m_ack;
    wire [15:0] m_addr;
    wire [7:0]  m_wdata, m_rdata;
    wire        req, write, ready, done, init_done;
    wire [21:0] addr;
    wire [15:0] wdata, rdata;

    wire [11:0] sa;
    wire [1:0]  sba, sdqm;
    wire        scke, scs, sras, scas, swe;
    wire [15:0] sdq;

    wire        v_req, v_done, line_req, lb_we;
    wire [15:0] v_addr, lb_data;
    wire [7:0]  v_data, line, d011, d016, d018;
    wire [6:0]  lb_addr;
    wire [19:0] mode0, mode1;
    wire [1:0]  bank;
    wire [3:0]  back1, back2, back3;

    wire [71:0] spr_x;
    wire [63:0] spr_y;
    wire [7:0]  spr_en, spr_yexp, spr_prio, spr_mc, spr_xexp;
    wire [3:0]  spr_mc0, spr_mc1;
    wire [31:0] spr_col;
    wire        sp_we, coll;
    wire [3:0]  sp_addr;
    wire [39:0] sp_data;
    wire [7:0]  sp_act0, sp_act1, coll_ss, coll_sb;

    VIC_FETCH fetch (.iSPR_X(spr_x), .iSPR_Y(spr_y), .iSPR_EN(spr_en),
        .iSPR_YEXP(spr_yexp), .iSPR_XEXP(spr_xexp), .iSPR_MC(spr_mc),
        .iSPR_PRIO(spr_prio), .iSPR_COL(spr_col), .oSP_WE(sp_we),
        .oSP_ADDR(sp_addr), .oSP_DATA(sp_data), .oSP_ACT0(sp_act0),
        .oSP_ACT1(sp_act1), .iCLK(mclk), .iRESET(reset), .iLINE_REQ(line_req),
        .iLINE(line), .iD011(d011), .iD016(d016), .iD018(d018),
        .iBANK(bank), .oREQ(v_req), .oADDR(v_addr), .iDONE(v_done),
        .iDATA(v_data), .oLB_WE(lb_we), .oLB_ADDR(lb_addr),
        .oLB_DATA(lb_data), .oMODE0(mode0), .oMODE1(mode1));

    C64_RAM ram (.iV_REQ(v_req), .iV_ADDR(v_addr), .oV_DONE(v_done),
        .oV_DATA(v_data),
        .iCLK(mclk), .iRESET(reset), .iTEST_DONE(init_done),
        .iTEST_REQ(1'b0), .iTEST_WRITE(1'b0), .iTEST_ADDR(22'd0), .iTEST_DATA(16'd0),
        .iM_TOGGLE(m_toggle), .iM_WRITE(m_write), .iM_ADDR(m_addr), .iM_DATA(m_wdata),
        .oM_ACK(m_ack), .oM_DATA(m_rdata), .oREQ(req), .oWRITE(write),
        .oADDR(addr), .oDATA(wdata), .iREADY(ready), .iDONE(done), .iDATA(rdata));

    SDRAM_CTRL ctrl (.iCLK(mclk), .iRESET(reset), .iREQ(req), .iWRITE(write),
        .iADDR(addr), .iDATA(wdata), .iBYTE_ENABLE(2'b11), .oDATA(rdata),
        .oDONE(done), .oREADY(ready), .oINIT_DONE(init_done),
        .oSDRAM_ADDR(sa), .oSDRAM_BA(sba), .oSDRAM_CKE(scke), .oSDRAM_CS_n(scs),
        .oSDRAM_RAS_n(sras), .oSDRAM_CAS_n(scas), .oSDRAM_WE_n(swe),
        .oSDRAM_DQM(sdqm), .bSDRAM_DQ(sdq));

    SDRAM_MODEL memory (.clk(sclk), .cke(scke), .cs_n(scs), .ras_n(sras),
        .cas_n(scas), .we_n(swe), .addr(sa), .ba(sba), .dqm(sdqm), .dq(sdq));

    wire wr_screen, wr_color, rom_wr, loaded, charset;
    wire [14:0] rom_addr;
    wire [7:0]  rom_data;
    wire [9:0] wr_addr;
    wire [7:0] wr_data, r, g, b;
    wire [3:0] border, back;
    wire de, hs, vs;
    reg  vclk = 0, vreset = 1, video = 0;
    reg  rx = 1;

    always #18.518 if (video) vclk = ~vclk;   // 27 MHz

    // seriale accelerata: 8 clock per bit
    wire        rx_valid, restore, c64_reset, pause;
    wire        dma_wr, dma_video, redraw;
    wire [15:0] dma_addr;
    wire [7:0]  dma_data;
    wire [7:0]  rx_byte;
    wire [63:0] keys;
    wire [4:0]  joy1, joy2;
    wire        frame;

    ROM_LOADER #(.CLKS_PER_BIT(8)) loader (.iCLK(clk), .iRESET(reset),
        .iRX(rx), .oWR(rom_wr), .oADDR(rom_addr), .oDATA(rom_data),
        .oLOADED(loaded), .oVALID(rx_valid), .oBYTE(rx_byte));

    KEYBOARD keyboard (.iCLK(clk), .iRESET(reset), .iVALID(rx_valid),
        .iBYTE(rx_byte), .oMATRIX(keys), .oRESTORE(restore),
        .oC64_RESET(c64_reset), .oPAUSE(pause), .oWR(dma_wr),
        .oVIDEO(dma_video), .oADDR(dma_addr), .oDATA(dma_data),
        .oREDRAW(redraw), .oJOY1(joy1), .oJOY2(joy2));

    VIC_TEXT vic (.iCPU_CLK(clk), .iWR_SCREEN(wr_screen), .iWR_COLOR(wr_color),
        .iWR_ADDR(wr_addr), .iWR_DATA(wr_data), .iBORDER(border), .iBACK(back),
        .iCHARSET(charset), .iFONT_WR(rom_wr && rom_addr[14:12] == 3'b100),
        .iFONT_ADDR(rom_addr[11:0]), .iFONT_DATA(rom_data), .oFRAME(frame),
        .iSP_WE(sp_we), .iSP_ADDR(sp_addr), .iSP_DATA(sp_data),
        .iSP_ACT0(sp_act0), .iSP_ACT1(sp_act1), .iSPR_MC0(spr_mc0),
        .iSPR_MC1(spr_mc1), .oCOLL(coll), .oCOLL_SS(coll_ss),
        .oCOLL_SB(coll_sb),
        .iBACK1(back1), .iBACK2(back2), .iBACK3(back3), .iMENU(pause),
        .oLINE_REQ(line_req), .oLINE(line), .iLB_CLK(mclk), .iLB_WE(lb_we),
        .iLB_ADDR(lb_addr), .iLB_DATA(lb_data), .iMODE0(mode0),
        .iMODE1(mode1),
        .iCLK(vclk), .iRESET(vreset), .oRED(r), .oGREEN(g), .oBLUE(b),
        .oHSYNC(hs), .oVSYNC(vs), .oDE(de));

C64_CORE #(.CPU_DIV(FAST ? 8 : 24), .LINE_CLKS(FAST ? 0 : 1536),
               .FRAME_TIMEOUT(FAST ? 0 : 600000),
               .TOD_DIV(FAST ? 480000 : 250)) dut (
        .iCLK(clk), .iRESET(reset | ~init_done | ~loaded | c64_reset),
        .iKEYS(keys), .iRESTORE(restore), .iPAUSE(pause),
        .iJOY1(joy1), .iJOY2(joy2), .iFRAME(frame),
        .oSPR_X(spr_x), .oSPR_Y(spr_y), .oSPR_EN(spr_en),
        .oSPR_YEXP(spr_yexp), .oSPR_PRIO(spr_prio), .oSPR_MC(spr_mc),
        .oSPR_XEXP(spr_xexp), .oSPR_MC0(spr_mc0), .oSPR_MC1(spr_mc1),
        .oSPR_COL(spr_col), .iCOLL(coll), .iCOLL_SS(coll_ss),
        .iCOLL_SB(coll_sb),
        .oD011(d011), .oD016(d016), .oD018(d018), .oBANK(bank),
        .oBACK1(back1), .oBACK2(back2), .oBACK3(back3),
        .iDMA_WR(dma_wr), .iDMA_VIDEO(dma_video), .iDMA_ADDR(dma_addr),
        .iDMA_DATA(dma_data), .iREDRAW(redraw),
        .iROM_WR(rom_wr), .iROM_ADDR(rom_addr), .iROM_DATA(rom_data),
        .oWR_SCREEN(wr_screen), .oWR_COLOR(wr_color), .oWR_ADDR(wr_addr),
        .oWR_DATA(wr_data), .oBORDER(border), .oBACK(back), .oCHARSET(charset),
        .oM_TOGGLE(m_toggle), .oM_WRITE(m_write), .oM_ADDR(m_addr),
        .oM_DATA(m_wdata), .iM_ACK(m_ack), .iM_DATA(m_rdata));

    // CIA da solo: gli impulsi a 50 Hz arrivano tra un ciclo e l'altro
    // della CPU, come sulla scheda; nessuno deve andare perso
    reg       c_rst = 1, c_en = 0, c_we = 0, c_tod = 0;
    reg [3:0] c_addr = 4'h8;
    reg [7:0] c_data = 0;
    wire [7:0] c_q;

    CIA_TIMERS cia_prova (.iCLK(clk), .iRESET(c_rst), .iENABLE(c_en),
        .iCPU(c_en),
        .iSEL(1'b1), .iWE(c_we), .iADDR(c_addr), .iDATA(c_data), .oDATA(c_q),
        .oIRQ(), .iTOD(c_tod), .oPB_ON(), .oPB());

    initial begin : prova_tod
        integer i;
        repeat (4) @(negedge clk);
        c_rst = 0;
        c_we = 1; c_en = 1;                  // decimi = 0: l'orologio parte
        @(negedge clk);
        c_en = 0; c_we = 0;

        for (i = 0; i < 60; i = i + 1) begin // 60 impulsi = 10 decimi = 1 s
            c_tod = 1; @(negedge clk);
            c_tod = 0; repeat (5) @(negedge clk);
            c_en = 1;  @(negedge clk);
            c_en = 0;  repeat (5) @(negedge clk);
        end

        c_en = 1; @(negedge clk); c_en = 0;
        c_addr = 4'h9;
        #1;
        if (c_q !== 8'h01)
            $fatal(1, "ERRORE: impulsi TOD persi, secondi = %h", c_q);
        $display("CIA: orologio TOD a posto");
    end

    // SID da solo: inviluppo, oscillatore e uscita
    reg        s_wr = 0;
    reg  [4:0] s_addr = 0;
    reg  [7:0] s_data = 0;
    wire [7:0] s_q;
    wire signed [15:0] s_audio;

    SID sid_prova (.iCLK(clk), .iRESET(c_rst), .iENABLE(1'b1), .iWR(s_wr),
        .iADDR(s_addr), .iDATA(s_data), .oDATA(s_q), .oAUDIO(s_audio),
        .oTOGGLE());

    task sid_write(input [4:0] a, input [7:0] d);
        begin
            @(negedge clk); s_wr = 1; s_addr = a; s_data = d;
            @(negedge clk); s_wr = 0;
        end
    endtask

    task sid_read(input [4:0] a, output [7:0] d);
        begin
            @(negedge clk); s_addr = a; @(negedge clk); d = s_q;
        end
    endtask

    // ampiezza dell'uscita, dopo che il filtro si e' assestato
    task sid_pp(output integer pp);
        integer i, lo, hi;
        begin
            repeat (20000) @(negedge clk);
            lo = 100000; hi = -100000;
            for (i = 0; i < 4000; i = i + 1) begin
                @(negedge clk);
                if (s_audio < lo) lo = s_audio;
                if (s_audio > hi) hi = s_audio;
            end
            pp = hi - lo;
            $display("SID: ampiezza %0d", pp);
        end
    endtask

    initial begin : prova_sid
        integer i, lo, hi, pp, ampio;
        reg [7:0] v;
        wait (!c_rst);
        sid_write(5'h18, 8'h0F);             // volume
        sid_write(5'h0E, 8'h00);             // voce 3: circa 1 kHz
        sid_write(5'h0F, 8'h43);
        sid_write(5'h13, 8'h00);             // attacco e decadimento minimi
        sid_write(5'h14, 8'hA0);             // sostegno 10
        sid_write(5'h12, 8'h21);             // dente di sega, gate
        repeat (2340) @(negedge clk);        // l'attacco dura 255 x 9
        sid_read(5'h1C, v);
        if (v < 8'hF0) $fatal(1, "ERRORE: attacco SID %h", v);
        repeat (6000) @(negedge clk);
        sid_read(5'h1C, v);
        if (v !== 8'hAA) $fatal(1, "ERRORE: sostegno SID %h", v);
        lo = 0; hi = 0;
        for (i = 0; i < 3000; i = i + 1) begin
            @(negedge clk);
            if (s_audio < lo) lo = s_audio;
            if (s_audio > hi) hi = s_audio;
        end
        if (hi - lo < 3000) $fatal(1, "ERRORE: suono SID %0d %0d", lo, hi);
        // filtro: dente di sega di circa 1 kHz sulla voce 3
        sid_pp(ampio);
        sid_write(5'h17, 8'h04);             // voce 3 nel filtro
        sid_pp(pp);
        if (pp > 200) $fatal(1, "ERRORE: voce filtrata senza uscita %0d", pp);
        sid_write(5'h18, 8'h1F);             // passa-basso, taglio minimo
        sid_pp(pp);
        if (pp > ampio * 2 / 5) $fatal(1, "ERRORE: basso chiuso %0d %0d", pp, ampio);
        sid_write(5'h16, 8'hFF);             // taglio massimo
        sid_pp(pp);
        if (pp < ampio * 7 / 10) $fatal(1, "ERRORE: basso aperto %0d %0d", pp, ampio);
        sid_write(5'h18, 8'h4F);             // passa-alto, taglio massimo
        sid_pp(pp);
        if (pp > ampio * 3 / 5) $fatal(1, "ERRORE: alto chiuso %0d %0d", pp, ampio);
        sid_write(5'h16, 8'h00);
        sid_pp(pp);
        if (pp < ampio * 7 / 10) $fatal(1, "ERRORE: alto aperto %0d %0d", pp, ampio);
        sid_write(5'h16, 8'h70);             // banda vicino a 1 kHz
        sid_write(5'h17, 8'hF4);             // risonanza massima
        sid_write(5'h18, 8'hAF);             // il bit 7 non zittisce il filtro
        sid_pp(pp);
        if (pp < ampio * 3 / 10) $fatal(1, "ERRORE: passa-banda %0d %0d", pp, ampio);
        sid_write(5'h17, 8'h00);
        sid_write(5'h18, 8'h0F);
        sid_write(5'h12, 8'h20);             // rilascio
        repeat (20000) @(negedge clk);
        sid_read(5'h1C, v);
        if (v !== 8'h00) $fatal(1, "ERRORE: rilascio SID %h", v);
        sid_write(5'h12, 8'h81);             // rumore: valori che cambiano
        sid_read(5'h1B, v);
        repeat (5000) @(negedge clk);
        if (s_q === v) $fatal(1, "ERRORE: rumore SID %h", v);
        $display("SID: inviluppo, forme d'onda e uscita a posto");
    end

    reg [7:0] rom [0:20479];
    reg [8*256-1:0] file;
    reg [15:0] sum;
    reg real_rom;
    integer fd, n;

    // colore del punto video (RGB) secondo la tavolozza del modulo
    function [23:0] rgb(input [3:0] c);
        case (c)
            4'd0: rgb = 24'h000000;  4'd1: rgb = 24'hFFFFFF;
            4'd2: rgb = 24'h68372B;  4'd3: rgb = 24'h70A4B2;
            4'd4: rgb = 24'h6F3D86;  4'd5: rgb = 24'h588D43;
            4'd6: rgb = 24'h352879;  4'd7: rgb = 24'hB8C76F;
            4'd8: rgb = 24'h6F4F25;  4'd9: rgb = 24'h433900;
            4'd10: rgb = 24'h9A6759; 4'd11: rgb = 24'h444444;
            4'd12: rgb = 24'h6C6C6C; 4'd13: rgb = 24'h9AD284;
            4'd14: rgb = 24'h6C5EB5; default: rgb = 24'h959595;
        endcase
    endfunction

    // otto punti del C64 dalla riga video vy, a partire da x0
    task check_px(input integer vy, input integer x0, input [31:0] exp,
                  input [8*24-1:0] what);
        integer x;
        reg [3:0] c;
        begin
            @(negedge vs); @(negedge vs);
            wait (vic.rY == vy && vic.rX == 10'd0);
            wait (vic.rX == 44 + 2 * x0);
            for (x = 0; x < 8; x = x + 1) begin
                @(negedge vclk);
                c = exp[4*(7 - x) +: 4];
                if ({r, g, b} !== rgb(c))
                    $fatal(1, "ERRORE: %0s, punto %0d = %h, atteso %h",
                           what, x, {r, g, b}, rgb(c));
                @(negedge vclk);
            end
            $display("%0s corretto", what);
        end
    endtask

    // riga 0 della casella 5 con sopra uno sprite
    task check_sprite(input [7:0] spr, input [7:0] bits, input [3:0] sc,
                      input [3:0] fg, input integer behind);
        integer x;
        reg [3:0] c;
        begin
            @(negedge vs); @(negedge vs);
            wait (vic.rY == 10'd88 && vic.rX == 10'd0);
            wait (vic.rX == 10'd124);
            for (x = 0; x < 8; x = x + 1) begin
                @(negedge vclk);
                c = (spr[7 - x] && !(behind != 0 && bits[7 - x])) ? sc :
                    bits[7 - x] ? fg : back;
                if ({r, g, b} !== rgb(c))
                    $fatal(1, "ERRORE: sprite, punto %0d = %h, atteso %h",
                           x, {r, g, b}, rgb(c));
                @(negedge vclk);
            end
            $display("sprite corretto (dietro %0d)", behind);
        end
    endtask

    // controlla gli 8 punti della prima riga della casella 5
    task check_cell(input [7:0] bits, input [3:0] fg, input [3:0] bg1,
                    input [3:0] bg2, input integer multi);
        integer x;
        reg [3:0] c;
        reg [1:0] pair;
        begin
            @(negedge vs); @(negedge vs);
            wait (vic.rY == 10'd88 && vic.rX == 10'd0);
            // riga 88, casella 5: x video 40 + 80, uscita 4 clock dopo
            wait (vic.rX == 10'd124);
            for (x = 0; x < 8; x = x + 1) begin
                @(negedge vclk);
                pair = bits >> (6 - (x / 2) * 2);
                c = !multi ? (bits[7 - x] ? fg : back) :
                    pair == 0 ? back : pair == 1 ? bg1 :
                    pair == 2 ? bg2 : {1'b0, fg[2:0]};
                if ({r, g, b} !== rgb(c))
                    $fatal(1, "ERRORE: punto %0d = %h, atteso %h", x,
                           {r, g, b}, rgb(c));
                @(negedge vclk);
            end
            $display("casella in RAM corretta (multicolore %0d)", multi);
        end
    endtask
    realtime t0;

    task send(input [7:0] value);
        integer i;
        begin
            rx = 0;
            repeat (8) @(posedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                rx = value[i];
                repeat (8) @(posedge clk);
            end
            rx = 1;
            repeat (12) @(posedge clk);
        end
    endtask

    // stato della tastiera, come lo manda lo sketch
    task keys_state(input [63:0] m, input [7:0] flags);
        integer i;
        reg [7:0] s;
        begin
            send(8'hA5);
            s = flags;
            for (i = 0; i < 8; i = i + 1) begin
                send(m[8*i +: 8]);
                s = s + m[8*i +: 8];
            end
            send(flags);
            send(s);
        end
    endtask

    // preme e rilascia un tasto (codice = colonna*8 + riga)
    task type_key(input integer key, input shift);
        reg [63:0] m;
        begin
            m = 64'd0;
            m[key] = 1'b1;
            if (shift) m[15] = 1'b1;
            keys_state(m, 8'd0);
            #8_000_000;
            keys_state(64'd0, 8'd0);
            #8_000_000;
        end
    endtask

    task show_screen;
        integer row, col;
        reg [7:0] c;
        reg [8*40-1:0] line;
        begin
            for (row = 0; row < 25; row = row + 1) begin
                for (col = 0; col < 40; col = col + 1) begin
                    c = vic.rSCREEN[row * 40 + col];
                    if (c >= 1 && c <= 26) c = c + 8'h40;
                    else if (c < 32 || c > 63) c = "#";
                    line[8*(39 - col) +: 8] = c;
                end
                $display("|%s|", line);
            end
        end
    endtask

    task write_block(input [7:0] cmd, input [15:0] a, input [7:0] v);
        begin
            send(cmd); send(a[7:0]); send(a[15:8]); send(8'd1); send(v);
        end
    endtask

    reg [15:0] stream [0:65535];

    task play;
        integer i;
        begin
            for (i = 0; i < 65536; i = i + 1) stream[i] = 16'hFFFF;
            $readmemh(file, stream);
            for (i = 0; stream[i] !== 16'hFFFF; i = i + 1) begin
                if (stream[i][15:12] == 4'h1)
                    repeat (stream[i][11:0]) #1_000_000;
                else if (stream[i] == 16'h2000) begin
                    $display("---------------- %0d ms", $time / 1000000);
                    show_screen;
                    $fflush;
                end else
                    send(stream[i][7:0]);
            end
        end
    endtask

    // KERNAL di prova
    integer p;
    task code(input [7:0] value);
        begin rom[p] = value; p = p + 1; end
    endtask
    task op2(input [7:0] o, input [7:0] v);
        begin code(o); code(v); end
    endtask
    task op3(input [7:0] o, input [15:0] a);
        begin code(o); code(a[7:0]); code(a[15:8]); end
    endtask
    task poke(input [15:0] a, input [7:0] v);
        begin op2(8'hA9, v); op3(8'h8D, a); end
    endtask

    task test_rom;
        begin
            for (n = 0; n < 20480; n = n + 1) rom[n] = 8'h00;
            rom[0] = 8'h5A;                          // $A000
            p = 8192;                                // $E000
            code(8'h78);                             // SEI
            op2(8'hA2, 8'hFF); code(8'h9A);          // LDX #$FF, TXS
            poke(16'h0001, 8'h37);                   // prima il dato
            poke(16'h0000, 8'h2F);                   // poi la direzione
            op3(8'hAD, 16'hD012); op2(8'hD0, 8'hFB); // aspetta raster 0
            poke(16'hDC04, 8'h00);
            poke(16'hDC05, 8'h04);
            poke(16'hDC0D, 8'h81);
            poke(16'hDC0E, 8'h11);
            poke(16'h0002, 8'h00);
            code(8'h58);                             // CLI
            op2(8'hA5, 8'h02); op2(8'hC9, 8'h03);    // tre interrupt
            op2(8'h90, 8'hFA);
            code(8'h78);
            op3(8'hAD, 16'hA000); op3(8'h8D, 16'h0400);
            poke(16'hC000, 8'h0B);                   // passa dalla SDRAM
            op3(8'hAD, 16'hC000); op3(8'h8D, 16'h0402);
            poke(16'h0401, 8'h0F);
            // seriale del CIA1: un byte esce in 16 scadenze del
            // timer A, contate in X con il timer a colpo singolo
            poke(16'hDC04, 8'h01);
            poke(16'hDC05, 8'h00);
            op3(8'hAD, 16'hDC0D);
            poke(16'hDC0E, 8'hD9);
            poke(16'hDC0C, 8'h5A);
            op2(8'hA2, 8'h00);
            op2(8'hA9, 8'hD9); op3(8'h8D, 16'hDC0E);
            op3(8'hAD, 16'hDC0D); op2(8'h85, 8'h03);
            op2(8'h29, 8'h01); op2(8'hF0, 8'hF7);    // scadenza
            code(8'hE8);
            op2(8'hA5, 8'h03); op2(8'h29, 8'h08);
            op2(8'hF0, 8'hEB);                       // bit 3 di ICR
            op3(8'h8E, 16'h0404);
            // CIA2: il timer B conta le scadenze del timer A e il suo
            // interrupt e' un NMI (vettore in ROM a $E400)
            poke(16'h0006, 8'h00);
            poke(16'hDD04, 8'h09);
            poke(16'hDD05, 8'h00);
            poke(16'hDD06, 8'h04);
            poke(16'hDD07, 8'h00);
            poke(16'hDD0D, 8'h82);
            poke(16'hDD0F, 8'h59);
            poke(16'hDD0E, 8'h11);
            op2(8'hA5, 8'h06); op2(8'hF0, 8'hFC);    // aspetta l'NMI
            poke(16'hDD0E, 8'h00);
            op2(8'hA5, 8'h06); op3(8'h8D, 16'h0406);
            // TOD: dalle 11:59:59.9 del mattino, un decimo dopo sono le
            // 12 del pomeriggio e la sveglia alza il bit 2 di ICR
            poke(16'hDC0F, 8'h80);                   // sveglia
            poke(16'hDC0B, 8'h92);
            poke(16'hDC0A, 8'h00);
            poke(16'hDC09, 8'h00);
            poke(16'hDC08, 8'h00);
            poke(16'hDC0F, 8'h00);                   // orologio
            poke(16'hDC0B, 8'h11);
            poke(16'hDC0A, 8'h59);
            poke(16'hDC09, 8'h59);
            op3(8'hAD, 16'hDC0D);
            poke(16'hDC08, 8'h09);                   // parte
            op3(8'hAD, 16'hDC0D); op2(8'h29, 8'h04);
            op2(8'hF0, 8'hF9);
            op3(8'hAD, 16'hDC0B); op3(8'h8D, 16'h0407);
            op3(8'hAD, 16'hDC08);
            // timer A a colpo singolo su PB6 con inversione: finisce basso
            poke(16'hDC04, 8'h04);
            poke(16'hDC05, 8'h00);
            poke(16'hDC0E, 8'h1F);
            code(8'hEA); code(8'hEA); code(8'hEA); code(8'hEA);
            op3(8'hAD, 16'hDC01); op3(8'h8D, 16'h0408);
            poke(16'hDC0E, 8'h00);
            // cicli rubati dal VIC: la stessa attesa (1279 cicli),
            // misurata con il timer A a schermo acceso e con gli sprite
            poke(16'hD011, 8'h1B);                   // schermo acceso
            measure(16'h0409);
            poke(16'hD011, 8'h0B);                   // spento: nessuna
            measure(16'h040B);                       // riga cattiva
            for (n = 0; n < 8; n = n + 1)
                poke(16'hD001 + 2*n, 8'h64);         // 8 sprite a riga 100
            poke(16'hD015, 8'hFF);
            measure(16'h040D);
            poke(16'hD015, 8'h00);
            poke(16'hD011, 8'h1B);                   // schermo di nuovo acceso
            poke(16'hDC02, 8'hFF);                   // PA uscite
            poke(16'hDC00, 8'hFD);                   // colonna 1
            op3(8'hAD, 16'hDC01); op2(8'hC9, 8'hFF); // aspetta un tasto
            op2(8'hF0, 8'hF9);
            op3(8'h8D, 16'h0403);
            op3(8'h4C, 16'hE000 + (p - 8192));       // fine
            p = 8192 + 16'h0300;                     // IRQ a $E300
            op2(8'hE6, 8'h02); op3(8'hAD, 16'hDC0D); code(8'h40);
            p = 8192 + 16'h0400;                     // NMI a $E400
            op2(8'hE6, 8'h06); op3(8'h2C, 16'hDD0D); code(8'h40);
            rom[8192 + 16'h1FFA] = 8'h00; rom[8192 + 16'h1FFB] = 8'hE4;
            rom[8192 + 16'h1FFC] = 8'h00; rom[8192 + 16'h1FFD] = 8'hE0;
            rom[8192 + 16'h1FFE] = 8'h00; rom[8192 + 16'h1FFF] = 8'hE3;
        end
    endtask

    // aspetta la riga 100 di un quadro nuovo, poi misura con il timer A
    // un ciclo di attesa e salva il timer a dest, dest+1
    task measure(input [15:0] dest);
        begin
            op3(8'hAD, 16'hD012); op2(8'hC9, 8'h20); op2(8'hD0, 8'hF9);
            op3(8'hAD, 16'hD012); op2(8'hC9, 8'h64); op2(8'hD0, 8'hF9);
            poke(16'hDC04, 8'hFF);
            poke(16'hDC05, 8'hFF);
            poke(16'hDC0E, 8'h11);                   // carica e parte
            op2(8'hA2, 8'h00);                       // LDX #0
            code(8'hCA);                             // DEX
            op2(8'hD0, 8'hFD);                       // BNE
            poke(16'hDC0E, 8'h00);
            op3(8'hAD, 16'hDC04); op3(8'h8D, dest);
            op3(8'hAD, 16'hDC05); op3(8'h8D, dest + 16'd1);
        end
    endtask

    function [15:0] used(input [15:0] a);    // cicli passati sul timer
        used = 16'hFFFF - {memory.mem[a + 16'd1][7:0], memory.mem[a][7:0]};
    endfunction

    function ready_on_screen(input dummy);
        integer i;
        begin
            ready_on_screen = 0;
            for (i = 0; i < 1000; i = i + 40)
                if (vic.rSCREEN[i] == 8'h12 && vic.rSCREEN[i+1] == 8'h05 &&
                    vic.rSCREEN[i+2] == 8'h01 && vic.rSCREEN[i+3] == 8'h04 &&
                    vic.rSCREEN[i+4] == 8'h19 && vic.rSCREEN[i+5] == 8'h2E)
                    ready_on_screen = 1;
        end
    endfunction

    initial begin
        real_rom = $value$plusargs("rom=%s", file);
        if (real_rom) $readmemh(file, rom); else test_rom;

        repeat (100) @(posedge clk);
        reset = 0;

        send("C"); send("6"); send("4"); send("R");
        sum = 0;
        for (n = 0; n < 20480; n = n + 1) begin
            send(rom[n]);
            sum = sum + rom[n];
        end
        send(sum[7:0]); send(sum[15:8]);
        if (!loaded) $fatal(1, "ERRORE: caricamento ROM");
        $display("ROM caricate");

        if (!real_rom) begin
            wait (vic.rSCREEN[1] == 8'h0F);
            wait (dut.rPRA1 == 8'hFD);
            if (memory.mem[16'h0404] !== 16'h0010)
                $fatal(1, "ERRORE: seriale CIA %h", memory.mem[16'h0404]);
            if (memory.mem[16'h0406] !== 16'h0001)
                $fatal(1, "ERRORE: NMI del CIA2 %h", memory.mem[16'h0406]);
            if (memory.mem[16'h0407] !== 16'h0092)
                $fatal(1, "ERRORE: orologio TOD %h", memory.mem[16'h0407]);
            if (memory.mem[16'h0408] !== 16'h00BF)
                $fatal(1, "ERRORE: timer su PB6 %h", memory.mem[16'h0408]);
            $display("attesa: %0d cicli a schermo acceso, %0d spento, %0d con 8 sprite",
                     used(16'h0409), used(16'h040B), used(16'h040D));
            if (used(16'h040B) < 1275 || used(16'h040B) > 1300)
                $fatal(1, "ERRORE: attesa a schermo spento");
            if (used(16'h0409) < used(16'h040B) + 75 ||
                used(16'h0409) > used(16'h040B) + 190)
                $fatal(1, "ERRORE: righe cattive");
            if (used(16'h040D) < used(16'h040B) + 250 ||
                used(16'h040D) > used(16'h040B) + 450)
                $fatal(1, "ERRORE: cicli degli sprite");
            if (vic.rSCREEN[0] !== 8'h5A || vic.rSCREEN[2] !== 8'h0B)
                $fatal(1, "ERRORE: %h %h", vic.rSCREEN[0], vic.rSCREEN[2]);
            #100_000;
            keys_state(64'h0000_0000_0000_0400, 8'd0);   // tasto A
            #1_000_000;
            if (vic.rSCREEN[3] !== 8'hFB)
                $fatal(1, "ERRORE: tastiera %h", vic.rSCREEN[3]);

            // CPU ferma: scrittura in RAM e sul video, poi ridisegno
            keys_state(64'd0, 8'd4);
            write_block(8'hA6, 16'h0405, 8'h2A);     // RAM $0405
            #20_000;
            if (vic.rSCREEN[5] !== 8'h2A || memory.mem[16'h0405] !== 16'h002A)
                $fatal(1, "ERRORE: DMA %h %h", vic.rSCREEN[5],
                       memory.mem[16'h0405]);
            write_block(8'hA7, 16'h0005, 8'h21);     // solo video
            write_block(8'hA7, 16'h0805, 8'h07);     // colore
            #20_000;
            if (vic.rSCREEN[5] !== 8'h21 || vic.rCOLOR[5] !== 4'h7)
                $fatal(1, "ERRORE: video %h %h", vic.rSCREEN[5], vic.rCOLOR[5]);
            send(8'hA8);
            #3_000_000;
            if (vic.rSCREEN[5] !== 8'h2A || vic.rSCREEN[0] !== 8'h5A ||
                vic.rCOLOR[5] !== dut.rCOL[5])
                $fatal(1, "ERRORE: ridisegno %h %h", vic.rSCREEN[5],
                       vic.rSCREEN[0]);
            keys_state(64'd0, 8'd0);

            // joystick: PA = $FD nel KERNAL di prova
            send(8'hA9); send(8'h10);               // fuoco, porta 2
            #100_000;
            if (dut.wPA_IN !== 8'hED) $fatal(1, "ERRORE: joy2 %h", dut.wPA_IN);
            send(8'hA9); send(8'h81);               // su, porta 1
            #100_000;
            if (dut.wPA_IN !== 8'hFD || dut.wPB_IN !== 8'hFE)
                $fatal(1, "ERRORE: joy1 %h %h", dut.wPA_IN, dut.wPB_IN);
            send(8'hA9); send(8'h00);

            // sincronismo: con il video acceso il quadro del C64 deve
            // durare 20 ms e iniziare alla riga video 611
            video = 1;
            repeat (10) @(posedge vclk);
            vreset = 0;
            repeat (3) begin
                wait (dut.rRASTER == 9'd311); wait (dut.rRASTER == 9'd0);
            end
            for (n = 0; n < 3; n = n + 1) begin
                t0 = $realtime;
                wait (dut.rRASTER == 9'd311); wait (dut.rRASTER == 9'd0);
                $display("quadro %0.3f ms, riga video %0d",
                         ($realtime - t0) / 1.0e6, vic.rY);
                if ($realtime - t0 < 19.99e6 || $realtime - t0 > 20.01e6 ||
                    vic.rY < 610 || vic.rY > 612)
                    $fatal(1, "ERRORE: sincronismo video");
            end

            // caratteri in RAM a $2000 (D018 = $18): la casella 5 ha
            // il codice $2A, di cui si disegna la prima riga
            keys_state(64'd0, 8'd4);
            write_block(8'hA6, 16'h2150, 8'hB4);
            #20_000;
            keys_state(64'd0, 8'd0);
            dut.oD018 = 8'h18;
            check_cell(8'b10110100, vic.rCOLOR[5], 4'd0, 4'd0, 0);

            // multicolore: coppie 10 11 01 00
            dut.oD016 = 8'hD8;
            dut.oBACK1 = 4'd2;
            dut.oBACK2 = 4'd5;
            write_block(8'hA7, 16'h0805, 8'h0D);     // colore col bit 3
            check_cell(8'b10110100, 4'hD, 4'd2, 4'd5, 1);

            // sprite 0 e 1 sopra la casella 5: la prima riga dello
            // sprite ha i primi 4 punti accesi (X = 24 + 40, Y = 50)
            dut.oD016 = 8'hC8;
            keys_state(64'd0, 8'd4);
            write_block(8'hA6, 16'h07F8, 8'hC0);
            write_block(8'hA6, 16'h07F9, 8'hC0);
            write_block(8'hA6, 16'h3000, 8'hF0);
            write_block(8'hA6, 16'h3001, 8'h00);
            write_block(8'hA6, 16'h3002, 8'h00);
            #20_000;
            keys_state(64'd0, 8'd0);
            dut.oSPR_X[8:0]   = 9'd64;
            dut.oSPR_Y[7:0]   = 8'd50;
            dut.oSPR_COL[3:0] = 4'd7;
            dut.oSPR_EN       = 8'h01;
            check_sprite(8'b11110000, 8'b10110100, 4'd7, 4'hD, 0);
            if (dut.rD01F !== 8'h01 || dut.rD01E !== 8'h00)
                $fatal(1, "ERRORE: collisioni %h %h", dut.rD01E, dut.rD01F);

            // dietro il disegno, e con un secondo sprite sovrapposto
            dut.oSPR_PRIO      = 8'h01;
            dut.oSPR_X[17:9]   = 9'd64;
            dut.oSPR_Y[15:8]   = 8'd50;
            dut.oSPR_COL[7:4]  = 4'd2;
            dut.oSPR_EN        = 8'h03;
            check_sprite(8'b11110000, 8'b10110100, 4'd7, 4'hD, 1);
            if (dut.rD01E !== 8'h03 || dut.rD01F !== 8'h03)
                $fatal(1, "ERRORE: collisioni %h %h", dut.rD01E, dut.rD01F);
            dut.oSPR_EN = 8'h00;

            // bitmap a $2000, colori nello schermo: casella 5 = $52
            keys_state(64'd0, 8'd4);
            write_block(8'hA6, 16'h0404, 8'h00);
            write_block(8'hA6, 16'h0405, 8'h52);
            write_block(8'hA6, 16'h2020, 8'h00);
            write_block(8'hA6, 16'h2028, 8'hB4);
            #20_000;
            keys_state(64'd0, 8'd0);
            dut.oD011 = 8'h3B;
            check_px(88, 40, {4'd5, 4'd2, 4'd5, 4'd5, 4'd2, 4'd5, 4'd2, 4'd2},
                     "bitmap");

            // bitmap multicolore: coppie 10 11 01 00
            dut.oD016 = 8'hD8;
            check_px(88, 40, {4'd2, 4'd2, 4'hD, 4'hD, 4'd5, 4'd5, back, back},
                     "bitmap multicolore");

            // scorrimento orizzontale di 3 punti
            dut.oD016 = 8'hCB;
            check_px(88, 40, {4'd0, 4'd0, 4'd0, 4'd5, 4'd2, 4'd5, 4'd5, 4'd2},
                     "scorrimento X");

            // scorrimento verticale: la prima riga scende di un punto
            dut.oD016 = 8'hC8;
            dut.oD011 = 8'h3C;
            check_px(90, 40, {4'd5, 4'd2, 4'd5, 4'd5, 4'd2, 4'd5, 4'd2, 4'd2},
                     "scorrimento Y");
            check_px(88, 40, {8{back}}, "riga vuota in alto");

            // 38 colonne: i primi 7 punti diventano bordo
            dut.oD011 = 8'h3B;
            dut.oD016 = 8'hC0;
            keys_state(64'd0, 8'd4);
            write_block(8'hA6, 16'h0400, 8'h00);
            #20_000;
            keys_state(64'd0, 8'd0);
            check_px(88, 0, {{7{border}}, 4'd0}, "38 colonne");
            dut.oD016 = 8'hC8;
            dut.oD011 = 8'h1B;
            $display("RISULTATO: SISTEMA SUPERATO");
            $finish;
        end

        n = 0;
        while (!ready_on_screen(0) && n < 2000) begin
            #1_000_000;
            n = n + 1;
        end
        if (!ready_on_screen(0)) $fatal(1, "ERRORE: READY. non compare");
        #20_000_000;

        if ($value$plusargs("stream=%s", file)) begin
            play;
            $finish;
        end

        // PRINT 2+2
        type_key(41, 0); type_key(17, 0); type_key(33, 0); type_key(39, 0);
        type_key(22, 0); type_key(60, 0); type_key(59, 0); type_key(40, 0);
        type_key(59, 0); type_key(1, 0);
        #30_000_000;
        // PRINT "OK" con SHIFT+2 per le virgolette
        type_key(41, 0); type_key(17, 0); type_key(33, 0); type_key(39, 0);
        type_key(22, 0); type_key(59, 1); type_key(38, 0); type_key(37, 0);
        type_key(59, 1); type_key(1, 0);
        #30_000_000;
        show_screen;

        video = 1;
        repeat (10) @(posedge vclk);
        vreset = 0;
        @(negedge vs);
        fd = $fopen("frame.ppm", "wb");
        $fwrite(fd, "P6\n720 576\n255\n");
        for (n = 0; n < 720 * 576; n = n + 1) begin
            @(negedge vclk);
            while (!de) @(negedge vclk);
            $fwrite(fd, "%c%c%c", r, g, b);
        end
        $fclose(fd);
        $finish;
    end

    initial begin
        #20_000_000_000.0;
        $fatal(1, "ERRORE: timeout");
    end

endmodule
