RTL := $(sort $(wildcard rtl/*/*.v) rtl/shore_ledger.v)
INC := -Irtl/protocol -Itests
IVERILOG ?= iverilog
VVP ?= vvp
YOSYS ?= yosys
OUT ?= /tmp/shore-ledger
.PHONY: test synth acceptance

test:
	mkdir -p "$(OUT)"
	$(IVERILOG) -g2012 $(INC) -s protocol_tb -o "$(OUT)/protocol.vvp" $(RTL) tests/protocol_tb.sv
	$(VVP) "$(OUT)/protocol.vvp"
	$(IVERILOG) -g2012 $(INC) -s charge_tb -o "$(OUT)/charge.vvp" $(RTL) tests/charge_tb.sv
	$(VVP) "$(OUT)/charge.vvp"
	$(IVERILOG) -g2012 $(INC) -s ledger_tb -o "$(OUT)/ledger.vvp" $(RTL) tests/ledger_tb.sv
	$(VVP) "$(OUT)/ledger.vvp"
	$(IVERILOG) -g2012 $(INC) -s voyage_tb -o "$(OUT)/voyage.vvp" $(RTL) tests/voyage_tb.sv
	$(VVP) "$(OUT)/voyage.vvp"

acceptance:
	mkdir -p "$(OUT)"
	$(IVERILOG) -g2012 $(INC) -s ledger_tb -o "$(OUT)/ledger.vvp" $(RTL) tests/ledger_tb.sv
	$(VVP) "$(OUT)/ledger.vvp" +vcd="$(OUT)/shore-ledger.vcd"
	awk -f tools/check_wave.awk "$(OUT)/shore-ledger.vcd"

synth:
	mkdir -p "$(OUT)"
	$(YOSYS) -Q -T -l "$(OUT)/synth.log" -p 'read_verilog $(INC) $(RTL); hierarchy -check -top shore_ledger; proc; select -assert-none t:$$dlatch t:$$adlatch; synth -top shore_ledger; check -assert; select -assert-none t:$$_DLATCH*; select -assert-max 34000 t:$$_*; select -assert-max 8999 t:*DFF*; select -assert-any t:*DFF*; select -clear; stat; write_json "$(OUT)/shore-ledger.json"' > "$(OUT)/synth.console"
	sed -n '/^=== design hierarchy ===/,/^End of script/p' "$(OUT)/synth.log" | sed -n '/Number of cells:/,$p' | tail -n 20

