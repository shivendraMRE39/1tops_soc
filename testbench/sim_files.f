// SystemVerilog and Verilog Source File List for Full SoC Simulation
+incdir+../rtl

// Packages
../rtl/reg_intf_pkg.sv

// Core Pipeline & Datapath
../rtl/Adder.sv
../rtl/ALU.sv
../rtl/ALU_Decoder.sv
../rtl/branch_unit.sv
../rtl/sign_extend.sv
../rtl/registerfile.sv
../rtl/CSR_Register_File.sv
../rtl/control_unit_top.sv
../rtl/main_decoder.sv
../rtl/Pc_adder.sv
../rtl/Pc_Module.sv
../rtl/MUX_2_1.sv
../rtl/mux_3_1.sv
../rtl/lsu.sv
../rtl/hazard_unit.sv
../rtl/IF.sv
../rtl/decode_stage.sv
../rtl/Execute_stage.sv
../rtl/data_mem_stage.sv
../rtl/write_back_stage.sv
../rtl/pipline_top.sv

// Memories & Boot
../rtl/inst_memory.sv
../rtl/data_memory.sv
../rtl/spi_boot_fsm.sv
../rtl/reset_sync.sv

// Memory Router
../rtl/memory_interface.sv

// AXI4-Lite Subsystem & Bridge
../rtl/axi4lite_master.sv
../rtl/axi4lite_interconnect.sv
../rtl/axi4lite_slave.sv
../rtl/axi4lite_plic.sv
../rtl/plic.sv
../rtl/axi2apb_bridge.sv
../rtl/axi4lite_top.sv

// APB Subsystem & Peripherals
../rtl/apb_gpio.sv
../rtl/timmer.sv
../rtl/apb_uart.sv
../rtl/apb_spi_master.sv
../rtl/apb_top.v

// Direct Subsystems
../rtl/clint.sv

// SoC Tops
../rtl/soc_core.v
../rtl/soc_chip_wrapper.v

// Testbench
tb_soc_scorecard.sv

