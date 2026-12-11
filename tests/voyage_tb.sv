`timescale 1ns/1ps
`include "ledger_codes.vh"
module voyage_tb;
    `include "harness.svh"

    reg [1023:0] wave_path;

    // Voyage command payloads. The sub-op is fixed in [3:0], so payload
    // fields start at bit 16:
    //   link first/next : [47:32] observed session, [31:16] voyage id
    //   boundary        : [63:40] boundary reading, [47:32] session, [31:16] id
    //   pending/account : [31:16] voyage id (the berth selects the record)
    function [63:0] voy_link;
        input [15:0] vid;
        input [15:0] sid;
        begin
            voy_link = {16'b0, sid, vid, 16'b0};
        end
    endfunction

    function [63:0] voy_cut;
        input [15:0] vid;
        input [15:0] sid;
        input [23:0] reading;
        begin
            // 12-bit boundary reading in [59:48].
            voy_cut = {4'b0, reading[11:0], sid, vid, 16'b0};
        end
    endfunction

    function [63:0] voy_query;
        input [15:0] vid;
        input [15:0] sid;
        begin
            // `sid` is kept for call-site symmetry but not encoded; pending
            // and account views are addressed by voyage id and berth only.
            voy_query = {32'b0, vid, 16'b0};
        end
    endfunction

    task voy;
        input [1:0] bayv;
        input [3:0] sub;
        input [63:0] data;
        input [4:0] status;
        begin
            // Sub-op occupies the low four bits; payload builders leave them
            // clear, so a simple OR encodes the command without touching any
            // payload field.
            transact(`OP_VOYAGE, bayv, 0, data | {60'b0, sub}, status);
        end
    endtask

    // Drain any invoices still queued in the dispatch spool so a later event
    // clear (inside reset_bus) is not blocked by a non-empty output queue.
    task drain_invoices;
        integer guard;
        begin
            guard = 0;
            while (invoice_valid && guard < 16) begin
                @(negedge clk);
                invoice_ready = 1'b1;
                @(posedge clk);
                #1;
                @(negedge clk);
                invoice_ready = 1'b0;
                guard = guard + 1;
            end
        end
    endtask

    // Drive a full berth session: open, seed then add `energy` units in one
    // accepted increment, and finish without handing the invoice off.
    task run_session;
        input [1:0]  bayv;
        input [15:0] sid;
        input [15:0] meter;
        input [1:0]  slot;
        input [23:0] energy;
        input [15:0] price;
        begin
            open_bay(bayv, sid, slot, meter, 24'hffffff);
            // First valid sample only anchors.
            sample(bayv, sid, meter, 8'd0, 24'd100, `ST_OK);
            if (energy != 0) begin
                sample(bayv, sid, meter, 8'd1, 24'd100 + energy, `ST_OK);
            end
            transact(`OP_FINISH, bayv, sid, 0, `ST_OK);
        end
    endtask

    // ---- Scenario A: full handover, parallel band, late proof ----------
    task handover_flow;
        begin
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 10);
            add_rate(1, 0, 10);

            // Old berth session 1 observes 60 units, then closes (invoice
            // stays queued, never handed off).
            run_session(0, 1, 100, 0, 24'd60, 10);

            // Link the move record to the old berth session while it is the
            // most recent frozen record on bay 0.
            voy(0, `VOY_LINK_FIRST, voy_link(777, 1), `ST_OK);
            expect_eq(result[15:0], 777, "link first names voyage");
            expect_eq(result[17:16], 0, "link first records old berth");
            expect_eq(result[33:18], 1, "link first records old session");

            // New berth session 2 observes 50 units and closes.
            run_session(1, 2, 200, 1, 24'd50, 10);
            voy(1, `VOY_LINK_NEXT, voy_link(777, 2), `ST_OK);
            expect_eq(result[17:16], 1, "link next records new berth");
            expect_eq(result[33:18], 2, "link next records new session");

            // Before the boundary is proven nothing is confirmed; the whole
            // 60 + 50 = 110 observed units are pending as parallel readings.
            voy(0, `VOY_PENDING, voy_query(777, 1), `ST_OK);
            expect_eq(result[65:34], 110, "unproven span fully pending");
            expect_eq(result[129:66], 1100, "pending money is raw sum");
            expect_eq(result[147], 0, "no gap while unproven");
            expect_eq(result[148], 1, "parallel band flagged");
            voy(0, `VOY_ACCOUNT, voy_query(777, 1), `ST_OK);
            expect_eq(result[47:16], 0, "nothing confirmed before proof");
            expect_eq(result[150], 0, "account reports unproven state");

            // A boundary proof at reading 20, accepted only now that both
            // sessions are closed and frozen.
            voy(0, `VOY_BOUNDARY, voy_cut(777, 1, 24'd20), `ST_OK);
            expect_eq(result[15:0], 777, "boundary answer names voyage");
            expect_eq(result[150], 1, "boundary marks record proven");
            // confirmed units = old cut (20) + new responsibility (50-20=30).
            expect_eq(result[47:16], 50, "confirmed units after proof");
            // parallel = min(old tail 40, new head 20) = 20.
            expect_eq(result[79:48], 20, "parallel band after proof");
            // gap = head(20) - tail(40) -> no unobserved band.
            expect_eq(result[111:80], 0, "no gap for overlapping meters");

            // Account view now settles: 50 units x 10 = 500 confirmed.
            voy(0, `VOY_ACCOUNT, voy_query(777, 1), `ST_OK);
            expect_eq(result[47:16], 50, "account confirmed units");
            expect_eq(result[111:48], 500, "account confirmed amount");
            expect_eq(result[143:112], 20, "account parallel units");
            expect_eq(result[150], 1, "account proven flag");

            // Re-proving is rejected: a proven handover has no pending side.
            voy(0, `VOY_BOUNDARY, voy_cut(777, 1, 24'd20), `ST_NO_SESSION);
            $display("Voyage handover: 60 + 50 raw, cut 20 -> confirmed 50, parallel 20, gap 0");
        end
    endtask

    // ---- Scenario B: a gap neither meter claims -------------------------
    task gap_flow;
        begin
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 4);
            add_rate(1, 0, 6);

            // Old berth 30 units, new berth only 10 units starting late.
            run_session(0, 1, 100, 0, 24'd30, 4);
            voy(0, `VOY_LINK_FIRST, voy_link(888, 1), `ST_OK);
            run_session(1, 2, 200, 1, 24'd10, 6);
            voy(1, `VOY_LINK_NEXT, voy_link(888, 2), `ST_OK);

            // Boundary reading 5: old tail = 30-5 = 25, new head = 5.
            // confirmed = 5 + (10-5) = 10; parallel = min(25,5) = 5;
            // gap = 5 - 25 clamped to 0 (new meter covered from reading 5).
            voy(0, `VOY_BOUNDARY, voy_cut(888, 1, 24'd5), `ST_OK);
            expect_eq(result[47:16], 10, "gap scenario confirmed units");
            expect_eq(result[79:48], 5, "gap scenario parallel units");

            // Different prices: confirmed amount = 5*4 + 5*6 = 50.
            voy(0, `VOY_ACCOUNT, voy_query(888, 1), `ST_OK);
            expect_eq(result[111:48], 50, "confirmed money with two prices");
            $display("Voyage gap pricing: confirmed 5x4 + 5x6 = 50");
        end
    endtask

    // ---- Scenario B2: a band neither meter observed ---------------------
    task true_gap_flow;
        begin
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 10);
            add_rate(1, 0, 10);

            // Old berth sees only 10 units total; new berth's first observed
            // unit corresponds to reading 6, so readings 4 and 5 (two units)
            // are claimed by neither meter.
            run_session(0, 1, 100, 0, 24'd10, 10);
            voy(0, `VOY_LINK_FIRST, voy_link(222, 1), `ST_OK);
            run_session(1, 2, 200, 1, 24'd10, 10);
            voy(1, `VOY_LINK_NEXT, voy_link(222, 2), `ST_OK);

            // Old berth sees 10 units; a boundary cut at 8 leaves an old
            // unproven tail of 10-8 = 2 while the new berth's head is 8.
            // gap = head(8) - tail(2) = 6 units claimed by neither meter.
            // A reading beyond the old total (10) is rejected first.
            voy(0, `VOY_BOUNDARY, voy_cut(222, 1, 24'd11), `ST_LIMIT);
            voy(0, `VOY_BOUNDARY, voy_cut(222, 1, 24'd8), `ST_OK);
            expect_eq(result[47:16], 10, "true gap confirmed units 8 + 2");
            expect_eq(result[79:48], 2, "true gap parallel band");
            expect_eq(result[111:80], 6, "six units observed by neither meter");
            voy(0, `VOY_ACCOUNT, voy_query(222, 1), `ST_OK);
            expect_eq(result[159:154], 6, "account view carries gap share");
            $display("Voyage true gap: 6-unit unobserved band flagged, not billed");
        end
    endtask

    // ---- Scenario C: reusing a local session number stays independent ----
    task isolation_flow;
        begin
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 10);
            add_rate(1, 0, 10);
            add_rate(2, 0, 10);

            // First voyage through bay 0 / bay 1.
            run_session(0, 1, 100, 0, 24'd40, 10);
            voy(0, `VOY_LINK_FIRST, voy_link(555, 1), `ST_OK);
            run_session(1, 2, 200, 1, 24'd40, 10);
            voy(1, `VOY_LINK_NEXT, voy_link(555, 2), `ST_OK);
            voy(0, `VOY_BOUNDARY, voy_cut(555, 1, 24'd10), `ST_OK);
            // Snapshot the settled first-voyage figures.
            voy(0, `VOY_ACCOUNT, voy_query(555, 1), `ST_OK);
            expect_eq(result[47:16], 40, "first voyage confirmed units");
            expect_eq(result[143:112], 10, "first voyage parallel units");

            // A later, different voyage reuses the same *local* session
            // number 1 on another berth (bay 2). Its record must start clean
            // and never inherit the prior voyage's confirmed/parallel data.
            run_session(2, 1, 300, 0, 24'd25, 10);
            voy(2, `VOY_LINK_FIRST, voy_link(999, 1), `ST_OK);
            // The new voyage is unproven and carries no confirmed share.
            voy(2, `VOY_ACCOUNT, voy_query(999, 1), `ST_OK);
            expect_eq(result[150], 0, "new voyage starts unproven");
            expect_eq(result[47:16], 0, "new voyage has no confirmed share");
            expect_eq(result[143:112], 25, "new voyage sees only its own reading");
            // A boundary proof carrying a foreign voyage id is rejected and
            // changes nothing because the stored voyage id does not match.
            voy(2, `VOY_BOUNDARY, voy_cut(555, 1, 24'd9), `ST_NO_SESSION);
            // Re-query the new voyage to confirm the rejected proof left it
            // untouched and unproven.
            voy(2, `VOY_ACCOUNT, voy_query(999, 1), `ST_OK);
            expect_eq(result[150], 0, "foreign proof did not prove new voyage");
            expect_eq(result[47:16], 0, "foreign proof added no confirmed units");
            $display("Voyage isolation: reused local session number does not cross accounts");
        end
    endtask

    // ---- Scenario D: per-berth accounts and invoices stay independent ----
    task berth_independence;
        begin
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 10);
            add_rate(1, 0, 10);

            run_session(0, 1, 100, 0, 24'd60, 10);
            voy(0, `VOY_LINK_FIRST, voy_link(777, 1), `ST_OK);
            run_session(1, 2, 200, 1, 24'd50, 10);
            voy(1, `VOY_LINK_NEXT, voy_link(777, 2), `ST_OK);
            voy(0, `VOY_BOUNDARY, voy_cut(777, 1, 24'd20), `ST_OK);

            // The voyage ledger's confirmed/parallel split never rewrites a
            // berth account: bay 0 still carries its full 60-unit invoice and
            // bay 1 its full 50-unit invoice, both awaiting handoff.
            transact(`OP_ACCOUNT, 0, 0, 0, `ST_OK);
            expect_eq(result[63:0], 60, "old berth confirmed units untouched");
            expect_eq(result[127:64], 600, "old berth confirmed amount untouched");
            expect_eq(result[146:144], 1, "old berth invoice still pending");
            transact(`OP_ACCOUNT, 1, 0, 0, `ST_OK);
            expect_eq(result[63:0], 50, "new berth confirmed units untouched");
            expect_eq(result[127:64], 500, "new berth confirmed amount untouched");
            expect_eq(result[146:144], 1, "new berth invoice still pending");

            // Pending/forwarded split is independent of the voyage split.
            transact(`OP_ACCOUNT, 0, 0, 1, `ST_OK);
            expect_eq(result[63:0], 600, "old berth awaiting amount unchanged");
            expect_eq(result[127:64], 0, "nothing handed off yet");
            $display("Berth independence: voyage split never mutates original berth invoices");
        end
    endtask

    // ---- Scenario E: boundary rejected until both sessions freeze -------
    task sequencing_flow;
        begin
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 10);
            add_rate(1, 0, 10);

            // Open old session and link it while still live.
            open_bay(0, 1, 0, 100, 24'hffffff);
            sample(0, 1, 100, 8'd0, 24'd100, `ST_OK);
            sample(0, 1, 100, 8'd1, 24'd130, `ST_OK);
            voy(0, `VOY_LINK_FIRST, voy_link(444, 1), `ST_OK);

            // Open the new session but do not close either side.
            open_bay(1, 2, 1, 200, 24'hffffff);
            sample(1, 2, 200, 8'd0, 24'd100, `ST_OK);
            sample(1, 2, 200, 8'd1, 24'd120, `ST_OK);
            voy(1, `VOY_LINK_NEXT, voy_link(444, 2), `ST_OK);

            // While live, the pending query still reports the running span.
            voy(0, `VOY_PENDING, voy_query(444, 1), `ST_OK);
            expect_eq(result[65:34], 50, "live observations 30 + 20 are pending");

            // The proof must wait for both frozen invoices.
            voy(0, `VOY_BOUNDARY, voy_cut(444, 1, 24'd10), `ST_BUSY);

            // Close only the old berth: still busy because the new is live.
            transact(`OP_FINISH, 0, 1, 0, `ST_OK);
            voy(0, `VOY_BOUNDARY, voy_cut(444, 1, 24'd10), `ST_BUSY);

            // Close the new berth; the proof is now accepted.
            transact(`OP_FINISH, 1, 2, 0, `ST_OK);
            voy(0, `VOY_BOUNDARY, voy_cut(444, 1, 24'd10), `ST_OK);
            // cut 10 on the old (30) and new (20) sides: confirmed =
            // 10 + (20-10) = 20; parallel = min(20,10) = 10.
            expect_eq(result[47:16], 20, "late proof confirms 10 + (20-10)");
            expect_eq(result[79:48], 10, "late proof parallel band");
            voy(0, `VOY_ACCOUNT, voy_query(444, 1), `ST_OK);
            expect_eq(result[111:48], 200, "late proof confirmed money 20 x 10");

            // A reading beyond either observed total is rejected as a limit.
            drain_invoices();
            reset_bus();
            add_rate(0, 0, 10);
            add_rate(1, 0, 10);
            run_session(0, 1, 100, 0, 24'd30, 10);
            voy(0, `VOY_LINK_FIRST, voy_link(333, 1), `ST_OK);
            run_session(1, 2, 200, 1, 24'd30, 10);
            voy(1, `VOY_LINK_NEXT, voy_link(333, 2), `ST_OK);
            voy(0, `VOY_BOUNDARY, voy_cut(333, 1, 24'd31), `ST_LIMIT);
            $display("Voyage sequencing: proof waits for both invoices, out-of-range reading rejected");
        end
    endtask

    initial begin
        if ($value$plusargs("vcd=%s", wave_path)) begin
            $dumpfile(wave_path);
            $dumpvars(1, voyage_tb);
        end
        handover_flow();
        gap_flow();
        true_gap_flow();
        isolation_flow();
        berth_independence();
        sequencing_flow();
        $display("PASS voyage: %0d assertions", assertions);
        $finish;
    end
endmodule
