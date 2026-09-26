// =============================================================================
// tb_event_reader.sv — chaîne complète : image DDR3 → lecteur → PE → accumulateur
//
// Le test charge l'image produite par tools/pack_lists.py (vraies listes du
// modèle Qwen2.5-0.5B), lance le lecteur, laisse le PE accumuler, puis compare
// l'accumulateur au calcul logiciel. C'est la vérification de bout en bout du
// chemin mémoire.
// =============================================================================

`timescale 1ns/1ps

module tb_event_reader;
    localparam int ACC_AW = 13;
    localparam int ACC_W  = 24;
    localparam int LAT    = 24;

    logic clk = 0, rst_n = 0;
    logic start, done;
    logic [31:0] mem_addr, n_events, n_act_seen;
    logic        mem_read;
    logic [63:0] mem_rdata;
    logic        mem_rvalid;
    logic [15:0] ev_data;
    logic        ev_valid, ev_ready;
    logic signed [7:0] x;
    logic        x_load;
    logic        clear, busy;
    logic [ACC_AW-1:0]       rd_addr;
    logic signed [ACC_W-1:0] rd_data;
    logic [31:0] pe_events, pe_escapes;

    always #5 clk = ~clk;

    ddr3_model #(.LAT(LAT), .INIT("sim/mem.hex")) mem (
        .clk(clk), .rst_n(rst_n), .addr(mem_addr), .read(mem_read),
        .rdata(mem_rdata), .rvalid(mem_rvalid));

    event_reader #(.PHASE(0), .N_READER(1)) rd (
        .clk(clk), .rst_n(rst_n), .start(start), .done(done),
        .mem_addr(mem_addr), .mem_read(mem_read),
        .mem_rdata(mem_rdata), .mem_rvalid(mem_rvalid),
        .ev_data(ev_data), .ev_valid(ev_valid), .ev_ready(ev_ready),
        .x(x), .x_load(x_load),
        .n_events(n_events), .n_act_seen(n_act_seen));

    event_pe #(.ACC_AW(ACC_AW), .ACC_W(ACC_W), .USE_DSP(1'b0)) pe (
        .clk(clk), .rst_n(rst_n),
        .s_data(ev_data), .s_valid(ev_valid), .s_ready(ev_ready),
        .x(x), .x_load(x_load), .clear(clear), .busy(busy),
        .rd_addr(rd_addr), .rd_data(rd_data),
        .n_events(pe_events), .n_escapes(pe_escapes));

    logic [23:0] exp_mem [0:8191];
    int n_out, errors = 0, i;

    initial begin
        int fd, code, got;
        string ligne;
        start = 0; clear = 0; rd_addr = '0;
        fd = $fopen("sim/meta.txt", "r");
        if (fd == 0) begin $display("ECHEC : sim/meta.txt absent"); $finish; end
        while (!$feof(fd)) begin
            code = $fgets(ligne, fd);
            if ($sscanf(ligne, "n_out %d", got) == 1) n_out = got;
        end
        $fclose(fd);
        $readmemh("sim/expect.hex", exp_mem);
        $display("jeu : %0d destinations", n_out);

        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        // effacement du banc
        clear = 1'b1; @(posedge clk); clear = 1'b0;
        repeat ((1 << ACC_AW) + 4) @(posedge clk);

        // lancement
        start = 1'b1; @(posedge clk); start = 1'b0;
        // trace de diagnostic : état, position, FIFO
        fork
          begin : tr
            int n = 0;
            while (!done && n < 900000) begin
              @(posedge clk); n = n + 1;
              if (n % 100000 == 0)
                $display("  t=%0d st=%0d src=%0d list=%0d/%0d act=%0d/%0d fifo=%0d ev=%0d",
                  n, rd.st, rd.src_sel_q, rd.list_cur_q, rd.list_hi_q,
                  rd.act_base_q, rd.act_words_q, rd.occ, pe_events);
            end
            if (!done) $display("  BLOQUE a l'etat %0d", rd.st);
          end
        join_none
        wait (done);
        repeat (20) @(posedge clk);          // vidange du pipeline du PE

        $display("lecteur : %0d activations vues, %0d mots poussés", n_act_seen, n_events);
        $display("PE      : %0d événements décodés, %0d échappements", pe_events, pe_escapes);

        for (i = 0; i < n_out; i = i + 1) begin
            rd_addr = i[ACC_AW-1:0];
            @(posedge clk); @(posedge clk);
            if (rd_data !== $signed(exp_mem[i][ACC_W-1:0])) begin
                if (errors < 8)
                    $display("  DIVERGENT acc[%0d] = %0d, attendu %0d",
                             i, $signed(rd_data), $signed(exp_mem[i][ACC_W-1:0]));
                errors = errors + 1;
            end
        end

        if (errors == 0)
            $display("RESULTAT : OK — %0d destinations, aucune divergence", n_out);
        else
            $display("RESULTAT : ECHEC — %0d divergences", errors);
        $finish;
    end
endmodule
