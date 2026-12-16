# 2b_pin.tcl —— 只负责信号 pin 的位置（输入左边、输出右边）
# 删掉旧的信号 terminal（保留 VDD/VSS 的 PG terminal）
foreach_in_collection p [get_ports *] {
    set n [get_object_name $p]
    if {$n eq "VDD" || $n eq "VSS"} { continue }
    catch {remove_terminal [get_terminals -of $p]}
}

# 左侧/右侧 PG pin（M6, 6um 高）占用的 y 带（含 10um 余量）
# VDD: 144.5 304.5 464.5 624.5 ; VSS: 137 297 457 617
set pg_bands {127 161 287 321 447 481 607 641}
# 时钟位置（左侧正中）也要避让
set clk_band {378 402}

proc next_free {y bands} {
    set y [expr {int($y)}]
    while {1} {
        set ok 1
        foreach {a b} $bands {
            if {$y >= $a && $y <= $b} { set ok 0 }
        }
        if {$ok} { return $y }
        incr y 2
    }
}

# ---------------- 左边 24 个输入（M2） ----------------
set ins {clk rst_n in_data[0] in_data[1] in_data[2] in_data[3] in_data[4] in_data[5] in_data[6] in_data[7] in_data[8] in_data[9] in_data[10] in_data[11] in_data[12] in_data[13] in_data[14] in_data[15] in_valid in_type[0] in_type[1] in_ctrl[0] in_ctrl[1] in_ctrl[2]}

# clk 固定左侧正中间
create_terminal -bbox {0 390 2 392} -layer METAL2 -port clk

set others {}
foreach p $ins { if {$p ne "clk"} { lappend others $p } }
set n [llength $others]
set pitch [expr {(760.0 - 20.0) / $n}]
set i 0
foreach p $others {
    set y [next_free [expr {20 + $i * $pitch}] [concat $pg_bands $clk_band]]
    create_terminal -bbox [list 0 $y 2 [expr {$y+2}]] -layer METAL2 -port $p
    incr i
}

# ---------------- 右边 7 个输出（M2） ----------------
set outs {out_data[0] out_data[1] out_data[2] out_data[3] out_valid out_status req_fc}
set n [llength $outs]
set pitch [expr {(760.0 - 20.0) / $n}]
set i 0
foreach p $outs {
    set y [next_free [expr {20 + $i * $pitch}] $pg_bands]
    create_terminal -bbox [list 778 $y 780 [expr {$y+2}]] -layer METAL2 -port $p
    incr i
}

save_mw_cel -as pins
