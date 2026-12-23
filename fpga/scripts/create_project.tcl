# Create a local Vivado project from the Git checkout.
# Run in an empty Vivado session: source <repo>/fpga/scripts/create_project.tcl
# No source copying, no synthesis, no overwrite of existing projects.
set repo_root [file normalize [file join [file dirname [info script]] ../..]]
set project_dir [file join $repo_root build vivado]
set project_file [file join $project_dir risc_cpu.xpr]
set include_dir [file join $repo_root rtl include]
set xdc_file [file join $repo_root fpga constraints basys3.xdc]

proc risc_cpu_collect {dir patterns} {
    set result {}
    if {![file isdirectory $dir]} { return $result }
    foreach pattern $patterns {
        foreach f [glob -nocomplain -types f -directory $dir $pattern] {
            lappend result [file normalize $f]
        }
    }
    foreach sub [glob -nocomplain -types d -directory $dir *] {
        if {[file type $sub] ne "link"} {
            set result [concat $result [risc_cpu_collect $sub $patterns]]
        }
    }
    return [lsort -unique $result]
}

if {[llength [get_projects -quiet]] != 0} {
    error "Close the current Vivado project before running this script."
}
if {[file exists $project_file]} {
    error "Project already exists: $project_file. Open it, or close Vivado and move the generated build/vivado directory before rebuilding."
}
if {[file exists $project_dir] && [llength [glob -nocomplain -directory $project_dir *]] != 0} {
    error "Build directory is not empty: $project_dir. Move it before rebuilding."
}
if {![file isfile $xdc_file] || ![file isfile [file join $include_dir riscv_defines.vh]] || ![file isfile [file join $repo_root rtl soc soc_top.v]]} {
    error "Required RTL/header/XDC missing. Check the Git checkout."
}
set rtl_files [risc_cpu_collect [file join $repo_root rtl] {*.v *.sv *.vh *.svh}]
set tb_files [risc_cpu_collect [file join $repo_root tb] {*.v *.sv *.vh *.svh}]
if {[llength $rtl_files] == 0} { error "No RTL source files found." }

set vivado_version [version -short]
if {$vivado_version ne "2019.1"} {
    puts "INFO: Vivado $vivado_version; team reference version is 2019.1 (confirm with teammates)."
}
# Boot images use one zero-padded, 32-bit hex word per line.
proc risc_cpu_check_boot_image {path depth} {
    if {![file isfile $path] || ![file readable $path]} {
        error "Missing Boot image: $path. Build the boot firmware first."
    }
    set fd [open $path r]
    set words [split [string trimright [read $fd] "\r\n"] "\n"]
    close $fd
    if {[llength $words] != $depth} {
        error "$path: expected $depth words, got [llength $words]."
    }
    set line 0
    foreach word $words {
        incr line
        if {![regexp {^[0-9A-Fa-f]{8}$} $word]} {
            error "$path line $line: expected one 32-bit hexadecimal word."
        }
    }
}

# 默认演示不依赖本地生成物。自选程序要求两个镜像都已生成。
set custom_image [expr {[info exists use_custom_program] && $use_custom_program}]
set uart_boot [expr {[info exists use_uart_boot] && $use_uart_boot}]
set clock_50 [expr {[info exists use_basys3_50mhz] && $use_basys3_50mhz}]
if {$uart_boot} {
    if {!$clock_50 || $custom_image} {
        error "UART Boot requires use_basys3_50mhz=1 and use_custom_program=0."
    }
    risc_cpu_check_boot_image [file join $repo_root build boot boot_rom.hex] 1024
    risc_cpu_check_boot_image [file join $repo_root build boot boot_dmem.hex] 4096
}
if {$custom_image} {
    foreach image {imem.hex dmem.hex} {
        if {![file isfile [file join $repo_root build program $image]]} {
            error "Missing build/program/$image. Run python scripts/build_program.py first."
        }
    }
}
file mkdir $project_dir
create_project risc_cpu $project_dir -part xc7a35tcpg236-1
set_property target_language Verilog [current_project]
add_files -fileset sources_1 -norecurse $rtl_files
set_property include_dirs [list $include_dir] [get_filesets sources_1]
if {$custom_image} {
    set_property verilog_define CUSTOM_PROGRAM [get_filesets sources_1]
} elseif {$uart_boot} {
    set_property verilog_define UART_BOOT [get_filesets sources_1]
    puts "UART Boot: 50 MHz, PC=0x10000, CSR enabled, UART 115200 8N1."
}
add_files -fileset constrs_1 -norecurse [list $xdc_file]
# 保留原来的默认顶层。需要 50 MHz 时，source 前设置 use_basys3_50mhz 为 1。
if {$clock_50} {
    add_files -fileset sources_1 -norecurse [file join $repo_root fpga basys3_top.v]
    set_property top basys3_top [get_filesets sources_1]
} else {
    set_property top soc_top [get_filesets sources_1]
}
update_compile_order -fileset sources_1

if {[llength $tb_files] > 0} {
    add_files -fileset sim_1 -norecurse $tb_files
}
set_property include_dirs [list $include_dir [file join $repo_root tb]] [get_filesets sim_1]
if {[llength $tb_files] > 0} {
    # 以整核验证为默认入口，仍可在 Simulation Sources 切换到任一单测。
    if {[file isfile [file join $repo_root tb core tb_top.v]]} {
        set_property top tb_top [get_filesets sim_1]
    }
    update_compile_order -fileset sim_1
    puts "Simulation top: [get_property top [get_filesets sim_1]]"
}
puts "Created: $project_file"
puts "RTL files: [llength $rtl_files]; TB files: [llength $tb_files]"
puts "Sources are referenced from the checkout; generated files stay under build/."
