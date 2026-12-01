// =============================================================================
// safe_idle — bitstream « inerte » pour la carte Microsoft Storey Peak
//
// Objectif : le FPGA est configuré, mais **rien** de ce qui part vers le
// connecteur PCIe n'est actif. La carte peut donc rester dans un slot du rig
// sans perturber le POST (ni link training, ni BAR, ni option ROM).
//
// Ce que ce design ne fait pas, volontairement :
//   - aucun Hard IP PCIe (donc aucun endpoint, aucun lien) ;
//   - aucun transceiver (les canaux restent éteints) ;
//   - aucune DDR3, aucun QSFP, aucune I2C ;
//   - aucune E/S utilisateur en sortie (cf. RESERVE_ALL_UNUSED_PINS dans le
//     .qsf : toutes les broches non utilisées sont en entrée haute impédance).
//
// Ce qu'il fait : un compteur et deux LED de la carte. C'est le seul moyen
// simple de vérifier à l'œil que le FPGA est bien configuré et que le design
// tourne, sans rien brancher sur le bus.
// =============================================================================
module safe_idle (
    input  wire clk_125m,   // oscillateur local OSC2, PIN_M23 — jamais le refclk PCIe
    output wire led_hb,     // LED0 (PIN_A11) : clignote à ~1 Hz
    output wire led_safe    // LED7 (PIN_A8)  : allumée fixe = « mode sûr »
);

    // 125 MHz / 2^27 = 0,93 Hz de bascule → ~1 Hz visible
    reg [26:0] div;

    always @(posedge clk_125m) begin
        div <= div + 27'd1;
    end

    assign led_hb   = div[26];
    assign led_safe = 1'b1;

endmodule
