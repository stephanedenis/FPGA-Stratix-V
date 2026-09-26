// =============================================================================
// event_reader.sv — Lecteur de listes DDR3 → trains d'événements
//
// C'est la pièce qui fixe le débit réel : elle transforme trois structures
// mémoire en un flux d'événements continu pour un PE.
//
//   1. LISTE D'ACTIVATIONS — la suite des sources actives (indice + valeur).
//      Le lecteur la parcourt et ne traite qu'une entrée sur N_READER (phase
//      PHASE) : plusieurs lecteurs se partagent le travail **sans aucun
//      arbitrage ni communication entre eux**.
//   2. TABLE DES OFFSETS — un mot de 64 bits par source porte le début ET la fin
//      de sa liste : une seule lecture, jamais à cheval sur une rafale.
//   3. LISTE DE CONNEXIONS — le train d'événements de cette source, transmis au
//      PE **sans décodage** : le format en mémoire est déjà celui que le PE
//      consomme.
//
// Dimensionnement : le mot mémoire fait 64 bits, soit 4 événements par coup. Une
// rafale de 8 coups apporte 32 événements en 8 cycles, que le PE consomme en 32
// cycles. La FIFO fait 256 événements : c'est **quatre fois** la latence mémoire
// (24 cycles + 8 de rafale), la marge nécessaire pour que la demande suivante
// soit déjà partie quand la précédente se vide. Mesuré : avec 64 mots — soit
// exactement la latence — le PE restait affamé 28 % du temps.
//
// Contrat de format : les listes sont **alignées sur 4 mots de 16 bits** et
// bourrées avec `{0x00, 0x01}` (valeur nulle, écart de 1). Une valeur nulle ne
// contribue rien à l'accumulateur : le bourrage est neutre par construction, et
// le lecteur pousse toujours des lignes mémoire entières.
//
// Bande passante : 1 événement/cycle à 177 MHz = 354 Mo/s par PE. Vingt-sept PE
// saturent les 9,66 Go/s mesurés de la DDR3.
// =============================================================================

