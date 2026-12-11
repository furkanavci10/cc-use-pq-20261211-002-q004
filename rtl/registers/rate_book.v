
`include "ledger_codes.vh"

module rate_book (
    input wire clk,
    input wire rst,
    input wire update,
    input wire [1:0] update_slot,
    input wire [15:0] new_price,
    input wire [7:0] expected_revision,
    input wire [1:0] lookup_slot,
    output reg [4:0] status,
    output reg [7:0] revision,
    output reg [15:0] unit_price,
    output reg enabled,
    output reg [7:0] next_revision,
    output reg [15:0] lookup_price,
    output reg [7:0] lookup_revision,
    output reg lookup_enabled
);
    reg [7:0] revisions [0:3];
    reg [15:0] prices [0:3];
    reg [3:0] installed;
    integer i;

    always @* begin
        revision = revisions[update_slot];
        unit_price = prices[update_slot];
        enabled = installed[update_slot];
        lookup_price = prices[lookup_slot];
        lookup_revision = revisions[lookup_slot];
        lookup_enabled = installed[lookup_slot];
        next_revision = revision;
        if (revision != expected_revision) begin
            status = `ST_EPOCH;
        end else if (enabled && unit_price == new_price) begin
            status = `ST_RETRY;
        end else if (revision == 8'hff) begin
            status = `ST_EXHAUSTED;
        end else begin
            status = `ST_OK;
            next_revision = revision + 1'b1;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            installed <= 0;
            for (i = 0; i < 4; i = i + 1) begin
                prices[i] <= 0;
                revisions[i] <= 0;
            end
        end else if (update && status == `ST_OK) begin
            installed[update_slot] <= 1'b1;
            prices[update_slot] <= new_price;
            revisions[update_slot] <= next_revision;
        end
    end
endmodule
