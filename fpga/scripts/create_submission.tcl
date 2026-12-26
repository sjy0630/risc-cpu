# Standalone 50 MHz UART Boot project. Run scripts/build_system.py first.
# Keep these options local so a GUI session can still build other configurations.
proc risc_cpu_submission {scripts_dir} {
    set project_output_dir [file normalize [file join $scripts_dir ../../build/submit]]
    set use_project_copy 1
    set use_uart_boot 1
    set use_basys3_50mhz 1
    set use_custom_program 0
    source [file join $scripts_dir create_project.tcl]
}
risc_cpu_submission [file dirname [info script]]
