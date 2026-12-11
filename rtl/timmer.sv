`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: timer
// Description: APB Timer with compare-match IRQ (W1C clear), overflow IRQ,
//              and auto-reload on compare match. ASIC synthesizable.
//
// Register Map (paddr[3:2]):
//   0x0 (REG_TIMER)   : Timer counter (R/W)
//   0x4 (REG_CTRL)    : [0] EN = timer enable
//                       [1] IRQ_CLR = write 1 to clear compare IRQ (W1C)
//                       read [1] reflects timer_irq_pending status
//   0x8 (REG_COMPARE) : Compare value (writing also resets timer to 0)
//
// Interrupts:
//   irq_o[0] = overflow  IRQ  (timer == 32'hFFFF_FFFF)
//   irq_o[1] = compare match IRQ (W1C via ctrl_reg[1])
//////////////////////////////////////////////////////////////////////////////////

module timer
#(
    parameter APB_ADDR_WIDTH = 12
)
(
    input  logic                      HCLK,
    input  logic                      HRESETn,

    input  logic [APB_ADDR_WIDTH-1:0] PADDR,
    input  logic [31:0]               PWDATA,
    input  logic                      PWRITE,
    input  logic                      PSEL,
    input  logic                      PENABLE,

    output logic [31:0]               PRDATA,
    output logic                      PREADY,
    output logic                      PSLVERR,

    output logic [1:0]                irq_o
);

//////////////////////////////////////////////////
// REGISTER ADDRESSES
//////////////////////////////////////////////////
localparam REG_TIMER   = 2'd0;  // offset 0x0
localparam REG_CTRL    = 2'd1;  // offset 0x4
localparam REG_COMPARE = 2'd2;  // offset 0x8

//////////////////////////////////////////////////
// REGISTERS
//////////////////////////////////////////////////
logic [31:0] timer_reg;
logic [31:0] ctrl_reg;
logic [31:0] compare_reg;

logic [1:0]  reg_addr;
logic        timer_irq_pending;

assign reg_addr = PADDR[3:2];

//////////////////////////////////////////////////
// APB CONSTANTS
//////////////////////////////////////////////////
assign PREADY  = 1'b1;
assign PSLVERR = 1'b0;

//////////////////////////////////////////////////
// TIMER COUNTER + WRITE LOGIC
//////////////////////////////////////////////////
always_ff @(posedge HCLK or negedge HRESETn) begin

    if (!HRESETn) begin
        timer_reg   <= 32'd0;
        ctrl_reg    <= 32'd0;
        compare_reg <= 32'd0;
    end
    else begin

        //----------------------------------------------
        // APB WRITES
        //----------------------------------------------
        if (PSEL && PENABLE && PWRITE) begin

            case (reg_addr)

                REG_TIMER: begin
                    timer_reg <= PWDATA;
                end

                REG_CTRL: begin
                    // Bit 0 : timer enable (normal R/W latch)
                    ctrl_reg[0] <= PWDATA[0];
                    // Bit 1 : IRQ_CLR is W1C ??? do NOT latch; handled in IRQ block below
                    ctrl_reg[31:2] <= PWDATA[31:2];
                end

                REG_COMPARE: begin
                    compare_reg <= PWDATA;
                    timer_reg   <= 32'd0;   // Auto-reload: reset counter on new compare value
                end

                default: begin
                    // Unmapped register write: no-op
                end

            endcase

        end

        //----------------------------------------------
        // TIMER COUNTING (only when EN=1 and no write)
        //----------------------------------------------
        else if (ctrl_reg[0]) begin
            // Auto-reload: when compare match fires, reset timer for periodic operation
            if (compare_reg != 32'd0 && timer_reg >= compare_reg)
                timer_reg <= 32'd0;
            else
                timer_reg <= timer_reg + 1;
        end

    end

end

//////////////////////////////////////////////////
// TIMER IRQ PENDING (W1C on ctrl_reg[1])
//////////////////////////////////////////////////
always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
        timer_irq_pending <= 1'b0;
    end
    // W1C: software writes 1 to ctrl_reg[1] to clear
    else if (PSEL && PENABLE && PWRITE && (reg_addr == REG_CTRL) && PWDATA[1]) begin
        timer_irq_pending <= 1'b0;
    end
    // Set on compare match
    else if (compare_reg != 32'd0 && timer_reg >= compare_reg) begin
        timer_irq_pending <= 1'b1;
    end
end

//////////////////////////////////////////////////
// APB READS
//////////////////////////////////////////////////
always_comb begin

    PRDATA = 32'd0;

    if (PSEL && PENABLE && !PWRITE) begin

        case (reg_addr)

            REG_TIMER:
                PRDATA = timer_reg;

            REG_CTRL:
                // Bit 1 reads back the live IRQ pending status
                PRDATA = {ctrl_reg[31:2], timer_irq_pending, ctrl_reg[0]};

            REG_COMPARE:
                PRDATA = compare_reg;

            default:
                PRDATA = 32'd0;

        endcase

    end

end

//////////////////////////////////////////////////
// INTERRUPTS
//////////////////////////////////////////////////
always_comb begin

    irq_o = 2'b00;

    // Overflow IRQ: timer wrapped around
    if (timer_reg == 32'hFFFF_FFFF)
        irq_o[0] = 1'b1;

    // Compare match IRQ: asserted while pending, cleared by W1C
    irq_o[1] = timer_irq_pending;

end

endmodule
