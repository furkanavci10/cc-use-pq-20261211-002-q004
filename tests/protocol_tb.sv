`timescale 1ns/1ps
`include "ledger_codes.vh"
module protocol_tb;
    `include "harness.svh"

    reg [159:0] held_response;
    integer i;
    integer before_commands;
    integer before_responses;

    initial begin
        reset_bus();
        expect_eq(invoice_valid, 0, "empty after reset");
        expect_eq(response_valid, 0, "response empty after reset");

        transact(4'd0, 1, 0, 0, `ST_FORMAT);
        transact(4'd15, 0, 0, 64'd1, `ST_FORMAT);
        transact(`OP_RATE_SET, 0, 0, 0, `ST_FORMAT);
        transact(`OP_RATE_SET, 0, 0, 64'h100_0001, `ST_FORMAT);
        transact(`OP_RATE_SET, 0, 1, 16'd55, `ST_FORMAT);
        transact(`OP_START, 1, 0, start_payload(0, 12, 9), `ST_FORMAT);
        transact(`OP_START, 1, 1, start_payload(0, 0, 9), `ST_FORMAT);
        transact(`OP_START, 1, 1, start_payload(0, 12, 0), `ST_FORMAT);
        transact(`OP_TOTALS, 1, 0, 0, `ST_FORMAT);
        transact(`OP_EVENT, 0, 0, 0, `ST_FORMAT);
        transact(`OP_RATE_READ, 0, 0, 0, `ST_OK);
        expect_eq(result[24:0], 0, "invalid writes leave tariff absent");

        transact(`OP_START, 0, 1, start_payload(3, 9, 15), `ST_RATE);
        add_rate(3, 0, 20);
        transact(`OP_RATE_SET, 3, 1, rate_payload(1, 20), `ST_FORMAT);
        transact(`OP_RATE_SET, 3, 0, rate_payload(0, 20), `ST_EPOCH);
        expect_eq(result[7:0], 1, "version conflict advertises current");
        transact(`OP_RATE_SET, 3, 0, rate_payload(1, 20), `ST_RETRY);
        add_rate(3, 1, 27);

        @(negedge clk);
        response_ready = 0;
        drive(`OP_START, 1, 2, start_payload(3, 35, 44));
        @(posedge clk);
        #1;
        expect_eq(response_status, `ST_OK, "command accepted even if response sink stalled");
        held_response = response_data;
        before_commands = command_count;
        before_responses = done_count;
        @(negedge clk);
        drive(`OP_SAMPLE, 1, 2, sample_payload(35, 1, 200));
        repeat (4) begin
            #1;
            expect_eq(request_ready, 0, "response slot cannot be overwritten");
            @(posedge clk);
            #1;
            expect_eq(response_valid, 1, "held response stays valid");
            expect_eq(response_data, held_response, "response data stable under backpressure");
            expect_eq(response_op, `OP_START, "stalled response keeps its opcode");
            expect_eq(command_count, before_commands, "without handshake no command accepted");
            expect_eq(done_count, before_responses, "no response consumed");
            @(negedge clk);
        end
        response_ready = 1;
        @(posedge clk);
        #1;
        expect_eq(command_count, before_commands + 1, "slot replaced on same edge");
        expect_eq(done_count, before_responses + 1, "old response consumed exactly once");
        expect_eq(response_op, `OP_SAMPLE, "new response immediately visible");
        expect_eq(response_data[34], 1, "first accepted observation was the seed");
        @(negedge clk);
        request_valid = 0;
        transact(`OP_METER, 1, 0, 0, `ST_OK);
        expect_eq(result[55:40], 1, "backpressure did not apply sample multiple times");
        expect_eq(result[23:0], 200, "meter baseline");

        transact(`OP_FINISH, 1, 7, 0, `ST_ID);
        transact(`OP_METER, 1, 1, 0, `ST_FORMAT);
        transact(`OP_SESSION, 1, 0, 0, `ST_OK);
        expect_eq(result[87:84], 4'b0010, "only requested berth opened");
        expect_eq(result[65:58], 2, "request and tariff provenance captured");
        expect_eq(result[81:66], 27, "settlement price pinned");
        add_rate(3, 2, 31);
        transact(`OP_SESSION, 1, 0, 0, `ST_OK);
        expect_eq(result[81:66], 27, "later rate change does not rewrite open session");
        transact(`OP_CANCEL, 1, 2, 0, `ST_OK);
        check_invoice(result, 1, 2, 2, 27, 0, 0, 3'b001);
        transact(`OP_START, 1, 2, start_payload(3, 35, 5), `ST_ID);
        transact(`OP_SAMPLE, 1, 2, sample_payload(35, 2, 207), `ST_NO_SESSION);
        open_bay(1, 3, 3, 36, 4);
        transact(`OP_FINISH, 1, 3, 0, `ST_UNSEEDED);
        transact(`OP_RESYNC, 1, 3, sample_payload(36, 4, 0), `ST_PHASE);

        @(negedge clk);
        response_ready = 0;
        drive(`OP_RATE_READ, 3, 0, 0);
        @(posedge clk);
        #1;
        expect_eq(response_valid, 1, "response pending before reset");
        @(negedge clk);
        request_valid = 0;
        rst = 1;
        #1;
        expect_eq(request_ready, 0, "no request while reset");
        expect_eq(invoice_valid, 0, "no transfer while reset");
        @(posedge clk);
        #1;
        expect_eq(response_valid, 0, "response slot reset");
        expect_eq(invoice_data, 0, "old invoice hidden after reset");
        @(negedge clk);
        rst = 0;
        response_ready = 1;
        transact(`OP_SESSION, 1, 0, 0, `ST_OK);
        expect_eq(result[119:0], 0, "session book reset");
        transact(`OP_ACCOUNT, 1, 0, 0, `ST_OK);
        expect_eq(result, 0, "berth account reset");
        transact(`OP_TOTALS, 0, 0, 0, `ST_OK);
        expect_eq(result, 0, "summary reset");

        for (i = 0; i < 255; i = i + 1) begin
            add_rate(2, i[7:0], 16'd100 + i[15:0]);
        end
        transact(`OP_RATE_SET, 2, 0, rate_payload(255, 1500), `ST_EXHAUSTED);
        transact(`OP_RATE_READ, 2, 0, 0, `ST_OK);
        expect_eq(result[7:0], 255, "revision never aliases zero");
        expect_eq(result[23:8], 354, "exhausted update leaves last price");
        $display("PASS protocol: %0d assertions, rate generation stops before reuse", assertions);
        $finish;
    end
endmodule
