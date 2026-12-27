`timescale 1ns/1ps

// Modello di simulazione dell'uscita a doppio fronte di Altera
module altddio_out #(
    parameter width = 4,
    parameter intended_device_family = "",
    parameter lpm_type = ""
) (
    input                  outclock,
    input      [width-1:0] datain_h,
    input      [width-1:0] datain_l,
    output     [width-1:0] dataout
);
    reg [width-1:0] h, l;
    always @(posedge outclock) begin
        h <= datain_h;
        l <= datain_l;
    end
    assign dataout = outclock ? h : l;
endmodule

// Ricostruisce immagine e audio dai segnali seriali e controlla i tempi
module tb_HDMI;

    reg clk_bit = 0, clk_pix = 0, reset = 1;

    // fronti allineati: 5 cicli di bit per ogni pixel
    initial forever begin : clocks
        integer k;
        for (k = 0; k < 10; k = k + 1) begin
            if (k == 0) clk_pix = 1;
            if (k == 5) clk_pix = 0;
            clk_bit = ~k[0];
            #3.704;
        end
    end

    wire [7:0] r, g, b;
    wire hs, vs, de;
    wire [2:0] tmds;
    wire tmds_clk;

    // come il SID: un campione nuovo circa ogni microsecondo, con un
    // clock suo; onda quadra di circa 1 kHz
    reg [15:0] audio = 16'h0800;
    reg        audio_tgl = 0;
    integer    na = 0;
    initial forever begin
        #1015.9;
        na = na + 1;
        if (na % 492 == 0) audio = -audio;
        #0.1 audio_tgl = ~audio_tgl;
    end

    VIDEO_TEST video (.iCLK(clk_pix), .iRESET(reset), .oRED(r), .oGREEN(g),
        .oBLUE(b), .oHSYNC(hs), .oVSYNC(vs), .oDE(de));

    HDMI_TX tx (.iCLK_PIXEL(clk_pix), .iCLK_BIT(clk_bit), .iRESET(reset),
        .iRED(r), .iGREEN(g), .iBLUE(b), .iHSYNC(hs), .iVSYNC(vs), .iDE(de),
        .iAUDIO(audio), .iAUDIO_TOGGLE(audio_tgl),
        .oTMDS(tmds), .oTMDS_CLK(tmds_clk));

    // ------------------------------------------------------------
    // Ricevitore HDMI: un bit per semiperiodo, il clock segna l'inizio
    // del simbolo. Decodifica come un televisore
    // ------------------------------------------------------------
    reg [9:0] s0, s1, s2;

    localparam GB_A = 10'b1011001100, GB_B = 10'b0100110011;

    function [2:0] control(input [9:0] q);      // {valido, c1, c0}
        case (q)
            10'b1101010100: control = 3'b100;
            10'b0010101011: control = 3'b101;
            10'b0101010100: control = 3'b110;
            10'b1010101011: control = 3'b111;
            default:        control = 3'b000;
        endcase
    endfunction

    function [4:0] terc4(input [9:0] q);        // {errore, dato}
        case (q)
            10'b1010011100: terc4 = 0;   10'b1001100011: terc4 = 1;
            10'b1011100100: terc4 = 2;   10'b1011100010: terc4 = 3;
            10'b0101110001: terc4 = 4;   10'b0100011110: terc4 = 5;
            10'b0110001110: terc4 = 6;   10'b0100111100: terc4 = 7;
            10'b1011001100: terc4 = 8;   10'b0100111001: terc4 = 9;
            10'b0110011100: terc4 = 10;  10'b1011000110: terc4 = 11;
            10'b1010001110: terc4 = 12;  10'b1001110001: terc4 = 13;
            10'b0101100011: terc4 = 14;  10'b1011000011: terc4 = 15;
            default: terc4 = 16;
        endcase
    endfunction

    function [7:0] decode(input [9:0] q);
        reg [7:0] d, o;
        integer i;
        begin
            d = q[9] ? ~q[7:0] : q[7:0];
            o[0] = d[0];
            for (i = 1; i < 8; i = i + 1)
                o[i] = q[8] ? d[i] ^ d[i-1] : ~(d[i] ^ d[i-1]);
            decode = o;
        end
    endfunction

    function [7:0] ecc_step(input [7:0] e, input b);
        ecc_step = (e >> 1) ^ ((e[0] ^ b) ? 8'h83 : 8'h00);
    endfunction

    task check(input ok, input [8*40-1:0] what);
        if (!ok) begin
            $display("a %0t: stato %0d, quadro %0d, riga %0d", $time, st,
                     frame, y);
            $fatal(1, "ERRORE: %0s", what);
        end
    endtask

    localparam CTRL = 0, VGUARD = 1, VIDEO = 2, DGUARD = 3, PACKET = 4,
               TRAIL = 5;
    integer st = CTRL, n_vpre = 0, n_dpre = 0, n_ctrl = 0, n_guard = 0,
            k = 0, pkt = 0, islands = 0;
    integer x = 0, y = 0, frame = -1, total = 0, fd = 0, checked = 0;
    integer samples = 0, acr = 0, aif = 0, avi = 0, loud = 0, blocks = 0,
            last_block = -1, nsample = 0;
    reg prev_vs = 1, in_line = 0;

    // pixel inviati, per confrontarli con quelli ricevuti
    reg [23:0] sent [0:8191];
    integer wp = 0, rp = 0;
    reg src_vs = 1;

    always @(posedge clk_pix) if (!reset) begin
        if (src_vs && !vs) wp = 0;
        src_vs = vs;
        if (de) begin sent[wp % 8192] = {r, g, b}; wp = wp + 1; end
    end

    reg [31:0] hdr;
    reg [63:0] sub [0:3];

    task packet;
        reg [7:0] e, sum, hb0, hb1, hb2;
        integer i, j, val;
        reg signed [23:0] left, right;
        begin
            e = 0;
            for (i = 0; i < 24; i = i + 1) e = ecc_step(e, hdr[i]);
            check(e === hdr[31:24], "codice dell'intestazione");
            for (j = 0; j < 4; j = j + 1) begin
                e = 0;
                for (i = 0; i < 56; i = i + 1) e = ecc_step(e, sub[j][i]);
                check(e === sub[j][63:56], "codice di una parte");
            end

            hb0 = hdr[7:0]; hb1 = hdr[15:8]; hb2 = hdr[23:16];
            case (hb0)
                8'h00: check(hdr[23:0] === 0, "pacchetto vuoto");
                8'h01: begin
                    for (j = 0; j < 4; j = j + 1) begin
                        check({sub[j][11:8], sub[j][23:16], sub[j][31:24]}
                              === 20'd27000, "CTS");
                        check({sub[j][35:32], sub[j][47:40], sub[j][55:48]}
                              === 20'd6144, "N");
                    end
                    acr = acr + 1;
                end
                8'h02: begin
                    check(hb1[4] === 0, "disposizione a 2 canali");
                    for (j = 0; j < 4; j = j + 1) if (hb1[j]) begin
                        left = sub[j][23:0]; right = sub[j][47:24];
                        check(left === right, "canali uguali");
                        val = left;
                        check(val == 0 || val == 524288 || val == -524288,
                              "ampiezza del tono");
                        if (val != 0) loud = loud + 1;
                        // parita' pari su campione, V, U, C e P
                        check(^{sub[j][23:0], sub[j][51:48]} === 0,
                              "parita' sinistra");
                        check(^{sub[j][47:24], sub[j][55:52]} === 0,
                              "parita' destra");
                        if (hb2[4+j]) begin
                            if (last_block >= 0)
                                check(nsample - last_block == 192,
                                      "blocco di 192 campioni");
                            last_block = nsample;
                            blocks = blocks + 1;
                        end
                        if (last_block >= 0 && nsample - last_block == 25)
                            check(sub[j][50] === 1, "stato del canale: 48 kHz");
                        nsample = nsample + 1;
                        samples = samples + 1;
                    end
                end
                8'h82, 8'h84: begin
                    sum = hb0 + hb1 + hb2;
                    for (i = 0; i < 7; i = i + 1)
                        sum = sum + sub[0][8*i +: 8] + sub[1][8*i +: 8];
                    check(sum === 0, "somma dell'InfoFrame");
                    if (hb0 == 8'h84) aif = aif + 1; else avi = avi + 1;
                end
                default: check(0, "tipo di pacchetto sconosciuto");
            endcase
        end
    endtask

    task symbol;
        reg [2:0] c0, c1, c2;
        reg [4:0] t0, t1, t2;
        reg [23:0] got;
        integer j;
        begin
            c0 = control(s0); c1 = control(s1); c2 = control(s2);
            total = total + 1;

            if (st == VIDEO && c0[2]) begin
                if (frame >= 1) check(x == 720, "720 pixel per riga");
                y = y + 1;
                st = CTRL;
                n_ctrl = 0;
            end

            case (st)
                CTRL: begin
                    if (c0[2]) begin
                        check(c1[2] && c2[2], "controllo sui tre canali");
                        n_ctrl = n_ctrl + 1;
                        if (c1[1:0] == 2'b01 && c2[1:0] == 2'b00)
                            n_vpre = n_vpre + 1;
                        else if (c1[1:0] == 2'b01 && c2[1:0] == 2'b01)
                            n_dpre = n_dpre + 1;
                        else
                            check(c1[1:0] == 0 && c2[1:0] == 0, "bit CTL");

                        if (prev_vs && !c0[1]) begin        // nuovo quadro
                            if (frame >= 1) report;
                            frame = frame + 1;
                            total = 0; y = 0; rp = 0;
                            samples = 0; acr = 0; aif = 0; avi = 0; loud = 0;
                            islands = 0;
                            if (frame == 1) begin
                                fd = $fopen("frame.ppm", "wb");
                                $fwrite(fd, "P6\n720 576\n255\n");
                            end
                        end
                        prev_vs = c0[1];
                    end else if (n_vpre > 0) begin
                        check(n_vpre == 8, "preambolo video di 8 pixel");
                        check(s0 === GB_A && s1 === GB_B && s2 === GB_A,
                              "guardia video");
                        st = VGUARD; n_guard = 1; n_vpre = 0;
                    end else begin
                        check(n_dpre == 8, "preambolo dati di 8 pixel");
                        check(n_ctrl >= 12, "controllo di almeno 12 pixel");
                        t0 = terc4(s0);
                        check(t0[4:2] == 3'b011 && s1 === GB_B && s2 === GB_B,
                              "guardia iniziale dei dati");
                        st = DGUARD; n_guard = 1; n_dpre = 0;
                    end
                end

                VGUARD: begin
                    check(s0 === GB_A && s1 === GB_B && s2 === GB_A,
                          "seconda guardia video");
                    st = VIDEO; x = 0;
                end

                VIDEO: begin
                    got = {decode(s2), decode(s1), decode(s0)};
                    if (frame >= 1) begin
                        check(got === sent[rp % 8192], "pixel diverso");
                        checked = checked + 1;
                    end
                    if (frame == 1) $fwrite(fd, "%c%c%c", got[23:16],
                                            got[15:8], got[7:0]);
                    rp = rp + 1;
                    x = x + 1;
                end

                DGUARD: begin
                    check(s1 === GB_B && s2 === GB_B, "seconda guardia dati");
                    st = PACKET; k = 0; pkt = 0;
                end

                PACKET: begin
                    if (s1 === GB_B) begin
                        check(k == 0 && pkt == 2, "due pacchetti per isola");
                        st = TRAIL; n_guard = 1;
                    end else begin
                        t0 = terc4(s0); t1 = terc4(s1); t2 = terc4(s2);
                        check(!t0[4] && !t1[4] && !t2[4], "simbolo TERC4");
                        check(t0[3] == !(pkt == 0 && k == 0), "bit 3");
                        // il sincronismo di riga (64 pixel) finisce dentro l'isola
                        check(t0[0] == (14 + 32*pkt + k >= 64), "HSYNC nei dati");
                        hdr[k] = t0[2];
                        for (j = 0; j < 4; j = j + 1) begin
                            sub[j][2*k]     = t1[j];
                            sub[j][2*k + 1] = t2[j];
                        end
                        k = k + 1;
                        if (k == 32) begin
                            packet;
                            k = 0; pkt = pkt + 1;
                        end
                    end
                end

                TRAIL: begin
                    check(s1 === GB_B && s2 === GB_B, "guardia finale");
                    islands = islands + 1;
                    st = CTRL; n_ctrl = 0;
                end
            endcase
        end
    endtask

    task report;
        begin
            $display("quadro %0d: righe %0d, pixel %0d, isole %0d, campioni %0d (%0d sonori), ACR %0d, InfoFrame %0d+%0d",
                     frame, y, total, islands, samples, loud, acr, aif, avi);
            check(y == 576, "576 righe");
            check(total == 864 * 625, "pixel per quadro");
            check(islands == 625, "un'isola a riga");
            check(samples >= 959 && samples <= 961, "960 campioni a quadro");
            check(acr >= 18 && acr <= 21, "pacchetti ACR");
            check(aif == 1 && avi == 1, "InfoFrame");
            if (frame == 2) begin
                check(blocks >= 5, "inizio dei blocchi");
                check(checked >= 2 * 720 * 576, "pixel confrontati");
                $display("RISULTATO: VIDEO E AUDIO SUPERATI");
                $finish;
            end
        end
    endtask

    // campiona a meta' di ogni semiperiodo
    reg [9:0] w0, w1, w2;
    integer n = -1;
    reg last_clk = 0;

    always @(clk_bit) begin
        #1.8;
        if (!reset) begin
            if (tmds_clk && !last_clk) begin
                if (n == 10) begin s0 = w0; s1 = w1; s2 = w2; symbol; end
                n = 0;
            end
            last_clk = tmds_clk;
            if (n >= 0 && n < 10) begin
                w0[n] = tmds[0]; w1[n] = tmds[1]; w2[n] = tmds[2];
                n = n + 1;
            end
        end
    end

    initial begin
        repeat (20) @(posedge clk_pix);
        reset = 0;
        #200_000_000;
        $fatal(1, "ERRORE: timeout");
    end

endmodule
