// Observation-only second top level for tb_pipeline. It uses signals that exist
// with the same meaning in the base core and in variant DF, so both builds are
// measured by the same definitions. It drives nothing.
//
// dep          EX holds a valid instruction that reads the register written by
//              a valid, untrapped load in EX/MEM (x0 excluded). Computed from
//              pipeline registers only, independent of load_use_stall.
// resp_ok      The EX/MEM load response is accepted without error this cycle.
//
// PROBE <cycles> <trace> <dep_wait> <dep_at_response> <dep_bubble> <dep_issue>
//   cycles           rising edges after reset release until halted is seen
//   trace            retire events seen up to and including that edge
//   dep_wait         dep && !ex_issue (all cycles EX waited for a load)
//   dep_at_response  dep && resp_ok (one per load-use pair that reached its response)
//   dep_bubble       dep && resp_ok && !ex_issue (response present, EX still waits)
//   dep_issue        dep && ex_issue (EX consumed a value of a load still in EX/MEM)
module load_use_probe;
    logic reset, halted, trace_valid, ex_issue, id_valid, resp_ok, pending_load, dep;
    logic [4:0] mem_rd;
    int cycles, trace, dep_wait, dep_at_response, dep_bubble, dep_issue;
    bit reported;

    assign reset = tb_pipeline.reset;
    assign halted = tb_pipeline.dut.halted;
    assign trace_valid = tb_pipeline.dut.trace_valid;
    assign ex_issue = tb_pipeline.dut.ex_issue;
    assign id_valid = tb_pipeline.dut.id_ex.valid;
    assign mem_rd = tb_pipeline.dut.ex_mem.instruction[11:7];
    assign pending_load = tb_pipeline.dut.ex_mem.valid && !tb_pipeline.dut.ex_mem.trap &&
                          tb_pipeline.dut.ex_mem.load && tb_pipeline.dut.ex_mem.rd_write && mem_rd != 0;
    assign dep = id_valid && pending_load &&
                 ((tb_pipeline.dut.id_ex.use_rs1 && tb_pipeline.dut.id_ex.rs1 == mem_rd) ||
                  (tb_pipeline.dut.id_ex.use_rs2 && tb_pipeline.dut.id_ex.rs2 == mem_rd));
    assign resp_ok = tb_pipeline.dut.mem_complete && !tb_pipeline.dut.mem_trap;

    // Blocking updates: the counters are private to this probe and the report
    // includes the edge on which halted is first seen.
    always @(posedge tb_pipeline.clk) begin : probe_proc
        if (reset) begin
            cycles = 0;
            trace = 0;
            dep_wait = 0;
            dep_at_response = 0;
            dep_bubble = 0;
            dep_issue = 0;
            reported = 0;
        end else if (!reported) begin
            cycles++;
            if (dep && !ex_issue) dep_wait++;
            if (dep && resp_ok) dep_at_response++;
            if (dep && resp_ok && !ex_issue) dep_bubble++;
            if (dep && ex_issue) dep_issue++;
            if (trace_valid) trace++;
            if (halted) begin
                reported = 1;
                $display("PROBE %0d %0d %0d %0d %0d %0d", cycles, trace,
                         dep_wait, dep_at_response, dep_bubble, dep_issue);
            end
        end
    end
endmodule
