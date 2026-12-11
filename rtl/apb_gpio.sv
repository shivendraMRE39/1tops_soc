`timescale 1ns / 1ps

module apb_gpio(
    input  logic        pclk,
    input  logic        presetn,

    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,

    input  logic [11:0] paddr,
    input  logic [31:0] pwdata,

    output logic [31:0] prdata,
    output logic        pready,

    output logic [31:0] gpio_out,
    input  logic [7:0]  gpio_in
);

//////////////////////////////////////////////////////
// GPIO REGISTER
//////////////////////////////////////////////////////
logic [31:0] gpio_reg;

//////////////////////////////////////////////////////
// WRITE LOGIC
//////////////////////////////////////////////////////
always_ff @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
        gpio_reg <= 32'd0;
    end else if (psel && penable && pwrite) begin
        case (paddr)
            12'h100: gpio_reg <= pwdata;
            default: gpio_reg <= gpio_reg;
        endcase
    end
end

//////////////////////////////////////////////////////
// READ LOGIC
//////////////////////////////////////////////////////
always_comb begin
    prdata = 32'h0000_0000;
    case (paddr)
        12'h100: prdata = gpio_reg;
        12'h104: prdata = {24'h0000_00, gpio_in};
        default: prdata = 32'h0000_0000;
    endcase
end

//////////////////////////////////////////////////////
// READY
//////////////////////////////////////////////////////
assign pready = 1'b1;

//////////////////////////////////////////////////////
// OUTPUT
//////////////////////////////////////////////////////
assign gpio_out = gpio_reg;

endmodule