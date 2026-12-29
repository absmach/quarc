// Private storage controller. Requires protected, independently writable banks
// and an atomic selector. Never expose the programming interface over MMIO.
`default_nettype none
`timescale 1ns/1ps
module policy_store #(
    parameter logic [31:0] MinimumVersion = 1
) (
    input wire clk, rst_n,
    // Pulses from the trusted lifecycle and boot controllers, only when ready.
    input wire advance, confirm,
    input wire [1:0] target,
    input wire [31:0] verified_version,
    output wire ready, fault,
    output logic done, denied,
    output wire [1:0] state,
    output wire [31:0] version_floor,
    // Hold requests until program_ack. Keep the old sense values stable
    // through that edge and present durable readback on the next cycle.
    input wire program_ack,
    input wire [67:0] bank0, bank1,
    input wire [1:0] selector,
    output wire [1:0] bank_we, selector_data,
    output wire selector_we,
    output wire [67:0] bank_data
);
    typedef enum logic [2:0] {Load, Idle, ProgramBank, CheckBank, Publish, CheckSelect, Halt} phase_t;
    phase_t phase;
    logic [33:0] current, pending;
    logic selected;

    wire [67:0] active = selector[0] ? bank1 : bank0;
    wire [67:0] staging = selected ? bank0 : bank1;
    // Zero is reserved even for a floor of zero. Avoid a carry chain on
    // the live authorization path when this is the only version check.
    wire version_valid = (MinimumVersion <= 32'd1) ?
                         (|active[31:0]) : (active[31:0] >= MinimumVersion);
    wire valid = (^selector) && active[67:34] == ~active[33:0] && version_valid;
    wire consistent = valid && selector[0] == selected && active[33:0] == current;
    wire staged = consistent && staging == bank_data;
    wire [1:0] lc = current[33:32];
    wire legal = (lc == 0 && target == 1) ||
                 (lc == 1 && (target == 2 || target == 3)) ||
                 (lc == 2 && target == 3);

    assign ready = rst_n && phase == Idle && consistent;
    assign fault = phase == Halt;
    // Consumers must gate access on ready, including during recovery.
    assign state = ready ? lc : 2'b11;
    assign version_floor = ready ? current[31:0] : 32'hffff_ffff;
    assign bank_data = {~pending, pending};
    assign bank_we = rst_n && phase == ProgramBank && consistent ?
                     (selected ? 2'b01 : 2'b10) : 2'b00;
    assign selector_data = {selected, !selected};
    assign selector_we = rst_n && phase == Publish && staged;

    always_ff @(posedge clk) begin
        done <= 0;
        denied <= 0;
        if (!rst_n) begin
            phase <= Load;
            current <= 0;
            pending <= 0;
            selected <= 0;
        end else case (phase)
            Load: begin
                if (valid) begin
                    current <= active[33:0];
                    selected <= selector[0];
                    phase <= Idle;
                end else phase <= Halt;
            end
            Idle: begin
                if (consistent) begin
                    if (advance && !confirm && legal) begin
                        pending <= {target,current[31:0]};
                        phase <= ProgramBank;
                    end else if (confirm && !advance && verified_version > current[31:0]) begin
                        pending <= {lc,verified_version};
                        phase <= ProgramBank;
                    end else if (confirm && !advance && verified_version == current[31:0])
                        done <= 1; // avoid wear on ordinary boots
                    else if (advance || confirm) denied <= 1;
                end else phase <= Halt;
            end
            ProgramBank: begin
                if (!consistent) phase <= Halt;
                else if (program_ack) phase <= CheckBank;
            end
            CheckBank: if (staged) phase <= Publish;
                       else phase <= Halt;
            Publish: begin
                if (!staged) phase <= Halt;
                else if (program_ack) phase <= CheckSelect;
            end
            CheckSelect: begin
                if (valid && selector == selector_data && active == bank_data) begin
                    current <= pending;
                    selected <= selector[0];
                    done <= 1;
                    phase <= Idle;
                end else phase <= Halt;
            end
            default: phase <= Halt;
        endcase
    end
endmodule
`default_nettype wire
