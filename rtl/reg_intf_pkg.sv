// reg_intf_pkg -- defines the reg_req_t/reg_rsp_t struct types consumed by
// every lowRISC-style *_reg_top.sv register block in this design
// (clint_reg_top, clicint_reg_top, mclic_reg_top, etc.), and produced by
// the reg_intf_bridge below.
//
// Field names/widths here are taken DIRECTLY from how clint_reg_top.sv
// (and the other *_reg_top.sv files) actually reference them -- not
// guessed:
//   reg_req_i.valid, reg_req_i.write, reg_req_i.addr,
//   reg_req_i.wdata, reg_req_i.wstrb   (request side)
//   reg_rsp_o.rdata, reg_rsp_o.error, reg_rsp_o.ready  (response side)
//
// addr/wdata are fixed at 32 bits regardless of a given block's actual
// address width (e.g. CLINT's BlockAw=16) -- each *_reg_top module slices
// down to its own BlockAw internally (reg_addr = reg_intf_req.addr[BlockAw-1:0]),
// so the struct itself just needs to be wide enough for the largest use.
package reg_intf_pkg;

    typedef struct packed {
        logic        valid;
        logic        write;
        logic [31:0] addr;
        logic [31:0] wdata;
        logic [3:0]  wstrb;
    } reg_req_t;

    typedef struct packed {
        logic        ready;
        logic [31:0] rdata;
        logic        error;
    } reg_rsp_t;

endpackage