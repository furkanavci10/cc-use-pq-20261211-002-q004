
`include "ledger_codes.vh"

module meter_capture (
    input wire clk,
    input wire rst,
    input wire [1:0] bay,
    input wire new_session,
    input wire closed,
    input wire observe,
    input wire reanchor,
    input wire [23:0] raw_count,
    input wire [7:0] raw_sequence,
    input wire [23:0] max_step,
    output reg [4:0] sample_status,
    output reg [4:0] resync_status,
    output reg [23:0] sample_units,
    output reg [7:0] sample_gap,
    output reg sample_wrap,
    output reg [23:0] last_count,
    output reg [7:0] last_sequence,
    output reg seeded,
    output reg held,
    output reg [15:0] good_samples,
    output reg [15:0] missing_samples,
    output reg [15:0] wrap_count,
    output reg [15:0] disruptions,
    output reg [15:0] recoveries,
    output reg [4:0] last_fault
);
    reg [23:0] counts [0:3];
    reg [7:0] sequences [0:3];
    reg [3:0] have_anchor;
    reg [3:0] hold_state;
    reg [15:0] good [0:3];
    reg [15:0] missing [0:3];
    reg [15:0] wraps [0:3];
    reg [15:0] blocked [0:3];
    reg [15:0] restored [0:3];
    reg [4:0] faults [0:3];
    reg [7:0] serial_delta;
    reg [23:0] meter_delta;
    integer i;

    function [15:0] add_sat16;
        input [15:0] previous;
        input [7:0] extra;
        reg [16:0] extended_value;
        begin
            extended_value = {1'b0, previous} + {9'b0, extra};
            add_sat16 = extended_value[16] ? 16'hffff : extended_value[15:0];
        end
    endfunction

    always @* begin
        last_count = counts[bay];
        last_sequence = sequences[bay];
        seeded = have_anchor[bay];
        held = hold_state[bay];
        good_samples = good[bay];
        missing_samples = missing[bay];
        wrap_count = wraps[bay];
        disruptions = blocked[bay];
        recoveries = restored[bay];
        last_fault = faults[bay];

        serial_delta = raw_sequence - last_sequence;
        meter_delta = raw_count - last_count;
        sample_units = 0;
        sample_gap = 0;
        sample_wrap = 1'b0;
        if (held) begin
            sample_status = `ST_HELD;
        end else if (!seeded) begin
            sample_status = `ST_OK;
        end else if (serial_delta == 0) begin
            sample_status = meter_delta == 0 ? `ST_RETRY : `ST_CONFLICT;
        end else if (serial_delta[7]) begin
            sample_status = `ST_STALE;
        end else if (meter_delta > max_step) begin
            sample_status = `ST_JUMP;
        end else begin
            sample_status = `ST_OK;
            sample_units = meter_delta;
            sample_gap = serial_delta - 1'b1;
            sample_wrap = raw_count < last_count;
        end

        if (!held) begin
            resync_status = `ST_PHASE;
        end else if (serial_delta == 0 || serial_delta[7]) begin
            resync_status = `ST_STALE;
        end else begin
            resync_status = `ST_OK;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            have_anchor <= 0;
            hold_state <= 0;
            for (i = 0; i < 4; i = i + 1) begin
                counts[i] <= 0;
                sequences[i] <= 0;
                good[i] <= 0;
                missing[i] <= 0;
                wraps[i] <= 0;
                blocked[i] <= 0;
                restored[i] <= 0;
                faults[i] <= 0;
            end
        end else if (new_session) begin
            have_anchor[bay] <= 1'b0;
            hold_state[bay] <= 1'b0;
            counts[bay] <= 0;
            sequences[bay] <= 0;
            good[bay] <= 0;
            missing[bay] <= 0;
            wraps[bay] <= 0;
            blocked[bay] <= 0;
            restored[bay] <= 0;
            faults[bay] <= 0;
        end else if (closed) begin
            have_anchor[bay] <= 1'b0;
            hold_state[bay] <= 1'b0;
        end else if (reanchor && resync_status == `ST_OK) begin
            have_anchor[bay] <= 1'b1;
            hold_state[bay] <= 1'b0;
            counts[bay] <= raw_count;
            sequences[bay] <= raw_sequence;
            restored[bay] <= add_sat16(restored[bay], 8'd1);
        end else if (observe) begin
            case (sample_status)
                `ST_OK: begin
                    have_anchor[bay] <= 1'b1;
                    counts[bay] <= raw_count;
                    sequences[bay] <= raw_sequence;
                    good[bay] <= add_sat16(good[bay], 8'd1);
                    missing[bay] <= add_sat16(missing[bay], sample_gap);
                    if (sample_wrap) begin
                        wraps[bay] <= add_sat16(wraps[bay], 8'd1);
                    end
                end
                `ST_CONFLICT, `ST_JUMP: begin
                    hold_state[bay] <= 1'b1;
                    blocked[bay] <= add_sat16(blocked[bay], 8'd1);
                    faults[bay] <= sample_status;
                end
                default: begin
                    // Old and repeated observations leave the accepted anchor intact.
                end
            endcase
        end
    end
endmodule
