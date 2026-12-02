// =============================================================================
// link_led.sv — les 8 LEDs vertes montrent la LARGEUR DE LIEN NÉGOCIÉE.
//
// POURQUOI. La carte doit être la source de vérité : le LTSSM du Hard IP négocie
// x8/x4/x2/x1 selon le slot, et le même bitstream doit se comporter pareil sur
// toutes les cartes. Ce bloc lit le statut du HIP et allume 1/2/4/8 LEDs (barre)
// quand le lien est en L0 ; il clignote lentement si le lien est down (slot sans
// voie, riser sans lane) — le mode inerte, sans bloquer le POST.
//
// ENTRÉES.
//   ltssmstate  : 5 bits, 5'h10 = L0 (le lien est formé)
//   link_width  : 4 bits, la largeur NÉGOCIÉE (1, 2, 4, 8) — LnkSta[9:4]
//   link_up     : dl_up du HIP (le lien de données est up)
// SORTIE.
//   led[7:0]    : barre de largeur (x1 -> 1 LED, x8 -> 8 LEDs) ; clignote si down.
//
// PINS (carte Storey Peak, qsf de référence) :
//   LEDS[0]=PIN_A11 LEDS[1]=PIN_A10 LEDS[2]=PIN_B10 LEDS[3]=PIN_C10
//   LEDS[4]=PIN_C9  LEDS[5]=PIN_C8  LEDS[6]=PIN_B8  LEDS[7]=PIN_A8
//
// INTÉGRATION. Remplacer les affectations LEDS du top de référence par :
//   link_led u_link_led (.clk(clk), .rst(rst), .ltssmstate(pcie1_ltssmstate),
//                        .link_width(pcie1_link_width), .link_up(pcie1_dl_up),
//                        .led(LEDS));
// Les trois signaux viennent du bloc de statut PCIe (pcie_status_amm) ou du
// hip_status du HIP pcie1 — voir docs/projet-pcie-auto.md § 5.
// =============================================================================
module link_led (
    input  logic        clk,
    input  logic        rst,
    input  logic [4:0]  ltssmstate,
    input  logic [3:0]  link_width,
    input  logic        link_up,
    output logic [7:0]  led
);

    localparam logic [4:0] L0 = 5'h10;

    logic [23:0] blink;
    logic        up;
    logic [7:0]  bar;

    always_ff @(posedge clk or posedge rst) begin
        if (rst) blink <= 24'd0;
        else     blink <= blink + 24'd1;
    end

    assign up  = link_up && (ltssmstate == L0);
    // 1 -> 8'h01, 2 -> 8'h03, 4 -> 8'h0F, 8 -> 8'hFF (le décalage 8 donne 0, -1 = 255)
    assign bar = (8'h01 << link_width) - 8'h01;

    assign led = up ? bar : {8{~blink[23]}};   // down : clignotement lent (~0,7 Hz à 100 MHz)

endmodule
