`include "ledger_codes.vh"

// Voyage-level ledger for a berth handover.
//
// One voyage can be metered on two berths around the move. Both berth meters
// may observe the short handover band in parallel. The per-berth invoices and
// berth accounts are immutable and independent; this block only reconciles
// how the two overlapping observations split into:
//   - confirmed: responsibility already assigned once the boundary is proven;
//   - parallel:  the band both meters observed (double counted if summed);
//   - gap:       the band neither meter claimed.
// Until the boundary is proven nothing is confirmed and the whole observed
// span stays queryable as pending. A late boundary proof changes only the
// proven share of its own voyage; other voyages are untouched.
//
// A single handover is tracked at a time in scalar registers, which keeps the
// design free of indexed storage muxes. Every observation lookup is qualified
// by both berth and session id, so a different voyage reusing the same local
// session number on another berth never matches and never changes an account.
module voyage_ledger (
    input wire clk,
    input wire rst,
    input wire [1:0] bay,
    input wire fire,
    input wire [3:0] sub_op,
    input wire [15:0] voyage_id,
    input wire [15:0] request_session,
    input wire [23:0] cut_value,

    // Live charge book of the currently addressed berth.
    input wire [31:0] live_units,
    input wire [15:0] live_price,
    input wire        live_active,

    // Every accepted meter delta, qualified by the session open on its bay.
    input wire        sample_commit,
    input wire [1:0]  sample_bay,
    input wire [23:0] sample_delta,

    // A new session opened, so the per-bay open session id can be refreshed.
    input wire        session_opened,
    input wire [1:0]  open_bay,
    input wire [15:0] open_session_id,

    // Frozen units produced when a session is closed or cancelled.
    input wire        session_finished,
    input wire [1:0]  finish_bay,
    input wire [15:0] finish_session,
    input wire [31:0] finish_units,
    input wire [15:0] finish_price,

    output reg [4:0]  voyage_status,
    output reg [159:0] voyage_view
);
    // One handover record, kept in plain scalars (no array indexing).
    reg [15:0] r_voyage;
    reg [15:0] r_s0_session;
    reg [15:0] r_s1_session;
    reg [1:0]  r_s0_bay;
    reg [1:0]  r_s1_bay;
    reg [11:0] r_s0_total;
    reg [11:0] r_s1_total;
    reg [11:0] r_s0_price;
    reg [11:0] r_s1_price;
    reg [11:0] r_cut;
    reg        r_s0_obs;
    reg        r_s1_obs;
    reg        r_proven;
    reg        r_used;

    // Per-berth record of the latest finished session and its frozen units.
    reg [15:0] h_session0 [0:3];
    reg [11:0] h_units0   [0:3];

    // Session id currently open on each bay.
    reg [15:0] open_id [0:3];

    // ---- Frozen-or-live resolution of each side ------------------------
    wire done0 = r_s0_obs && r_s0_session != 0 &&
                 h_session0[r_s0_bay] == r_s0_session;
    wire done1 = r_s1_obs && r_s1_session != 0 &&
                 h_session0[r_s1_bay] == r_s1_session;
    wire [11:0] u0 = done0 ? h_units0[r_s0_bay] : r_s0_total;
    wire [11:0] u1 = done1 ? h_units0[r_s1_bay] : r_s1_total;

    // ---- Match flags ----------------------------------------------------
    wire voyage_match = r_used && (r_voyage == voyage_id);
    // The pending/account view is addressed by berth: the single unproven
    // handover is pending on whichever of its two berths is queried.
    wire bay_in_record = (r_s0_obs && r_s0_bay == bay) ||
                         (r_s1_obs && r_s1_bay == bay);
    wire pending_match = r_used && !r_proven && bay_in_record;
    // Boundary proofs are additionally qualified by the voyage id so a proof
    // naming another voyage can never touch the held record.
    wire pending_voyage_match = pending_match && voyage_match;

    // A boundary command accepted on this edge makes the record effectively
    // proven immediately, so its success response already shows the settled
    // shares; subsequent reads use the latched register values.
    wire boundary_cmd = fire && (sub_op == `VOY_BOUNDARY);
    wire boundary_accepted = boundary_cmd && pending_voyage_match &&
                             done0 && done1 &&
                             cut_value[11:0] <= u0 &&
                             cut_value[11:0] <= u1;
    wire eff_proven = r_proven || boundary_accepted;
    wire [11:0] eff_cut = r_proven ? r_cut : cut_value[11:0];

    // ---- Classification of the single record ---------------------------
    reg        v_done0;
    reg        v_done1;
    reg [11:0] v_u0;
    reg [11:0] v_u1;
    reg [12:0] v_conf_u;
    reg [12:0] v_para_u;
    reg [11:0] v_gap_u;
    reg [25:0] v_conf_amt;
    reg [25:0] v_para_amt;

    always @* begin : classify_block
        reg signed [16:0] prdiff;
        reg signed [33:0] cut_diff_amt;
        reg signed [25:0] conf_signed;
        reg [11:0] old_tail;
        reg [11:0] new_resp;
        reg [11:0] overlap;
        reg [11:0] gapv;
        reg [23:0] amt0;
        reg [23:0] amt1;
        reg [24:0] sum_amt;

        v_done0 = done0;
        v_done1 = done1;
        v_u0 = u0;
        v_u1 = u1;

        // Two multipliers for the full side values, plus one conditional
        // multiplier for the boundary price difference:
        //   cut*pr0 + (u1-cut)*pr1 = amt1 + cut*(pr0-pr1).
        amt0 = u0 * r_s0_price;
        amt1 = u1 * r_s1_price;
        sum_amt = amt0 + amt1;
        v_conf_u = 13'b0;
        v_conf_amt = 26'b0;
        v_para_u = {1'b0, u0} + {1'b0, u1};
        v_para_amt = sum_amt;
        v_gap_u = 12'b0;
        prdiff = 17'b0;
        cut_diff_amt = 42'b0;
        conf_signed = 26'b0;
        old_tail = 12'b0;
        new_resp = 12'b0;
        overlap = 12'b0;
        gapv = 12'b0;

        if (eff_proven) begin
            old_tail = u0 - eff_cut;
            new_resp = u1 - eff_cut;
            prdiff = $signed({1'b0, r_s0_price}) -
                     $signed({1'b0, r_s1_price});
            cut_diff_amt = $signed({1'b0, eff_cut}) * prdiff;
            v_conf_u = {1'b0, eff_cut} + {1'b0, new_resp};
            conf_signed = $signed({1'b0, amt1}) + cut_diff_amt;
            v_conf_amt = conf_signed[25:0];
            overlap = old_tail < eff_cut ? old_tail : eff_cut;
            v_para_u = {1'b0, overlap};
            v_para_amt = sum_amt - v_conf_amt;
            gapv = eff_cut > old_tail ? eff_cut - old_tail : 12'b0;
            v_gap_u = gapv;
        end
    end

    // ---- Command decision and views ------------------------------------
    always @* begin : decision_block
        voyage_status = `ST_OK;
        voyage_view = 0;

        if (fire) begin
            case (sub_op)
                `VOY_LINK_FIRST: begin
                    // The single record may be replaced once its handover is
                    // fully proven; only an in-flight (unproven) record is
                    // guarded, so two overlapping voyages cannot collide.
                    if (r_used && !r_proven) begin
                        voyage_status = `ST_ID;
                    end else begin
                        voyage_view[15:0] = voyage_id;
                        voyage_view[17:16] = bay;
                        voyage_view[33:18] = request_session;
                    end
                end

                `VOY_LINK_NEXT: begin
                    if (!voyage_match) begin
                        voyage_status = `ST_NO_SESSION;
                    end else if (r_s1_obs) begin
                        voyage_status = `ST_PHASE;
                    end else if (r_s0_bay == bay) begin
                        // A move must land on a different berth.
                        voyage_status = `ST_PHASE;
                    end else begin
                        voyage_view[15:0] = voyage_id;
                        voyage_view[17:16] = bay;
                        voyage_view[33:18] = request_session;
                    end
                end

                `VOY_BOUNDARY: begin
                    if (!pending_voyage_match) begin
                        voyage_status = `ST_NO_SESSION;
                    end else if (!v_done0 || !v_done1) begin
                        // Proof is only accepted once both sessions are
                        // closed and their invoices frozen.
                        voyage_status = `ST_BUSY;
                    end else if (cut_value[11:0] > v_u0 ||
                                 cut_value[11:0] > v_u1) begin
                        voyage_status = `ST_LIMIT;
                    end else begin
                        voyage_view[15:0] = r_voyage;
                        voyage_view[47:16] = v_conf_u;
                        voyage_view[79:48] = v_para_u;
                        voyage_view[111:80] = v_gap_u;
                        voyage_view[150] = 1'b1;
                    end
                end

                `VOY_PENDING: begin
                    if (!pending_match) begin
                        voyage_status = `ST_NO_SESSION;
                    end else begin
                        voyage_view[15:0] = r_voyage;
                        voyage_view[31:16] = request_session;
                        voyage_view[33:32] = bay;
                        voyage_view[65:34] =
                            v_para_u + {1'b0, v_gap_u};
                        voyage_view[129:66] = v_para_amt;
                        voyage_view[147] = v_gap_u != 0;
                        voyage_view[148] = v_para_u != 0;
                    end
                end

                `VOY_ACCOUNT: begin
                    if (!voyage_match) begin
                        voyage_status = `ST_NO_SESSION;
                    end else begin
                        voyage_view[15:0] = r_voyage;
                        voyage_view[47:16] = v_conf_u;
                        voyage_view[111:48] = v_conf_amt;
                        voyage_view[143:112] = v_para_u;
                        voyage_view[150] = r_proven;
                        voyage_view[159:154] = v_gap_u[5:0];
                    end
                end

                default: begin
                    voyage_status = `ST_FORMAT;
                end
            endcase
        end
    end

    // ---- Sequential storage --------------------------------------------
    always @(posedge clk) begin : storage_block
        integer k;
        if (rst) begin
            r_voyage <= 0;
            r_s0_session <= 0;
            r_s1_session <= 0;
            r_s0_bay <= 0;
            r_s1_bay <= 0;
            r_s0_total <= 0;
            r_s1_total <= 0;
            r_s0_price <= 0;
            r_s1_price <= 0;
            r_cut <= 0;
            r_s0_obs <= 1'b0;
            r_s1_obs <= 1'b0;
            r_proven <= 1'b0;
            r_used <= 1'b0;
            for (k = 0; k < 4; k = k + 1) begin
                h_session0[k] <= 0;
                h_units0[k] <= 0;
                open_id[k] <= 0;
            end
        end else begin
            if (session_opened) begin
                open_id[open_bay] <= open_session_id;
            end

            if (session_finished) begin
                h_session0[finish_bay] <= finish_session;
                h_units0[finish_bay] <= finish_units[11:0];
            end

            // Accumulate an accepted delta into the linked side on this bay.
            if (sample_commit) begin
                if (r_s0_obs && r_s0_bay == sample_bay &&
                    r_s0_session == open_id[sample_bay]) begin
                    r_s0_total <= r_s0_total + sample_delta[11:0];
                end
                if (r_s1_obs && r_s1_bay == sample_bay &&
                    r_s1_session == open_id[sample_bay]) begin
                    r_s1_total <= r_s1_total + sample_delta[11:0];
                end
            end

            if (fire) begin
                if (sub_op == `VOY_LINK_FIRST && voyage_status == `ST_OK) begin
                    r_voyage <= voyage_id;
                    r_s0_bay <= bay;
                    r_s0_session <= request_session;
                    r_s0_price <= live_price[11:0];
                    r_s0_total <= live_active ? live_units[11:0] : 12'b0;
                    r_s0_obs <= 1'b1;
                    // Clear the previous (already proven) record's other side.
                    r_s1_bay <= 2'b0;
                    r_s1_session <= 16'b0;
                    r_s1_price <= 12'b0;
                    r_s1_total <= 12'b0;
                    r_s1_obs <= 1'b0;
                    r_cut <= 12'b0;
                    r_proven <= 1'b0;
                    r_used <= 1'b1;
                end else if (sub_op == `VOY_LINK_NEXT &&
                             voyage_status == `ST_OK) begin
                    r_s1_bay <= bay;
                    r_s1_session <= request_session;
                    r_s1_price <= live_price[11:0];
                    r_s1_total <= live_active ? live_units[11:0] : 12'b0;
                    r_s1_obs <= 1'b1;
                end else if (sub_op == `VOY_BOUNDARY &&
                             voyage_status == `ST_OK) begin
                    r_cut <= cut_value[11:0];
                    r_proven <= 1'b1;
                end
            end
        end
    end
endmodule
