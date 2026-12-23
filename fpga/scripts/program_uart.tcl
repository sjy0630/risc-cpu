# Volatile JTAG programming only. No flash writes. Refuse ambiguous targets.
set repo [file normalize [file join [file dirname [info script]] ../..]]
set bit [file join $repo build vivado risc_cpu.runs impl_1 basys3_top.bit]
if {![file isfile $bit]} {error "Missing $bit. Run build_uart.tcl first."}
open_hw
connect_hw_server -url localhost:3121
set targets [get_hw_targets -quiet */xilinx_tcf/Digilent/*]
if {$argc == 1} {
    set expected [lindex $argv 0]
    set targets [lsearch -all -inline -exact $targets "localhost:3121/xilinx_tcf/Digilent/$expected"]
}
if {[llength $targets] != 1} {error "Expected one matching Digilent JTAG target. Found [get_hw_targets]"}
current_hw_target [lindex $targets 0]
open_hw_target
set parts [get_hw_devices -quiet xc7a35t*]
if {[llength $parts] != 1 || [llength [get_hw_devices]] != 1} {
    error "Expected one XC7A35T. Found [get_hw_devices]"
}
set part [lindex $parts 0]
current_hw_device $part
set_property PROGRAM.FILE $bit $part
program_hw_devices $part
refresh_hw_device -update_hw_probes false $part
puts "PROGRAMMED $part DONE=[get_property REGISTER.IR.BIT5_DONE $part]"
close_hw_target
disconnect_hw_server
close_hw
