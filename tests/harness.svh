reg clk = 1'b0;
always #5 clk = !clk;
reg rst = 1'b1;
reg request_valid = 1'b0;
wire request_ready;
reg [3:0] request_op = 0;
reg [1:0] request_bay = 0;
reg [7:0] request_tag = 0;
reg [15:0] request_session = 0;
reg [63:0] request_data = 0;
wire response_valid;
reg response_ready = 1'b1;
wire [3:0] response_op;
wire [1:0] response_bay;
wire [7:0] response_tag;
wire [4:0] response_status;
wire [159:0] response_data;
wire invoice_valid;
reg invoice_ready = 1'b0;
wire [159:0] invoice_data;
integer assertions = 0;
integer command_count = 0;
integer done_count = 0;
integer transfer_count = 0;
reg [159:0] result;
reg [159:0] last_invoice;

shore_ledger dut (.*);

always @(posedge clk) begin
    if (!rst) begin
        if (request_valid && request_ready) begin
            command_count = command_count + 1;
        end
        if (response_valid && response_ready) begin
            done_count = done_count + 1;
        end
        if (invoice_valid && invoice_ready) begin
            last_invoice = invoice_data;
            transfer_count = transfer_count + 1;
        end
    end
end

task expect_eq;
    input [159:0] actual;
    input [159:0] expected;
    input [8*100-1:0] meaning;
    begin
        assertions = assertions + 1;
        if (actual !== expected) begin
            $fatal(1, "%0s at %0t: got %0h, expected %0h", meaning, $time, actual, expected);
        end
    end
endtask

task reset_bus;
    begin
        @(negedge clk);
        rst = 1;
        request_valid = 0;
        invoice_ready = 0;
        response_ready = 1;
        repeat (2) @(negedge clk);
        rst = 0;
    end
endtask

task drive;
    input [3:0] op;
    input [1:0] bay;
    input [15:0] session;
    input [63:0] data;
    begin
        request_valid = 1;
        request_op = op;
        request_bay = bay;
        request_tag = request_tag + 1'b1;
        request_session = session;
        request_data = data;
    end
endtask

task transact;
    input [3:0] op;
    input [1:0] bay;
    input [15:0] session;
    input [63:0] data;
    input [4:0] status;
    begin
        @(negedge clk);
        drive(op, bay, session, data);
        #1;
        expect_eq(request_ready, 1, "command unexpectedly stalled");
        @(posedge clk);
        #1;
        expect_eq(response_valid, 1, "one-edge response");
        expect_eq(response_status, status, "business status");
        expect_eq(response_tag, request_tag, "tag follows accepted command");
        expect_eq(response_op, op, "operation follows accepted command");
        expect_eq(response_bay, bay, "bay follows accepted command");
        result = response_data;
        @(negedge clk);
        request_valid = 0;
    end
endtask

function [63:0] rate_payload;
    input [7:0] expected_revision;
    input [15:0] price;
    begin
        rate_payload = {40'b0, expected_revision, price};
    end
endfunction

function [63:0] start_payload;
    input [1:0] slot;
    input [15:0] meter;
    input [23:0] cap;
    begin
        start_payload = {16'b0, meter, 6'b0, slot, cap};
    end
endfunction

function [63:0] sample_payload;
    input [15:0] meter;
    input [7:0] seq;
    input [23:0] value;
    begin
        sample_payload = {16'b0, meter, seq, value};
    end
endfunction

task add_rate;
    input [1:0] slot;
    input [7:0] expected_revision;
    input [15:0] price;
    begin
        transact(`OP_RATE_SET, slot, 0, rate_payload(expected_revision, price), `ST_OK);
        expect_eq(result[7:0], expected_revision + 1'b1, "rate revision increments");
        expect_eq(result[23:8], price, "accepted new price");
    end
endtask

task open_bay;
    input [1:0] bay;
    input [15:0] session;
    input [1:0] slot;
    input [15:0] meter;
    input [23:0] cap;
    begin
        transact(`OP_START, bay, session, start_payload(slot, meter, cap), `ST_OK);
        expect_eq(result[57:56], bay, "opening bay encoded");
    end
endtask

task sample;
    input [1:0] bay;
    input [15:0] session;
    input [15:0] meter;
    input [7:0] seq;
    input [23:0] raw;
    input [4:0] status;
    begin
        transact(`OP_SAMPLE, bay, session, sample_payload(meter, seq, raw), status);
    end
endtask

task check_invoice;
    input [159:0] data;
    input [1:0] bay;
    input [15:0] signed_id;
    input [7:0] revision;
    input [15:0] price;
    input [31:0] units;
    input [47:0] due;
    input [2:0] flags;
    begin
        expect_eq(data[15:0], signed_id, "immutable session identity");
        expect_eq(data[17:16], bay, "invoice bay");
        expect_eq(data[27:20], revision, "invoice booked tariff revision");
        expect_eq(data[43:28], price, "invoice booked unit price");
        expect_eq(data[99:68], units, "invoice energy");
        expect_eq(data[147:100], due, "invoice amount");
        expect_eq(data[150:148], flags, "invoice limit/partial/cancel flags");
        expect_eq(data[159:151], 0, "no clipping or reserved bits");
    end
endtask

initial begin
    #1_000_000;
    $fatal(1, "testbench deadline");
end
