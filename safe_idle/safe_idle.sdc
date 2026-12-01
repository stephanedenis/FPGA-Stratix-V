# Contraintes du bitstream « inerte » : une seule horloge, deux LED.
create_clock -name clk_125m -period 8.0 [get_ports clk_125m]

derive_pll_clocks
derive_clock_uncertainty

# Les LED sont du témoin visuel : aucun chemin critique à fermer.
set_false_path -to [get_ports {led_hb led_safe}]
