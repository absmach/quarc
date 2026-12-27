# SPDX-License-Identifier: Apache-2.0
# Extracted slow/cold checks identified two weak nets on each of two
# routes. Also cover drivers within 15% of a transition or load limit
# on the second route. Refuse a changed cell or output net.
set block [ord::get_db_block]
global_route -start_incremental
foreach repair {
    {_17162_ Y o22ai_1 o22ai_2 _04493_}
    {_20644_ Y nor3_1 nor3_2 _07081_}
    {_11884_ Y nor4_1 nor4_2 _09038_}
    {_12430_ Y a31oi_1 a31oi_2 _09583_}
    {_13206_ X xor2_1 xor2_2 _10266_}
    {_13343_ Y xnor2_1 xnor2_2 _10403_}
    {_13529_ Y nor4_1 nor4_2 _10589_}
    {_13753_ Y a21oi_1 a21oi_2 _10792_}
    {_15261_ Y a211oi_1 a211oi_2 _02861_}
    {_16841_ Y xnor2_1 xnor2_2 _04172_}
    {_16868_ Y o221ai_1 o221ai_2 _04199_}
    {_16873_ Y inv_1 inv_2 _04204_}
    {_17070_ X xor2_1 xor2_2 _04401_}
    {_19236_ Y mux2i_1 mux2i_2 _06070_}
    {_20607_ Y nor3_1 nor3_2 _07044_}
    {_20882_ Y a21boi_0 a21boi_1 _07288_}
    {_21797_ Y xnor2_1 xnor2_2 _08065_}
    {input601 X buf_1 buf_2 net600}
    {input621 X buf_1 buf_2 net620}
    {input638 X buf_1 buf_2 net637}
    {input718 X buf_1 buf_2 net717}
    {place2920 X buf_2 buf_4 net2919}
    {{u_managed.u_policy.image\[80\]$_SDFFE_PN0P_} Q dfxtp_1 dfxtp_2 {u_managed.u_policy.image\[80\]}}
} {
    lassign $repair driver terminal original replacement expected
    set inst [$block findInst $driver]
    if {$inst eq "NULL" || [[$inst getMaster] getName] ne "sky130_fd_sc_hd__$original"} {
        error "Review combined boot driver $driver"
    }
    set net [[$block findITerm $driver/$terminal] getNet]
    if {[$net getName] ne $expected} {
        error "Review $driver/$terminal expected $expected got [$net getName]"
    }
    puts "Upsizing $driver from $original to $replacement"
    replace_cell $driver sky130_fd_sc_hd__$replacement
}
detailed_placement -quiet
check_placement -placeable -verbose
global_route -end_incremental
