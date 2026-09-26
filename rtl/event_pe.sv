// =============================================================================
// event_pe.sv — Unité de calcul événementielle (AER) pour Stratix V GS
//
// Un événement = (adresse de sortie, valeur de poids int8). L'activation de la
// source est un scalaire int8 qui vaut pour toute la liste. L'unité calcule :
//
//     acc[adresse] += x * valeur
//
// **sans aucun multiplieur matériel** : le produit est obtenu par décalages et
// additions (7 additionneurs 24 bits), ce qui satisfait la contrainte du CDC.
// Le paramètre USE_DSP construit la variante à multiplieur, pour mesurer
// exactement ce que la contrainte coûte en ALMs et en fréquence.
//
// -----------------------------------------------------------------------------
// Format du flux (aligné, un mot de 16 bits par événement)
//
//   { valeur[15:8] , écart[7:0] }  écart ∈ [1, 255]  → 1 cycle
//   { valeur[15:8] , 8'h00 }       échappement : l'écart (24 bits) est dans les
//                                  DEUX mots suivants — 16 bits bas puis 8 bits
//                                  hauts — la valeur reste celle du mot courant.
//
// Pourquoi un format aligné plutôt que des varints en flux d'octets : un varint
// non aligné oblige à réassembler des octets à cheval sur les mots, ce qui coûte
// une file d'octets et un barrel shifter sur le chemin critique. Ici le cas
// courant — écart de 1 à 255, soit la quasi-totalité des événements d'un modèle
// dense — se décode en un cycle, et les grands sauts, rares, passent par une
// échappatoire explicite. Le logiciel produit ce format directement
// (`tools/gen_events.py`). La taille reste celle du format liste : un poids nul
// ne coûte rien.
//
// -----------------------------------------------------------------------------
// Propriété clé : dans une liste, les adresses sont STRICTEMENT croissantes
// (l'origine est à -1, donc tout écart vaut au moins 1). Le pipeline d'accumulation (lecture BRAM →
// addition → écriture) ne présente donc **jamais** de dépendance
// lecture-après-écriture, et tient 1 événement par cycle sans logique de
// contournement ni bulle.
// =============================================================================

