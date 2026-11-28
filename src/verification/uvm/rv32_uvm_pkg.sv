`ifndef RV32_UVM_PKG_SV
`define RV32_UVM_PKG_SV

package rv32_uvm_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `uvm_analysis_imp_decl(_retire)
    `uvm_analysis_imp_decl(_store)

    typedef enum int unsigned {
        BACKEND_INORDER,
        BACKEND_OOO
    } rv32_backend_e;

    typedef enum int unsigned {
        OOO_EVT_DISPATCH_1,
        OOO_EVT_DISPATCH_2,
        OOO_EVT_ISSUE_1,
        OOO_EVT_ISSUE_2,
        OOO_EVT_RETIRE_1,
        OOO_EVT_RETIRE_2,
        OOO_EVT_ROB_NEAR_FULL,
        OOO_EVT_ROB_FULL,
        OOO_EVT_IQ_BACKPRESSURE,
        OOO_EVT_PHYS_REG_PRESSURE,
        OOO_EVT_OUT_OF_ORDER_COMPLETE,
        OOO_EVT_BRANCH_RECOVERY,
        OOO_EVT_EXCEPTION_RECOVERY,
        OOO_EVT_CSR_SERIALIZE
    } ooo_event_e;

    typedef enum int unsigned {
        OPERAND_ZERO,
        OPERAND_ONE,
        OPERAND_SIGNED_MIN,
        OPERAND_SIGNED_MAX,
        OPERAND_ALL_ONES,
        OPERAND_EQUAL,
        OPERAND_RANDOM
    } operand_class_e;

    // One architectural retirement lane. The monitor publishes one item for
    // each valid lane, preserving program order for a two-wide OOO retirement.
    class rv32_retire_item extends uvm_sequence_item;
        rand rv32_backend_e backend;
        rand bit [31:0] pc;
        rand bit [31:0] instruction;
        rand bit rd_we;
        rand bit [4:0] rd;
        rand bit [31:0] rd_data;
        rand bit mem_we;
        rand bit [31:0] mem_addr;
        rand bit [31:0] mem_data;
        rand bit [3:0] mem_strb;
        rand bit trap;
        rand bit [31:0] cause;
        rand bit [31:0] tval;
        longint unsigned cycle;

        `uvm_object_utils_begin(rv32_retire_item)
            `uvm_field_enum(rv32_backend_e, backend, UVM_DEFAULT)
            `uvm_field_int(pc, UVM_HEX)
            `uvm_field_int(instruction, UVM_HEX)
            `uvm_field_int(rd_we, UVM_DEFAULT)
            `uvm_field_int(rd, UVM_DEC)
            `uvm_field_int(rd_data, UVM_HEX)
            `uvm_field_int(mem_we, UVM_DEFAULT)
            `uvm_field_int(mem_addr, UVM_HEX)
            `uvm_field_int(mem_data, UVM_HEX)
            `uvm_field_int(mem_strb, UVM_HEX)
            `uvm_field_int(trap, UVM_DEFAULT)
            `uvm_field_int(cause, UVM_HEX)
            `uvm_field_int(tval, UVM_HEX)
            `uvm_field_int(cycle, UVM_DEC)
        `uvm_object_utils_end

        constraint architectural_register_zero {
            if (rd_we) rd != 0;
        }

        function new(string name = "rv32_retire_item");
            super.new(name);
        endfunction

        function bit [6:0] opcode(); return instruction[6:0]; endfunction
        function bit [4:0] alu_op();
            // R-type and custom-MAC functions are decoded from funct7/funct3;
            // this helper returns the canonical project's alu_op_e encoding.
            bit [2:0] f3;
            bit [6:0] f7;
            f3 = instruction[14:12];
            f7 = instruction[31:25];
            case (instruction[6:0])
                7'b0110011: begin
                    if (f7 == 7'b0000001) return {2'b10, f3};
                    if (f3 == 3'b000 && f7 == 7'b0100000) return 5'b00001;
                    case (f3)
                        3'b000: return 5'b00000;
                        3'b001: return 5'b00101;
                        3'b010: return 5'b01000;
                        3'b011: return 5'b01001;
                        3'b100: return 5'b00100;
                        3'b101: return (f7 == 7'b0100000) ? 5'b00111 : 5'b00110;
                        3'b110: return 5'b00011;
                        3'b111: return 5'b00010;
                        default: return '1;
                    endcase
                end
                7'b0010011: begin
                    case (f3)
                        3'b000: return 5'b00000;
                        3'b001: return 5'b00101;
                        3'b010: return 5'b01000;
                        3'b011: return 5'b01001;
                        3'b100: return 5'b00100;
                        3'b101: return instruction[30] ? 5'b00111 : 5'b00110;
                        3'b110: return 5'b00011;
                        3'b111: return 5'b00010;
                        default: return '1;
                    endcase
                end
                7'b1100011: begin
                    case (f3)
                        3'b000: return 5'd10;
                        3'b001: return 5'd11;
                        3'b100: return 5'd12;
                        3'b101: return 5'd13;
                        3'b110: return 5'd14;
                        3'b111: return 5'd15;
                        default: return '1;
                    endcase
                end
                7'b0001011: return 5'b11000;
                default: return '1;
            endcase
        endfunction
    endclass

    class rv32_ooo_event extends uvm_sequence_item;
        rand ooo_event_e event_kind;
        rand int unsigned occupancy;
        rand int unsigned unit_kind; // 0=int/branch, 1=mul/MAC, 2=div, 3=memory
        rand bit [31:0] pc;
        longint unsigned cycle;
        `uvm_object_utils_begin(rv32_ooo_event)
            `uvm_field_enum(ooo_event_e, event_kind, UVM_DEFAULT)
            `uvm_field_int(occupancy, UVM_DEC)
            `uvm_field_int(unit_kind, UVM_DEC)
            `uvm_field_int(pc, UVM_HEX)
            `uvm_field_int(cycle, UVM_DEC)
        `uvm_object_utils_end
        function new(string name = "rv32_ooo_event"); super.new(name); endfunction
    endclass

    class rv32_store_item extends uvm_sequence_item;
        logic [31:0] address, data;
        logic [3:0] byte_enable;
        longint unsigned cycle;
        `uvm_object_utils_begin(rv32_store_item)
            `uvm_field_int(address, UVM_HEX)
            `uvm_field_int(data, UVM_HEX)
            `uvm_field_int(byte_enable, UVM_HEX)
            `uvm_field_int(cycle, UVM_DEC)
        `uvm_object_utils_end
        function new(string name = "rv32_store_item"); super.new(name); endfunction
    endclass

    class rv32_memory_item extends uvm_sequence_item;
        bit instruction_request, instruction_wait;
        bit data_read, data_write, data_wait;
        longint unsigned cycle;
        `uvm_object_utils_begin(rv32_memory_item)
            `uvm_field_int(instruction_request, UVM_DEFAULT)
            `uvm_field_int(instruction_wait, UVM_DEFAULT)
            `uvm_field_int(data_read, UVM_DEFAULT)
            `uvm_field_int(data_write, UVM_DEFAULT)
            `uvm_field_int(data_wait, UVM_DEFAULT)
            `uvm_field_int(cycle, UVM_DEC)
        `uvm_object_utils_end
        function new(string name = "rv32_memory_item"); super.new(name); endfunction
    endclass

    class rv32_retire_coverage extends uvm_subscriber #(rv32_retire_item);
        `uvm_component_utils(rv32_retire_coverage)
        rv32_retire_item sample_item;
        bit [4:0] sampled_alu;
        bit [6:0] sampled_opcode;
        bit sampled_trap;
        bit sampled_rd_we;
        bit [9:0] opcode_mask_seen;
        bit [24:0] retire_alu_mask_seen;
        bit [1:0] backend_mask_seen;
        bit [19:0] opcode_backend_mask_seen;
        bit [49:0] alu_backend_mask_seen;

        covergroup architectural_cg;
            option.per_instance = 1;
            cp_backend: coverpoint sample_item.backend;
            cp_opcode: coverpoint sampled_opcode {
                bins load = {7'b0000011}; bins store = {7'b0100011};
                bins branch = {7'b1100011}; bins jal = {7'b1101111};
                bins jalr = {7'b1100111}; bins alu_imm = {7'b0010011};
                bins alu_reg = {7'b0110011}; bins custom = {7'b0001011};
                bins upper_imm = {7'b0110111, 7'b0010111};
                bins system = {7'b1110011};
            }
            cp_alu_op: coverpoint sampled_alu iff (
                sampled_opcode inside {7'b0110011, 7'b0010011, 7'b1100011, 7'b0001011}) {
                bins add = {0}; bins sub = {1}; bins and_op = {2}; bins or_op = {3};
                bins xor_op = {4}; bins sll = {5}; bins srl = {6}; bins sra = {7};
                bins slt = {8}; bins sltu = {9}; bins beq = {10}; bins bne = {11};
                bins blt = {12}; bins bge = {13}; bins bltu = {14}; bins bgeu = {15};
                bins mul = {16}; bins mulh = {17}; bins mulhsu = {18}; bins mulhu = {19};
                bins div = {20}; bins divu = {21}; bins rem = {22}; bins remu = {23};
                bins mac = {24};
            }
            cp_trap: coverpoint sampled_trap;
            cp_rd_write: coverpoint sampled_rd_we;
            opcode_x_backend: cross cp_backend, cp_opcode;
            alu_x_backend: cross cp_backend, cp_alu_op;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name, parent);
            architectural_cg = new();
        endfunction

        function void write(rv32_retire_item t);
            sample_item = t;
            sampled_opcode = t.opcode();
            sampled_alu = t.alu_op();
            sampled_trap = t.trap;
            sampled_rd_we = t.rd_we;
            architectural_cg.sample();
            backend_mask_seen[int'(t.backend)] = 1;
            case (sampled_opcode)
                7'b0000011: opcode_mask_seen[0] = 1;
                7'b0100011: opcode_mask_seen[1] = 1;
                7'b1100011: opcode_mask_seen[2] = 1;
                7'b1101111: opcode_mask_seen[3] = 1;
                7'b1100111: opcode_mask_seen[4] = 1;
                7'b0010011: opcode_mask_seen[5] = 1;
                7'b0110011: opcode_mask_seen[6] = 1;
                7'b0001011: opcode_mask_seen[7] = 1;
                7'b0110111, 7'b0010111: opcode_mask_seen[8] = 1;
                7'b1110011: opcode_mask_seen[9] = 1;
            endcase
            if (int'(t.backend) < 2 && sampled_alu < 25 &&
                sampled_opcode inside {7'b0110011, 7'b0010011, 7'b1100011, 7'b0001011}) begin
                retire_alu_mask_seen[sampled_alu] = 1;
                alu_backend_mask_seen[int'(t.backend)*25+sampled_alu] = 1;
            end
            if (int'(t.backend) < 2 && sampled_opcode inside {
                7'b0000011,7'b0100011,7'b1100011,7'b1101111,7'b1100111,
                7'b0010011,7'b0110011,7'b0001011,7'b0110111,7'b0010111,7'b1110011}) begin
                int opcode_index;
                case (sampled_opcode)
                    7'b0000011: opcode_index=0;
                    7'b0100011: opcode_index=1;
                    7'b1100011: opcode_index=2;
                    7'b1101111: opcode_index=3;
                    7'b1100111: opcode_index=4;
                    7'b0010011: opcode_index=5;
                    7'b0110011: opcode_index=6;
                    7'b0001011: opcode_index=7;
                    7'b0110111, 7'b0010111: opcode_index=8;
                    default: opcode_index=9;
                endcase
                opcode_backend_mask_seen[int'(t.backend)*10+opcode_index] = 1;
            end
        endfunction
    endclass

    class rv32_ooo_coverage extends uvm_subscriber #(rv32_ooo_event);
        `uvm_component_utils(rv32_ooo_coverage)
        rv32_ooo_event sample_item;
        int unsigned sampled_occupancy;
        int unsigned sampled_unit;
        ooo_event_e sampled_event;
        bit [13:0] event_mask_seen;
        bit [3:0] unit_mask_seen;
        bit [4:0] occupancy_mask_seen;
        bit [7:0] issue_unit_mask_seen;

        covergroup ooo_cg;
            option.per_instance = 1;
            cp_event: coverpoint sampled_event {
                bins dispatch_one = {OOO_EVT_DISPATCH_1}; bins dispatch_two = {OOO_EVT_DISPATCH_2};
                bins issue_one = {OOO_EVT_ISSUE_1}; bins issue_two = {OOO_EVT_ISSUE_2};
                bins retire_one = {OOO_EVT_RETIRE_1}; bins retire_two = {OOO_EVT_RETIRE_2};
                bins rob_near_full = {OOO_EVT_ROB_NEAR_FULL}; bins rob_full = {OOO_EVT_ROB_FULL};
                bins iq_pressure = {OOO_EVT_IQ_BACKPRESSURE};
                bins phys_pressure = {OOO_EVT_PHYS_REG_PRESSURE};
                bins out_of_order_completion = {OOO_EVT_OUT_OF_ORDER_COMPLETE};
                bins branch_recovery = {OOO_EVT_BRANCH_RECOVERY};
                bins exception_recovery = {OOO_EVT_EXCEPTION_RECOVERY};
                bins csr_serialize = {OOO_EVT_CSR_SERIALIZE};
            }
            cp_occupancy: coverpoint sampled_occupancy {
                bins empty = {0}; bins low = {[1:24]}; bins mid_occupancy = {[25:74]};
                bins high = {[75:99]}; bins full = {100};
            }
            cp_unit: coverpoint sampled_unit { bins int_unit = {0}; bins multiply_mac = {1}; bins divide = {2}; bins memory = {3}; }
            cp_issue_event: coverpoint sampled_event iff (
                sampled_event inside {OOO_EVT_ISSUE_1, OOO_EVT_ISSUE_2}) {
                bins first_lane = {OOO_EVT_ISSUE_1}; bins second_lane = {OOO_EVT_ISSUE_2};
            }
            issue_lane_x_unit: cross cp_issue_event, cp_unit;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name, parent);
            ooo_cg = new();
        endfunction

        function void write(rv32_ooo_event t);
            sample_item = t;
            sampled_event = t.event_kind;
            sampled_occupancy = t.occupancy;
            sampled_unit = t.unit_kind;
            ooo_cg.sample();
            event_mask_seen[int'(t.event_kind)] = 1;
            if (t.unit_kind < 4) unit_mask_seen[t.unit_kind] = 1;
            if (t.occupancy == 0) occupancy_mask_seen[0] = 1;
            else if (t.occupancy <= 24) occupancy_mask_seen[1] = 1;
            else if (t.occupancy <= 74) occupancy_mask_seen[2] = 1;
            else if (t.occupancy < 100) occupancy_mask_seen[3] = 1;
            else occupancy_mask_seen[4] = 1;
            if (t.event_kind inside {OOO_EVT_ISSUE_1, OOO_EVT_ISSUE_2} && t.unit_kind < 4)
                issue_unit_mask_seen[(int'(t.event_kind)-int'(OOO_EVT_ISSUE_1))*4+t.unit_kind] = 1;
        endfunction
    endclass

    // Reusable constrained-random ALU request item. Instruction legality is
    // retained for all 25 canonical operations; operands emphasize boundaries.
    class rv32_alu_item extends uvm_sequence_item;
        rand bit [4:0] alu_op;
        rand bit [31:0] lhs, rhs, old_rd, immediate, pc;
        rand bit use_immediate, use_pc;
        rand operand_class_e lhs_class, rhs_class;
        bit [31:0] result;

        `uvm_object_utils_begin(rv32_alu_item)
            `uvm_field_int(alu_op, UVM_DEC)
            `uvm_field_int(lhs, UVM_HEX)
            `uvm_field_int(rhs, UVM_HEX)
            `uvm_field_int(old_rd, UVM_HEX)
            `uvm_field_int(immediate, UVM_HEX)
            `uvm_field_int(pc, UVM_HEX)
            `uvm_field_int(result, UVM_HEX)
            `uvm_field_int(use_immediate, UVM_DEFAULT)
            `uvm_field_int(use_pc, UVM_DEFAULT)
            `uvm_field_enum(operand_class_e, lhs_class, UVM_DEFAULT)
            `uvm_field_enum(operand_class_e, rhs_class, UVM_DEFAULT)
        `uvm_object_utils_end

        constraint legal_operation { alu_op inside {[0:24]}; }
        constraint source_selection { !(use_immediate && use_pc); }
        constraint operand_mapping {
            if (lhs_class == OPERAND_ZERO) lhs == 0;
            if (lhs_class == OPERAND_ONE) lhs == 1;
            if (lhs_class == OPERAND_SIGNED_MIN) lhs == 32'h8000_0000;
            if (lhs_class == OPERAND_SIGNED_MAX) lhs == 32'h7fff_ffff;
            if (lhs_class == OPERAND_ALL_ONES) lhs == '1;
            if (rhs_class == OPERAND_ZERO) rhs == 0;
            if (rhs_class == OPERAND_ONE) rhs == 1;
            if (rhs_class == OPERAND_SIGNED_MIN) rhs == 32'h8000_0000;
            if (rhs_class == OPERAND_SIGNED_MAX) rhs == 32'h7fff_ffff;
            if (rhs_class == OPERAND_ALL_ONES) rhs == '1;
            if (lhs_class == OPERAND_EQUAL) rhs == lhs;
            if (rhs_class == OPERAND_EQUAL) rhs == lhs;
        }
        function new(string name = "rv32_alu_item"); super.new(name); endfunction
    endclass

    class rv32_alu_random_sequence extends uvm_sequence #(rv32_alu_item);
        `uvm_object_utils(rv32_alu_random_sequence)
        rand int unsigned request_count;
        constraint bounded_request_count { request_count inside {[25:5000]}; }

        function new(string name = "rv32_alu_random_sequence"); super.new(name); endfunction

        task body();
            rv32_alu_item req;
            req = rv32_alu_item::type_id::create("req");
            repeat (request_count) begin
                start_item(req);
                if (!req.randomize())
                    `uvm_fatal("RANDFAIL", "Could not randomize a legal ALU request")
                finish_item(req);
            end
        endtask
    endclass

    class rv32_alu_sweep_sequence extends uvm_sequence #(rv32_alu_item);
        `uvm_object_utils(rv32_alu_sweep_sequence)
        function new(string name = "rv32_alu_sweep_sequence"); super.new(name); endfunction

        task body();
            rv32_alu_item req;
            int unsigned requested_op, lhs_kind, rhs_kind, source_kind;
            req = rv32_alu_item::type_id::create("req");
            req.alu_op.rand_mode(0);
            req.lhs_class.rand_mode(0);
            req.rhs_class.rand_mode(0);
            req.use_immediate.rand_mode(0);
            req.use_pc.rand_mode(0);
            for (requested_op = 0; requested_op < 25; requested_op++) begin
                for (lhs_kind = 0; lhs_kind < 7; lhs_kind++) begin
                    for (rhs_kind = 0; rhs_kind < 7; rhs_kind++) begin
                        for (source_kind = 0; source_kind < 3; source_kind++) begin
                            start_item(req);
                            req.alu_op = 5'(requested_op);
                            req.lhs_class = operand_class_e'(lhs_kind);
                            req.rhs_class = operand_class_e'(rhs_kind);
                            req.use_immediate = (source_kind == 1);
                            req.use_pc = (source_kind == 2);
                            if (!req.randomize())
                                `uvm_fatal("RANDFAIL", $sformatf(
                                    "Could not randomize ALU op=%0d lhs_class=%0d rhs_class=%0d source=%0d",
                                    requested_op, lhs_kind, rhs_kind, source_kind))
                            finish_item(req);
                        end
                    end
                end
            end
        endtask
    endclass

    class rv32_alu_sequencer extends uvm_sequencer #(rv32_alu_item);
        `uvm_component_utils(rv32_alu_sequencer)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
    endclass

    class rv32_alu_driver extends uvm_driver #(rv32_alu_item);
        `uvm_component_utils(rv32_alu_driver)
        virtual rv32_alu_if vif;
        uvm_analysis_port #(rv32_alu_item) observed_ap;
        bit [7:0] next_tag;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            observed_ap = new("observed_ap", this);
            next_tag = 0;
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual rv32_alu_if)::get(this, "", "alu_vif", vif))
                `uvm_fatal("NOALUVIF", "rv32_alu_driver requires virtual interface 'alu_vif'")
        endfunction

        function automatic bit [31:0] reference_result(rv32_alu_item t);
            bit [31:0] a, b, value;
            bit signed [63:0] signed_product;
            bit signed [63:0] signed_unsigned_product;
            bit [63:0] unsigned_product;
            a = t.use_pc ? t.pc : t.lhs;
            b = t.use_immediate ? t.immediate : t.rhs;
            value = 0;
            case (t.alu_op)
                0: value = a+b;
                1: value = a-b;
                2: value = a&b;
                3: value = a|b;
                4: value = a^b;
                5: value = a << b[4:0];
                6: value = a >> b[4:0];
                7: value = $signed(a) >>> b[4:0];
                8: value = $signed(a) < $signed(b);
                9: value = a < b;
                10: value = a == b;
                11: value = a != b;
                12: value = $signed(a) < $signed(b);
                13: value = $signed(a) >= $signed(b);
                14: value = a < b;
                15: value = a >= b;
                16: begin
                    unsigned_product = {32'b0,a} * {32'b0,b};
                    value = unsigned_product[31:0];
                end
                17: begin
                    signed_product = $signed({{32{a[31]}},a}) * $signed({{32{b[31]}},b});
                    value = signed_product[63:32];
                end
                18: begin
                    signed_unsigned_product = $signed({{32{a[31]}},a}) * $signed({32'b0,b});
                    value = signed_unsigned_product[63:32];
                end
                19: begin
                    unsigned_product = {32'b0,a} * {32'b0,b};
                    value = unsigned_product[63:32];
                end
                20: begin
                    if (b == 0) value = '1;
                    else if (a == 32'h8000_0000 && b == '1) value = a;
                    else value = $signed(a) / $signed(b);
                end
                21: value = b == 0 ? '1 : a / b;
                22: begin
                    if (b == 0) value = a;
                    else if (a == 32'h8000_0000 && b == '1) value = 0;
                    else value = $signed(a) % $signed(b);
                end
                23: value = b == 0 ? a : a % b;
                24: begin
                    unsigned_product = {32'b0,a} * {32'b0,b};
                    value = unsigned_product[31:0] + t.old_rd;
                end
                default: value = 0;
            endcase
            return value;
        endfunction

        task drive_one(rv32_alu_item t);
            bit [31:0] expected;
            bit [7:0] tag;
            expected = reference_result(t);
            @(vif.driver_cb);
            vif.driver_cb.lhs <= t.lhs;
            vif.driver_cb.rhs <= t.rhs;
            vif.driver_cb.old_rd <= t.old_rd;
            vif.driver_cb.pc <= t.pc;
            vif.driver_cb.immediate <= t.immediate;
            vif.driver_cb.alu_op <= t.alu_op;
            vif.driver_cb.use_immediate <= t.use_immediate;
            vif.driver_cb.use_pc <= t.use_pc;
            if (t.alu_op >= 20 && t.alu_op <= 23) begin
                tag = next_tag;
                next_tag++;
                vif.driver_cb.div_lhs <= t.use_pc ? t.pc : t.lhs;
                vif.driver_cb.div_rhs <= t.use_immediate ? t.immediate : t.rhs;
                vif.driver_cb.div_signed <= (t.alu_op == 20 || t.alu_op == 22);
                vif.driver_cb.div_remainder <= (t.alu_op == 22 || t.alu_op == 23);
                vif.driver_cb.div_req_tag <= tag;
                vif.driver_cb.div_req_valid <= 1;
                do @(posedge vif.clk); while (!vif.div_req_ready);
                @(vif.driver_cb);
                vif.driver_cb.div_req_valid <= 0;
                // Hold the response until the driver has sampled it.
                do @(vif.driver_cb); while (!vif.driver_cb.div_resp_valid);
                if (vif.driver_cb.div_resp_tag !== tag)
                    `uvm_fatal("DIV_TAG", $sformatf("got tag %0d expected %0d", vif.driver_cb.div_resp_tag, tag))
                t.result = vif.driver_cb.div_result;
                if (t.result !== expected)
                    `uvm_fatal("DIV_MISMATCH", $sformatf(
                        "op=%0d lhs=%08x rhs=%08x expected=%08x got=%08x",
                        t.alu_op, t.lhs, t.rhs, expected, t.result))
                vif.driver_cb.div_resp_ready <= 1;
                @(vif.driver_cb);
                vif.driver_cb.div_resp_ready <= 0;
            end else begin
                #1;
                if (vif.result !== expected)
                    `uvm_fatal("ALU_MISMATCH", $sformatf(
                        "op=%0d lhs=%08x rhs=%08x expected=%08x got=%08x",
                        t.alu_op, t.lhs, t.rhs, expected, vif.result))
                if (vif.address_result !== expected)
                    `uvm_fatal("ALU_ADDR_MISMATCH", $sformatf(
                        "op=%0d expected address view=%08x got=%08x",
                        t.alu_op, expected, vif.address_result))
                t.result = vif.result;
            end
            observed_ap.write(t);
        endtask

        task run_phase(uvm_phase phase);
            rv32_alu_item req;
            @(vif.driver_cb);
            vif.driver_cb.div_resp_ready <= 0;
            vif.driver_cb.div_req_valid <= 0;
            wait (vif.rst_n === 1'b1);
            forever begin
                seq_item_port.get_next_item(req);
                drive_one(req);
                seq_item_port.item_done();
            end
        endtask
    endclass

    class rv32_alu_agent extends uvm_agent;
        `uvm_component_utils(rv32_alu_agent)
        rv32_alu_sequencer sequencer;
        rv32_alu_driver driver;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (is_active == UVM_ACTIVE) begin
                sequencer = rv32_alu_sequencer::type_id::create("sequencer", this);
                driver = rv32_alu_driver::type_id::create("driver", this);
            end
        endfunction
        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            if (is_active == UVM_ACTIVE) driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass

    class rv32_alu_coverage extends uvm_subscriber #(rv32_alu_item);
        `uvm_component_utils(rv32_alu_coverage)
        rv32_alu_item sample_item;
        bit [4:0] sampled_op;
        operand_class_e sampled_lhs_class, sampled_rhs_class;
        bit sampled_use_imm, sampled_use_pc;
        bit [24:0] operation_mask_seen;
        bit [174:0] operation_lhs_mask_seen, operation_rhs_mask_seen;
        bit [74:0] operation_source_mask_seen;

        covergroup alu_cg;
            option.per_instance = 1;
            cp_operation: coverpoint sampled_op {
                bins arithmetic = {0,1}; bins logical = {2,3,4};
                bins shift = {5,6,7}; bins compare = {8,9};
                bins branch = {10,11,12,13,14,15};
                bins multiply = {16,17,18,19}; bins divide_remainder = {20,21,22,23};
                bins mac = {24};
            }
            cp_exact_operation: coverpoint sampled_op { bins operation[] = {[0:24]}; }
            cp_lhs_class: coverpoint sampled_lhs_class {
                bins zero = {OPERAND_ZERO};
                bins one = {OPERAND_ONE};
                bins signed_min = {OPERAND_SIGNED_MIN};
                bins signed_max = {OPERAND_SIGNED_MAX};
                bins all_ones = {OPERAND_ALL_ONES};
                bins equal = {OPERAND_EQUAL};
                bins random = {OPERAND_RANDOM};
            }
            cp_rhs_class: coverpoint sampled_rhs_class {
                bins zero = {OPERAND_ZERO};
                bins one = {OPERAND_ONE};
                bins signed_min = {OPERAND_SIGNED_MIN};
                bins signed_max = {OPERAND_SIGNED_MAX};
                bins all_ones = {OPERAND_ALL_ONES};
                bins equal = {OPERAND_EQUAL};
                bins random = {OPERAND_RANDOM};
            }
            cp_source: coverpoint {sampled_use_pc, sampled_use_imm} {
                bins registers = {0};
                bins immediate = {1};
                bins pc = {2};
                // AUIPC selects both PC and immediate in the core.
                ignore_bins pc_immediate = {3};
            }
            operation_x_lhs: cross cp_exact_operation, cp_lhs_class;
            operation_x_rhs: cross cp_exact_operation, cp_rhs_class;
            operation_x_source: cross cp_exact_operation, cp_source;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name, parent);
            alu_cg = new();
        endfunction

        function void write(rv32_alu_item t);
            sample_item = t;
            sampled_op = t.alu_op;
            sampled_lhs_class = t.lhs_class;
            sampled_rhs_class = t.rhs_class;
            sampled_use_imm = t.use_immediate;
            sampled_use_pc = t.use_pc;
            alu_cg.sample();
            if (t.alu_op < 25) begin
                operation_mask_seen[t.alu_op] = 1;
                operation_lhs_mask_seen[int'(t.alu_op)*7+int'(t.lhs_class)] = 1;
                operation_rhs_mask_seen[int'(t.alu_op)*7+int'(t.rhs_class)] = 1;
                if (!(t.use_immediate && t.use_pc))
                    operation_source_mask_seen[int'(t.alu_op)*3+
                        (t.use_immediate ? 1 : t.use_pc ? 2 : 0)] = 1;
            end
        endfunction
    endclass

    class rv32_memory_coverage extends uvm_subscriber #(rv32_memory_item);
        `uvm_component_utils(rv32_memory_coverage)
        bit sampled_i_request, sampled_i_wait;
        bit [1:0] sampled_d_kind;
        bit sampled_d_wait;

        covergroup memory_cg;
            option.per_instance = 1;
            cp_i_request: coverpoint sampled_i_request;
            cp_i_wait: coverpoint sampled_i_wait iff (sampled_i_request) {
                bins accepted = {0}; bins stalled = {1};
            }
            cp_d_kind: coverpoint sampled_d_kind {
                bins idle = {0}; bins read = {1}; bins write = {2};
                illegal_bins simultaneous = {3};
            }
            cp_d_wait: coverpoint sampled_d_wait iff (sampled_d_kind inside {1,2}) {
                bins accepted = {0}; bins stalled = {1};
            }
            d_kind_x_wait: cross cp_d_kind, cp_d_wait {
                ignore_bins idle = binsof(cp_d_kind.idle);
            }
        endgroup

        function new(string name, uvm_component parent);
            super.new(name, parent);
            memory_cg = new();
        endfunction

        function void write(rv32_memory_item t);
            sampled_i_request = t.instruction_request;
            sampled_i_wait = t.instruction_wait;
            sampled_d_kind = {t.data_write, t.data_read};
            sampled_d_wait = t.data_wait;
            memory_cg.sample();
        endfunction
    endclass

    class rv32_core_monitor extends uvm_component;
        `uvm_component_utils(rv32_core_monitor)
        virtual rv32_observation_if vif;
        rv32_backend_e backend;
        uvm_analysis_port #(rv32_retire_item) retire_ap;
        uvm_analysis_port #(rv32_ooo_event) ooo_ap;
        uvm_analysis_port #(rv32_alu_item) alu_ap;
        uvm_analysis_port #(rv32_store_item) store_ap;
        uvm_analysis_port #(rv32_memory_item) memory_ap;
        longint unsigned cycle_count;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            retire_ap = new("retire_ap", this);
            ooo_ap = new("ooo_ap", this);
            alu_ap = new("alu_ap", this);
            store_ap = new("store_ap", this);
            memory_ap = new("memory_ap", this);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual rv32_observation_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "rv32_core_monitor requires virtual interface 'vif'")
            if (!uvm_config_db#(rv32_backend_e)::get(this, "", "backend", backend))
                `uvm_fatal("NOBACKEND", "rv32_core_monitor requires backend configuration")
        endfunction

        task run_phase(uvm_phase phase);
            rv32_retire_item r;
            rv32_ooo_event e;
            rv32_alu_item a;
            cycle_count = 0;
            forever begin
                @(vif.monitor_cb);
                if (!vif.monitor_cb.rst_n) begin
                    cycle_count = 0;
                    continue;
                end
                cycle_count++;
                begin
                    rv32_memory_item m;
                    m = rv32_memory_item::type_id::create("memory_cycle", this);
                    m.instruction_request = vif.monitor_cb.i_read;
                    m.instruction_wait = vif.monitor_cb.i_waitrequest;
                    m.data_read = vif.monitor_cb.d_read;
                    m.data_write = vif.monitor_cb.d_write;
                    m.data_wait = vif.monitor_cb.d_waitrequest;
                    m.cycle = cycle_count;
                    memory_ap.write(m);
                end
                if (vif.monitor_cb.d_write && !vif.monitor_cb.d_waitrequest) begin
                    rv32_store_item s;
                    s = rv32_store_item::type_id::create("bus_store", this);
                    s.address = vif.monitor_cb.d_addr;
                    s.data = vif.monitor_cb.d_wdata;
                    s.byte_enable = vif.monitor_cb.d_wstrb;
                    s.cycle = cycle_count;
                    store_ap.write(s);
                end
                if (vif.monitor_cb.retire_valid) begin
                    r = rv32_retire_item::type_id::create("retire_lane0", this);
                    r.backend = backend;
                    r.pc = vif.monitor_cb.retire_pc;
                    r.instruction = vif.monitor_cb.retire_instr;
                    r.rd_we = vif.monitor_cb.retire_rd_we;
                    r.rd = vif.monitor_cb.retire_rd;
                    r.rd_data = vif.monitor_cb.retire_rd_data;
                    r.mem_we = vif.monitor_cb.retire_mem_we;
                    r.mem_addr = vif.monitor_cb.retire_mem_addr;
                    r.mem_data = vif.monitor_cb.retire_mem_data;
                    r.mem_strb = vif.monitor_cb.retire_mem_strb;
                    r.trap = vif.monitor_cb.retire_trap;
                    r.cause = vif.monitor_cb.retire_cause;
                    r.tval = vif.monitor_cb.retire_tval;
                    r.cycle = cycle_count;
                    retire_ap.write(r);
                end
                if (backend == BACKEND_OOO && vif.monitor_cb.retire_valid2) begin
                    r = rv32_retire_item::type_id::create("retire_lane1", this);
                    r.backend = backend;
                    r.pc = vif.monitor_cb.retire_pc2;
                    r.instruction = vif.monitor_cb.retire_instr2;
                    r.rd_we = vif.monitor_cb.retire_rd_we2;
                    r.rd = vif.monitor_cb.retire_rd2;
                    r.rd_data = vif.monitor_cb.retire_rd_data2;
                    r.mem_we = vif.monitor_cb.retire_mem_we2;
                    r.mem_addr = vif.monitor_cb.retire_mem_addr2;
                    r.mem_data = vif.monitor_cb.retire_mem_data2;
                    r.mem_strb = vif.monitor_cb.retire_mem_strb2;
                    r.trap = vif.monitor_cb.retire_trap2;
                    r.cause = vif.monitor_cb.retire_cause2;
                    r.tval = vif.monitor_cb.retire_tval2;
                    r.cycle = cycle_count;
                    retire_ap.write(r);
                end
                if (backend == BACKEND_OOO) begin
                    for (int event_index=0; event_index<14; event_index++) begin
                        if (vif.monitor_cb.ooo_event_mask[event_index]) begin
                            e = rv32_ooo_event::type_id::create("ooo_event", this);
                            e.event_kind = ooo_event_e'(event_index);
                            e.occupancy = vif.monitor_cb.ooo_occupancy_pct;
                            e.unit_kind = vif.monitor_cb.ooo_unit_kind;
                            e.pc = vif.monitor_cb.ooo_event_pc;
                            e.cycle = cycle_count;
                            ooo_ap.write(e);
                        end
                    end
                end
                if (vif.monitor_cb.alu_sample_valid) begin
                    a = rv32_alu_item::type_id::create("alu_sample", this);
                    a.alu_op = vif.monitor_cb.alu_op;
                    a.lhs = vif.monitor_cb.alu_lhs;
                    a.rhs = vif.monitor_cb.alu_rhs;
                    a.old_rd = vif.monitor_cb.alu_old_rd;
                    a.immediate = vif.monitor_cb.alu_imm;
                    a.pc = vif.monitor_cb.alu_pc;
                    a.result = vif.monitor_cb.alu_result;
                    a.use_immediate = vif.monitor_cb.alu_use_immediate;
                    a.use_pc = vif.monitor_cb.alu_use_pc;
                    a.lhs_class = operand_class_e'(vif.monitor_cb.alu_lhs_class);
                    a.rhs_class = operand_class_e'(vif.monitor_cb.alu_rhs_class);
                    alu_ap.write(a);
                end
            end
        endtask
    endclass

    class rv32_retire_scoreboard extends uvm_component;
        `uvm_component_utils(rv32_retire_scoreboard)
        uvm_analysis_imp_retire #(rv32_retire_item, rv32_retire_scoreboard) retire_imp;
        uvm_analysis_imp_store #(rv32_store_item, rv32_retire_scoreboard) store_imp;
        bit [223:0] expected_trace[$];
        bit [95:0] expected_stores[$];
        int unsigned retired_count, retired_store_count, bus_store_count;
        bit complete;
        uvm_event completed;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            retire_imp = new("retire_imp", this);
            store_imp = new("store_imp", this);
            completed = new("completed");
        endfunction

        bit [31:0] stop_pc;

        function void build_phase(uvm_phase phase);
            int fd;
            string trace_path, store_path, line;
            bit [223:0] trace_word;
            bit [95:0] store_word;
            super.build_phase(phase);
            retired_count = 0;
            retired_store_count = 0;
            bus_store_count = 0;
            complete = 0;
            if (!$value$plusargs("stop_pc=%h", stop_pc))
                `uvm_fatal("NOSTOP", "Provide +stop_pc=<hexadecimal stop PC>")
            if (!$value$plusargs("trace=%s", trace_path))
                `uvm_fatal("NOTRACE", "Provide +trace=<reference-trace.hex>")
            fd = $fopen(trace_path, "r");
            if (!fd) `uvm_fatal("TRACEOPEN", $sformatf("Cannot open %s", trace_path))
            while ($fgets(line, fd) != 0) begin
                if ($sscanf(line, "%h", trace_word) != 1)
                    `uvm_fatal("TRACEFORMAT", $sformatf("Invalid trace row in %s", trace_path))
                expected_trace.push_back(trace_word);
            end
            $fclose(fd);
            if (expected_trace.size() == 0)
                `uvm_fatal("EMPTYTRACE", "Reference trace contains no retirements")
            if ($value$plusargs("stores=%s", store_path)) begin
                fd = $fopen(store_path, "r");
                if (!fd) `uvm_fatal("STOREOPEN", $sformatf("Cannot open %s", store_path))
                while ($fgets(line, fd) != 0) begin
                    if ($sscanf(line, "%h", store_word) != 1)
                        `uvm_fatal("STOREFORMAT", $sformatf("Invalid store row in %s", store_path))
                    expected_stores.push_back(store_word);
                end
                $fclose(fd);
                // Python emits one zero line for a program with no stores.
                if (expected_stores.size() == 1 && expected_stores[0] == '0)
                    expected_stores.delete(0);
            end
        endfunction

        function void write_retire(rv32_retire_item t);
            bit [31:0] destination;
            bit [31:0] destination_value;
            bit [223:0] actual;
            bit [95:0] actual_store;
            destination = t.rd_we ? {27'b0,t.rd} : 32'd32;
            destination_value = t.rd_we ? t.rd_data : 32'b0;
            actual = {t.pc, destination, destination_value, t.instruction,
                      31'b0, t.trap, t.trap ? t.cause : 32'b0,
                      t.trap ? t.tval : 32'b0};
            if (complete) return;
            if (retired_count == expected_trace.size()) begin
                if (t.pc != stop_pc)
                    `uvm_fatal("STOP_PC", $sformatf("Expected stop PC %08x, got %08x", stop_pc, t.pc))
                if (retired_store_count != expected_stores.size() || bus_store_count != expected_stores.size())
                    `uvm_fatal("MISSING_STORE", $sformatf(
                        "retired stores %0d, bus stores %0d, expected %0d",
                        retired_store_count, bus_store_count, expected_stores.size()))
                complete = 1;
                completed.trigger();
                return;
            end
            if (actual !== expected_trace[retired_count])
                `uvm_fatal("RETIRE_MISMATCH", $sformatf(
                    "retire %0d pc=%08x instr=%08x got=%056h expected=%056h",
                    retired_count, t.pc, t.instruction, actual, expected_trace[retired_count]))
            if (t.trap && (t.rd_we || t.mem_we))
                `uvm_fatal("TRAP_SIDE_EFFECT", "A trapped retirement has architectural effects")
            retired_count++;
            if (t.mem_we) begin
                if (retired_store_count >= expected_stores.size())
                    `uvm_fatal("EXTRA_STORE", $sformatf("Unexpected store at %08x", t.mem_addr))
                actual_store = {t.mem_addr, t.mem_data, 28'b0, t.mem_strb};
                if (actual_store !== expected_stores[retired_store_count])
                    `uvm_fatal("STORE_MISMATCH", $sformatf(
                        "store %0d got=%024h expected=%024h", retired_store_count,
                        actual_store, expected_stores[retired_store_count]))
                retired_store_count++;
            end
        endfunction

        function void write_store(rv32_store_item t);
            bit [95:0] actual_store;
            actual_store = {t.address, t.data, 28'b0, t.byte_enable};
            if (bus_store_count >= expected_stores.size())
                `uvm_fatal("UNEXPECTED_BUS_STORE", $sformatf("bus store at %08x", t.address))
            if (actual_store !== expected_stores[bus_store_count])
                `uvm_fatal("BUS_STORE_MISMATCH", $sformatf(
                    "bus store %0d got=%024h expected=%024h", bus_store_count,
                    actual_store, expected_stores[bus_store_count]))
            bus_store_count++;
        endfunction
    endclass

    class rv32_retirement_agent extends uvm_agent;
        `uvm_component_utils(rv32_retirement_agent)
        rv32_core_monitor monitor;
        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            monitor = rv32_core_monitor::type_id::create("monitor", this);
        endfunction
    endclass

    class rv32_uvm_env extends uvm_env;
        `uvm_component_utils(rv32_uvm_env)
        rv32_retirement_agent agent;
        rv32_retire_coverage retire_cov;
        rv32_ooo_coverage ooo_cov;
        rv32_alu_coverage alu_cov;
        rv32_alu_coverage core_alu_cov;
        rv32_memory_coverage memory_cov;
        rv32_retire_scoreboard scoreboard;
        rv32_alu_agent alu_agent;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            agent = rv32_retirement_agent::type_id::create("agent", this);
            alu_agent = rv32_alu_agent::type_id::create("alu_agent", this);
            alu_agent.is_active = UVM_ACTIVE;
            retire_cov = rv32_retire_coverage::type_id::create("retire_cov", this);
            ooo_cov = rv32_ooo_coverage::type_id::create("ooo_cov", this);
            alu_cov = rv32_alu_coverage::type_id::create("alu_cov", this);
            core_alu_cov = rv32_alu_coverage::type_id::create("core_alu_cov", this);
            memory_cov = rv32_memory_coverage::type_id::create("memory_cov", this);
            scoreboard = rv32_retire_scoreboard::type_id::create("scoreboard", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            agent.monitor.retire_ap.connect(retire_cov.analysis_export);
            agent.monitor.ooo_ap.connect(ooo_cov.analysis_export);
            agent.monitor.alu_ap.connect(core_alu_cov.analysis_export);
            agent.monitor.retire_ap.connect(scoreboard.retire_imp);
            agent.monitor.store_ap.connect(scoreboard.store_imp);
            agent.monitor.memory_ap.connect(memory_cov.analysis_export);
            alu_agent.driver.observed_ap.connect(alu_cov.analysis_export);
        endfunction
    endclass

    class rv32_core_test extends uvm_test;
        `uvm_component_utils(rv32_core_test)
        rv32_uvm_env env;
        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            env = rv32_uvm_env::type_id::create("env", this);
        endfunction
        task run_phase(uvm_phase phase);
            rv32_alu_sweep_sequence sweep;
            rv32_alu_random_sequence random_seq;
            phase.raise_objection(this, "waiting for reference retire trace");
            sweep = rv32_alu_sweep_sequence::type_id::create("sweep");
            random_seq = rv32_alu_random_sequence::type_id::create("random_seq");
            random_seq.request_count = 250;
            fork
                begin
                    if (!$test$plusargs("skip_alu_sweep"))
                        sweep.start(env.alu_agent.sequencer);
                    random_seq.start(env.alu_agent.sequencer);
                end
                begin
                    wait (env.scoreboard.complete);
                end
            join
            phase.drop_objection(this, "all expected instructions retired");
            `uvm_info("PASS", "RV32 UVM core and ALU checks completed", UVM_NONE)
        endtask
        function void report_phase(uvm_phase phase);
            int fd;
            string report_path;
            super.report_phase(phase);
            `uvm_info("COVERAGE", $sformatf(
                "retire=%0.2f%% standalone ALU=%0.2f%% core ALU=%0.2f%% OOO=%0.2f%%",
                env.retire_cov.architectural_cg.get_inst_coverage(),
                env.alu_cov.alu_cg.get_inst_coverage(),
                env.core_alu_cov.alu_cg.get_inst_coverage(),
                env.ooo_cov.ooo_cg.get_inst_coverage()), UVM_LOW)
            if ($value$plusargs("functional_report=%s", report_path)) begin
                fd = $fopen(report_path, "w");
                if (!fd) `uvm_fatal("COVREPORT", $sformatf("Cannot open %s", report_path))
                $fwrite(fd, "alu_ops=%0h\n", env.alu_cov.operation_mask_seen);
                $fwrite(fd, "alu_lhs_cross=%0h\n", env.alu_cov.operation_lhs_mask_seen);
                $fwrite(fd, "alu_rhs_cross=%0h\n", env.alu_cov.operation_rhs_mask_seen);
                $fwrite(fd, "alu_source_cross=%0h\n", env.alu_cov.operation_source_mask_seen);
                $fwrite(fd, "retire_opcodes=%0h\n", env.retire_cov.opcode_mask_seen);
                $fwrite(fd, "retire_alu_ops=%0h\n", env.retire_cov.retire_alu_mask_seen);
                $fwrite(fd, "retire_backends=%0h\n", env.retire_cov.backend_mask_seen);
                $fwrite(fd, "retire_opcode_backend=%0h\n", env.retire_cov.opcode_backend_mask_seen);
                $fwrite(fd, "retire_alu_backend=%0h\n", env.retire_cov.alu_backend_mask_seen);
                $fwrite(fd, "ooo_events=%0h\n", env.ooo_cov.event_mask_seen);
                $fwrite(fd, "ooo_units=%0h\n", env.ooo_cov.unit_mask_seen);
                $fwrite(fd, "ooo_occupancy=%0h\n", env.ooo_cov.occupancy_mask_seen);
                $fwrite(fd, "ooo_issue_unit=%0h\n", env.ooo_cov.issue_unit_mask_seen);
                $fclose(fd);
            end
        endfunction
        function void check_phase(uvm_phase phase);
            super.check_phase(phase);
            if (!$test$plusargs("skip_alu_sweep") &&
                (env.alu_cov.operation_mask_seen != '1 ||
                env.alu_cov.operation_lhs_mask_seen != '1 ||
                env.alu_cov.operation_rhs_mask_seen != '1 ||
                env.alu_cov.operation_source_mask_seen != '1))
                `uvm_fatal("ALU_COVERAGE", "One or more planned ALU coverage bins were missed")
        endfunction
    endclass

endpackage : rv32_uvm_pkg

`endif
