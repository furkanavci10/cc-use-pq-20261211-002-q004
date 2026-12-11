`timescale 1ns/1ps
module charge_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg rst = 1;
    reg [1:0] bay = 0;
    reg opened = 0;
    reg bill_sample = 0;
    reg [23:0] delta = 0;
    reg [23:0] cap = 24'hffffff;
    reg [15:0] price = 16'hffff;
    wire [31:0] units;
    wire [47:0] amount;
    wire [31:0] cap_excess;
    wire cap_reached;
    wire cap_report;
    wire arithmetic_limited;
    wire [23:0] largest_step;
    wire [15:0] paid_samples;
    integer cycle;
    reg [63:0] expected_units;
    reg [63:0] expected_amount;

    charge_book dut (.*);

    task add_step;
        input [23:0] metered;
        input expected_cap_report;
        begin
            @(negedge clk);
            delta = metered;
            bill_sample = 1;
            #1;
            if (cap_report !== expected_cap_report) begin
                $fatal(1, "cap crossing prediction at %0t: %0d", $time, cap_report);
            end
            @(posedge clk);
            #1;
            @(negedge clk);
            bill_sample = 0;
        end
    endtask

    task assert_balances;
        input [31:0] expected_energy;
        input [47:0] expected_due;
        input expected_clipping;
        begin
            if (units !== expected_energy || amount !== expected_due ||
                arithmetic_limited !== expected_clipping) begin
                $fatal(1, "arithmetic disagreement at %0t: %h/%h/%b",
                       $time, units, amount, arithmetic_limited);
            end
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst = 0;
        add_step(0, 0);
        if (paid_samples != 0) begin
            $fatal(1, "no-charge observation counted as productive");
        end
        add_step(24'hfffffe, 0);
        if (cap_reached || cap_excess != 0) begin
            $fatal(1, "one unit below cap");
        end
        add_step(1, 1);
        if (!cap_reached || cap_excess != 0) begin
            $fatal(1, "exact cap boundary");
        end
        expected_units = 24'hffffff;
        expected_amount = expected_units * 16'hffff;
        assert_balances(expected_units[31:0], expected_amount[47:0], 0);
        for (cycle = 1; cycle < 256; cycle = cycle + 1) begin
            add_step(24'hffffff, 0);
            expected_units = expected_units + 24'hffffff;
            expected_amount = expected_units * 16'hffff;
            assert_balances(expected_units[31:0], expected_amount[47:0], 0);
        end
        if (largest_step != 24'hffffff || paid_samples != 257 ||
            cap_excess != expected_units[31:0] - 24'hffffff) begin
            $fatal(1, "annotations at high boundary");
        end
        add_step(24'hffffff, 0);
        assert_balances(32'hffffffff, 48'hffffffffffff, 1);
        add_step(1, 0);
        assert_balances(32'hffffffff, 48'hffffffffffff, 1);

        bay = 1;
        cap = 100;
        price = 39;
        add_step(49, 0);
        assert_balances(49, 1911, 0);
        if (largest_step != 49 || paid_samples != 1 || cap_reached) begin
            $fatal(1, "neighboring session got overflow or boundary state");
        end
        @(negedge clk);
        bay = 0;
        opened = 1;
        @(posedge clk);
        #1;
        assert_balances(0, 0, 0);
        if (largest_step || paid_samples || cap_reached || cap_excess) begin
            $fatal(1, "new opening did not clear old account flags");
        end
        @(negedge clk);
        opened = 0;
        bay = 1;
        #1;
        assert_balances(49, 1911, 0);
        $display("PASS charge: exact limit, 256 full deltas, saturating overflow, independent neighboring balance");
        $finish;
    end

    initial begin
        #30000;
        $fatal(1, "charge stress deadline");
    end
endmodule
