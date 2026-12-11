`include "ledger_codes.vh"

module session_book (
    input wire clk,
    input wire rst,
    input wire [1:0] bay,
    input wire start,
    input wire finish,
    input wire mark_fault,
    input wire [15:0] requested_id,
    input wire [15:0] requested_meter,
    input wire [23:0] requested_cap,
    input wire [1:0] offered_rate_slot,
    input wire [7:0] offered_revision,
    input wire [15:0] offered_price,
    input wire offered_rate_valid,
    input wire cap_allowed,
    input wire [31:0] incidents,
    output reg [4:0] start_status,
    output reg [4:0] access_status,
    output reg [4:0] instrument_status,
    output reg active,
    output wire any_active,
    output reg [3:0] active_mask,
    output reg [15:0] session_id,
    output reg [15:0] meter_id,
    output reg [23:0] session_cap,
    output reg [1:0] rate_slot,
    output reg [7:0] rate_revision,
    output reg [15:0] price,
    output reg partial,
    output reg [31:0] opening_ordinal
);
    reg [3:0] open;
    reg [3:0] damaged;
    reg [15:0] sessions [0:3];
    reg [15:0] meters [0:3];
    reg [23:0] caps [0:3];
    reg [1:0] slots [0:3];
    reg [7:0] revisions [0:3];
    reg [15:0] unit_prices [0:3];
    reg [31:0] first_ordinal [0:3];
    integer i;

    assign any_active = |open;

    always @* begin
        active_mask = open;
        active = open[bay];
        partial = damaged[bay];
        session_id = sessions[bay];
        meter_id = meters[bay];
        session_cap = caps[bay];
        rate_slot = slots[bay];
        rate_revision = revisions[bay];
        price = unit_prices[bay];
        opening_ordinal = first_ordinal[bay];

        if (active) begin
            start_status = `ST_BUSY;
        end else if (requested_id <= session_id) begin
            start_status = `ST_ID;
        end else if (!offered_rate_valid) begin
            start_status = `ST_RATE;
        end else if (!cap_allowed) begin
            start_status = `ST_LIMIT;
        end else begin
            start_status = `ST_OK;
        end

        if (!active) begin
            access_status = `ST_NO_SESSION;
        end else if (requested_id != session_id) begin
            access_status = `ST_ID;
        end else begin
            access_status = `ST_OK;
        end

        if (access_status != `ST_OK) begin
            instrument_status = access_status;
        end else if (requested_meter != meter_id) begin
            instrument_status = `ST_ID;
        end else begin
            instrument_status = `ST_OK;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            open <= 0;
            damaged <= 0;
            for (i = 0; i < 4; i = i + 1) begin
                sessions[i] <= 0;
                meters[i] <= 0;
                caps[i] <= 0;
                slots[i] <= 0;
                revisions[i] <= 0;
                unit_prices[i] <= 0;
                first_ordinal[i] <= 0;
            end
        end else if (start && start_status == `ST_OK) begin
            open[bay] <= 1'b1;
            damaged[bay] <= 1'b0;
            sessions[bay] <= requested_id;
            meters[bay] <= requested_meter;
            caps[bay] <= requested_cap;
            slots[bay] <= offered_rate_slot;
            revisions[bay] <= offered_revision;
            unit_prices[bay] <= offered_price;
            first_ordinal[bay] <= incidents;
        end else if (finish) begin
            open[bay] <= 1'b0;
        end else if (mark_fault) begin
            damaged[bay] <= 1'b1;
        end
    end
endmodule
