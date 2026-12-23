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

// Ricostruisce l'immagine dai segnali seriali e controlla i tempi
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

    VIDEO_TEST video (.iCLK(clk_pix), .iRESET(reset), .oRED(r), .oGREEN(g),
        .oBLUE(b), .oHSYNC(hs), .oVSYNC(vs), .oDE(de));

    HDMI_TX tx (.iCLK_PIXEL(clk_pix), .iCLK_BIT(clk_bit), .iRESET(reset),
        .iRED(r), .iGREEN(g), .iBLUE(b), .iHSYNC(hs), .iVSYNC(vs), .iDE(de),
        .oTMDS(tmds), .oTMDS_CLK(tmds_clk));

    // ricevitore: un bit per semiperiodo; il clock segna l'inizio simbolo
    reg [9:0] s0, s1, s2, sc;

    function [8:0] decode(input [9:0] q);   // {controllo, dato}
        reg [7:0] d, o;
        integer i;
        begin
            case (q)
                10'b1101010100: decode = 9'h100;
                10'b0010101011: decode = 9'h101;
                10'b0101010100: decode = 9'h102;
                10'b1010101011: decode = 9'h103;
                default: begin
                    d = q[9] ? ~q[7:0] : q[7:0];
                    o[0] = d[0];
                    for (i = 1; i < 8; i = i + 1)
                        o[i] = q[8] ? d[i] ^ d[i-1] : ~(d[i] ^ d[i-1]);
                    decode = {1'b0, o};
                end
            endcase
        end
    endfunction

    integer x = 0, y = 0, frame = 0, errors = 0, fd, total = 0;
    integer balance = 0, worst = 0, i;
    reg prev_hs = 1, prev_vs = 1, prev_de = 0, saving = 0;
    reg [8:0] d0, d1, d2;

    task symbol;
        begin
            d0 = decode(s0); d1 = decode(s1); d2 = decode(s2);
            total = total + 1;

            if (!d0[8]) begin
                // bilanciamento dei bit durante il video
                for (i = 0; i < 10; i = i + 1)
                    balance = balance + (s0[i] ? 1 : -1);
                if (balance > worst) worst = balance;
                if (-balance > worst) worst = -balance;
                if (saving) $fwrite(fd, "%c%c%c", d2[7:0], d1[7:0], d0[7:0]);
                x = x + 1;
            end else begin
                balance = 0;
                if (prev_de) begin
                    if (frame == 1 && x != 720) errors = errors + 1;
                    y = y + 1;
                    x = 0;
                end
                if (prev_vs && !d0[1]) begin
                    if (frame == 1) begin
                        if (y != 576) errors = errors + 1;
                        if (total != 864 * 625) errors = errors + 1;
                        $display("righe visibili %0d, pixel per quadro %0d, sbilanciamento max %0d", y, total, worst);
                        if (errors != 0 || worst > 20)
                            $fatal(1, "ERRORE: %0d errori", errors);
                        $display("RISULTATO: VIDEO SUPERATO");
                        $finish;
                    end
                    frame = frame + 1;
                    total = 0;
                    y = 0;
                    saving = 1;
                    fd = $fopen("frame.ppm", "wb");
                    $fwrite(fd, "P6\n720 576\n255\n");
                end
            end

            prev_de = !d0[8];
            if (d0[8]) prev_vs = d0[1];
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
        #100_000_000;
        $fatal(1, "ERRORE: timeout");
    end

endmodule
