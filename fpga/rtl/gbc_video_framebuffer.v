
module gbc_video_framebuffer #(
    parameter TEST_PATTERN = 1
)(
    input  wire        iCLK,

    // Porta di scrittura del PPU GBC
    input  wire        iPIXEL_WE,
    input  wire [7:0]  iPIXEL_X,
    input  wire [7:0]  iPIXEL_Y,
    input  wire [14:0] iPIXEL_DATA,

    // Uscita video Vidor FBST
    output wire [30:0] oDATA,
    output wire        oDATA_VALID,
    output wire        oSTART
);

    localparam HRES   = 640;
    localparam HTOTAL = 762;
    localparam VRES   = 480;
    localparam VTOTAL = 525;

    localparam FB_WIDTH  = 160;
    localparam FB_HEIGHT = 144;
    localparam FB_SIZE   = 23040;

    // Memoria video RGB555
    reg [14:0] frame_mem [0:FB_SIZE-1];

    // Timing HDMI
    reg [10:0] h_cnt = HTOTAL - 140;
    reg [10:0] v_cnt = VTOTAL - 1;

    always @(posedge iCLK) begin
        if (h_cnt == HTOTAL - 1) begin
            h_cnt <= 0;

            if (v_cnt == VTOTAL - 1)
                v_cnt <= 0;
            else
                v_cnt <= v_cnt + 1'b1;
        end else begin
            h_cnt <= h_cnt + 1'b1;
        end
    end

    // Coordinate video native GBC
    wire gbc_area =
        (h_cnt >= 80) && (h_cnt < 560) &&
        (v_cnt >= 24) && (v_cnt < 456);

    wire [7:0] read_x = (h_cnt - 80) / 3;
    wire [7:0] read_y = (v_cnt - 24) / 3;

    wire [14:0] read_addr =
        read_y * FB_WIDTH + read_x;

    // Generatore temporaneo per test framebuffer
    reg [7:0] fill_x = 0;
    reg [7:0] fill_y = 0;
    reg fill_done = 0;

    reg [14:0] test_pixel;

    always @* begin
        test_pixel = 15'b01111_01111_01111;

        if ((fill_x < 3) || (fill_x >= 157) ||
            (fill_y < 3) || (fill_y >= 141))
            test_pixel = 15'b00000_00000_00000;
        else if (fill_x[3] ^ fill_y[3])
            test_pixel = 15'b00111_10111_00111;

        if ((fill_x >= 78 && fill_x <= 81) ||
            (fill_y >= 70 && fill_y <= 73))
            test_pixel = 15'b11111_00000_00000;
    end

    // Scrittura della memoria video
    always @(posedge iCLK) begin
        if (TEST_PATTERN != 0) begin

            // Riempie la memoria durante il blanking verticale
            if (h_cnt == HTOTAL - 1 &&
                v_cnt == VTOTAL - 1) begin
                fill_x <= 0;
                fill_y <= 0;
                fill_done <= 0;
            end
            else if (v_cnt >= VRES && !fill_done) begin

                frame_mem[fill_y * FB_WIDTH + fill_x]
                    <= test_pixel;

                if (fill_x == FB_WIDTH - 1) begin
                    fill_x <= 0;

                    if (fill_y == FB_HEIGHT - 1) begin
                        fill_y <= 0;
                        fill_done <= 1;
                    end else begin
                        fill_y <= fill_y + 1'b1;
                    end
                end else begin
                    fill_x <= fill_x + 1'b1;
                end
            end

        end else begin

            // Scrittura pixel provenienti dal PPU GBC
            if (iPIXEL_WE &&
                iPIXEL_X < FB_WIDTH &&
                iPIXEL_Y < FB_HEIGHT) begin

                frame_mem[iPIXEL_Y * FB_WIDTH + iPIXEL_X]
                    <= iPIXEL_DATA;
            end
        end
    end

    // Lettura sincrona della memoria video
    reg [14:0] pixel_q = 0;
    reg valid_q = 0;
    reg start_q = 0;
    reg gbc_area_q = 0;

    wire [14:0] ram_read_addr =
        gbc_area ? read_addr : 15'd0;

    always @(posedge iCLK) begin
        pixel_q <= frame_mem[ram_read_addr];

        gbc_area_q <= gbc_area;

        valid_q <= (h_cnt < HRES) && (v_cnt < VRES);
        start_q <= (h_cnt == 0) && (v_cnt == VRES);
    end

    // Selezione pixel GBC o colore di sfondo
    wire [14:0] pixel_out =
        gbc_area_q ? pixel_q : 15'b00010_00010_00100;

    assign oDATA = {1'b0, pixel_out, pixel_out};
    assign oDATA_VALID = valid_q;
    assign oSTART = start_q;

endmodule
