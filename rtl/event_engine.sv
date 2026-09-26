// =============================================================================
// event_engine.sv — Banc de N unités événementielles + réseau de réduction
//
// Chaque PE traite ses propres listes de sources et possède son banc
// d'accumulateurs. En fin de produit, le réseau de réduction somme les N bancs
// adresse par adresse — c'est la version matérielle de la réduction que le
// moteur logiciel fait entre ses workers.
//
// Choix de conception : les PE ne partagent PAS l'accumulateur. C'est ce qui
// permet à chacun de tenir 1 événement par cycle sans arbitrage ; le coût est
// un banc de BRAM par PE et une passe de réduction finale. Le moteur logiciel a
// montré que partager un grand accumulateur entre plusieurs workers fait
// effondrer le débit dès que les événements sont épars (cf. rapport
// d'inférence) : ici le banc reste petit et privé, ce qui est exactement la
// même conclusion.
// =============================================================================

`timescale 1ns/1ps

module event_engine #(
    parameter int N_PE    = 8,
    parameter int ACC_AW  = 13,
    parameter int ACC_W   = 24,
    parameter bit USE_DSP = 1'b0,
    /// 1 = source d'événements interne (LFSR) : sert à mesurer les ressources
    /// réelles et à faire l'auto-test sur carte sans lecteur DDR3. Sans cela,
    /// les entrées resteraient des broches virtuelles — que Quartus traite
    /// comme des constantes et **fusionne les PE identiques** (constaté : 1 968
    /// registres pour 32 PE au lieu de 6 336).
    parameter bit SYNTH   = 1'b0
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // --- flux d'événements : un mot de 16 bits par PE ---
    input  logic [N_PE*16-1:0]      s_data_flat,
    input  logic [N_PE-1:0]         s_valid,
    output logic [N_PE-1:0]         s_ready,

    // --- activation de la source courante, par PE ---
    input  logic [N_PE*8-1:0]       x_flat,
    input  logic [N_PE-1:0]         x_load,

    // --- effacement simultané de tous les bancs ---
    input  logic                    clear,
    output logic                    busy,

    // --- réduction : lit les N bancs à la même adresse et les somme ---
    input  logic                    red_en,
    input  logic [ACC_AW-1:0]       red_addr,
    output logic signed [ACC_W+$clog2(N_PE)-1:0] red_sum,

    // --- compteurs ---
    output logic [N_PE*32-1:0]      n_events_flat,
    output logic [N_PE*32-1:0]      n_escapes_flat
);

    localparam int SW = ACC_W + $clog2(N_PE);

    logic [N_PE-1:0]         pe_busy;
    logic signed [ACC_W-1:0] rd_data [N_PE];
    logic [ACC_AW-1:0]       rd_addr_flat;
    logic                    red_en_q;
    logic signed [ACC_W-1:0] rd_q [N_PE];
    logic signed [SW-1:0]    tree [N_PE];

    // l'adresse de réduction est présentée à tous les PE
    assign rd_addr_flat = red_addr;

    // --------------------------------------------------------------------- //
    // Source interne : un LFSR par PE (mesure de ressources, auto-test)
    // --------------------------------------------------------------------- //
    logic [N_PE*16-1:0] synth_data;
    logic [N_PE-1:0]    synth_valid;
    logic [N_PE*8-1:0]  synth_x;
    logic [N_PE-1:0]    synth_xload;
    logic [15:0]        lfsr [N_PE];
    logic [7:0]         xlfsr [N_PE];
    logic [5:0]         cnt [N_PE];

    generate
        if (SYNTH) begin : g_synth
            for (i = 0; i < N_PE; i++) begin : g_src
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        lfsr[i]  <= 16'hACE1 ^ (i * 16'h1111);
                        xlfsr[i] <= 8'h5A ^ (i * 8'h07);
                        cnt[i]   <= '0;
                    end else if (run) begin
                        lfsr[i]  <= {lfsr[i][14:0], lfsr[i][15] ^ lfsr[i][13] ^ lfsr[i][12] ^ lfsr[i][10]};
                        xlfsr[i] <= {xlfsr[i][6:0], xlfsr[i][7] ^ xlfsr[i][5] ^ xlfsr[i][4] ^ xlfsr[i][3]};
                        cnt[i]   <= cnt[i] + 1'b1;
                    end
                end
                // écart toujours non nul (jamais d'échappement) et valeur signée
                assign synth_data[i*16 +: 16] = {lfsr[i][15:8], lfsr[i][7:0] | 8'h01};
                assign synth_valid[i]         = run;
                assign synth_x[i*8 +: 8]      = xlfsr[i];
                assign synth_xload[i]         = (cnt[i] == 6'd0) & run;
            end
        end
    endgenerate

    logic run;
    logic [N_PE*16-1:0] pe_data;
    logic [N_PE-1:0]    pe_valid, pe_xload;
    logic [N_PE*8-1:0]  pe_x;

    assign pe_data  = SYNTH ? synth_data  : s_data_flat;
    assign pe_valid = SYNTH ? synth_valid : s_valid;
    assign pe_x     = SYNTH ? synth_x     : x_flat;
    assign pe_xload = SYNTH ? synth_xload : x_load;

    genvar i;
    generate
        for (i = 0; i < N_PE; i++) begin : g_pe
            event_pe #(.ACC_AW(ACC_AW), .ACC_W(ACC_W), .USE_DSP(USE_DSP)) pe (
                .clk(clk), .rst_n(rst_n),
                .s_data(pe_data[i*16 +: 16]),
                .s_valid(pe_valid[i]),
                .s_ready(s_ready[i]),
                .x(pe_x[i*8 +: 8]),
                .x_load(pe_xload[i]),
                .clear(clear),
                .busy(pe_busy[i]),
                .rd_addr(rd_addr_flat),
                .rd_data(rd_data[i]),
                .n_events(n_events_flat[i*32 +: 32]),
                .n_escapes(n_escapes_flat[i*32 +: 32])
            );
        end
    endgenerate

    // Le PE sort sa donnée de lecture un cycle après l'adresse : on enregistre
    // l'adresse et les données pour aligner la somme.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            red_en_q <= 1'b0;
            for (int k = 0; k < N_PE; k++) rd_q[k] <= '0;
        end else begin
            red_en_q <= red_en;
            for (int k = 0; k < N_PE; k++) rd_q[k] <= rd_data[k];
        end
    end

    // arbre d'addition
    always_comb begin
        for (int k = 0; k < N_PE; k++)
            tree[k] = {{(SW-ACC_W){rd_q[k][ACC_W-1]}}, rd_q[k]};
        for (int niveau = N_PE; niveau > 1; niveau = niveau / 2)
            for (int k = 0; k < niveau / 2; k++)
                tree[k] = tree[2*k] + tree[2*k + 1];
    end

    assign red_sum = tree[0];
    assign busy    = |pe_busy;

    /// Le banc tourne en continu : c'est une mesure de ressources et un
    /// auto-test, pas un produit commandé par un hôte.
    assign run = 1'b1;

endmodule
