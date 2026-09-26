// =============================================================================
// tb_event_engine.sv — vérifie le banc multi-PE et son réseau de réduction
//
// Deux PE reçoivent le MÊME flux et la même activation : la réduction doit donc
// valoir exactement deux fois l'accumulation attendue. Puis un seul PE est
// piloté (l'autre reste à x = 0), et la réduction doit valoir une fois.
// =============================================================================

`timescale 1ns/1ps

module tb_event_engine;
    localparam int N_PE   = 2;
    localparam int ACC_AW = 6;             // 64 accumulateurs : lisible
    localparam int ACC_W  = 24;
    localparam int SW     = ACC_W + 1;

    logic clk = 0, rst_n = 0, clear = 0;
    logic [N_PE*16-1:0] s_data_flat;
    logic [N_PE-1:0]    s_valid;
    logic [N_PE-1:0]    s_ready;
    logic [N_PE*8-1:0]  x_flat;
    logic [N_PE-1:0]    x_load;
    logic               busy, red_en;
    logic [ACC_AW-1:0]  red_addr;
    logic signed [SW-1:0] red_sum;
    logic [N_PE*32-1:0] n_events_flat, n_escapes_flat;

    event_engine #(.N_PE(N_PE), .ACC_AW(ACC_AW), .ACC_W(ACC_W),
                   .USE_DSP(1'b0), .SYNTH(1'b0)) dut (.*);

    always #5 clk = ~clk;

    // flux : trois événements, écarts 1, 3, 2 → adresses 0, 3, 5 (origine -1)
    // valeurs 5, -4, 7 ; activation 3
    localparam int NEV = 3;
    int unsigned words [NEV] = '{16'h0501, 16'hFC03, 16'h0702};
    int unsigned addrs [NEV] = '{0, 3, 5};
    int          vals  [NEV] = '{5, -4, 7};
    localparam int XVAL = 3;

    int errors = 0;
    int i, k;

    task automatic drive(input bit both);
        begin
            // effacement
            s_valid = '0; x_load = '0; clear = 1;
            @(posedge clk); clear = 0;
            repeat ((1 << ACC_AW) + 4) @(posedge clk);

            // activation
            x_flat = {8'sd0, 8'sd3};
            if (both) x_flat = {8'sd3, 8'sd3};
            x_load = 2'b11; @(posedge clk); x_load = '0; @(posedge clk);

            // flux identique sur les deux PE (ou seulement le PE 0)
            for (k = 0; k < NEV; k++) begin
                s_data_flat = {words[k][15:0], words[k][15:0]};
                s_valid     = both ? 2'b11 : 2'b01;
                @(posedge clk);
            end
            s_valid = '0;
            repeat (10) @(posedge clk);
        end
    endtask

    task automatic check(input bit both);
        int attendu;
        begin
            for (k = 0; k < 8; k++) begin
                red_addr = k[ACC_AW-1:0];
                red_en = 1'b1; @(posedge clk); red_en = 1'b0;
                @(posedge clk);            // latence du port de lecture
                @(posedge clk);            // latence de l'arbre
                attendu = 0;
                for (i = 0; i < NEV; i++)
                    if (addrs[i] == k) attendu = attendu + XVAL * vals[i];
                if (both) attendu = attendu * 2;
                if ($signed(red_sum) !== attendu) begin
                    $display("  DIVERGENT red_sum[%0d] = %0d, attendu %0d",
                             k, $signed(red_sum), attendu);
                    errors = errors + 1;
                end
            end
        end
    endtask

    initial begin
        s_data_flat = '0; s_valid = '0; x_flat = '0; x_load = '0;
        red_en = 1'b0; red_addr = '0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        $display("-- deux PE pilotés à l'identique (réduction = 2x)");
        drive(1'b1);
        check(1'b1);

        $display("-- un seul PE piloté (réduction = 1x)");
        drive(1'b0);
        check(1'b0);

        if (errors == 0)
            $display("RESULTAT : OK — banc de %0d PE et arbre de réduction vérifiés", N_PE);
        else
            $display("RESULTAT : ECHEC — %0d divergences", errors);
        $finish;
    end

endmodule
