# 使用 VCD 的最终同拍值，在每个时钟上升沿检查公开总线。
function fail(message) {
    print "VCD failed at " time ": " message > "/dev/stderr"
    failed = 1
    exit 1
}

function edge(    received, accepted, closed, key) {
    if (old["clk"] == "0" && value["clk"] == "1") {
        edges++
        if (old["rst"] == "1") {
            head = tail = 0
            if (value["invoice_valid"] != "0" || value["response_valid"] != "0")
                fail("reset did not discard both outputs")
        } else {
            received = old["invoice_valid"] == "1" && old["invoice_ready"] == "1"
            accepted = old["request_valid"] == "1" && old["request_ready"] == "1"
            closed = old["request_op"] == "100" || old["request_op"] == "101"
            if (old["invoice_valid"] == "1" && old["invoice_ready"] == "0" &&
                ("d" old["invoice_data"] != "d" value["invoice_data"] ||
                 value["invoice_valid"] != "1"))
                fail("held invoice changed")
            if (old["response_valid"] == "1" && old["response_ready"] == "0") {
                if (accepted)
                    fail("accepted a request without response space")
                for (key in response)
                    if ("d" value[key] != "d" old[key])
                        fail("held response field changed: " key)
            }
            if (closed && old["request_valid"] == "1" && !accepted && tail - head == 4)
                stalled++
            if (received) {
                if (head == tail || "d" fifo[head] != "d" old["invoice_data"])
                    fail("delivered invoice does not match the posted head")
                delete fifo[head++]
                handed++
            }
            if (accepted) {
                if (value["response_valid"] != "1" ||
                    old["request_tag"] != value["response_tag"] ||
                    old["request_op"] != value["response_op"] ||
                    old["request_bay"] != value["response_bay"])
                    fail("command response was absent or attributed to another command")
                if (closed && value["response_status"] == "0") {
                    fifo[tail++] = value["response_data"]
                    posted++
                    if (received)
                        exchange++
                }
            }
            if (tail - head > 4)
                fail("occupancy exceeded four")
            if (tail - head > peak)
                peak = tail - head
            if ((tail != head && value["invoice_valid"] != "1") ||
                (tail == head && value["invoice_valid"] != "0"))
                fail("invoice valid does not match visible occupancy")
            if ("d" value["invoice_data"] != "d" (tail == head ? "0" : fifo[head]))
                fail("presented invoice differs from settled head")
        }
    }
    for (key in value)
        old[key] = value[key]
}

BEGIN {
    split("clk rst request_ready request_valid request_op request_tag request_bay invoice_valid invoice_ready invoice_data", wanted, " ")
    for (i in wanted)
        names[wanted[i]] = 1
    split("response_valid response_ready response_op response_tag response_bay response_status response_data", response_names, " ")
    for (i in response_names) {
        names[response_names[i]] = 1
        if (response_names[i] != "response_ready")
            response[response_names[i]] = 1
    }
}
$1 == "$var" && $5 in names { id[$4] = $5; seen[$5] = 1; next }
/^#/ {
    if (started)
        edge()
    time = substr($0, 2)
    started = 1
    next
}
/^b/ && $2 in id {
    value[id[$2]] = substr($1, 2)
    next
}
/^[01xz]/ {
    token = substr($1, 2)
    if (token in id)
        value[id[token]] = substr($1, 1, 1)
}
END {
    if (failed)
        exit 1
    for (name in names)
        if (!(name in seen))
            fail("missing signal " name)
    edge()
    if (head != tail || posted != 10 || handed != 10 || stalled < 5 || exchange < 1 || peak != 4)
        fail("expected transitions or packet counts were missing")
    printf "VCD bus evidence: edges=%d posted=%d handed=%d stalled_close=%d exchange=%d high_water=%d\n", \
           edges, posted, handed, stalled, exchange, peak
}
