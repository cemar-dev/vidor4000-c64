module vidor_test_stream (
    input  wire        iCLK,
    output wire [30:0] oDATA,
    output wire        oDATA_VALID,
    output wire        oSTART
);

    localparam HRES   = 640;
    localparam HTOTAL = 762;
    localparam VRES   = 480;
    localparam VTOTAL = 525;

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

    assign oSTART = (h_cnt == 0) && (v_cnt == VRES);

    wire active_video = (h_cnt < HRES) && (v_cnt < VRES);

    wire gbc_area =
        (h_cnt >= 80) && (h_cnt < 560) &&
        (v_cnt >= 24) && (v_cnt < 456);

    wire [9:0] gbc_x = (h_cnt - 80) / 3;
    wire [9:0] gbc_y = (v_cnt - 24) / 3;

    reg [14:0] pixel;

    always @* begin
        pixel = 15'b0;

        if (active_video) begin
            pixel = 15'b00010_00010_00100;

            if (gbc_area) begin
                pixel = 15'b11111_11111_11111;

                if ((gbc_x < 3) || (gbc_x >= 157) ||
                    (gbc_y < 3) || (gbc_y >= 141))
                    pixel = 15'b00000_00000_00000;
                else if (gbc_x[3] ^ gbc_y[3])
                    pixel = 15'b00111_10111_00111;
                else
                    pixel = 15'b01111_01111_01111;

                if ((gbc_x >= 78 && gbc_x <= 81) ||
                    (gbc_y >= 70 && gbc_y <= 73))
                    pixel = 15'b11111_00000_00000;
            end
        end
    end

    assign oDATA = {1'b0, pixel, pixel};
    assign oDATA_VALID = active_video;

endmodule
