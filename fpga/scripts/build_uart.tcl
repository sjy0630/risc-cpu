# Run from the repository root after building Boot, in a fresh project directory.
set use_uart_boot 1
set use_basys3_50mhz 1
set use_custom_program 0
source [file join [file dirname [info script]] create_project.tcl]
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "Implementation failed. See synth_1 and impl_1 logs."
}
open_run impl_1
set reports [file join $repo_root build reports]
file mkdir $reports
report_clocks -file [file join $reports clocks.rpt]
check_timing -verbose -file [file join $reports checks.rpt]
report_cdc -file [file join $reports cdc.rpt]
report_timing_summary -delay_type min_max -file [file join $reports timing.rpt]
report_utilization -file [file join $reports resources.rpt]
report_drc -file [file join $reports drc.rpt]
foreach type {min max} {
    set path [get_timing_paths -delay_type $type -max_paths 1]
    if {![llength $path] || [get_property SLACK $path] < 0} {
        error "No valid $type timing closure. Inspect build/reports."
    }
}
puts "UART_BOOT_BITSTREAM [file join [get_property DIRECTORY [get_runs impl_1]] basys3_top.bit]"