`timescale 1ns/1ps

module event_pe #(
    parameter int ACC_AW  = 12,          // 2^ACC_AW accumulateurs
    parameter int ACC_W   = 24,          // ±8 M : largement suffisant
    parameter bit USE_DSP = 1'b0         // 0 = décalages+additions (CDC), 1 = DSP
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // --- flux d'événements ---
    input  logic [15:0]             s_data,
    input  logic                    s_valid,
    output logic                    s_ready,

    // --- activation de la source courante (scalaire de la liste) ---
    input  logic signed [7:0]       x,
    input  logic                    x_load,     // impulsion : nouvelle source

    // --- effacement du banc (obligatoire avant chaque produit) ---
    input  logic                    clear,
    output logic                    busy,

    // --- lecture du résultat (l'hôte ne lit que lorsque busy = 0) ---
    input  logic [ACC_AW-1:0]       rd_addr,
    output logic signed [ACC_W-1:0] rd_data,

    // --- compteurs de diagnostic ---
    output logic [31:0]             n_events,
    output logic [31:0]             n_escapes
);

    // --------------------------------------------------------------------- //
    // Déclarations
    // --------------------------------------------------------------------- //
    typedef enum logic [1:0] { D_EVENT, D_ESC_LO, D_ESC_HI } dec_t;

    dec_t                    dec_q;
    logic [15:0]             esc_lo_q;      // moitié basse de l'écart étendu
    logic signed [7:0]       esc_val_q;     // valeur mémorisée du mot d'échappement
    logic [31:0]             addr_q;        // adresse courante dans la liste
    logic signed [7:0]       x_q;           // activation courante
    logic [31:0]             n_ev_q, n_esc_q;

    logic                    ev_valid;
    logic [ACC_AW-1:0]       ev_addr;
    logic signed [7:0]       ev_val;
    logic signed [23:0]      prod;

    logic                    v1_q, v2_q, v3_q;
    logic [ACC_AW-1:0]       a1_q, a2_q, a3_q;
    logic signed [23:0]      p1_q, p2_q;
    logic signed [ACC_W-1:0] acc_r;
    logic signed [ACC_W-1:0] sum, sum_q;
    logic [ACC_AW:0]         clr_q;         // bit de poids fort = effacement en cours
    logic                    clr_busy;

    logic signed [ACC_W-1:0] bram [0:(1<<ACC_AW)-1];

    // --------------------------------------------------------------------- //
    // Décodeur
    // --------------------------------------------------------------------- //
    always_comb begin
        ev_valid = 1'b0;
        ev_val   = s_data[15:8];
        ev_addr  = addr_q[ACC_AW-1:0];
        case (dec_q)
            D_EVENT: if (s_valid && (s_data[7:0] != 8'h00)) begin
                ev_valid = 1'b1;
                ev_addr  = addr_q[ACC_AW-1:0] + s_data[7:0];
            end
            D_ESC_HI: if (s_valid) begin
                ev_valid = 1'b1;
                // écart étendu sur 24 bits : 16 bits bas puis 8 bits hauts.
                // La valeur vient du mot d'ÉCHAPPEMENT, pas de celui-ci.
                ev_addr  = addr_q[ACC_AW-1:0] + {s_data[7:0], esc_lo_q};
                ev_val   = esc_val_q;
            end
            default: ;
        endcase
    end

    // --------------------------------------------------------------------- //
    // Produit x * valeur — décalages et additions, ou DSP
    // --------------------------------------------------------------------- //
    generate
        if (USE_DSP) begin : g_dsp
            (* multstyle = "dsp" *)
            wire signed [15:0] p = x_q * ev_val;
            assign prod = {{8{p[15]}}, p};
        end else begin : g_logic
            // x * w = Σ_{b<7} (w[b] ? x<<b : 0) − (w[7] ? x<<7 : 0)
            logic signed [23:0] xs;
            always_comb begin
                xs   = {{16{x_q[7]}}, x_q};
                prod = 24'sd0;
                for (int b = 0; b < 7; b++)
                    if (ev_val[b]) prod = prod + (xs <<< b);
                if (ev_val[7]) prod = prod - (xs <<< 7);
            end
        end
    endgenerate

    // --------------------------------------------------------------------- //
    // Pipeline accumulateur : lecture BRAM (1 cycle) → addition → écriture
    //
    //   cycle N   : ev_addr/ev_val valides → a1_q, p1_q
    //   cycle N+1 : le port de lecture reçoit a1_q
    //   cycle N+2 : acc_r = bram[a1_q], somme = acc_r + p2_q → a3_q, sum_q
    //   cycle N+3 : écriture de bram[a3_q]
    // Aucun aléa : les adresses d'une liste sont strictement croissantes.
    // --------------------------------------------------------------------- //
    assign sum      = acc_r + p2_q[ACC_W-1:0];
    assign clr_busy = clr_q[ACC_AW];
    assign busy     = v1_q | v2_q | v3_q | clr_busy;
    assign rd_data  = acc_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v1_q <= 1'b0; v2_q <= 1'b0; v3_q <= 1'b0;
            a1_q <= '0;   a2_q <= '0;   a3_q <= '0;
            p1_q <= '0;   p2_q <= '0;
            sum_q <= '0;
            acc_r <= '0;
        end else begin
            v1_q <= ev_valid;
            a1_q <= ev_addr;
            p1_q <= prod;
            v2_q <= v1_q;
            a2_q <= a1_q;
            p2_q <= p1_q;
            v3_q <= v2_q;
            a3_q <= a2_q;
            sum_q <= sum;
            // Port de lecture synchrone : l'adresse a1_q est présentée
            // directement, la donnée sort au cycle suivant — soit exactement
            // en face de p2_q et a2_q. Passer par un registre d'adresse
            // supplémentaire décalait la donnée d'un étage par rapport au
            // produit (erreur corrigée après simulation).
            acc_r <= bram[busy ? a1_q : rd_addr];
        end
    end

    always_ff @(posedge clk) begin
        if (clr_busy)         bram[clr_q[ACC_AW-1:0]] <= '0;
        else if (v3_q)        bram[a3_q] <= sum_q;
    end

    // compteur d'effacement : 2^ACC_AW cycles
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)               clr_q <= '0;
        else if (clear)           clr_q <= {1'b1, {ACC_AW{1'b0}}};
        else if (clr_busy)        clr_q <= clr_q + 1'b1;
    end

    // --------------------------------------------------------------------- //
    // Séquencement du décodeur
    // --------------------------------------------------------------------- //
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dec_q    <= D_EVENT;
            esc_lo_q   <= '0;
            esc_val_q  <= '0;
            addr_q   <= '0;
            x_q      <= '0;
            n_ev_q   <= '0;
            n_esc_q  <= '0;
        end else begin
            // Priorité à x_load sur l'événement : les deux peuvent tomber le
            // même cycle (dernier mot d'une liste et chargement de l'activation
            // suivante). L'adresse de CET événement est déjà calculée de façon
            // combinatoire à partir de l'ancienne origine, donc il n'est pas
            // perdu ; seule la remise à l'origine est en jeu. Sans cette
            // priorité, la liste suivante repartait de l'adresse précédente
            // (bug trouvé en simulation : première destination à 4864 au lieu
            // de 0).
            if (x_load) begin
                x_q    <= x;
                addr_q <= 32'hFFFF_FFFF;   // origine à -1 : premier écart ≥ 1
            end else if (ev_valid) begin
                addr_q <= {20'b0, ev_addr};
            end
            if (ev_valid) n_ev_q <= n_ev_q + 1'b1;
            case (dec_q)
                D_EVENT: if (s_valid && (s_data[7:0] == 8'h00)) begin
                    // mémoriser la valeur : les deux mots suivants ne portent
                    // que l'écart
                    esc_val_q <= s_data[15:8];
                    dec_q     <= D_ESC_LO;
                    n_esc_q   <= n_esc_q + 1'b1;
                end
                D_ESC_LO: if (s_valid) begin
                    esc_lo_q  <= s_data;
                    esc_val_q <= esc_val_q;   // conservé tel quel
                    dec_q     <= D_ESC_HI;
                end
                D_ESC_HI: if (s_valid) dec_q <= D_EVENT;
                default: dec_q <= D_EVENT;
            endcase
        end
    end

    assign s_ready   = ~clr_busy;   // le flux est suspendu pendant l'effacement
    assign n_events  = n_ev_q;
    assign n_escapes = n_esc_q;

endmodule
