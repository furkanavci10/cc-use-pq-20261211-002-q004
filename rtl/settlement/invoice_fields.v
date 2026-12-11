module invoice_fields (
    input wire [1:0] bay,
    input wire [15:0] session_id,
    input wire [1:0] rate_slot,
    input wire [7:0] rate_revision,
    input wire [15:0] price,
    input wire [23:0] session_cap,
    input wire [31:0] units,
    input wire [47:0] amount,
    input wire is_cancel,
    input wire partial,
    input wire cap_reached,
    input wire arithmetic_limited,
    input wire [15:0] policy_version,
    output reg [159:0] invoice_record
);
    // The read-side spool stores this encoded value. Future rate and policy
    // changes cannot alter the buffered record.
    always @* begin
        invoice_record = 0;
        invoice_record[15:0] = session_id;
        invoice_record[17:16] = bay;
        invoice_record[19:18] = rate_slot;
        invoice_record[27:20] = rate_revision;
        invoice_record[43:28] = price;
        invoice_record[67:44] = session_cap;
        invoice_record[99:68] = units;
        invoice_record[147:100] = amount;
        invoice_record[148] = is_cancel;
        invoice_record[149] = partial;
        invoice_record[150] = cap_reached;
        invoice_record[151] = arithmetic_limited;
        invoice_record[159:152] = policy_version > 16'd255 ? 8'hff : policy_version[7:0];
    end
endmodule
