module rv32_retire_assertions(rv32_observation_if obs);
    default clocking cb @(posedge obs.clk); endclocking
    default disable iff (!obs.rst_n);

    ap_lane0_never_writes_x0: assert property (
        obs.retire_valid && obs.retire_rd_we |-> obs.retire_rd != 0)
        else $error("retirement lane 0 attempted to write x0");

    ap_lane1_never_writes_x0: assert property (
        obs.retire_valid2 && obs.retire_rd_we2 |-> obs.retire_rd2 != 0)
        else $error("retirement lane 1 attempted to write x0");

    ap_second_lane_requires_first: assert property (
        obs.retire_valid2 |-> obs.retire_valid)
        else $error("second retirement lane valid without lane 0");

    ap_trap_suppresses_architectural_effects: assert property (
        obs.retire_valid && obs.retire_trap |->
            !obs.retire_rd_we && !obs.retire_mem_we)
        else $error("faulting instruction had an architectural side effect");

    ap_trap2_suppresses_architectural_effects: assert property (
        obs.retire_valid2 && obs.retire_trap2 |->
            !obs.retire_rd_we2 && !obs.retire_mem_we2)
        else $error("faulting second-lane instruction had an architectural side effect");

    ap_data_request_stable_while_waiting: assert property (
        (obs.d_read || obs.d_write) && obs.d_waitrequest |=>
            !obs.rst_n || $stable({obs.d_read, obs.d_write, obs.d_addr, obs.d_wdata, obs.d_wstrb}))
        else $error("data request changed before memory accepted it");

    ap_instruction_address_stable_while_waiting: assert property (
        obs.i_read && obs.i_waitrequest && !obs.i_redirect |=>
            !obs.rst_n || $stable({obs.i_read, obs.i_addr}))
        else $error("instruction request changed before memory accepted it");

endmodule
