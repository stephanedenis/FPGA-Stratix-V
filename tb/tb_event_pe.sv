// =============================================================================
// tb_event_pe.sv — banc de test autovérifiant du PE événementiel
//
// Deux étapes :
//   1. test dirigé du décodeur, y compris l'échappement pour grand saut ;
//   2. test sur données réelles : le flux produit par `tools/gen_events.py`
//      à partir du modèle Qwen2.5-0.5B (matrice ffn_gate, 99,2 % de densité),
//      comparé à l'accumulateur calculé en logiciel avec la même arithmétique.
//
// Simulation : iverilog (aucune licence requise).
//   iverilog -g2012 -o sim_pe rtl/event_pe.sv tb/tb_event_pe.sv && vvp sim_pe
// =============================================================================

`timescale 1ns/1ps

module tb_event_pe;

    localparam int ACC_AW   = 13;             // 8192 ≥ 4864 destinations
    localparam int ACC_W    = 24;
    localparam int MAX_WORD = 1 << 21;
    localparam int MAX_ACC  = 1 << ACC_AW;
    localparam real TCLK    = 10.0;           // 100 MHz

    logic clk = 0, rst_n = 0;
    logic [15:0]             s_data;
    logic                    s_valid;
    logic                    s_ready;
    logic signed [7:0]       x;
    logic                    x_load;
    logic                    clear;
    logic [ACC_AW-1:0]       rd_addr;
    logic signed [ACC_W-1:0] rd_data;
    logic [31:0]             n_events, n_escapes;

    event_pe #(.ACC_AW(ACC_AW), .ACC_W(ACC_W), .USE_DSP(1'b0)) dut (
        .clk(clk), .rst_n(rst_n),
        .s_data(s_data), .s_valid(s_valid), .s_ready(s_ready),
        .x(x), .x_load(x_load), .clear(clear),
        .rd_addr(rd_addr), .rd_data(rd_data),
        .n_events(n_events), .n_escapes(n_escapes)
    );

    always #(TCLK/2) clk = ~clk;

    // --------------------------------------------------------------------- //
    // Stimulus
    // --------------------------------------------------------------------- //
    logic [15:0] ev_mem  [0:MAX_WORD-1];
    logic [23:0] exp_mem [0:MAX_ACC-1];
    logic [31:0] cnt_mem [0:1023];
    logic [7:0]  xv_mem  [0:1023];

    int n_src, n_out, n_words, n_ev_exp, n_esc_exp;
    longint errors = 0;

    // Le PE consomme un mot par cycle dans tous les états : le banc présente un
    // mot par cycle sans se soucier des échappements.
    task automatic clear_bank;
        begin
            s_valid = 1'b0;
            clear   = 1'b1;
            @(posedge clk);
            clear   = 1'b0;
            // 2^ACC_AW cycles d'effacement + marge
            repeat ((1 << ACC_AW) + 4) @(posedge clk);
        end
    endtask

    task automatic push_word(input logic [15:0] w);
        begin
            s_data  = w;
            s_valid = 1'b1;
            @(posedge clk);
        end
    endtask

    task automatic new_source(input logic signed [7:0] xv);
        begin
            s_valid = 1'b0;
            x       = xv;
            x_load  = 1'b1;
            @(posedge clk);
            x_load  = 1'b0;
            @(posedge clk);
        end
    endtask

    task automatic check_acc(input int idx, input logic signed [ACC_W-1:0] got);
        begin
            if (got !== $signed(exp_mem[idx][ACC_W-1:0])) begin
                if (errors < 10)
                    $display("  DIVERGENT acc[%0d] : obtenu %0d, attendu %0d",
                             idx, $signed(got), $signed(exp_mem[idx][ACC_W-1:0]));
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        int fd, code, n, k, i, w;
        int got_i;
        string ligne;
        s_data = '0; s_valid = 1'b0; x = '0; x_load = 1'b0; rd_addr = '0; clear = 1'b0;

        // ------------------------------------------------------ métadonnées
        fd = $fopen("sim/meta.txt", "r");
        if (fd == 0) begin
            $display("ECHEC : sim/meta.txt absent (lancer tools/gen_events.py)");
            $finish;
        end
        n = 0;
        while (!$feof(fd)) begin
            code = $fgets(ligne, fd);
            if (code != 0) begin
                if ($sscanf(ligne, "n_out %d", got_i) == 1)     n_out    = got_i;
                if ($sscanf(ligne, "n_src %d", got_i) == 1)     n_src    = got_i;
                if ($sscanf(ligne, "n_words %d", got_i) == 1)   n_words  = got_i;
                if ($sscanf(ligne, "n_events %d", got_i) == 1)  n_ev_exp = got_i;
                if ($sscanf(ligne, "n_escapes %d", got_i) == 1) n_esc_exp= got_i;
            end
            n = n + 1;
        end
        $fclose(fd);
        $display("jeu de données : %0d sources, %0d destinations, %0d mots, %0d échappements",
                 n_src, n_out, n_words, n_esc_exp);

        $readmemh("sim/events.hex", ev_mem);
        $readmemh("sim/expect.hex", exp_mem);
        $readmemh("sim/counts.hex", cnt_mem);
        $readmemh("sim/xvals.hex",  xv_mem);

        // ------------------------------------------------- test dirigé : échappement
        $display("-- test dirigé (échappement de grand saut)");
        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        clear_bank;
        new_source(8'sd3);
        // origine à -1 : un écart de 1 place le premier événement en adresse 0
        // → acc[0] += 3*2
        push_word({8'sd2, 8'd1});
        // saut de 299 : échappement {2,0} + 0x012B + 0x0000 → acc[299] += 3*2
        push_word({8'sd2, 8'd0});
        push_word(16'h012B);
        push_word(16'h0000);
        s_valid = 1'b0;
        repeat (8) @(posedge clk);

        if (n_escapes !== 32'd1) begin
            $display("  DIVERGENT : %0d échappements comptés, 1 attendu", n_escapes);
            errors = errors + 1;
        end
        rd_addr = 13'd0;   @(posedge clk); @(posedge clk);
        if ($signed(rd_data) !== 24'sd6) begin
            $display("  DIVERGENT acc[0] = %0d (attendu 6)", $signed(rd_data));
            errors = errors + 1;
        end
        rd_addr = 13'd299; @(posedge clk); @(posedge clk);
        if ($signed(rd_data) !== 24'sd6) begin
            $display("  DIVERGENT acc[299] = %0d (attendu 6)", $signed(rd_data));
            errors = errors + 1;
        end
        if (errors == 0) $display("  échappement et adressage : OK");

        // ------------------------------------------------- test sur données réelles
        $display("-- test sur données réelles (%0d mots)", n_words);
        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
        clear_bank;

        k = 0;
        for (i = 0; i < n_src; i = i + 1) begin
            new_source(xv_mem[i]);
            for (w = 0; w < cnt_mem[i]; w = w + 1) begin
                push_word(ev_mem[k]);
                k = k + 1;
            end
        end
        s_valid = 1'b0;
        repeat (16) @(posedge clk);

        if (n_events !== n_ev_exp) begin
            $display("  DIVERGENT : %0d événements comptés, %0d attendus", n_events, n_ev_exp);
            errors = errors + 1;
        end

        for (i = 0; i < n_out; i = i + 1) begin
            rd_addr = i[ACC_AW-1:0];
            @(posedge clk);
            @(posedge clk);
            check_acc(i, rd_data);
        end

        if (errors == 0)
            $display("RESULTAT : OK — %0d mots, %0d destinations, aucune divergence",
                     n_words, n_out);
        else
            $display("RESULTAT : ECHEC — %0d divergences", errors);
        $finish;
    end

endmodule
