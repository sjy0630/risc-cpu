# Create a local Vivado project from the Git checkout.
# Run in an empty Vivado session: source <repo>/fpga/scripts/create_project.tcl
# Copy a portable snapshot by default. Set use_project_copy=0 for live references.
# No synthesis or overwrite of existing projects.
set repo_root [file normalize [file join [file dirname [info script]] ../..]]
set copy_sources [expr {![info exists use_project_copy] || $use_project_copy}]
set project_dir [file join $repo_root build vivado]
# A separate output keeps an existing development project intact.
if {[info exists project_output_dir]} {
    if {!$copy_sources} {
        error "Live references require build/vivado. Unset project_output_dir first."
    }
    set project_dir [file normalize $project_output_dir]
    # A generated tree here would be picked up by the next recursive scan.
    foreach input {rtl tb} {
        if {[string first "[file join $repo_root $input]/" "$project_dir/"] == 0} {
            error "Choose a project_output_dir outside rtl/ and tb/."
        }
    }
}
set project_file [file join $project_dir risc_cpu.xpr]
set include_dir [file join $repo_root rtl include]
set xdc_file [file join $repo_root fpga constraints basys3.xdc]
set tb_dir [file join $repo_root tb]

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

# Keep the stage subdirectories (and files with the same basename) distinct.
proc risc_cpu_copy_files {files base dest} {
    set copies {}
    foreach src $files {
        set rel [string range $src [expr {[string length $base] + 1}] end]
        set dst [file join $dest $rel]
        file mkdir [file dirname $dst]
        file copy $src $dst
        lappend copies $dst
    }
    return $copies
}

if {[llength [get_projects -quiet]] != 0} {
    error "Close the current Vivado project before running this script."
}
if {[file exists $project_file]} {
    error "Project already exists: $project_file. Move it before rebuilding or choose another empty project_output_dir for a snapshot."
}
if {[file exists $project_dir] && (![file isdirectory $project_dir] ||
    [llength [glob -nocomplain -directory $project_dir *]] != 0)} {
    error "Build directory is not empty: $project_dir. Move it before rebuilding."
}
set rtl_files [risc_cpu_collect [file join $repo_root rtl] {*.v *.sv *.vh *.svh}]
set tb_files [risc_cpu_collect $tb_dir {*.v *.sv *.vh *.svh}]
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
set images [list tests/mem/init_test.hex tests/mem/prog.hex]
set defines {}
if {$uart_boot} {
    if {!$clock_50 || $custom_image} {
        error "UART Boot requires use_basys3_50mhz=1 and use_custom_program=0."
    }
    risc_cpu_check_boot_image [file join $repo_root build boot boot_rom.hex] 1024
    risc_cpu_check_boot_image [file join $repo_root build boot boot_dmem.hex] 4096
    lappend images build/boot/boot_rom.hex build/boot/boot_dmem.hex
    lappend defines UART_BOOT
} elseif {$custom_image} {
    lappend images build/program/imem.hex build/program/dmem.hex
    lappend defines CUSTOM_PROGRAM
}
set required [list $xdc_file [file join $include_dir riscv_defines.vh] \
    [file join $include_dir mem_init_path.vh] [file join $repo_root rtl soc soc_top.v]]
if {$clock_50} {
    set board_top [file join $repo_root fpga basys3_top.v]
    lappend required $board_top
    lappend rtl_files $board_top
}
if {$copy_sources} {
    lappend required [file join $tb_dir core tb_top.v]
}
foreach image $images { lappend required [file join $repo_root $image] }
foreach path $required {
    if {![file isfile $path]} {
        error "Missing $path. Check the checkout and build any selected custom program first."
    }
}
file mkdir $project_dir
create_project risc_cpu $project_dir -part xc7a35tcpg236-1
set_property target_language Verilog [current_project]
if {$copy_sources} {
    set srcs [file join $project_dir risc_cpu.srcs]
    set sources [file join $srcs sources_1]
    set rtl_files [risc_cpu_copy_files $rtl_files $repo_root $sources]
    set include_dir [file join $sources rtl include]
    set tb_files [risc_cpu_copy_files $tb_files $repo_root [file join $srcs sim_1]]
    set tb_dir [file join $srcs sim_1 tb]
    file mkdir [file join $srcs constrs_1]
    file copy $xdc_file [file join $srcs constrs_1]
    set xdc_file [file join $srcs constrs_1 [file tail $xdc_file]]

    # Vivado stages registered .mem files for synthesis and XSim. Contents stay hex.
    file mkdir [file join $sources mem]
    foreach image $images {
        set dst [file join $sources mem [file rootname [file tail $image]].mem]
        file copy [file join $repo_root $image] $dst
        add_files -fileset sources_1 -norecurse [list $dst]
    }
    lappend defines PROJECT_MEM
}
add_files -fileset sources_1 -norecurse $rtl_files
set_property include_dirs [list $include_dir] [get_filesets sources_1]
if {[llength $defines]} {
    set_property verilog_define $defines [get_filesets {sources_1 sim_1}]
}
if {$uart_boot} {
    puts "UART Boot: 50 MHz, PC=0x10000, CSR enabled, UART 115200 8N1."
}
add_files -fileset constrs_1 -norecurse [list $xdc_file]
# 保留原来的默认顶层。需要 50 MHz 时，source 前设置 use_basys3_50mhz 为 1。
if {$clock_50} {
    set_property top basys3_top [get_filesets sources_1]
} else {
    set_property top soc_top [get_filesets sources_1]
}
update_compile_order -fileset sources_1

if {[llength $tb_files] > 0} {
    add_files -fileset sim_1 -norecurse $tb_files
    set_property include_dirs [list $include_dir $tb_dir] [get_filesets sim_1]
    if {[file isfile [file join $tb_dir core tb_top.v]]} {
        set_property top tb_top [get_filesets sim_1]
    }
    update_compile_order -fileset sim_1
    puts "Simulation top: [get_property top [get_filesets sim_1]]"
}
puts "Created: $project_file"
puts "RTL files: [llength $rtl_files]; TB files: [llength $tb_files]"
if {$copy_sources} {
    foreach path [concat [get_files] [get_property include_dirs [get_filesets sources_1]] \
                         [get_property include_dirs [get_filesets sim_1]]] {
        if {![file exists $path] || [string first "$srcs/" [file normalize $path]] != 0} {
            error "Missing or external project dependency: $path"
        }
    }
    puts "Portable snapshot: keep risc_cpu.xpr and risc_cpu.srcs together. Recreate after source or image changes."
} else {
    puts "Development only: sources and images are referenced from the checkout."
}
