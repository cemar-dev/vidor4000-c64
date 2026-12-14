
`timescale 1ns/1ps

// Modello comportamentale semplificato di Intel dcfifo.
// Destinato esclusivamente alle simulazioni RTL.

module dcfifo #(
    parameter intended_device_family = "",
    parameter lpm_type = "dcfifo",
    parameter add_usedw_msb_bit = "ON",
    parameter overflow_checking = "ON",
    parameter underflow_checking = "ON",
    parameter use_eab = "ON",
    parameter write_aclr_synch = "OFF",
    parameter add_ram_output_register = "OFF",
    parameter lpm_numwords = 256,
    parameter lpm_showahead = "ON",
    parameter lpm_width = 16,
    parameter lpm_widthu = 8,
    parameter lpm_hint = "unused",
    parameter wrsync_delaypipe = 4,
    parameter rdsync_delaypipe = 4
)(
    input aclr,
    input wrclk,
    input wrreq,
    output wrempty,
    output wrfull,
    output [lpm_widthu-1:0] wrusedw,
    input [lpm_width-1:0] data,
    input rdclk,
    input rdreq,
    output rdempty,
    output [lpm_widthu-1:0] rdusedw,
    output rdfull,
    output [lpm_width-1:0] q
);

    reg [lpm_width-1:0] mem [0:lpm_numwords-1];
    integer wrptr = 0;
    integer rdptr = 0;
    integer count = 0;

    assign wrempty = (count == 0);
    assign rdempty = (count == 0);
    assign wrfull  = (count >= lpm_numwords);
    assign rdfull  = (count >= lpm_numwords);
    assign wrusedw = count;
    assign rdusedw = count;
    assign q = mem[rdptr];

    always @(posedge wrclk or posedge aclr) begin
        if (aclr) begin
            wrptr <= 0;
        end else if (wrreq && !wrfull) begin
            mem[wrptr] <= data;
            wrptr <= (wrptr + 1) % lpm_numwords;
        end
    end

    always @(posedge rdclk or posedge aclr) begin
        if (aclr) begin
            rdptr <= 0;
        end else if (rdreq && !rdempty) begin
            rdptr <= (rdptr + 1) % lpm_numwords;
        end
    end

    always @(posedge wrclk or posedge rdclk or posedge aclr) begin
        if (aclr)
            count <= 0;
        else begin
            case ({wrreq && !wrfull, rdreq && !rdempty})
                2'b10: count <= count + 1;
                2'b01: count <= count - 1;
                default: count <= count;
            endcase
        end
    end

endmodule


// Modello comportamentale semplificato di Intel scfifo.

module scfifo #(
    parameter intended_device_family = "",
    parameter lpm_type = "scfifo",
    parameter overflow_checking = "ON",
    parameter underflow_checking = "ON",
    parameter use_eab = "OFF",
    parameter add_ram_output_register = "OFF",
    parameter lpm_numwords = 8,
    parameter lpm_showahead = "ON",
    parameter lpm_width = 16,
    parameter lpm_widthu = 3,
    parameter lpm_hint = "unused"
)(
    input aclr,
    input clock,
    input wrreq,
    input [lpm_width-1:0] data,
    input rdreq,
    output empty,
    output [lpm_width-1:0] q
);

    reg [lpm_width-1:0] mem [0:lpm_numwords-1];
    integer wrptr = 0;
    integer rdptr = 0;
    integer count = 0;

    assign empty = (count == 0);
    assign q = mem[rdptr];

    always @(posedge clock or posedge aclr) begin
        if (aclr) begin
            wrptr <= 0;
            rdptr <= 0;
            count <= 0;
        end else begin
            case ({wrreq && (count < lpm_numwords),
                   rdreq && (count > 0)})

                2'b10: begin
                    mem[wrptr] <= data;
                    wrptr <= (wrptr + 1) % lpm_numwords;
                    count <= count + 1;
                end

                2'b01: begin
                    rdptr <= (rdptr + 1) % lpm_numwords;
                    count <= count - 1;
                end

                2'b11: begin
                    mem[wrptr] <= data;
                    wrptr <= (wrptr + 1) % lpm_numwords;
                    rdptr <= (rdptr + 1) % lpm_numwords;
                end

                default: begin
                    count <= count;
                end
            endcase
        end
    end

endmodule
