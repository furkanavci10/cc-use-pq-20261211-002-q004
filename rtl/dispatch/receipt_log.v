`include "ledger_codes.vh"

module receipt_log (
    input wire clk,
    input wire rst,
    input wire log_write,
    input wire [3:0] event_op,
    input wire [1:0] event_bay,
    input wire [7:0] event_tag,
    input wire [15:0] event_session,
    input wire [4:0] event_status,
    input wire [23:0] event_units,
    input wire [7:0] event_gap,
    input wire event_wrap,
    input wire event_cap,
    input wire clear,
    input wire [15:0] expected_epoch,
    input wire can_clear,
    input wire [31:0] requested_ordinal,
    output reg [4:0] clear_status,
    output wire [31:0] next_ordinal,
    output reg [4:0] event_read_status,
    output reg [115:0] event_record,
    output reg [31:0] latest,
    output reg [31:0] oldest,
    output reg [15:0] epoch,
    output reg [15:0] accepted,
    output reg [15:0] rejected,
    output reg [15:0] duplicate,
    output reg [15:0] cap_events,
    output reg [15:0] evicted,
    output reg [15:0] completed,
    output reg [3:0] retention
);
    reg [79:0] ring [0:7];
    wire serial_capacity = latest != 32'hffffffff;
    wire record_next = log_write && serial_capacity;
    wire [2:0] index_read = requested_ordinal[2:0] - 3'd1;
    wire [2:0] index_write = latest[2:0];
    assign next_ordinal = latest + (serial_capacity ? 32'd1 : 32'd0);

    function [15:0] increment;
        input [15:0] previous;
        begin
            increment = previous == 16'hffff ? previous : previous + 1'b1;
        end
    endfunction

    always @* begin
        if (expected_epoch != epoch) begin
            clear_status = `ST_EPOCH;
        end else if (!can_clear) begin
            clear_status = `ST_FROZEN;
        end else if (epoch == 16'hffff) begin
            clear_status = `ST_EXHAUSTED;
        end else begin
            clear_status = `ST_OK;
        end

        event_record = 0;
        if (retention == 0 || requested_ordinal < oldest || requested_ordinal > latest) begin
            event_read_status = `ST_EVENT;
        end else begin
            event_read_status = `ST_OK;
            event_record[31:0] = requested_ordinal;
            event_record[111:32] = ring[index_read];
            event_record[115:112] = retention;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            latest <= 0;
            oldest <= 0;
            accepted <= 0;
            rejected <= 0;
            duplicate <= 0;
            cap_events <= 0;
            evicted <= 0;
            completed <= 0;
            epoch <= 0;
            retention <= 0;
        end else if (clear && clear_status == `ST_OK) begin
            latest <= 0;
            oldest <= 0;
            accepted <= 0;
            rejected <= 0;
            duplicate <= 0;
            cap_events <= 0;
            evicted <= 0;
            completed <= 0;
            retention <= 0;
            epoch <= epoch + 1'b1;
        end else if (log_write) begin
            if (record_next) begin
                latest <= next_ordinal;
                ring[index_write] <= {3'b0, event_cap, event_wrap, event_gap, event_units,
                                      event_status, event_session, event_tag, event_bay,
                                      event_op, 8'b0};
                if (retention == 0) begin
                    oldest <= next_ordinal;
                end
                if (retention == 8) begin
                    oldest <= oldest + 1'b1;
                    evicted <= increment(evicted);
                end else begin
                    retention <= retention + 1'b1;
                end
            end
            case (event_status)
                `ST_OK: accepted <= increment(accepted);
                `ST_RETRY: duplicate <= increment(duplicate);
                default: rejected <= increment(rejected);
            endcase
            if (event_status == `ST_OK &&
                (event_op == `OP_FINISH || event_op == `OP_CANCEL)) begin
                completed <= increment(completed);
            end
            if (event_cap) begin
                cap_events <= increment(cap_events);
            end
        end
    end
endmodule
