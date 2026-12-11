`timescale 1ns / 1ps
// ============================================================
// RISC-V Platform-Level Interrupt Controller (PLIC)
// Supports configurable interrupt sources and priority levels.
// ============================================================

module plic #(
    parameter integer NUM_SRC = 8,
    parameter integer PRIO_W  = 3
)(
    input  wire                     pclk,
    input  wire                     presetn,

    input  wire                     psel,
    input  wire                     penable,
    input  wire                     pwrite,

    input  wire [11:0]              paddr,
    input  wire [31:0]              pwdata,
    output reg  [31:0]              prdata,
    output wire                     pready,
    output wire                     pslverr,

    input  wire [NUM_SRC-1:0]       irq_src_i,
    output wire                     eip_o
);

    localparam integer ID_W = $clog2(NUM_SRC + 1);

    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    localparam [7:0] ADDR_PRIO_BASE = 8'h00;
    localparam [7:0] ADDR_IP        = 8'h80;
    localparam [7:0] ADDR_IE        = 8'h84;
    localparam [7:0] ADDR_THRESHOLD = 8'h88;
    localparam [7:0] ADDR_CLAIM     = 8'h8C;

    wire [7:0] paddr_off = paddr[7:0];
    wire apb_write = psel & penable & pwrite;
    wire apb_read  = psel & penable & ~pwrite;

    reg [NUM_SRC-1:0] ip_q;
    reg [NUM_SRC-1:0] in_service_q;
    reg [NUM_SRC-1:0] src_q;

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) src_q <= {NUM_SRC{1'b0}};
        else          src_q <= irq_src_i;
    end

    reg [PRIO_W-1:0] priority_q [0:NUM_SRC-1];
    reg [NUM_SRC-1:0] ie_q;
    reg [PRIO_W-1:0] threshold_q;

    integer k;
    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            for (k = 0; k < NUM_SRC; k = k + 1)
                priority_q[k] <= {PRIO_W{1'b0}};
        end else if (apb_write && (paddr_off < ADDR_IP) && (paddr_off[7:2] < NUM_SRC) && (paddr_off[1:0] == 2'b00)) begin
            priority_q[paddr_off[7:2]] <= pwdata[PRIO_W-1:0];
        end
    end

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            ie_q        <= {NUM_SRC{1'b0}};
            threshold_q <= {PRIO_W{1'b0}};
        end else begin
            if (apb_write && (paddr_off == ADDR_IE))
                ie_q <= pwdata[NUM_SRC-1:0];
            if (apb_write && (paddr_off == ADDR_THRESHOLD))
                threshold_q <= pwdata[PRIO_W-1:0];
        end
    end

    reg [ID_W-1:0]   claim_id;
    reg [PRIO_W-1:0] claim_prio;
    integer i;
    always @(*) begin
        claim_id   = {ID_W{1'b0}};
        claim_prio = {PRIO_W{1'b0}};
        for (i = NUM_SRC-1; i >= 0; i = i - 1) begin
            if (ip_q[i] && ie_q[i] && (priority_q[i] > threshold_q) &&
                (priority_q[i] >= claim_prio)) begin
                claim_id   = i[ID_W-1:0] + 1'b1;
                claim_prio = priority_q[i];
            end
        end
    end

    always @(posedge pclk) begin
        if (src_q[0] || ip_q[0]) begin
        end
    end

    assign eip_o = (claim_id != {ID_W{1'b0}});

    wire claim_read  = apb_read  && (paddr_off == ADDR_CLAIM);
    wire complete_wr = apb_write && (paddr_off == ADDR_CLAIM);
    wire [ID_W-1:0] complete_id = pwdata[ID_W-1:0];

    always @(posedge pclk or negedge presetn) begin
        if (!presetn) begin
            ip_q         <= {NUM_SRC{1'b0}};
            in_service_q <= {NUM_SRC{1'b0}};
        end else begin
            for (i = 0; i < NUM_SRC; i = i + 1) begin
                if (complete_wr && (complete_id == i + 1)) begin
                    in_service_q[i] <= 1'b0;
                    ip_q[i]         <= src_q[i];
                end else if (claim_read && (claim_id == i + 1)) begin
                    ip_q[i]         <= 1'b0;
                    in_service_q[i] <= 1'b1;
                end else if (src_q[i] && !in_service_q[i]) begin
                    ip_q[i] <= 1'b1;
                end else if (!src_q[i] && !in_service_q[i]) begin
                    ip_q[i] <= 1'b0;
                end
            end
        end
    end

    always @(*) begin
        prdata = 32'h0000_0000;
        if (apb_read) begin
            if (paddr_off < ADDR_IP) begin
                if ((paddr_off[7:2] < NUM_SRC) && (paddr_off[1:0] == 2'b00))
                    prdata = {{(32-PRIO_W){1'b0}}, priority_q[paddr_off[7:2]]};
            end else begin
                case (paddr_off)
                    ADDR_IP        : prdata = {{(32-NUM_SRC){1'b0}}, ip_q};
                    ADDR_IE        : prdata = {{(32-NUM_SRC){1'b0}}, ie_q};
                    ADDR_THRESHOLD : prdata = {{(32-PRIO_W){1'b0}}, threshold_q};
                    ADDR_CLAIM     : prdata = {{(32-ID_W){1'b0}}, claim_id};
                    default        : prdata = 32'h0000_0000;
                endcase
            end
        end
    end

endmodule
