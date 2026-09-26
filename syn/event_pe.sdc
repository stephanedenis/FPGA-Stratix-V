# Contrainte d'horloge volontairement ambitieuse : on cherche la fréquence
# maximale réelle, quartus_sta la donnera dans son rapport.
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay  -clock clk -max 1.0 [all_inputs]
set_input_delay  -clock clk -min 0.5 [all_inputs]
set_output_delay -clock clk -max 1.0 [all_outputs]
set_output_delay -clock clk -min 0.5 [all_outputs]
derive_clock_uncertainty
