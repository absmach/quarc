// Embedded RoT uses synchronous cold reset. FPGA configuration initializes standalone state.
// The trusted verifier supplies one verdict per boot. Confirmation is
// independent of MMIO and commits only the version captured with that verdict.
`default_nettype none
`timescale 1ns/1ps
module rollback #(parameter logic [31:0] MinimumVersion = 0, parameter bit ColdReset = 0) (
    input wire cold_n,
    input  logic clk, rst_n,
    input  logic bus_req, bus_we,
    input  logic [7:0] bus_addr,
    output logic [31:0] bus_rdata,
    output logic bus_ack, bus_err,
    input  logic verdict, image_verified, confirm,
    input  logic [31:0] image_version,
    output logic boot_allowed, rejected, confirmed,
    output wire [31:0] counter
);
    logic [31:0] floor_q;
    logic [31:0] candidate;
    logic confirm_q;
    typedef enum logic [1:0] {Waiting, Trial, Committed, Blocked} phase_t;
    phase_t phase;
    if (!ColdReset) begin : gen_fpga_init
        initial begin
            floor_q = MinimumVersion;
            phase = Waiting;
        end
    end
    assign counter = floor_q;
    assign boot_allowed = rst_n && (phase == Trial || phase == Committed);
    assign rejected = rst_n && phase == Blocked;
    assign confirmed = rst_n && phase == Committed;

    always @(posedge clk) begin
        // A confirmation already high at the verdict cannot commit a trial.
        confirm_q <= !rst_n || confirm;
        bus_ack <= rst_n && bus_req;
        bus_err <= rst_n && bus_req && (bus_we || (bus_addr != 0 && bus_addr != 4));
        bus_rdata <= 0;
        if (rst_n && bus_req && !bus_we) begin
            if (bus_addr == 0) bus_rdata <= floor_q;
            if (bus_addr == 4 && boot_allowed) bus_rdata <= candidate;
        end

        if (!rst_n) begin
            phase <= Waiting;
            candidate <= 0;
        end else case (phase)
            Waiting: if (verdict) begin
                if (image_verified && image_version >= floor_q) begin
                    candidate <= image_version;
                    phase <= Trial;
                end else phase <= Blocked;
            end
            Trial: if (verdict) phase <= Blocked;
                   else if (confirm && !confirm_q) begin
                       if (candidate >= floor_q) begin
                           floor_q <= candidate;
                           phase <= Committed;
                       end else phase <= Blocked;
                   end
            Committed: if (verdict) phase <= Blocked;
            default: phase <= Blocked;
        endcase
        if (ColdReset && !cold_n) begin
            floor_q <= MinimumVersion;
            phase <= Waiting;
            candidate <= 0;
            confirm_q <= 1;
        end
    end

`ifdef FORMAL
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (past_valid) begin
            assert(counter >= $past(counter));
            if (counter != $past(counter)) begin
                assert($past(rst_n && phase == Trial && confirm && !confirm_q && !verdict));
                assert(counter == $past(candidate));
            end
            if ($past(!rst_n)) assert(phase == Waiting);
            if ($past(rst_n && phase == Blocked)) assert(phase == Blocked);
            if ($past(rst_n && verdict && (!image_verified || image_version < counter)))
                assert(phase == Blocked);
            if ($past(rst_n && bus_req && bus_we)) assert(bus_ack && bus_err && bus_rdata == 0);
            // Confirming the running version again succeeds without moving the floor.
            if ($past(rst_n && phase == Trial && confirm && !confirm_q && !verdict))
                assert(phase == Committed);
            assert(bus_ack == $past(rst_n && bus_req));
            if ($past(rst_n && bus_req && !bus_we && bus_addr == 0)) assert(bus_rdata == $past(counter));
            else if ($past(rst_n && bus_req && !bus_we && bus_addr == 4 && boot_allowed))
                assert(bus_rdata == $past(candidate));
            else assert(bus_rdata == 0);
            if (phase == Trial && $past(phase) != Trial) begin
                assert($past(rst_n && phase == Waiting && verdict && image_verified));
                assert(candidate == $past(image_version));
            end
            if (phase == Trial && $past(phase) == Trial) assert(candidate == $past(candidate));
        end
        if (phase == Trial || phase == Committed) assert(candidate >= counter);
        if (phase == Committed) assert(candidate == counter);
    end
`endif
endmodule
`default_nettype wire
