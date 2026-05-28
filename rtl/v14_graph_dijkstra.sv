// =============================================================================
// v14_graph_dijkstra.sv — Kernel 2 : Bellman-Ford sur sous-graphe §334
// Target : Stratix V GS (5SGSKF40I3LNAC) — Storey Peak
// Version : §371 ébauche simulation
//
// Algorithme : Bellman-Ford (N_NODES itérations, chacune scanne N_EDGES×2 sens)
// Format poids : Q4.12 (× 4096) — VOPT v8 : direct=0.01, indirect=1.0, other=1.8
// Graphe : sous-graphe §334 induit sur 107 noeuds actifs, 133 arêtes non-orientées
//
// Paramètres :
//   N_NODES = 107,  N_EDGES = 133  (COO non-orienté)
//   W_NODE  = 8     W_DIST  = 24   W_WGHT = 14
//
// Latence  : N_NODES × 2 × N_EDGES cycles = 28 462 cycles @ 200 MHz ≈ 0.14 ms
// Débit    : 1 calcul complet / ~142 μs (pipeline multi-source si besoin)
//
// Stockage registre (petit graphe) :
//   d_bf[0..N-1]   : N_NODES × W_DIST  = 107 × 24 = 2 568 bits
//   coo_src/dst    : N_EDGES × W_NODE  = 133 × 8  = 1 064 bits chacun
//   coo_wgt        : N_EDGES × W_WGHT  = 133 × 14 = 1 862 bits
// Total ≈ 6.5 Kbits — parfaitement adapté aux registres Stratix V
// =============================================================================

`timescale 1ns/1ps

module v14_graph_dijkstra #(
    parameter int N_NODES = 107,      // Noeuds sous-graphe §334
    parameter int N_EDGES = 133,      // Arêtes COO non-orientées
    parameter int W_NODE  = 8,        // ceil(log2(107))+1
    parameter int W_DIST  = 24,       // Q4.12 sur 24 bits (max d_bf ~90×4096)
    parameter int W_WGHT  = 14,       // Q4.12 : max 7373 < 2^13, marge 14b
    parameter int INF     = 24'hFFFFFE,  // Sentinel infini (< FFFF pour détection)
    // Chemins .mem (relatifs au répertoire de simulation)
    parameter string MEM_SRC = "../sim/graph_sub334_src.mem",
    parameter string MEM_DST = "../sim/graph_sub334_dst.mem",
    parameter string MEM_WGT = "../sim/graph_sub334_wgt.mem"
)(
    input  logic                   clk,
    input  logic                   rst_n,

    // Requête : noeud source
    input  logic [W_NODE-1:0]      i_source,   // index 0..N_NODES-1
    input  logic                   i_start,    // pulse 1 cycle pour lancer

    // Résultats : distances depuis i_source vers tous les noeuds
    output logic [W_DIST-1:0]      o_dist [0:N_NODES-1],
    output logic                   o_valid     // 1 quand o_dist est stable
);

    // ── ROMs COO (initialisées depuis .mem) ────────────────────────────────────
    logic [W_NODE-1:0] coo_src [0:N_EDGES-1];
    logic [W_NODE-1:0] coo_dst [0:N_EDGES-1];
    logic [W_WGHT-1:0] coo_wgt [0:N_EDGES-1];

    initial begin
        $readmemh(MEM_SRC, coo_src);
        $readmemh(MEM_DST, coo_dst);
        $readmemh(MEM_WGT, coo_wgt);
    end

    // ── Tableau des distances (registres) ─────────────────────────────────────
    logic [W_DIST-1:0] d_bf [0:N_NODES-1];

    // ── FSM ───────────────────────────────────────────────────────────────────
    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_INIT  = 3'd1,     // initialise d_bf[]
        S_RELAX = 3'd2,     // Bellman-Ford : scan arêtes
        S_DONE  = 3'd3
    } state_t;

    state_t                    state;
    logic [W_NODE-1:0]         source_r;   // source latché
    logic [$clog2(N_EDGES):0]  edge_cnt;   // compteur arête courante
    logic                      relax_dir;  // 0=direct, 1=inverse
    logic [$clog2(N_NODES):0]  iter_cnt;   // numéro d'itération BF

    // Signaux combinatoires pour la relaxation courante
    logic [W_NODE-1:0] cur_u, cur_v;
    logic [W_WGHT-1:0] cur_w;
    logic [W_DIST-1:0] new_dist;
    logic              relax_ok;

    always_comb begin
        // Choisir u et v selon la direction
        if (relax_dir == 1'b0) begin
            cur_u = coo_src[edge_cnt];
            cur_v = coo_dst[edge_cnt];
        end else begin
            cur_u = coo_dst[edge_cnt];
            cur_v = coo_src[edge_cnt];
        end
        cur_w    = coo_wgt[edge_cnt];
        // d_bf[u] + w (avec saturation pour éviter overflow)
        new_dist = (d_bf[cur_u] == INF) ? INF :
                   (d_bf[cur_u] + {10'b0, cur_w});
        // Relaxation possible si new_dist < d_bf[v] et d_bf[u] != INF
        relax_ok = (new_dist < d_bf[cur_v]) && (d_bf[cur_u] != INF);
    end

    // ── FSM séquentielle ──────────────────────────────────────────────────────
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            o_valid   <= 1'b0;
            iter_cnt  <= '0;
            edge_cnt  <= '0;
            relax_dir <= 1'b0;
            source_r  <= '0;
            for (int i = 0; i < N_NODES; i++)
                d_bf[i] <= INF;
        end else begin
            case (state)

                S_IDLE: begin
                    o_valid <= 1'b0;
                    if (i_start) begin
                        source_r <= i_source;
                        state    <= S_INIT;
                        iter_cnt <= '0;
                        edge_cnt <= '0;
                        relax_dir <= 1'b0;
                    end
                end

                S_INIT: begin
                    // Cycle unique : initialise d_bf (registres parallèles)
                    for (int i = 0; i < N_NODES; i++)
                        d_bf[i] <= INF;
                    d_bf[source_r] <= '0;
                    state <= S_RELAX;
                end

                S_RELAX: begin
                    // Relaxation de l'arête courante (direction relax_dir)
                    if (relax_ok)
                        d_bf[cur_v] <= new_dist;

                    // Avancer : direction → arête → itération
                    if (relax_dir == 1'b0) begin
                        relax_dir <= 1'b1;  // traiter l'arête inverse
                    end else begin
                        relax_dir <= 1'b0;
                        if (edge_cnt == N_EDGES - 1) begin
                            edge_cnt <= '0;
                            if (iter_cnt == N_NODES - 1)
                                state <= S_DONE;
                            else
                                iter_cnt <= iter_cnt + 1'b1;
                        end else begin
                            edge_cnt <= edge_cnt + 1'b1;
                        end
                    end
                end

                S_DONE: begin
                    // Copie d_bf → o_dist et signal valid
                    for (int i = 0; i < N_NODES; i++)
                        o_dist[i] <= d_bf[i];
                    o_valid <= 1'b1;
                    state   <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
