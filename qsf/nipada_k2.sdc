# SDC — Kernel 2 : v14_graph_dijkstra @ 200 MHz
# Stratix V GS 5SGSKF40I3LNAC

create_clock -name clk -period 5.000 [get_ports clk]

set_input_delay  -clock clk -max 1.0 [all_inputs]
set_output_delay -clock clk -max 1.0 [all_outputs]

derive_clock_uncertainty
