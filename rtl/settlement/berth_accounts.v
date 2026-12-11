module berth_accounts (
    input wire clk,
    input wire rst,
    input wire [1:0] inspect_bay,
    input wire posted,
    input wire [1:0] posted_bay,
    input wire [31:0] posted_units,
    input wire [47:0] posted_amount,
    input wire posted_cancelled,
    input wire posted_partial,
    input wire handed,
    input wire [1:0] handed_bay,
    input wire [47:0] handed_amount,
    output reg [63:0] confirmed_units,
    output reg [63:0] confirmed_amount,
    output reg [63:0] awaiting_amount,
    output reg [63:0] delivered_amount,
    output reg [15:0] confirmed,
    output reg [15:0] cancelled,
    output reg [15:0] partial,
    output reg [15:0] delivered,
    output reg [2:0] outstanding,
    output reg arithmetic_limited
);
    reg [63:0] all_units [0:3];
    reg [63:0] all_amount [0:3];
    reg [63:0] forwarded_amount [0:3];
    reg [63:0] pending_amount [0:3];
    reg [15:0] invoice_count [0:3];
    reg [15:0] cancel_count [0:3];
    reg [15:0] partial_count [0:3];
    reg [15:0] forward_count [0:3];
    reg [2:0] pending_count [0:3];
    reg [3:0] saturated;
    reg [64:0] units_next;
    reg [64:0] amount_next;
    reg [64:0] forwarded_next;
    integer bay;

    function [63:0] clamp64;
        input [64:0] value;
        begin
            clamp64 = value[64] ? 64'hffffffffffffffff : value[63:0];
        end
    endfunction

    function [15:0] count_one;
        input [15:0] previous;
        begin
            count_one = previous == 16'hffff ? previous : previous + 1'b1;
        end
    endfunction

    always @* begin
        confirmed_units = all_units[inspect_bay];
        confirmed_amount = all_amount[inspect_bay];
        delivered_amount = forwarded_amount[inspect_bay];
        awaiting_amount = pending_amount[inspect_bay];
        confirmed = invoice_count[inspect_bay];
        cancelled = cancel_count[inspect_bay];
        partial = partial_count[inspect_bay];
        delivered = forward_count[inspect_bay];
        outstanding = pending_count[inspect_bay];
        arithmetic_limited = saturated[inspect_bay];

        units_next = {1'b0, all_units[posted_bay]} + {33'b0, posted_units};
        amount_next = {1'b0, all_amount[posted_bay]} + {17'b0, posted_amount};
        forwarded_next = {1'b0, forwarded_amount[handed_bay]} + {17'b0, handed_amount};
    end

    always @(posedge clk) begin
        if (rst) begin
            saturated <= 0;
            for (bay = 0; bay < 4; bay = bay + 1) begin
                all_units[bay] <= 0;
                all_amount[bay] <= 0;
                forwarded_amount[bay] <= 0;
                pending_amount[bay] <= 0;
                invoice_count[bay] <= 0;
                cancel_count[bay] <= 0;
                partial_count[bay] <= 0;
                forward_count[bay] <= 0;
                pending_count[bay] <= 0;
            end
        end else begin
            if (posted) begin
                all_units[posted_bay] <= clamp64(units_next);
                all_amount[posted_bay] <= clamp64(amount_next);
                invoice_count[posted_bay] <= count_one(invoice_count[posted_bay]);
                if (posted_cancelled) begin
                    cancel_count[posted_bay] <= count_one(cancel_count[posted_bay]);
                end
                if (posted_partial) begin
                    partial_count[posted_bay] <= count_one(partial_count[posted_bay]);
                end
                if (units_next[64] || amount_next[64]) begin
                    saturated[posted_bay] <= 1'b1;
                end
            end
            if (handed) begin
                forwarded_amount[handed_bay] <= clamp64(forwarded_next);
                forward_count[handed_bay] <= count_one(forward_count[handed_bay]);
                if (forwarded_next[64]) begin
                    saturated[handed_bay] <= 1'b1;
                end
            end

            if (posted && handed && posted_bay == handed_bay) begin
                pending_amount[posted_bay] <= pending_amount[posted_bay] +
                                             {16'b0, posted_amount} - {16'b0, handed_amount};
            end else begin
                if (posted) begin
                    pending_count[posted_bay] <= pending_count[posted_bay] + 1'b1;
                    pending_amount[posted_bay] <= pending_amount[posted_bay] + {16'b0, posted_amount};
                end
                if (handed) begin
                    pending_count[handed_bay] <= pending_count[handed_bay] - 1'b1;
                    pending_amount[handed_bay] <= pending_amount[handed_bay] - {16'b0, handed_amount};
                end
            end
        end
    end
endmodule
