module invoice_spool (
    input wire clk,
    input wire rst,
    input wire push,
    input wire [159:0] record,
    output wire can_push,
    output wire invoice_valid,
    input wire invoice_ready,
    output wire [159:0] invoice_data,
    output reg [2:0] occupancy,
    output reg [2:0] high_water,
    output reg [15:0] handed_off,
    output reg [15:0] wait_cycles,
    output reg [15:0] exchanges
);
    reg [159:0] slots [0:3];
    reg [1:0] head;
    reg [1:0] tail;
    reg [2:0] occupancy_after;
    wire pop = invoice_valid && invoice_ready;
    wire write_slot = push && can_push;

    assign invoice_valid = !rst && occupancy != 0;
    assign invoice_data = invoice_valid ? slots[head] : 160'b0;
    assign can_push = !rst && (occupancy < 4 || pop);

    function [15:0] increase;
        input [15:0] previous;
        begin
            increase = previous == 16'hffff ? previous : previous + 1'b1;
        end
    endfunction

    always @* begin
        occupancy_after = occupancy;
        case ({write_slot, pop})
            2'b10: occupancy_after = occupancy + 1'b1;
            2'b01: occupancy_after = occupancy - 1'b1;
            default: occupancy_after = occupancy;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            head <= 0;
            tail <= 0;
            occupancy <= 0;
            high_water <= 0;
            handed_off <= 0;
            wait_cycles <= 0;
            exchanges <= 0;
        end else begin
            occupancy <= occupancy_after;
            if (occupancy_after > high_water) begin
                high_water <= occupancy_after;
            end
            if (write_slot) begin
                slots[tail] <= record;
                tail <= tail + 1'b1;
            end
            if (pop) begin
                head <= head + 1'b1;
                handed_off <= increase(handed_off);
            end
            if (invoice_valid && !invoice_ready) begin
                wait_cycles <= increase(wait_cycles);
            end
            if (write_slot && pop) begin
                exchanges <= increase(exchanges);
            end
        end
    end
endmodule
