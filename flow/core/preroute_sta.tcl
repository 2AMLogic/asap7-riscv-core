# Timing of one placed-and-clock-tree'd checkpoint at one corner, driven by
# flow/core/preroute_timing.sh. ASAP7 is a predictive PDK; every number is a
# predicted tool result and the wire delays are placement estimates.
#
# env (the OPENROAD_ prefix is what the containerised openroad forwards):
# OPENROAD_STA_ODB, OPENROAD_STA_LIB, OPENROAD_STA_OUT (report path prefix).
# Optional OPENROAD_STA_PERIOD is the clock period in ns (default 1.0).
# The wire RC repeats par_request's library.wire_rc (flow/lib.sh).
read_liberty $::env(OPENROAD_STA_LIB)
read_db $::env(OPENROAD_STA_ODB)
set_cmd_units -time ns -capacitance pF
set out $::env(OPENROAD_STA_OUT)
# The pinned flow's whole constraint set: one 1.0 ns clock, no I/O delays.
set period [expr {[info exists ::env(OPENROAD_STA_PERIOD)] ? $::env(OPENROAD_STA_PERIOD) : 1.0}]
puts "KLT_PERIOD $period"
create_clock -name clk_i -period $period [get_ports clk_i]
set_propagated_clock [all_clocks]
foreach kind {signal clock} {
  set_wire_rc -$kind -resistance 2.65684E-02 -capacitance 1.65790E-04
}
estimate_parasitics -placement

proc count {name objs} { puts "KLT_COUNT $name [llength $objs]" }

# Endpoint universe and the two report families.
count registers [all_registers -cells]
count register_data_pins [all_registers -data_pins]
count register_async_pins [all_registers -async_pins]
set outs [all_outputs]
count output_ports $outs
count input_ports [all_inputs]

proc pass {tag} {
  global out
  check_setup -verbose > ${out}_${tag}_check_setup.rpt
  foreach {kind delay} {setup max hold min} {
    report_worst_slack -$delay -digits 6 > ${out}_${tag}_${kind}_wns.rpt
    report_tns -$delay -digits 6 > ${out}_${tag}_${kind}_tns.rpt
    report_checks -path_delay $delay -group_path_count 10 -endpoint_path_count 1 \
      -sort_by_slack -digits 4 -fields {fanout capacitance slew} \
      > ${out}_${tag}_${kind}_paths.rpt
    report_checks -path_delay $delay -group_path_count 10 -endpoint_path_count 1 \
      -sort_by_slack -digits 6 -format json > ${out}_${tag}_${kind}_paths.json
  }
  # One line per constrained endpoint and check type, for the coverage count.
  foreach delay {max min} {
    foreach p [find_timing_paths -path_delay $delay -endpoint_path_count 1 \
                 -group_path_count 100000] {
      puts "KLT_END $tag $delay [get_full_name [$p pin]] [get_property $p slack]"
    }
  }
}

pass pinned
report_clock_skew -setup > ${out}_pinned_clock_skew.rpt

# Supplementary, NOT the pinned constraint set: zero external delay on every
# non-clock input and every output, so the boundary paths are visible too.
set data_inputs [lsearch -inline -all -not -exact [all_inputs] [get_ports clk_i]]
set_input_delay 0 -clock clk_i $data_inputs
set_output_delay 0 -clock clk_i $outs
pass io0
exit
