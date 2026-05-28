// =============================================================================
// v14_l2_distance.sv — Kernel 1 : Distance L2 dans l'espace V14
// Target : Stratix V GS (5SGSKF40I3LNAC) — Storey Peak
// Version : §371 ébauche simulation
//
// Architecture : pipeline 3 étages
//   Cycle 1 : (a_i - b_i)  pour chaque dimension (soustraction Q0.16)
//   Cycle 2 : (a_i - b_i)² pour chaque dimension (multiplier 17×17 → DSP)
//   Cycle 3 : somme des 14 carrés → o_dist_sq
//
// Format fixed-point : Q0.16 (16 bits fractionnaires, valeurs [0, 1))
//   chaque atome V14 ∈ [0, 1) → représenté sur 16 bits unsigned
//   distance² ∈ [0, 14) → représenté sur 32 bits (4 bits entier + 28 frac)
//
// Latence réelle : 2 cycles (pipeline: diff[T] → sq[T+1] → sum/out[T+2])
// Débit          : 1 paire/cycle (pipeline plein)
// Ressources     : 14 DSP blocks (multiplieurs 18×18 Stratix V)
// =============================================================================

`timescale 1ns/1ps

module v14_l2_distance #(
    parameter int DIMS  = 14,          // Nombre d'atomes V14
    parameter int W_IN  = 16,          // Largeur input Q0.16
    parameter int W_SQ  = 32,          // Largeur diff² accumulé
    parameter int LATENCY = 2          // Cycles réels input→output (diff+sq+sum)
)(
    input  logic                   clk,
    input  logic                   rst_n,

    // Paire de vecteurs V14 en entrée (aplatis : DIMS × W_IN bits)
    input  logic [DIMS*W_IN-1:0]   i_vec_a,
    input  logic [DIMS*W_IN-1:0]   i_vec_b,
    input  logic                   i_valid,
    input  logic [31:0]            i_tag,    // tag passé en pipeline (id paire)

    // Distance² en sortie
    output logic [W_SQ-1:0]        o_dist_sq,
    output logic                   o_valid,
    output logic [31:0]            o_tag
);

    // -------------------------------------------------------------------------
    // Étage 1 : différence signée + mise au carré (14 DSP blocks en parallèle)
    // -------------------------------------------------------------------------
    logic signed [W_IN:0]   diff  [DIMS];   // W_IN+1 bits (signe)
    logic        [W_SQ-1:0] sq    [DIMS];   // (W_IN+1)² → 34 bits max, tronqué

    logic        [LATENCY-1:0] valid_pipe;
    logic [31:0]               tag_pipe [LATENCY];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe <= '0;
            o_dist_sq  <= '0;
            o_valid    <= 1'b0;
            o_tag      <= '0;
        end else begin
            // Pipeline du signal valid et du tag
            valid_pipe <= {valid_pipe[LATENCY-2:0], i_valid};
            tag_pipe[0] <= i_tag;
            for (int s = 1; s < LATENCY; s++)
                tag_pipe[s] <= tag_pipe[s-1];

            // Étage 1 : diff² pour chaque dimension (inférence DSP)
            for (int d = 0; d < DIMS; d++) begin
                diff[d] <= $signed({1'b0, i_vec_a[d*W_IN +: W_IN]}) - $signed({1'b0, i_vec_b[d*W_IN +: W_IN]});
                sq[d]   <= diff[d] * diff[d];  // inféré sur DSP Stratix V
            end

            // Étage 2-5 : somme des carrés (Quartus aplatit en arbre DSP)
            begin
                logic [W_SQ-1:0] sum;
                sum = '0;
                for (int d = 0; d < DIMS; d++)
                    sum += sq[d];
                o_dist_sq <= sum;
            end
            o_valid   <= valid_pipe[LATENCY-1];
            o_tag     <= tag_pipe[LATENCY-1];
        end
    end

endmodule
