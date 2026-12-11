`include "ledger_codes.vh"

module berth_policy (
    input wire clk,
    input wire rst,
    input wire [1:0] bay,
    input wire active,
    input wire install,
    input wire [15:0] expected_version,
    input wire [23:0] offered_cap,
    input wire [22:0] offered_step,
    input wire [23:0] requested_cap,
    output reg [4:0] install_status,
    output reg cap_allowed,
    output reg [23:0] cap_ceiling,
    output reg [23:0] max_step,
    output reg [15:0] version,
    output reg [159:0] view
);
    localparam [23:0] DEFAULT_CAP = 24'hffffff;
    localparam [23:0] DEFAULT_STEP = 24'd4096;
    reg [15:0] versions [0:3];
    reg [23:0] cap_table [0:3];
    reg [23:0] step_table [0:3];
    reg [31:0] updates [0:3];
    reg [31:0] denied [0:3];
    reg [3:0] configured;
    integer i;

    always @* begin
        version = versions[bay];
        cap_ceiling = cap_table[bay];
        max_step = step_table[bay];
        cap_allowed = requested_cap <= cap_ceiling;
        if (expected_version != version) begin
            install_status = `ST_EPOCH;
        end else if (cap_ceiling == offered_cap && max_step == {1'b0, offered_step}) begin
            install_status = `ST_RETRY;
        end else if (active) begin
            install_status = `ST_BUSY;
        end else if (version == 16'hffff) begin
            install_status = `ST_EXHAUSTED;
        end else begin
            install_status = `ST_OK;
        end

        view = 0;
        view[15:0] = version;
        view[39:16] = cap_ceiling;
        view[63:40] = max_step;
        view[95:64] = updates[bay];
        view[127:96] = denied[bay];
        view[128] = configured[bay];
        view[129] = active;
    end

    always @(posedge clk) begin
        if (rst) begin
            configured <= 0;
            for (i = 0; i < 4; i = i + 1) begin
                cap_table[i] <= DEFAULT_CAP;
                step_table[i] <= DEFAULT_STEP;
                versions[i] <= 0;
                updates[i] <= 0;
                denied[i] <= 0;
            end
        end else if (install) begin
            if (install_status == `ST_OK) begin
                configured[bay] <= 1'b1;
                cap_table[bay] <= offered_cap;
                step_table[bay] <= {1'b0, offered_step};
                versions[bay] <= version + 1'b1;
                if (updates[bay] != 32'hffffffff) begin
                    updates[bay] <= updates[bay] + 1'b1;
                end
            end else if (install_status != `ST_RETRY && denied[bay] != 32'hffffffff) begin
                denied[bay] <= denied[bay] + 1'b1;
            end
        end
    end
endmodule
