// =============================================================================
// ddr3_model.sv — modèle comportemental de la mémoire DDR3
//
// Bus 64 bits, rafales de 8 coups, latence programmable avant le premier coup.
// Ce n'est pas un contrôleur DDR3 : c'est le pendant de simulation du chemin
// mémoire, avec juste ce qu'il faut pour éprouver le lecteur (latence, débit en
// rafale, un seul mot par cycle).
// =============================================================================

`timescale 1ns/1ps

module ddr3_model #(
    parameter int AW    = 32,
    parameter int BURST = 8,
    parameter int LAT   = 24,               // latence avant le premier coup
    parameter int WORDS = 1 << 20,
    parameter     INIT  = ""
) (
    input  logic          clk,
    input  logic          rst_n,
    input  logic [AW-1:0] addr,
    input  logic          read,
    output logic [63:0]   rdata,
    output logic          rvalid
);
    logic [63:0] mem [0:WORDS-1];

    initial if (INIT != "") $readmemh(INIT, mem);

    logic [AW-1:0]   aq [0:LAT-1];
    logic            vq [0:LAT-1];
    logic [AW-1:0]   cur;
    logic [3:0]      beat_q;
    logic            streaming;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < LAT; i++) begin
                aq[i] <= '0; vq[i] <= 1'b0;
            end
        end else begin
            aq[0] <= addr;
            vq[0] <= read;
            for (int i = 1; i < LAT; i++) begin
                aq[i] <= aq[i-1];
                vq[i] <= vq[i-1];
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            streaming <= 1'b0; beat_q <= '0; rvalid <= 1'b0; rdata <= '0; cur <= '0;
        end else begin
            rvalid <= 1'b0;
            if (streaming) begin
                rdata  <= mem[cur + beat_q];
                rvalid <= 1'b1;
                if (beat_q == BURST[3:0] - 1'b1) begin
                    streaming <= 1'b0;
                    beat_q    <= '0;
                end else begin
                    beat_q <= beat_q + 1'b1;
                end
            end else if (vq[LAT-1]) begin
                cur    <= aq[LAT-1];
                rdata  <= mem[aq[LAT-1]];
                rvalid <= 1'b1;
                beat_q    <= 4'd1;
                streaming <= (BURST > 1);
            end
        end
    end
endmodule