`timescale 1ns/1ps

module event_reader #(
    parameter int AW       = 32,
    parameter int BURST    = 8,          // mots de 64 bits par rafale
    parameter int FIFO_AW  = 8,          // 256 mots : 4x la latence mémoire
    parameter int PHASE    = 0,
    parameter int N_READER = 1
) (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              start,
    output logic              done,

    // --- maître mémoire : 64 bits, un coup par cycle, adresses alignées ---
    output logic [AW-1:0]     mem_addr,
    output logic              mem_read,
    input  logic [63:0]       mem_rdata,
    input  logic              mem_rvalid,

    // --- flux d'événements vers le PE ---
    output logic [15:0]       ev_data,
    output logic              ev_valid,
    input  logic              ev_ready,
    output logic signed [7:0] x,
    output logic              x_load,

    output logic [31:0]       n_events,
    output logic [31:0]       n_act_seen
);
    localparam int WORDS = 1 << FIFO_AW;             // mots de 16 bits dans la FIFO

    // --------------------------------------------------------------------- //
    // FIFO : écriture d'une ligne (4 événements) par cycle, lecture d'un mot
    // --------------------------------------------------------------------- //
    logic [63:0]      fifo [0:(WORDS/4)-1];
    logic [FIFO_AW+1:0] wcnt, rcnt;                  // en mots de 16 bits
    wire  [FIFO_AW+1:0] occ = wcnt - rcnt;

    assign ev_data  = fifo[rcnt[FIFO_AW-1:2]][rcnt[1:0]*16 +: 16];
    assign ev_valid = (occ != 0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rcnt <= '0;
        else if (ev_valid && ev_ready) rcnt <= rcnt + 1'b1;
    end

    // --------------------------------------------------------------------- //
    // État
    // --------------------------------------------------------------------- //
    typedef enum logic [3:0] {
        S_IDLE, S_WAIT, S_HDR, S_ACT_REQ, S_ACT_FILL, S_ACT_DEC,
        S_TAB_REQ, S_TAB, S_XLOAD, S_LIST_REQ, S_LIST_FILL, S_DONE
    } st_t;
    st_t st;

    logic [AW-1:0] req_addr;
    logic          req_go;
    logic [1:0]    kind;              // 0 en-tête, 1 table, 2 activations, 3 listes
    logic [3:0]    beat;
    wire           last_beat = (beat == BURST[3:0] - 1);

    logic [63:0]   hdr      [0:3];
    logic [63:0]   tab_q;                        // { début, fin } de la source
    logic [63:0]   act_line [0:BURST-1];         // lignes d'activations reçues
    logic [63:0]   list_line[0:1][0:BURST-1];   // double tampon de rafale

    logic [31:0]   n_src_q, act_words_q, table_ptr_q, act_ptr_q, lists_ptr_q;
    logic [31:0]   act_base_q, act_avail_q, act_pos_q;
    logic [31:0]   n_act_q, src_cur_q, src_sel_q;
    logic [31:0]   list_lo_q, list_hi_q, push_n_q, push_i_q;
    logic [31:0]   req_cur_q, req_words_q, buf_n_q [0:1];
    logic          wr_buf, rd_buf, inflight, rdy [0:1];
    logic signed [7:0] x_q;
    logic [1:0]    adec, phase_q;
    logic [23:0]   adelta_q;

    assign done     = (st == S_DONE);
    assign mem_addr = req_addr;
    assign mem_read = req_go;

    function automatic logic [15:0] w16(input logic [63:0] line, input logic [1:0] k);
        w16 = line[{k, 4'b0} +: 16];
    endfunction

    // nombre de mots d'activation disponibles dans la rafale courante
    function automatic logic [31:0] min32(input logic [31:0] a, input logic [31:0] b);
        min32 = (a < b) ? a : b;
    endfunction

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; req_go <= 1'b0; beat <= '0; kind <= '0;
            wcnt <= '0;          // rcnt est remis à zéro par son propre bloc
            n_src_q <= '0; act_words_q <= '0; table_ptr_q <= '0;
            act_ptr_q <= '0; lists_ptr_q <= '0;
            act_base_q <= '0; act_avail_q <= '0; act_pos_q <= '0;
            n_act_q <= '0; src_cur_q <= '0; src_sel_q <= '0;
            list_lo_q <= '0; list_hi_q <= '0; push_n_q <= '0; push_i_q <= '0;
            req_cur_q <= '0; req_words_q <= '0; wr_buf <= 1'b0; rd_buf <= 1'b0;
            inflight <= 1'b0; rdy[0] <= 1'b0; rdy[1] <= 1'b0;
            buf_n_q[0] <= '0; buf_n_q[1] <= '0;
            x_q <= '0; x_load <= 1'b0; x <= '0;
            adec <= '0; phase_q <= '0; adelta_q <= '0;
            n_events <= '0; n_act_seen <= '0;
        end else begin
            req_go <= 1'b0;
            x_load <= 1'b0;

            if (mem_rvalid) begin
                case (kind)
                    // l'en-tête tient sur 4 mots ; la rafale en fait 8, les
                    // quatre derniers ne doivent PAS écraser les premiers
                    2'h0: if (!beat[2]) hdr[beat[1:0]] <= mem_rdata;
                    // la table tient sur UN mot : on ne garde que le premier
                    // coup de la rafale (sinon le dernier l'écrase)
                    2'h1: if (beat == 0) tab_q <= mem_rdata;
                    2'h2: act_line[beat[2:0]] <= mem_rdata;
                    default: list_line[wr_buf][beat[2:0]] <= mem_rdata;
                endcase
                if (last_beat) begin
                    beat <= '0;
                    if (kind == 2'h3) begin
                        rdy[wr_buf]    <= 1'b1;
                        buf_n_q[wr_buf]<= req_words_q;
                        wr_buf         <= ~wr_buf;
                        inflight       <= 1'b0;
                    end
                    case (kind)
                        2'h0:    st <= S_HDR;
                        2'h1:    st <= S_TAB;
                        2'h2:    st <= S_ACT_FILL;
                        default: st <= S_LIST_REQ;   // la poussée est décidée par l'état
                    endcase
                end else begin
                    beat <= beat + 1'b1;
                end
            end else begin
                case (st)
                    // Aucune demande n'est traitée ici : on attend la rafale.
                    // Sans cet état, les corps de traitement s'exécuteraient
                    // pendant la latence mémoire, avant l'arrivée des données
                    // (constaté : interblocage).
                    S_WAIT: ;

                    S_IDLE: if (start) begin
                        req_addr <= '0; kind <= 2'h0; req_go <= 1'b1; beat <= '0;
                        st <= S_WAIT;
                    end

                    // --------------------------------------------------- en-tête
                    S_HDR: begin
                        n_src_q     <= hdr[0][63:32];
                        act_words_q <= hdr[1][63:32];
                        table_ptr_q <= hdr[2][31:0];
                        act_ptr_q   <= hdr[2][63:32];
                        lists_ptr_q <= hdr[3][31:0];
                        act_base_q  <= '0;             // en mots de 16 bits
                        n_act_q     <= '0;
                        src_cur_q   <= 32'hFFFF_FFFF;   // origine -1 : le premier ecart vaut (indice+1)
                        adec        <= '0;
                        phase_q     <= '0;
                        st          <= S_ACT_REQ;
                    end

                    // ------------------------------ rafales de la liste d'activations
                    S_ACT_REQ: if (act_base_q >= act_words_q) begin
                        st <= S_DONE;
                    end else begin
                        req_addr <= act_ptr_q + (act_base_q >> 2);
                        kind     <= 2'h2;
                        req_go   <= 1'b1;
                        act_avail_q <= min32(32'd32, act_words_q - act_base_q);
                        act_pos_q   <= '0;
                        st <= S_WAIT;                  // la rafale arrive
                    end

                    S_ACT_FILL: st <= S_ACT_DEC;

                    // -------------------------------- décodage d'une activation
                    S_ACT_DEC: begin
                        logic [15:0] w;
                        logic [31:0] ns;
                        w = w16(act_line[act_pos_q[4:2]], act_pos_q[1:0]);
                        if (act_pos_q >= act_avail_q) begin
                            act_base_q <= act_base_q + 32;
                            st <= S_ACT_REQ;
                        end else case (adec)
                            2'd0: if (w[7:0] == 8'h00) begin
                                adec      <= 2'd1;
                                act_pos_q <= act_pos_q + 1'b1;
                            end else begin
                                ns = src_cur_q + w[7:0];
                                src_cur_q <= ns;
                                act_pos_q <= act_pos_q + 1'b1;
                                n_act_seen <= n_act_seen + 1'b1;
                                if (phase_q == PHASE[1:0]) begin
                                    src_sel_q <= ns;
                                    x         <= w[15:8];
                                    st        <= S_TAB_REQ;
                                end
                                phase_q <= (phase_q == N_READER[1:0] - 1'b1)
                                         ? 2'd0 : phase_q + 1'b1;
                            end
                            2'd1: begin
                                adelta_q  <= {8'b0, w[7:0]};
                                adec      <= 2'd2;
                                act_pos_q <= act_pos_q + 1'b1;
                            end
                            default: begin
                                ns = src_cur_q + (adelta_q | ({16'b0, w[7:0]} << 8));
                                src_cur_q <= ns;
                                act_pos_q <= act_pos_q + 1'b1;
                                adec      <= 2'd0;
                                n_act_seen <= n_act_seen + 1'b1;
                                if (phase_q == PHASE[1:0]) begin
                                    src_sel_q <= ns;
                                    x         <= w[15:8];
                                    st        <= S_TAB_REQ;
                                end
                                phase_q <= (phase_q == N_READER[1:0] - 1'b1)
                                         ? 2'd0 : phase_q + 1'b1;
                            end
                        endcase
                    end

                    // --------------------------------- table des offsets (1 mot)
                    S_TAB_REQ: begin
                        req_addr <= table_ptr_q + src_sel_q;
                        kind     <= 2'h1;
                        req_go   <= 1'b1;
                        st       <= S_WAIT;
                    end

                    S_TAB: begin
                        list_lo_q  <= tab_q[31:0];   // décalage en mots de 16 bits
                        list_hi_q  <= tab_q[63:32];
                        req_cur_q  <= tab_q[31:0];
                        inflight   <= 1'b0;
                        rdy[0]     <= 1'b0;
                        rdy[1]     <= 1'b0;
                        st         <= S_XLOAD;
                    end

                    S_XLOAD: begin
                        x_load <= 1'b1;                // le PE enregistre l'activation
                        st     <= S_LIST_REQ;
                    end

                    // ------------------------- rafales de la liste de connexions
                    // ------------------------------------------------- listes
                    // On pousse dès qu'un tampon est prêt, et on demande la
                    // rafale suivante DÈS QU'une place se libère — sans attendre
                    // la fin de la poussée. C'est ce recouvrement qui masque la
                    // latence mémoire : sans lui, le PE tournait à 0,74
                    // événement/cycle au lieu de 1.
                    S_LIST_REQ: begin
                        if (rdy[rd_buf]) begin
                            push_n_q <= buf_n_q[rd_buf] >> 2;   // lignes à pousser
                            push_i_q <= '0;
                            st       <= S_LIST_FILL;
                        end else if (!inflight && req_cur_q < list_hi_q
                                     && occ <= WORDS - 32) begin
                            logic [31:0] n;
                            n = min32(32'd32, list_hi_q - req_cur_q);
                            req_addr   <= lists_ptr_q + (req_cur_q >> 2);
                            kind       <= 2'h3;
                            req_go     <= 1'b1;
                            req_words_q<= n;
                            req_cur_q  <= req_cur_q + n;
                            inflight   <= 1'b1;
                        end else if (!inflight && req_cur_q >= list_hi_q
                                     && !rdy[0] && !rdy[1]) begin
                            st <= S_ACT_DEC;                   // source terminée
                        end
                    end

                    S_LIST_FILL: begin
                        // La demande de la rafale suivante part ICI, pendant la
                        // poussée : c'est le seul moment où la latence mémoire
                        // peut se recouvrir au lieu de s'ajouter.
                        if (!inflight && req_cur_q < list_hi_q
                            && occ <= WORDS - 32) begin
                            logic [31:0] n2;
                            n2 = min32(32'd32, list_hi_q - req_cur_q);
                            req_addr   <= lists_ptr_q + (req_cur_q >> 2);
                            kind       <= 2'h3;
                            req_go     <= 1'b1;
                            req_words_q<= n2;
                            req_cur_q  <= req_cur_q + n2;
                            inflight   <= 1'b1;
                        end
                        if (push_n_q == 0) begin
                            rdy[rd_buf] <= 1'b0;
                            rd_buf      <= ~rd_buf;
                            st          <= S_LIST_REQ;
                        end else begin
                            fifo[wcnt[FIFO_AW-1:2]] <= list_line[rd_buf][push_i_q[2:0]];
                            wcnt     <= wcnt + 32'd4;
                            n_events <= n_events + 32'd4;
                            push_n_q <= push_n_q - 1'b1;
                            push_i_q <= push_i_q + 1'b1;
                        end
                    end

                    S_DONE: st <= S_DONE;
                    default: st <= S_IDLE;
                endcase
            end
        end
    end

endmodule
