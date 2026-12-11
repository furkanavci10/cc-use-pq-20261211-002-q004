`timescale 1ns/1ps
`include "ledger_codes.vh"
module ledger_tb;
    `include "harness.svh"

    reg [159:0] saved_invoice;
    reg [159:0] full_head;
    reg [1023:0] wave_path;
    reg [31:0] event_high;
    reg [31:0] event_low;
    integer i;
    integer commanded_at_wait;
    integer delivered_at_wait;
    reg [23:0] raw [0:3];
    reg [7:0] seq_no [0:3];
    reg [31:0] energy_model [0:3];
    reg [47:0] money_model [0:3];
    reg [15:0] test_price [0:3];
    reg [31:0] prng;
    reg [1:0] customer;
    reg [23:0] step;
    reg [7:0] stride;

    task install_policy;
        input [1:0] bay;
        input [15:0] version;
        input [23:0] cap;
        input [22:0] jump;
        input [4:0] status;
        begin
            transact(`OP_POLICY, bay, 0, {1'b1, jump, cap, version}, status);
        end
    endtask

    task ship_invoice;
        input [159:0] expected;
        begin
            @(negedge clk);
            expect_eq(invoice_valid, 1, "dispatcher has an invoice");
            expect_eq(invoice_data, expected, "pre-edge record stable");
            invoice_ready = 1;
            @(posedge clk);
            #1;
            expect_eq(last_invoice, expected, "receiver accepted exact invoice");
            @(negedge clk);
            invoice_ready = 0;
        end
    endtask

    task meter_lifecycle;
        begin
            reset_bus();
            add_rate(0, 0, 5);
            add_rate(1, 0, 11);
            install_policy(0, 0, 200, 4096, `ST_OK);
            expect_eq(result[15:0], 1, "policy registered at revision one");
            expect_eq(result[39:16], 200, "berth policy cap ceiling");
            install_policy(0, 0, 200, 4096, `ST_EPOCH);
            transact(`OP_START, 0, 7, start_payload(0, 100, 201), `ST_LIMIT);
            open_bay(0, 7, 0, 100, 20);
            expect_eq(result[7:0], 1, "booked rate revision");
            open_bay(1, 2, 1, 202, 90);
            install_policy(0, 1, 250, 100, `ST_BUSY);
            transact(`OP_POLICY, 0, 0, 0, `ST_OK);
            expect_eq(result[127:96], 2, "version and busy denial are counted");
            expect_eq(result[129], 1, "busy decision uses leased bay");
            add_rate(0, 1, 7);

            sample(0, 7, 101, 254, 24'hfffff8, `ST_ID);
            sample(0, 7, 100, 254, 24'hfffff8, `ST_OK);
            expect_eq(result[34], 1, "first sample is only anchor");
            sample(1, 2, 202, 10, 100, `ST_OK);
            sample(0, 7, 100, 1, 24'd12, `ST_OK);
            expect_eq(result[23:0], 20, "wrap result is exact");
            expect_eq(result[31:24], 2, "bounded missed sequence count");
            expect_eq(result[33:32], 3, "wrap and cap on the same beat");
            sample(0, 7, 100, 1, 24'd12, `ST_RETRY);
            sample(0, 7, 100, 129, 24'd18, `ST_STALE);
            sample(1, 2, 202, 11, 106, `ST_OK);

            transact(`OP_CHARGE, 0, 0, 0, `ST_OK);
            expect_eq(result[31:0], 20, "at cap exactly");
            expect_eq(result[79:32], 100, "wrap charged at frozen price");
            expect_eq(result[111:80], 0, "no excess at exact boundary");
            expect_eq(result[112], 1, "cap latched after exact crossing");
            expect_eq(result[153:138], 1, "anchor excluded from paid samples");
            sample(0, 7, 100, 1, 24'd13, `ST_CONFLICT);
            sample(0, 7, 100, 2, 24'd19, `ST_HELD);
            transact(`OP_METER, 0, 0, 0, `ST_OK);
            expect_eq(result[23:0], 12, "conflict never changes saved anchor");
            expect_eq(result[33:32], 3, "seed remains despite quarantine");
            expect_eq(result[38:34], `ST_CONFLICT, "specific reason retained");
            expect_eq(result[55:40], 2, "two accepted observations");
            expect_eq(result[71:56], 2, "confirmed sequence skips");
            expect_eq(result[87:72], 1, "one count wrap");
            expect_eq(result[103:88], 1, "conflict is one disruption");

            transact(`OP_RESYNC, 0, 7, sample_payload(999, 2, 300), `ST_ID);
            transact(`OP_RESYNC, 0, 7, sample_payload(100, 1, 300), `ST_STALE);
            transact(`OP_RESYNC, 0, 7, sample_payload(100, 2, 300), `ST_OK);
            expect_eq(result[31:0], {8'd2, 24'd300}, "resync identifies exact new anchor");
            sample(0, 7, 100, 3, 317, `ST_OK);
            expect_eq(result[33], 0, "cap transition only once per berth");
            transact(`OP_METER, 0, 0, 0, `ST_OK);
            expect_eq(result[119:104], 1, "recovery budget recorded");
            expect_eq(result[33], 0, "successful resync clears hold");

            transact(`OP_CANCEL, 0, 7, 0, `ST_CANCEL);
            transact(`OP_FINISH, 0, 7, 0, `ST_OK);
            saved_invoice = result;
            check_invoice(result & {8'b0, {152{1'b1}}}, 0, 7, 1, 5, 37, 185, 3'b110);
            expect_eq(result[159:152], 1, "record advertises original policy version");
            expect_eq(invoice_data, result, "published record mirrors success response");
            transact(`OP_ACCOUNT, 0, 0, 0, `ST_OK);
            expect_eq(result[63:0], 37, "settled energy reconciles");
            expect_eq(result[127:64], 185, "settled amount before dispatch");
            expect_eq(result[146:144], 1, "one claimed output pending");
            transact(`OP_ACCOUNT, 0, 0, 1, `ST_OK);
            expect_eq(result[63:0], 185, "unacknowledged amount");
            expect_eq(result[127:64], 0, "separate delivered amount");
            transact(`OP_ACCOUNT, 0, 0, 2, `ST_OK);
            expect_eq(result[31:16], 1, "count a partial receipt exactly once");
            transact(`OP_ACCOUNT, 1, 0, 0, `ST_OK);
            expect_eq(result, 0, "other berth counters independent");
            transact(`OP_SESSION, 1, 0, 0, `ST_OK);
            expect_eq(result[82], 1, "other berth session remains open");

            install_policy(0, 1, 250, 100, `ST_OK);
            open_bay(0, 8, 0, 100, 20);
            expect_eq(result[7:0], 2, "new contract sees current tariff");
            sample(0, 8, 100, 1, 10, `ST_OK);
            sample(0, 8, 100, 2, 111, `ST_JUMP);
            transact(`OP_CHARGE, 0, 0, 0, `ST_OK);
            expect_eq(result[79:0], 0, "new session has no old energy or disputed jump");
            expect_eq(invoice_data, saved_invoice, "reuse does not mutate stalled invoice");
            ship_invoice(saved_invoice);
            transact(`OP_ACCOUNT, 0, 0, 1, `ST_OK);
            expect_eq(result[63:0], 0, "dispatch consumes exact original due");
            expect_eq(result[127:64], 185, "delivered account includes handed record only");
            expect_eq(result[146:144], 0, "pending count retired");
            $display("Meter control: wrapped +20, gap 2, duplicate ignored, conflict held then resumed; invoice 37 x 5 = 185, partial");
        end
    endtask

    task queue_pressure;
        integer j;
        begin
            reset_bus();
            add_rate(0, 0, 3);
            for (j = 1; j <= 4; j = j + 1) begin
                open_bay(0, j[15:0], 0, 3, 20);
                sample(0, j[15:0], 3, 0, 24'd111, `ST_OK);
                sample(0, j[15:0], 3, 1, 24'd111 + j, `ST_OK);
                transact(`OP_FINISH, 0, j[15:0], 0, `ST_OK);
            end
            expect_eq(invoice_valid, 1, "FIFO full presents oldest");
            full_head = invoice_data;
            check_invoice(full_head, 0, 1, 1, 3, 1, 3, 0);
            transact(`OP_TOTALS, 0, 0, 0, `ST_OK);
            expect_eq(result[114:112], 4, "bounded invoice occupancy");
            expect_eq(result[117:115], 4, "high water");
            open_bay(0, 5, 0, 3, 20);
            sample(0, 5, 3, 0, 100, `ST_OK);
            sample(0, 5, 3, 1, 110, `ST_OK);
            transact(`OP_FINISH, 0, 6, 0, `ST_ID);
            transact(`OP_CLEAR, 0, 0, 0, `ST_FROZEN);
            transact(`OP_ACCOUNT, 0, 0, 1, `ST_OK);
            expect_eq(result[63:0], 30, "four enqueued amounts sum to 30");

            @(negedge clk);
            drive(`OP_FINISH, 0, 5, 0);
            commanded_at_wait = command_count;
            delivered_at_wait = transfer_count;
            repeat (5) begin
                #1;
                expect_eq(request_ready, 0, "valid close waits for real invoice credit");
                expect_eq(invoice_data, full_head, "full queue head stable");
                @(posedge clk);
                #1;
                expect_eq(command_count, commanded_at_wait, "stalled close stays open");
                expect_eq(transfer_count, delivered_at_wait, "downstream accepted nothing");
                @(negedge clk);
            end
            invoice_ready = 1;
            #1;
            expect_eq(request_ready, 1, "same-edge pop makes credit");
            @(posedge clk);
            #1;
            expect_eq(last_invoice, full_head, "oldest prior to new invoice");
            expect_eq(response_status, `ST_OK, "fifth invoice posted exactly when pop releases space");
            saved_invoice = response_data;
            check_invoice(saved_invoice, 0, 5, 1, 3, 10, 30, 0);
            @(negedge clk);
            request_valid = 0;
            invoice_ready = 0;
            transact(`OP_TOTALS, 0, 0, 0, `ST_OK);
            expect_eq(result[114:112], 4, "exchange stays full");
            expect_eq(result[121:118], 0, "handoff cleared active contract");
            expect_eq(result[111:96], 1, "one handoff accounted");
            transact(`OP_TOTALS, 0, 0, 1, `ST_OK);
            expect_eq(result[131:116], 1, "one simultaneous exchange counted");
            expect_eq(result[115:100] >= 5, 1, "queue wait cycles observable");
            transact(`OP_ACCOUNT, 0, 0, 1, `ST_OK);
            expect_eq(result[63:0], 57, "same-bay pop and push preserve exposure");
            expect_eq(result[127:64], 3, "only head already delivered");
            expect_eq(result[146:144], 4, "pending count does not double update");

            for (j = 2; j <= 4; j = j + 1) begin
                check_invoice(invoice_data, 0, j[15:0], 1, 3, j, j * 3, 0);
                ship_invoice(invoice_data);
            end
            ship_invoice(saved_invoice);
            expect_eq(invoice_valid, 0, "queue emptied");
            expect_eq(invoice_data, 0, "no stale external invoice on empty");
            transact(`OP_ACCOUNT, 0, 0, 1, `ST_OK);
            expect_eq(result[63:0], 0, "every enqueued amount transferred");
            expect_eq(result[127:64], 60, "forwarded amount exactly matches confirmed amount");
            expect_eq(result[146:144], 0, "no outstanding invoices");
            $display("Queue boundary: four retained, fifth waits five clocks, same-edge pop/push, settled 60 and delivered 60");
        end
    endtask

    task log_boundaries;
        begin
            transact(`OP_TOTALS, 0, 0, 1, `ST_OK);
            event_high = result[31:0];
            event_low = result[63:32];
            expect_eq(event_high - event_low, 7, "audit retention bounded");
            expect_eq(result[67:64], 8, "event ring full");
            expect_eq(result[83:68], event_low - 1, "oldest jump explained by evictions");
            transact(`OP_EVENT, 0, 0, event_low - 1, `ST_EVENT);
            expect_eq(result[115:0], 0, "evicted event not returned as another ordinal");
            transact(`OP_EVENT, 0, 0, event_high, `ST_OK);
            expect_eq(result[31:0], event_high, "receipt address");
            expect_eq(result[43:40], `OP_FINISH, "last recorded command was close");
            expect_eq(result[69:54], 5, "receipt names fifth original session");
            expect_eq(result[74:70], `ST_OK, "only actual accepted finish logged");
            expect_eq(result[115:112], 8, "query reads the current retention");
            transact(`OP_CLEAR, 0, 0, 1, `ST_EPOCH);
            transact(`OP_CLEAR, 0, 0, 0, `ST_OK);
            expect_eq(result[15:0], 1, "safe clear advances epoch");
            transact(`OP_EVENT, 0, 0, event_high, `ST_EVENT);
            expect_eq(result[131:116], 1, "old reference identified as old epoch");
            transact(`OP_ACCOUNT, 0, 0, 0, `ST_OK);
            expect_eq(result[127:64], 60, "diagnostic clear never changes posted accounts");
            transact(`OP_TOTALS, 0, 0, 0, `ST_OK);
            expect_eq(result[95:0], 1, "epoch counters fresh");
            expect_eq(result[111:96], 5, "physical handoff totals survive diagnostic clear");
            transact(`OP_CLEAR, 0, 0, 0, `ST_EPOCH);
            open_bay(2, 1, 0, 12, 20);
            transact(`OP_EVENT, 0, 0, 1, `ST_OK);
            expect_eq(result[43:40], `OP_START, "first receipt in new era");
            expect_eq(result[131:116], 1, "epoch paired with receipt location");
            $display("Audit boundary: oldest visible %0d, latest %0d, reset diagnostics kept 60",
                     event_low, event_high);
        end
    endtask

    function [31:0] scramble;
        input [31:0] old;
        reg [31:0] v;
        begin
            v = old ^ (old << 13);
            v = v ^ (v >> 17);
            scramble = v ^ (v << 5);
        end
    endfunction

    task interleaved_scoreboard;
        begin
            reset_bus();
            prng = 32'h5eed3719;
            for (i = 0; i < 4; i = i + 1) begin
                test_price[i] = 11 + 9 * i;
                add_rate(i[1:0], 0, test_price[i]);
                open_bay(i[1:0], 20, i[1:0], 100 + i, 24'h100000);
                raw[i] = 24'hfff000 + i;
                seq_no[i] = 8'd243 + i;
                energy_model[i] = 0;
                money_model[i] = 0;
                sample(i[1:0], 20, 100 + i, seq_no[i], raw[i], `ST_OK);
            end
            for (i = 0; i < 180; i = i + 1) begin
                prng = scramble(prng);
                customer = prng[31:30];
                step = {14'b0, prng[9:0]};
                stride = 1 + {6'b0, prng[22:21]};
                raw[customer] = raw[customer] + step;
                seq_no[customer] = seq_no[customer] + stride;
                energy_model[customer] = energy_model[customer] + step;
                money_model[customer] = energy_model[customer] * test_price[customer];
                sample(customer, 20, 100 + customer, seq_no[customer], raw[customer], `ST_OK);
                expect_eq(result[23:0], step, "independent expected cumulative delta");
                expect_eq(result[31:24], stride - 1'b1, "independent expected sequence gap");
                if (prng[29]) begin
                    sample(customer, 20, 100 + customer, seq_no[customer], raw[customer], `ST_RETRY);
                end
                if (prng[28]) begin
                    transact(`OP_CHARGE, customer, 0, 0, `ST_OK);
                    expect_eq(result[31:0], energy_model[customer], "live energy on correct channel");
                    expect_eq(result[79:32], money_model[customer], "live due from independent arithmetic");
                end
            end
            for (i = 0; i < 4; i = i + 1) begin
                transact(`OP_FINISH, i[1:0], 20, 0, `ST_OK);
                check_invoice(result, i[1:0], 20, 1, test_price[i], energy_model[i], money_model[i], 0);
            end
            for (i = 0; i < 4; i = i + 1) begin
                check_invoice(invoice_data, i[1:0], 20, 1, test_price[i], energy_model[i], money_model[i], 0);
                ship_invoice(invoice_data);
                transact(`OP_ACCOUNT, i[1:0], 0, 1, `ST_OK);
                expect_eq(result[127:64], money_model[i], "per-berth reconciled handoff");
            end
            transact(`OP_TOTALS, 0, 0, 0, `ST_OK);
            expect_eq(result[95:80], 4, "one completion per berth");
            expect_eq(result[111:96], 4, "one delivery per berth");
            $display("Scoreboard: 180 interleaved meter steps independently reconciled across four berths");
        end
    endtask

    initial begin
        if ($value$plusargs("vcd=%s", wave_path)) begin
            $dumpfile(wave_path);
            $dumpvars(1, ledger_tb);
        end
        meter_lifecycle();
        queue_pressure();
        log_boundaries();
        interleaved_scoreboard();
        $display("PASS ledger: %0d assertions", assertions);
        $finish;
    end
endmodule
