`ifndef LEDGER_CODES
`define LEDGER_CODES
`define OP_RATE_SET    4'd1
`define OP_START       4'd2
`define OP_SAMPLE      4'd3
`define OP_FINISH      4'd4
`define OP_CANCEL      4'd5
`define OP_SESSION     4'd6
`define OP_RESYNC      4'd7
`define OP_CLEAR       4'd8
`define OP_RATE_READ   4'd9
`define OP_METER       4'd10
`define OP_CHARGE      4'd11
`define OP_TOTALS      4'd12
`define OP_EVENT       4'd13
`define OP_ACCOUNT     4'd14
`define OP_POLICY      4'd15
`define ST_OK          5'd0
`define ST_FORMAT      5'd1
`define ST_BUSY        5'd2
`define ST_NO_SESSION  5'd3
`define ST_ID          5'd4
`define ST_RATE        5'd5
`define ST_RETRY       5'd6
`define ST_STALE       5'd7
`define ST_CONFLICT    5'd8
`define ST_JUMP        5'd9
`define ST_HELD        5'd10
`define ST_CANCEL      5'd11
`define ST_EPOCH       5'd12
`define ST_EVENT       5'd13
`define ST_FROZEN      5'd14
`define ST_UNSEEDED    5'd15
`define ST_PHASE       5'd16
`define ST_EXHAUSTED   5'd17
`define ST_LIMIT       5'd18
`endif
