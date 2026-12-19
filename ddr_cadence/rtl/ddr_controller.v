`timescale 1ns/1ps

// DDR4 memory controller, AXI4 slave, FCFS / FR-FCFS scheduling
// device: MT40A512M16-083 (DDR4-2400, 17-17-17), controller clock = tCK

`define DDR_CMD_W      4
`define DDR_CMD_NOP    4'd0
`define DDR_CMD_ACT    4'd1
`define DDR_CMD_RD     4'd2
`define DDR_CMD_WR     4'd3
`define DDR_CMD_PRE    4'd4
`define DDR_CMD_REF    4'd5
`define DDR_CMD_MRS    4'd6
`define DDR_CMD_ZQCL   4'd7
`define DDR_CMD_PREA   4'd8

`define AXI_RESP_OKAY   2'b00
`define AXI_RESP_SLVERR 2'b10

`define AXI_BURST_INCR  2'b01

`define SCHED_FCFS      1'b0

`define DDR4_BYTE_BITS     3
`define DDR4_COL_BITS      10
`define DDR4_BA_BITS       2
`define DDR4_BG_BITS       1
`define DDR4_ROW_BITS      16
`define DDR4_DATA_W        64
`define DDR4_STRB_W        8

`define DDR4_MEM_BYTES     32'h0010_0000

// timings in tCK (0.833 ns)
`define DDR4_CL            17
`define DDR4_CWL           12
`define DDR4_T_RCD         17
`define DDR4_T_RP          17
`define DDR4_T_RAS         39
`define DDR4_T_RC          56
`define DDR4_T_RRD_S       7
`define DDR4_T_RRD_L       8
`define DDR4_T_FAW         36
`define DDR4_T_WR          18
`define DDR4_T_WTR_S       3
`define DDR4_T_WTR_L       9
`define DDR4_T_RTP         9
`define DDR4_T_RFC         420
`define DDR4_T_REFI        9360
`define DDR4_REF_POSTPONE  8

// abstract phy moves one 64-bit beat per RD/WR
`define DDR4_T_BURST       1
`define DDR4_T_CCD_S       1
`define DDR4_T_CCD_L       1

`define DDR4_T_WR2RD_S     (`DDR4_CWL + `DDR4_T_BURST + `DDR4_T_WTR_S)
`define DDR4_T_WR2RD_L     (`DDR4_CWL + `DDR4_T_BURST + `DDR4_T_WTR_L)
`define DDR4_T_WR2PRE      (`DDR4_CWL + `DDR4_T_BURST + `DDR4_T_WR)
`define DDR4_T_RD2WR       (`DDR4_CL  + `DDR4_T_BURST + 2 - `DDR4_CWL)

`define DDR4_T_MRD         8
`define DDR4_T_MOD         24
`define DDR4_T_ZQINIT      1024
`define DDR4_T_XPR         432

// short power-up wait (200/500 cycles) for simulation and GLS.
// comment the next line out for real 200 us / 500 us timing
`define DDR4_FAST_INIT
`ifdef DDR4_FAST_INIT
`define DDR4_T_RESET       200
`define DDR4_T_CKE         500
`else
`define DDR4_T_RESET       240000
`define DDR4_T_CKE         600000
`endif

// TODO: real MR values from datasheet
`define DDR4_MR0           14'h0000
`define DDR4_MR1           14'h0000
`define DDR4_MR2           14'h0000
`define DDR4_MR3           14'h0000
`define DDR4_MR4           14'h0000
`define DDR4_MR5           14'h0000
`define DDR4_MR6           14'h0000

module ddr_addr_mapper #(
    parameter AW        = 32,
    parameter BYTE_BITS = 3,
    parameter COL_BITS  = 10,
    parameter BA_BITS   = 2,
    parameter BG_BITS   = 1,
    parameter ROW_BITS  = 16
)(
    input  wire [AW-1:0]               addr,
    output wire [ROW_BITS-1:0]         row,
    output wire [BG_BITS-1:0]          bg,
    output wire [BA_BITS-1:0]          ba,
    output wire [BG_BITS+BA_BITS-1:0]  bank_idx,
    output wire [COL_BITS-1:0]         col
);
    localparam BA_LO  = BYTE_BITS + COL_BITS;
    localparam BG_LO  = BA_LO + BA_BITS;
    localparam ROW_LO = BG_LO + BG_BITS;

    assign col      = addr[BYTE_BITS +: COL_BITS];
    assign ba       = addr[BA_LO     +: BA_BITS];
    assign bg       = addr[BG_LO     +: BG_BITS];
    assign row      = addr[ROW_LO    +: ROW_BITS];
    assign bank_idx = {bg, ba};
endmodule

module ddr_bank_tracker #(
    parameter NB       = 8,
    parameter BI_W     = 3,
    parameter ROW_BITS = 16
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     issue_valid,
    input  wire [`DDR_CMD_W-1:0]    issue_cmd,
    input  wire [BI_W-1:0]          issue_bank,
    input  wire [ROW_BITS-1:0]      issue_row,
    output reg  [NB-1:0]            open_bits,
    output reg  [NB*ROW_BITS-1:0]   open_rows
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            open_bits <= {NB{1'b0}};
            open_rows <= {(NB*ROW_BITS){1'b0}};
        end else if (issue_valid) begin
            case (issue_cmd)
                `DDR_CMD_ACT: begin
                    open_bits[issue_bank]                     <= 1'b1;
                    open_rows[issue_bank*ROW_BITS +: ROW_BITS] <= issue_row;
                end
                `DDR_CMD_PRE:  open_bits[issue_bank] <= 1'b0;
                `DDR_CMD_PREA: open_bits <= {NB{1'b0}};
                `DDR_CMD_REF:  open_bits <= {NB{1'b0}};
                default: ;
            endcase
        end
    end
endmodule

// one down counter per rule, command allowed when its counter is 0
module ddr_timing_guard #(
    parameter NB        = 8,
    parameter BI_W      = 3,
    parameter BA_BITS   = 2,
    parameter NG        = 2,
    parameter CW        = 12,
    parameter T_RCD     = 17,
    parameter T_RP      = 17,
    parameter T_RAS     = 39,
    parameter T_RC      = 56,
    parameter T_RRD_S   = 7,
    parameter T_RRD_L   = 8,
    parameter T_FAW     = 36,
    parameter T_RTP     = 9,
    parameter T_WR2PRE  = 31,
    parameter T_WR2RD_S = 16,
    parameter T_WR2RD_L = 22,
    parameter T_RD2WR   = 8,
    parameter T_CCD_S   = 1,
    parameter T_CCD_L   = 1,
    parameter T_RFC     = 420
)(
    input  wire                   clk,
    input  wire                   rst_n,

    input  wire                   issue_valid,
    input  wire [`DDR_CMD_W-1:0]  issue_cmd,
    input  wire [BI_W-1:0]        issue_bank,

    input  wire [NB-1:0]          open_bits,

    output reg  [NB-1:0]          can_act,
    output reg  [NB-1:0]          can_rd,
    output reg  [NB-1:0]          can_wr,
    output reg  [NB-1:0]          can_pre,
    output reg                    can_prea,
    output reg                    can_ref
);

    localparam [CW-1:0] L_RCD     = (T_RCD     > 0) ? T_RCD     - 1 : 0;
    localparam [CW-1:0] L_RP      = (T_RP      > 0) ? T_RP      - 1 : 0;
    localparam [CW-1:0] L_RAS     = (T_RAS     > 0) ? T_RAS     - 1 : 0;
    localparam [CW-1:0] L_RC      = (T_RC      > 0) ? T_RC      - 1 : 0;
    localparam [CW-1:0] L_RRD_S   = (T_RRD_S   > 0) ? T_RRD_S   - 1 : 0;
    localparam [CW-1:0] L_RRD_L   = (T_RRD_L   > 0) ? T_RRD_L   - 1 : 0;
    localparam [CW-1:0] L_FAW     = (T_FAW     > 0) ? T_FAW     - 1 : 0;
    localparam [CW-1:0] L_RTP     = (T_RTP     > 0) ? T_RTP     - 1 : 0;
    localparam [CW-1:0] L_WR2PRE  = (T_WR2PRE  > 0) ? T_WR2PRE  - 1 : 0;
    localparam [CW-1:0] L_WR2RD_S = (T_WR2RD_S > 0) ? T_WR2RD_S - 1 : 0;
    localparam [CW-1:0] L_WR2RD_L = (T_WR2RD_L > 0) ? T_WR2RD_L - 1 : 0;
    localparam [CW-1:0] L_RD2WR   = (T_RD2WR   > 0) ? T_RD2WR   - 1 : 0;
    localparam [CW-1:0] L_CCD_S   = (T_CCD_S   > 0) ? T_CCD_S   - 1 : 0;
    localparam [CW-1:0] L_CCD_L   = (T_CCD_L   > 0) ? T_CCD_L   - 1 : 0;
    localparam [CW-1:0] L_RFC     = (T_RFC     > 0) ? T_RFC     - 1 : 0;

    function [CW-1:0] dec;
        input [CW-1:0] v;
        dec = (v == {CW{1'b0}}) ? {CW{1'b0}} : v - 1'b1;
    endfunction

    function [CW-1:0] mx;
        input [CW-1:0] a;
        input [CW-1:0] b;
        mx = (a > b) ? a : b;
    endfunction

    reg [CW-1:0] act_w [0:NB-1];
    reg [CW-1:0] col_w [0:NB-1];
    reg [CW-1:0] pre_w [0:NB-1];
    reg [CW-1:0] rrd_w [0:NG-1];
    reg [CW-1:0] ccd_w [0:NG-1];
    reg [CW-1:0] wtr_w [0:NG-1];
    reg [CW-1:0] rtw_w;
    reg [CW-1:0] faw0, faw1, faw2, faw3;

    wire          is_act  = issue_valid && (issue_cmd == `DDR_CMD_ACT);
    wire          is_pre  = issue_valid && (issue_cmd == `DDR_CMD_PRE);
    wire          is_prea = issue_valid && (issue_cmd == `DDR_CMD_PREA);
    wire          is_rd   = issue_valid && (issue_cmd == `DDR_CMD_RD);
    wire          is_wr   = issue_valid && (issue_cmd == `DDR_CMD_WR);
    wire          is_ref  = issue_valid && (issue_cmd == `DDR_CMD_REF);
    wire [BI_W-1:0] issue_bg = issue_bank >> BA_BITS;

    integer b, g;
    reg [CW-1:0] a_n, c_n, p_n, r_n, d_n, w_n;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (b = 0; b < NB; b = b + 1) begin
                act_w[b] <= {CW{1'b0}};
                col_w[b] <= {CW{1'b0}};
                pre_w[b] <= {CW{1'b0}};
            end
            for (g = 0; g < NG; g = g + 1) begin
                rrd_w[g] <= {CW{1'b0}};
                ccd_w[g] <= {CW{1'b0}};
                wtr_w[g] <= {CW{1'b0}};
            end
            rtw_w <= {CW{1'b0}};
            faw0  <= {CW{1'b0}};
            faw1  <= {CW{1'b0}};
            faw2  <= {CW{1'b0}};
            faw3  <= {CW{1'b0}};
        end else begin

            for (b = 0; b < NB; b = b + 1) begin
                a_n = dec(act_w[b]);
                c_n = dec(col_w[b]);
                p_n = dec(pre_w[b]);
                if (is_act && (issue_bank == b)) begin
                    a_n = mx(a_n, L_RC);
                    c_n = mx(c_n, L_RCD);
                    p_n = mx(p_n, L_RAS);
                end
                if (is_pre && (issue_bank == b)) a_n = mx(a_n, L_RP);
                if (is_prea)                     a_n = mx(a_n, L_RP);
                if (is_ref)                      a_n = mx(a_n, L_RFC);
                if (is_rd  && (issue_bank == b)) p_n = mx(p_n, L_RTP);
                if (is_wr  && (issue_bank == b)) p_n = mx(p_n, L_WR2PRE);
                act_w[b] <= a_n;
                col_w[b] <= c_n;
                pre_w[b] <= p_n;
            end

            for (g = 0; g < NG; g = g + 1) begin
                r_n = dec(rrd_w[g]);
                d_n = dec(ccd_w[g]);
                w_n = dec(wtr_w[g]);
                if (is_act)
                    r_n = mx(r_n, (issue_bg == g) ? L_RRD_L : L_RRD_S);
                if (is_rd || is_wr)
                    d_n = mx(d_n, (issue_bg == g) ? L_CCD_L : L_CCD_S);
                if (is_wr)
                    w_n = mx(w_n, (issue_bg == g) ? L_WR2RD_L : L_WR2RD_S);
                rrd_w[g] <= r_n;
                ccd_w[g] <= d_n;
                wtr_w[g] <= w_n;
            end

            rtw_w <= is_rd ? mx(dec(rtw_w), L_RD2WR) : dec(rtw_w);
            if (is_act) begin

                faw3 <= dec(faw2);
                faw2 <= dec(faw1);
                faw1 <= dec(faw0);
                faw0 <= L_FAW;
            end else begin
                faw3 <= dec(faw3);
                faw2 <= dec(faw2);
                faw1 <= dec(faw1);
                faw0 <= dec(faw0);
            end
        end
    end

    integer k;
    reg all_closed, all_act_ok;
    always @* begin
        can_prea   = 1'b1;
        all_closed = 1'b1;
        all_act_ok = 1'b1;
        for (k = 0; k < NB; k = k + 1) begin
            can_act[k] = !open_bits[k] && (act_w[k] == 0) &&
                         (rrd_w[k >> BA_BITS] == 0) && (faw3 == 0);
            can_rd[k]  =  open_bits[k] && (col_w[k] == 0) &&
                         (ccd_w[k >> BA_BITS] == 0) && (wtr_w[k >> BA_BITS] == 0);
            can_wr[k]  =  open_bits[k] && (col_w[k] == 0) &&
                         (ccd_w[k >> BA_BITS] == 0) && (rtw_w == 0);
            can_pre[k] =  open_bits[k] && (pre_w[k] == 0);
            if (open_bits[k] && (pre_w[k] != 0)) can_prea   = 1'b0;
            if (open_bits[k])                    all_closed = 1'b0;
            if (act_w[k] != 0)                   all_act_ok = 1'b0;
        end
        can_ref = all_closed && all_act_ok;
    end
endmodule

// FR-FCFS: oldest row hit first, else oldest ACT/PRE.
// falls back to FCFS when the oldest entry waits >= starve_limit
module ddr_scheduler #(
    parameter QD       = 16,
    parameter QI_W     = 4,
    parameter NB       = 8,
    parameter BI_W     = 3,
    parameter ROW_BITS = 16,
    parameter COL_BITS = 10,
    parameter DW       = 64,
    parameter SW       = 8,
    parameter TAG_W    = 4,
    parameter AGE_W    = 16
)(
    input  wire                     clk,
    input  wire                     rst_n,

    input  wire                     policy,
    input  wire [7:0]               starve_limit,
    input  wire                     hold,

    input  wire                     push_valid,
    output wire                     push_ready,
    input  wire                     push_wr,
    input  wire [BI_W-1:0]          push_bank,
    input  wire [ROW_BITS-1:0]      push_row,
    input  wire [COL_BITS-1:0]      push_col,
    input  wire [DW-1:0]            push_data,
    input  wire [SW-1:0]            push_strb,
    input  wire [TAG_W-1:0]         push_tag,

    input  wire [NB-1:0]            open_bits,
    input  wire [NB*ROW_BITS-1:0]   open_rows,
    input  wire [NB-1:0]            can_act,
    input  wire [NB-1:0]            can_rd,
    input  wire [NB-1:0]            can_wr,
    input  wire [NB-1:0]            can_pre,

    output reg                      sel_valid,
    output reg  [`DDR_CMD_W-1:0]    sel_cmd,
    output reg  [BI_W-1:0]          sel_bank,
    output reg  [ROW_BITS-1:0]      sel_row,
    output reg  [COL_BITS-1:0]      sel_col,
    output reg  [DW-1:0]            sel_data,
    output reg  [SW-1:0]            sel_strb,
    output reg  [TAG_W-1:0]         sel_tag,
    output reg  [1:0]               sel_class,
    input  wire                     issue_ack,

    output reg  [QI_W:0]            q_count,
    output wire                     q_empty
);

    reg  [QD-1:0]        e_v, e_wr, e_fact, e_fpre;
    reg  [BI_W-1:0]      e_bank [0:QD-1];
    reg  [ROW_BITS-1:0]  e_row  [0:QD-1];
    reg  [COL_BITS-1:0]  e_col  [0:QD-1];
    reg  [DW-1:0]        e_data [0:QD-1];
    reg  [SW-1:0]        e_strb [0:QD-1];
    reg  [TAG_W-1:0]     e_tag  [0:QD-1];
    reg  [AGE_W-1:0]     e_age  [0:QD-1];

    assign push_ready = ~&e_v;
    assign q_empty    = ~|e_v;

    reg  [QD-1:0] hit, conf, closed, blocked, col_ready, prep_ready, prep_ready_p;
    reg  [NB-1:0] hit_pending;
    reg  [QI_W-1:0] free_idx, o_idx, c_idx, p_idx, s_idx;
    reg             o_found, c_found, p_found, s_found, starving;
    reg  [AGE_W-1:0] o_age, c_age, p_age;
    integer i, j;
    integer n;

    always @* begin

        hit_pending = {NB{1'b0}};
        for (i = 0; i < QD; i = i + 1) begin
            hit[i]    = e_v[i] &&  open_bits[e_bank[i]] &&
                        (open_rows[e_bank[i]*ROW_BITS +: ROW_BITS] == e_row[i]);
            conf[i]   = e_v[i] &&  open_bits[e_bank[i]] && !hit[i];
            closed[i] = e_v[i] && !open_bits[e_bank[i]];
            if (hit[i]) hit_pending[e_bank[i]] = 1'b1;
        end

        for (i = 0; i < QD; i = i + 1) begin
            blocked[i] = 1'b0;
            for (j = 0; j < QD; j = j + 1) begin
                if ((j != i) && e_v[i] && e_v[j] && (e_age[j] > e_age[i]) &&
                    (e_bank[j] == e_bank[i]) && (e_row[j] == e_row[i]) &&
                    (e_col[j] == e_col[i]) && (e_wr[i] || e_wr[j]))
                    blocked[i] = 1'b1;
            end
        end

        for (i = 0; i < QD; i = i + 1) begin
            col_ready[i]    = hit[i] && !blocked[i] &&
                              (e_wr[i] ? can_wr[e_bank[i]] : can_rd[e_bank[i]]);
            prep_ready[i]   = (conf[i]   && can_pre[e_bank[i]]) ||
                              (closed[i] && can_act[e_bank[i]]);
            prep_ready_p[i] = (conf[i]   && can_pre[e_bank[i]] && !hit_pending[e_bank[i]]) ||
                              (closed[i] && can_act[e_bank[i]]);
        end

        free_idx = {QI_W{1'b0}};
        o_found = 1'b0; o_idx = {QI_W{1'b0}}; o_age = {AGE_W{1'b0}};
        c_found = 1'b0; c_idx = {QI_W{1'b0}}; c_age = {AGE_W{1'b0}};
        p_found = 1'b0; p_idx = {QI_W{1'b0}}; p_age = {AGE_W{1'b0}};
        q_count = {(QI_W+1){1'b0}};
        for (i = QD - 1; i >= 0; i = i - 1) begin
            if (!e_v[i]) free_idx = i[QI_W-1:0];
        end
        for (i = 0; i < QD; i = i + 1) begin
            if (e_v[i]) q_count = q_count + 1'b1;
            if (e_v[i] && (!o_found || (e_age[i] > o_age))) begin
                o_found = 1'b1; o_idx = i[QI_W-1:0]; o_age = e_age[i];
            end
            if (col_ready[i] && (!c_found || (e_age[i] > c_age))) begin
                c_found = 1'b1; c_idx = i[QI_W-1:0]; c_age = e_age[i];
            end
            if (prep_ready_p[i] && (!p_found || (e_age[i] > p_age))) begin
                p_found = 1'b1; p_idx = i[QI_W-1:0]; p_age = e_age[i];
            end
        end
        starving = o_found && (starve_limit != 8'd0) &&
                   (o_age >= {{(AGE_W-8){1'b0}}, starve_limit});

        if ((policy == `SCHED_FCFS) || starving) begin
            s_idx   = o_idx;
            s_found = o_found && (col_ready[o_idx] || prep_ready[o_idx]);
        end else if (c_found) begin
            s_idx   = c_idx;
            s_found = 1'b1;
        end else begin
            s_idx   = p_idx;
            s_found = p_found;
        end

        sel_valid = s_found && !hold;
        sel_bank  = e_bank[s_idx];
        sel_row   = e_row[s_idx];
        sel_col   = e_col[s_idx];
        sel_data  = e_data[s_idx];
        sel_strb  = e_strb[s_idx];
        sel_tag   = e_tag[s_idx];
        if (hit[s_idx])
            sel_cmd = e_wr[s_idx] ? `DDR_CMD_WR : `DDR_CMD_RD;
        else if (conf[s_idx])
            sel_cmd = `DDR_CMD_PRE;
        else
            sel_cmd = `DDR_CMD_ACT;
        if (e_fpre[s_idx])      sel_class = 2'd2;
        else if (e_fact[s_idx]) sel_class = 2'd1;
        else                    sel_class = 2'd0;
    end

    wire do_push = push_valid && push_ready;
    wire is_col  = (sel_cmd == `DDR_CMD_RD) || (sel_cmd == `DDR_CMD_WR);

    integer m;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (m = 0; m < QD; m = m + 1) begin
                e_bank[m] <= {BI_W{1'b0}};
                e_row[m]  <= {ROW_BITS{1'b0}};
                e_col[m]  <= {COL_BITS{1'b0}};
                e_data[m] <= {DW{1'b0}};
                e_strb[m] <= {SW{1'b0}};
                e_tag[m]  <= {TAG_W{1'b0}};
            end
        end else if (do_push) begin
            e_bank[free_idx] <= push_bank;
            e_row[free_idx]  <= push_row;
            e_col[free_idx]  <= push_col;
            e_data[free_idx] <= push_data;
            e_strb[free_idx] <= push_strb;
            e_tag[free_idx]  <= push_tag;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            e_v    <= {QD{1'b0}};
            e_wr   <= {QD{1'b0}};
            e_fact <= {QD{1'b0}};
            e_fpre <= {QD{1'b0}};
            for (n = 0; n < QD; n = n + 1) e_age[n] <= {AGE_W{1'b0}};
        end else begin

            for (n = 0; n < QD; n = n + 1)
                if (e_v[n] && (e_age[n] != {AGE_W{1'b1}}))
                    e_age[n] <= e_age[n] + 1'b1;

            if (issue_ack && sel_valid) begin
                if (is_col)                          e_v[s_idx]    <= 1'b0;
                else if (sel_cmd == `DDR_CMD_PRE)    e_fpre[s_idx] <= 1'b1;
                else if (sel_cmd == `DDR_CMD_ACT)    e_fact[s_idx] <= 1'b1;
            end

            if (do_push) begin
                e_v[free_idx]    <= 1'b1;
                e_wr[free_idx]   <= push_wr;
                e_fact[free_idx] <= 1'b0;
                e_fpre[free_idx] <= 1'b0;
                e_age[free_idx]  <= {AGE_W{1'b0}};
            end
        end
    end
endmodule

// priority: init > refresh (PREA, REF) > scheduler
module ddr_command_issuer #(
    parameter NB       = 8,
    parameter BI_W     = 3,
    parameter BA_BITS  = 2,
    parameter BG_BITS  = 1,
    parameter ROW_BITS = 16,
    parameter COL_BITS = 10,
    parameter DW       = 64,
    parameter SW       = 8,
    parameter TAG_W    = 4
)(
    input  wire                    clk,
    input  wire                    rst_n,

    input  wire                    init_done,
    input  wire                    init_cmd_valid,
    input  wire [`DDR_CMD_W-1:0]   init_cmd,
    input  wire [BI_W-1:0]         init_bank,
    input  wire [ROW_BITS-1:0]     init_opcode,

    input  wire                    refresh_req,
    input  wire                    refresh_urgent,
    output reg                     refresh_grant,
    output reg                     refresh_done,
    output wire                    refresh_active,

    input  wire                    q_empty,
    output wire                    sched_hold,
    input  wire                    sel_valid,
    input  wire [`DDR_CMD_W-1:0]   sel_cmd,
    input  wire [BI_W-1:0]         sel_bank,
    input  wire [ROW_BITS-1:0]     sel_row,
    input  wire [COL_BITS-1:0]     sel_col,
    input  wire [DW-1:0]           sel_data,
    input  wire [SW-1:0]           sel_strb,
    input  wire [TAG_W-1:0]        sel_tag,
    output reg                     sel_ack,

    input  wire [NB-1:0]           open_bits,
    input  wire                    can_prea,
    input  wire                    can_ref,

    output reg                     issue_valid,
    output reg  [`DDR_CMD_W-1:0]   issue_cmd,
    output reg  [BI_W-1:0]         issue_bank,
    output reg  [ROW_BITS-1:0]     issue_row,

    output reg                     phy_cmd_valid,
    output reg  [`DDR_CMD_W-1:0]   phy_cmd,
    output reg  [BG_BITS-1:0]      phy_bg,
    output reg  [BA_BITS-1:0]      phy_ba,
    output reg  [ROW_BITS-1:0]     phy_row,
    output reg  [COL_BITS-1:0]     phy_col,
    output reg  [DW-1:0]           phy_wdata,
    output reg  [SW-1:0]           phy_wstrb,
    output reg  [TAG_W-1:0]        phy_tag
);
    localparam [1:0] RF_IDLE = 2'd0, RF_PREA = 2'd1, RF_REF = 2'd2;
    reg [1:0] rf_state;

    wire rf_start = init_done && (rf_state == RF_IDLE) && refresh_req &&
                    (refresh_urgent || q_empty);

    assign refresh_active = (rf_state != RF_IDLE);
    assign sched_hold     = !init_done || refresh_active || rf_start;

    reg [COL_BITS-1:0] issue_col;
    reg [DW-1:0]       issue_data;
    reg [SW-1:0]       issue_strb;
    reg [TAG_W-1:0]    issue_tag;

    always @* begin
        issue_valid = 1'b0;
        issue_cmd   = `DDR_CMD_NOP;
        issue_bank  = {BI_W{1'b0}};
        issue_row   = {ROW_BITS{1'b0}};
        issue_col   = {COL_BITS{1'b0}};
        issue_data  = {DW{1'b0}};
        issue_strb  = {SW{1'b0}};
        issue_tag   = {TAG_W{1'b0}};
        sel_ack     = 1'b0;
        if (!init_done) begin
            if (init_cmd_valid) begin
                issue_valid = 1'b1;
                issue_cmd   = init_cmd;
                issue_bank  = init_bank;
                issue_row   = init_opcode;
            end
        end else if (rf_state == RF_PREA) begin
            if ((open_bits != {NB{1'b0}}) && can_prea) begin
                issue_valid = 1'b1;
                issue_cmd   = `DDR_CMD_PREA;
            end
        end else if (rf_state == RF_REF) begin
            if (can_ref) begin
                issue_valid = 1'b1;
                issue_cmd   = `DDR_CMD_REF;
            end
        end else if (sel_valid && !sched_hold) begin
            issue_valid = 1'b1;
            issue_cmd   = sel_cmd;
            issue_bank  = sel_bank;
            issue_row   = sel_row;
            issue_col   = sel_col;
            issue_data  = sel_data;
            issue_strb  = sel_strb;
            issue_tag   = sel_tag;
            sel_ack     = 1'b1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rf_state      <= RF_IDLE;
            refresh_grant <= 1'b0;
            refresh_done  <= 1'b0;
        end else begin
            refresh_grant <= 1'b0;
            refresh_done  <= 1'b0;
            case (rf_state)
                RF_IDLE: if (rf_start) begin
                    rf_state      <= RF_PREA;
                    refresh_grant <= 1'b1;
                end
                RF_PREA: if ((open_bits == {NB{1'b0}}) ||
                             (issue_valid && issue_cmd == `DDR_CMD_PREA))
                    rf_state <= RF_REF;
                RF_REF: if (issue_valid && issue_cmd == `DDR_CMD_REF) begin
                    rf_state     <= RF_IDLE;
                    refresh_done <= 1'b1;
                end
                default: rf_state <= RF_IDLE;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phy_cmd_valid <= 1'b0;
            phy_cmd       <= `DDR_CMD_NOP;
            phy_bg        <= {BG_BITS{1'b0}};
            phy_ba        <= {BA_BITS{1'b0}};
            phy_row       <= {ROW_BITS{1'b0}};
            phy_col       <= {COL_BITS{1'b0}};
            phy_wdata     <= {DW{1'b0}};
            phy_wstrb     <= {SW{1'b0}};
            phy_tag       <= {TAG_W{1'b0}};
        end else begin
            phy_cmd_valid <= issue_valid;
            phy_cmd       <= issue_valid ? issue_cmd : `DDR_CMD_NOP;
            phy_bg        <= issue_bank[BI_W-1 -: BG_BITS];
            phy_ba        <= issue_bank[BA_BITS-1:0];
            phy_row       <= issue_row;
            phy_col       <= issue_col;
            phy_wdata     <= issue_data;
            phy_wstrb     <= issue_strb;
            phy_tag       <= issue_tag;
        end
    end
endmodule

// RESET_n -> CKE -> tXPR -> MR3,6,5,4,2,1,0 -> ZQCL
module ddr_init_fsm #(
    parameter BI_W     = 3,
    parameter ROW_BITS = 16,
    parameter T_RESET  = 240000,
    parameter T_CKE    = 600000,
    parameter T_XPR    = 432,
    parameter T_MRD    = 8,
    parameter T_MOD    = 24,
    parameter T_ZQINIT = 1024,
    parameter [13:0] MR0 = 14'h0000,
    parameter [13:0] MR1 = 14'h0000,
    parameter [13:0] MR2 = 14'h0000,
    parameter [13:0] MR3 = 14'h0000,
    parameter [13:0] MR4 = 14'h0000,
    parameter [13:0] MR5 = 14'h0000,
    parameter [13:0] MR6 = 14'h0000
)(
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire                   start,
    output reg                    phy_reset_n,
    output reg                    phy_cke,
    output reg                    cmd_valid,
    output reg  [`DDR_CMD_W-1:0]  cmd,
    output reg  [BI_W-1:0]        cmd_bank,
    output reg  [ROW_BITS-1:0]    cmd_opcode,
    output reg                    init_done,
    output wire                   init_busy
);
    localparam [3:0] S_IDLE   = 4'd0,
                     S_RESET  = 4'd1,
                     S_CKE    = 4'd2,
                     S_XPR    = 4'd3,
                     S_MRS    = 4'd4,
                     S_MRS_W  = 4'd5,
                     S_ZQ     = 4'd6,
                     S_ZQ_W   = 4'd7,
                     S_DONE   = 4'd8;

    reg [3:0]  state;
    reg [31:0] timer;
    reg [2:0]  mr_step;

    assign init_busy = (state != S_IDLE) && (state != S_DONE);

    function [2:0] mr_num;
        input [2:0] s;
        case (s)
            3'd0: mr_num = 3'd3;
            3'd1: mr_num = 3'd6;
            3'd2: mr_num = 3'd5;
            3'd3: mr_num = 3'd4;
            3'd4: mr_num = 3'd2;
            3'd5: mr_num = 3'd1;
            default: mr_num = 3'd0;
        endcase
    endfunction

    function [13:0] mr_val;
        input [2:0] n;
        case (n)
            3'd0: mr_val = MR0;
            3'd1: mr_val = MR1;
            3'd2: mr_val = MR2;
            3'd3: mr_val = MR3;
            3'd4: mr_val = MR4;
            3'd5: mr_val = MR5;
            default: mr_val = MR6;
        endcase
    endfunction

    always @* begin
        cmd_valid  = 1'b0;
        cmd        = `DDR_CMD_NOP;
        cmd_bank   = {BI_W{1'b0}};
        cmd_opcode = {ROW_BITS{1'b0}};
        case (state)
            S_MRS: begin
                cmd_valid  = 1'b1;
                cmd        = `DDR_CMD_MRS;
                cmd_bank   = mr_num(mr_step);
                cmd_opcode = {{(ROW_BITS-14){1'b0}}, mr_val(mr_num(mr_step))};
            end
            S_ZQ: begin
                cmd_valid  = 1'b1;
                cmd        = `DDR_CMD_ZQCL;
            end
            default: ;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            timer       <= 32'd0;
            mr_step     <= 3'd0;
            phy_reset_n <= 1'b0;
            phy_cke     <= 1'b0;
            init_done   <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    phy_reset_n <= 1'b0;
                    phy_cke     <= 1'b0;
                    if (start) begin
                        state <= S_RESET;
                        timer <= T_RESET - 1;
                    end
                end
                S_RESET: begin
                    if (timer == 0) begin
                        phy_reset_n <= 1'b1;
                        state       <= S_CKE;
                        timer       <= T_CKE - 1;
                    end else timer <= timer - 1;
                end
                S_CKE: begin
                    if (timer == 0) begin
                        phy_cke <= 1'b1;
                        state   <= S_XPR;
                        timer   <= T_XPR - 1;
                    end else timer <= timer - 1;
                end
                S_XPR: begin
                    if (timer == 0) begin
                        state   <= S_MRS;
                        mr_step <= 3'd0;
                    end else timer <= timer - 1;
                end
                S_MRS: begin
                    state <= S_MRS_W;
                    timer <= (mr_step == 3'd6) ? T_MOD - 1 : T_MRD - 1;
                end
                S_MRS_W: begin
                    if (timer == 0) begin
                        if (mr_step == 3'd6) state <= S_ZQ;
                        else begin
                            mr_step <= mr_step + 1'b1;
                            state   <= S_MRS;
                        end
                    end else timer <= timer - 1;
                end
                S_ZQ: begin
                    state <= S_ZQ_W;
                    timer <= T_ZQINIT - 1;
                end
                S_ZQ_W: begin
                    if (timer == 0) begin
                        state     <= S_DONE;
                        init_done <= 1'b1;
                    end else timer <= timer - 1;
                end
                S_DONE: init_done <= 1'b1;
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule

// up to 8 refreshes may be postponed, urgent at 4
module ddr_refresh_manager #(
    parameter T_REFI   = 9360,
    parameter MAX_OWED = 8,
    parameter URGENT   = 4
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        refresh_grant,
    input  wire        refresh_done,
    output wire        refresh_req,
    output wire        refresh_urgent,
    output reg         refresh_busy,
    output reg  [31:0] refresh_count,
    output reg  [3:0]  owed,
    output reg  [31:0] overflow_count
);
    reg [31:0] interval;
    wire       tick = enable && (interval == T_REFI - 1);

    assign refresh_req    = enable && (owed != 4'd0);
    assign refresh_urgent = enable && (owed >= URGENT);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            interval       <= 32'd0;
            owed           <= 4'd0;
            refresh_busy   <= 1'b0;
            refresh_count  <= 32'd0;
            overflow_count <= 32'd0;
        end else begin
            if (!enable) begin
                interval <= 32'd0;
            end else begin
                interval <= tick ? 32'd0 : interval + 1'b1;
            end

            case ({tick, refresh_done})
                2'b10: begin
                    if (owed == MAX_OWED) overflow_count <= overflow_count + 1'b1;
                    else                  owed <= owed + 1'b1;
                end
                2'b01: if (owed != 4'd0) owed <= owed - 1'b1;
                default: ;
            endcase

            if (refresh_grant) refresh_busy <= 1'b1;
            if (refresh_done) begin
                refresh_busy  <= 1'b0;
                refresh_count <= refresh_count + 1'b1;
            end
        end
    end
endmodule

module ddr_request_fifo #(
    parameter WIDTH       = 109,
    parameter DEPTH       = 8,
    parameter PTR_WIDTH   = 3,
    parameter COUNT_WIDTH = 4
)(
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire                   wr_en,
    input  wire                   rd_en,
    input  wire [WIDTH-1:0]       data_in,
    output wire [WIDTH-1:0]       data_out,
    output wire                   full,
    output wire                   empty,
    output reg  [COUNT_WIDTH-1:0] count
);
    reg [WIDTH-1:0]     mem [0:DEPTH-1];
    reg [PTR_WIDTH-1:0] wr_ptr;
    reg [PTR_WIDTH-1:0] rd_ptr;

    assign full  = (count == DEPTH);
    assign empty = (count == 0);

    wire do_write = wr_en && !full;
    wire do_read  = rd_en && !empty;

    assign data_out = mem[rd_ptr];

    integer m;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            for (m = 0; m < DEPTH; m = m + 1) mem[m] <= {WIDTH{1'b0}};
        end else if (do_write)
            mem[wr_ptr] <= data_in;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            count  <= {COUNT_WIDTH{1'b0}};
        end else begin
            if (do_write)
                wr_ptr <= (wr_ptr == DEPTH-1) ? {PTR_WIDTH{1'b0}} : wr_ptr + 1'b1;
            if (do_read)
                rd_ptr <= (rd_ptr == DEPTH-1) ? {PTR_WIDTH{1'b0}} : rd_ptr + 1'b1;
            case ({do_write, do_read})
                2'b10:   count <= count + 1'b1;
                2'b01:   count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end
endmodule

module ddr_write_path #(
    parameter DATA_WIDTH = 64,
    parameter STRB_WIDTH = 8,
    parameter ID_WIDTH   = 4
)(
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  wvalid,
    input  wire [DATA_WIDTH-1:0] wdata,
    input  wire [STRB_WIDTH-1:0] wstrb,
    input  wire [ID_WIDTH-1:0]   wid,
    output wire                  wready,
    output reg                   phy_wvalid,
    output reg  [DATA_WIDTH-1:0] phy_wdata,
    output reg  [STRB_WIDTH-1:0] phy_wstrb,
    output reg  [ID_WIDTH-1:0]   phy_wid,
    input  wire                  phy_wready
);
    assign wready = !phy_wvalid || phy_wready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phy_wvalid <= 1'b0;
            phy_wdata  <= {DATA_WIDTH{1'b0}};
            phy_wstrb  <= {STRB_WIDTH{1'b0}};
            phy_wid    <= {ID_WIDTH{1'b0}};
        end else if (wready) begin
            phy_wvalid <= wvalid;
            if (wvalid) begin
                phy_wdata <= wdata;
                phy_wstrb <= wstrb;
                phy_wid   <= wid;
            end
        end
    end
endmodule

module ddr_read_path #(
    parameter DATA_WIDTH = 64,
    parameter ID_WIDTH   = 4
)(
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  phy_rvalid,
    input  wire [DATA_WIDTH-1:0] phy_rdata,
    input  wire [ID_WIDTH-1:0]   phy_rid,
    output wire                  phy_rready,
    output reg                   rvalid,
    output reg  [DATA_WIDTH-1:0] rdata,
    output reg  [ID_WIDTH-1:0]   rid,
    input  wire                  rready
);
    assign phy_rready = !rvalid || rready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rvalid <= 1'b0;
            rdata  <= {DATA_WIDTH{1'b0}};
            rid    <= {ID_WIDTH{1'b0}};
        end else if (phy_rready) begin
            rvalid <= phy_rvalid;
            if (phy_rvalid) begin
                rdata <= phy_rdata;
                rid   <= phy_rid;
            end
        end
    end
endmodule

module ddr_response_tracker #(
    parameter ID_WIDTH    = 4,
    parameter DEPTH       = 8,
    parameter PTR_WIDTH   = 3,
    parameter COUNT_WIDTH = 4
)(
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire                   req_valid,
    output wire                   req_ready,
    input  wire [ID_WIDTH-1:0]    req_id,
    input  wire                   complete_valid,
    output wire [ID_WIDTH-1:0]    response_id,
    output wire [COUNT_WIDTH-1:0] outstanding_count
);
    reg [ID_WIDTH-1:0]    id_mem [0:DEPTH-1];
    reg [PTR_WIDTH-1:0]   wr_ptr;
    reg [PTR_WIDTH-1:0]   rd_ptr;
    reg [COUNT_WIDTH-1:0] count;

    assign req_ready         = (count < DEPTH);
    assign response_id       = id_mem[rd_ptr];
    assign outstanding_count = count;

    wire push = req_valid && req_ready;
    wire pop  = complete_valid && (count != 0);

    integer m;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            for (m = 0; m < DEPTH; m = m + 1) id_mem[m] <= {ID_WIDTH{1'b0}};
        end else if (push)
            id_mem[wr_ptr] <= req_id;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= {PTR_WIDTH{1'b0}};
            rd_ptr <= {PTR_WIDTH{1'b0}};
            count  <= {COUNT_WIDTH{1'b0}};
        end else begin
            if (push)
                wr_ptr <= (wr_ptr == DEPTH-1) ? {PTR_WIDTH{1'b0}} : wr_ptr + 1'b1;
            if (pop)
                rd_ptr <= (rd_ptr == DEPTH-1) ? {PTR_WIDTH{1'b0}} : rd_ptr + 1'b1;
            case ({push, pop})
                2'b10:   count <= count + 1'b1;
                2'b01:   count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end
endmodule

module ddr_phy_if #(
    parameter BG_BITS  = 1,
    parameter BA_BITS  = 2,
    parameter ROW_BITS = 16,
    parameter COL_BITS = 10,
    parameter DW       = 64,
    parameter SW       = 8,
    parameter TAG_W    = 4
)(

    input  wire                   ctrl_reset_n,
    input  wire                   ctrl_cke,
    input  wire                   ctrl_cmd_valid,
    input  wire [`DDR_CMD_W-1:0]  ctrl_cmd,
    input  wire [BG_BITS-1:0]     ctrl_bg,
    input  wire [BA_BITS-1:0]     ctrl_ba,
    input  wire [ROW_BITS-1:0]    ctrl_row,
    input  wire [COL_BITS-1:0]    ctrl_col,
    input  wire [DW-1:0]          ctrl_wdata,
    input  wire [SW-1:0]          ctrl_wstrb,
    input  wire [TAG_W-1:0]       ctrl_tag,
    output wire                   ctrl_rvalid,
    output wire [DW-1:0]          ctrl_rdata,
    output wire [TAG_W-1:0]       ctrl_rtag,

    output wire                   phy_reset_n,
    output wire                   phy_cke,
    output wire                   phy_cmd_valid,
    output wire [`DDR_CMD_W-1:0]  phy_cmd,
    output wire [BG_BITS-1:0]     phy_bg,
    output wire [BA_BITS-1:0]     phy_ba,
    output wire [ROW_BITS-1:0]    phy_row,
    output wire [COL_BITS-1:0]    phy_col,
    output wire [DW-1:0]          phy_wdata,
    output wire [SW-1:0]          phy_wstrb,
    output wire [TAG_W-1:0]       phy_tag,
    input  wire                   phy_rvalid,
    input  wire [DW-1:0]          phy_rdata,
    input  wire [TAG_W-1:0]       phy_rtag
);
    assign phy_reset_n   = ctrl_reset_n;
    assign phy_cke       = ctrl_cke;
    assign phy_cmd_valid = ctrl_cmd_valid;
    assign phy_cmd       = ctrl_cmd;
    assign phy_bg        = ctrl_bg;
    assign phy_ba        = ctrl_ba;
    assign phy_row       = ctrl_row;
    assign phy_col       = ctrl_col;
    assign phy_wdata     = ctrl_wdata;
    assign phy_wstrb     = ctrl_wstrb;
    assign phy_tag       = ctrl_tag;

    assign ctrl_rvalid   = phy_rvalid;
    assign ctrl_rdata    = phy_rdata;
    assign ctrl_rtag     = phy_rtag;
endmodule

// INCR, 64-bit, max 16 beats. reads return through a reorder buffer (tag = beat)
module ddr_axi_frontend #(
    parameter AW        = 32,
    parameter DW        = 64,
    parameter SW        = 8,
    parameter IDW       = 4,
    parameter OFF_BITS  = 28,
    parameter [31:0] MEM_BYTES = 32'h0010_0000
)(
    input  wire              clk,
    input  wire              rst_n,

    input  wire [IDW-1:0]    s_awid,
    input  wire [AW-1:0]     s_awaddr,
    input  wire [7:0]        s_awlen,
    input  wire [2:0]        s_awsize,
    input  wire [1:0]        s_awburst,
    input  wire              s_awvalid,
    output wire              s_awready,
    input  wire [DW-1:0]     s_wdata,
    input  wire [SW-1:0]     s_wstrb,
    input  wire              s_wlast,
    input  wire              s_wvalid,
    output wire              s_wready,
    output wire [IDW-1:0]    s_bid,
    output wire [1:0]        s_bresp,
    output wire              s_bvalid,
    input  wire              s_bready,
    input  wire [IDW-1:0]    s_arid,
    input  wire [AW-1:0]     s_araddr,
    input  wire [7:0]        s_arlen,
    input  wire [2:0]        s_arsize,
    input  wire [1:0]        s_arburst,
    input  wire              s_arvalid,
    output wire              s_arready,
    output wire [IDW-1:0]    s_rid,
    output wire [DW-1:0]     s_rdata,
    output wire [1:0]        s_rresp,
    output wire              s_rlast,
    output wire              s_rvalid,
    input  wire              s_rready,

    output wire              push_valid,
    input  wire              push_ready,
    output wire              push_wr,
    output wire [AW-1:0]     push_addr,
    output wire [DW-1:0]     push_data,
    output wire [SW-1:0]     push_strb,
    output wire [3:0]        push_tag,

    input  wire              wr_issued,
    input  wire              ret_valid,
    input  wire [DW-1:0]     ret_data,
    input  wire [3:0]        ret_tag,

    output wire              ev_rd_start,
    output wire              ev_wr_start,
    output wire              ev_rd_done,
    output wire              ev_wr_done
);

    function burst_bad;
        input [AW-1:0] addr;
        input [7:0]    len;
        input [2:0]    size;
        input [1:0]    burst;
        reg   [32:0]   off_end;
        begin
            off_end   = {1'b0, {(32-OFF_BITS){1'b0}}, addr[OFF_BITS-1:0]} +
                        (({25'd0, len} + 33'd1) << 3);
            burst_bad = (size  != 3'd3) || (burst != `AXI_BURST_INCR) ||
                        (len   >  8'd15) || (addr[2:0] != 3'b000) ||
                        (off_end > {1'b0, MEM_BYTES});
        end
    endfunction

    localparam [1:0] W_IDLE = 2'd0, W_DATA = 2'd1, W_WAIT = 2'd2, W_RESP = 2'd3;
    reg  [1:0]    w_st;
    reg  [AW-1:0] w_addr;
    reg  [3:0]    w_cnt;
    reg           w_err;
    reg           w_last_in;
    reg  [4:0]    wr_inflight;

    wire       trk_ready;
    wire [IDW-1:0] trk_id;

    assign s_awready = (w_st == W_IDLE) && trk_ready;
    wire   aw_hs     = s_awvalid && s_awready;

    wire          wb_valid;
    wire [DW-1:0] wb_data;
    wire [SW-1:0] wb_strb;
    wire [0:0]    wb_last;
    wire          wb_take;
    wire          wb_in_ready;
    wire          w_open = (w_st == W_DATA) && !w_last_in;

    ddr_write_path #(.DATA_WIDTH(DW), .STRB_WIDTH(SW), .ID_WIDTH(1)) u_wbuf (
        .clk(clk), .rst_n(rst_n),
        .wvalid(s_wvalid && w_open), .wdata(s_wdata), .wstrb(s_wstrb),
        .wid(s_wlast), .wready(wb_in_ready),
        .phy_wvalid(wb_valid), .phy_wdata(wb_data), .phy_wstrb(wb_strb),
        .phy_wid(wb_last), .phy_wready(wb_take)
    );
    assign s_wready = wb_in_ready && w_open;
    wire   w_hs     = s_wvalid && s_wready;

    localparam ARQ_W = IDW + AW + 8 + 3 + 2;
    wire             arq_full, arq_empty;
    wire [ARQ_W-1:0] arq_out;
    wire [1:0]       arq_cnt;
    reg              arq_pop;

    ddr_request_fifo #(.WIDTH(ARQ_W), .DEPTH(2), .PTR_WIDTH(1), .COUNT_WIDTH(2)) u_arq (
        .clk(clk), .rst_n(rst_n),
        .wr_en(s_arvalid && !arq_full), .rd_en(arq_pop),
        .data_in({s_arid, s_araddr, s_arlen, s_arsize, s_arburst}),
        .data_out(arq_out), .full(arq_full), .empty(arq_empty), .count(arq_cnt)
    );
    assign s_arready = !arq_full;

    wire [IDW-1:0] q_id    = arq_out[ARQ_W-1 -: IDW];
    wire [AW-1:0]  q_addr  = arq_out[2+3+8 +: AW];
    wire [7:0]     q_len   = arq_out[2+3 +: 8];
    wire [2:0]     q_size  = arq_out[2 +: 3];
    wire [1:0]     q_burst = arq_out[1:0];

    localparam R_IDLE = 1'b0, R_ACTIVE = 1'b1;
    reg            r_st;
    reg  [IDW-1:0] r_id;
    reg  [AW-1:0]  r_addr;
    reg  [7:0]     r_len;
    reg            r_err;
    reg  [4:0]     r_issue;
    reg  [7:0]     r_out;
    reg  [DW-1:0]  rb_data [0:15];
    reg  [15:0]    rb_valid;

    wire rd_req = (r_st == R_ACTIVE) && !r_err && ({3'b000, r_issue} <= r_len);
    wire wr_req = (w_st == W_DATA) && wb_valid && !w_err;
    reg  prio_rd;
    wire g_rd   = rd_req && (!wr_req ||  prio_rd);
    wire g_wr   = wr_req && (!rd_req || !prio_rd);

    assign push_valid = g_rd || g_wr;
    assign push_wr    = g_wr;
    assign push_addr  = g_wr ? (w_addr + {{(AW-7){1'b0}}, w_cnt, 3'b000})
                             : (r_addr + {{(AW-8){1'b0}}, r_issue, 3'b000});
    assign push_data  = wb_data;
    assign push_strb  = wb_strb;
    assign push_tag   = g_wr ? 4'd0 : r_issue[3:0];

    wire push_rd_ok = g_rd && push_ready;
    wire push_wr_ok = g_wr && push_ready;

    assign wb_take = (w_st == W_DATA) && wb_valid && (w_err || push_wr_ok);

    wire b_hs = s_bvalid && s_bready;

    ddr_response_tracker #(.ID_WIDTH(IDW), .DEPTH(2), .PTR_WIDTH(1), .COUNT_WIDTH(2)) u_btrk (
        .clk(clk), .rst_n(rst_n),
        .req_valid(aw_hs), .req_ready(trk_ready), .req_id(s_awid),
        .complete_valid(b_hs), .response_id(trk_id), .outstanding_count()
    );

    assign s_bvalid = (w_st == W_RESP);
    assign s_bid    = trk_id;
    assign s_bresp  = w_err ? `AXI_RESP_SLVERR : `AXI_RESP_OKAY;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_st        <= W_IDLE;
            w_addr      <= {AW{1'b0}};
            w_cnt       <= 4'd0;
            w_err       <= 1'b0;
            w_last_in   <= 1'b0;
            wr_inflight <= 5'd0;
        end else begin

            case ({push_wr_ok, wr_issued})
                2'b10:   wr_inflight <= wr_inflight + 1'b1;
                2'b01:   wr_inflight <= wr_inflight - 1'b1;
                default: ;
            endcase

            case (w_st)
                W_IDLE: if (aw_hs) begin
                    w_st      <= W_DATA;
                    w_addr    <= {{(AW-OFF_BITS){1'b0}}, s_awaddr[OFF_BITS-1:0]};
                    w_cnt     <= 4'd0;
                    w_err     <= burst_bad(s_awaddr, s_awlen, s_awsize, s_awburst);
                    w_last_in <= 1'b0;
                end
                W_DATA: begin
                    if (w_hs && s_wlast) w_last_in <= 1'b1;
                    if (wb_take) begin
                        w_cnt <= w_cnt + 1'b1;
                        if (wb_last[0]) w_st <= W_WAIT;
                    end
                end
                W_WAIT: begin

                    if ((wr_inflight == 5'd0) ||
                        ((wr_inflight == 5'd1) && wr_issued && !push_wr_ok))
                        w_st <= W_RESP;
                end
                W_RESP: if (b_hs) w_st <= W_IDLE;
            endcase
        end
    end

    wire r_hs = s_rvalid && s_rready;

    assign s_rvalid = (r_st == R_ACTIVE) && (r_err || rb_valid[r_out[3:0]]);
    assign s_rdata  = r_err ? {DW{1'b0}} : rb_data[r_out[3:0]];
    assign s_rresp  = r_err ? `AXI_RESP_SLVERR : `AXI_RESP_OKAY;
    assign s_rlast  = (r_out == r_len);
    assign s_rid    = r_id;

    always @* arq_pop = (r_st == R_IDLE) && !arq_empty;

    integer m;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            for (m = 0; m < 16; m = m + 1) rb_data[m] <= {DW{1'b0}};
        end else if (ret_valid)
            rb_data[ret_tag] <= ret_data;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_st     <= R_IDLE;
            r_id     <= {IDW{1'b0}};
            r_addr   <= {AW{1'b0}};
            r_len    <= 8'd0;
            r_err    <= 1'b0;
            r_issue  <= 5'd0;
            r_out    <= 8'd0;
            rb_valid <= 16'd0;
            prio_rd  <= 1'b0;
        end else begin
            if (push_rd_ok || push_wr_ok) prio_rd <= push_wr_ok;

            case (r_st)
                R_IDLE: if (arq_pop) begin
                    r_st    <= R_ACTIVE;
                    r_id    <= q_id;
                    r_addr  <= {{(AW-OFF_BITS){1'b0}}, q_addr[OFF_BITS-1:0]};
                    r_len   <= q_len;
                    r_err   <= burst_bad(q_addr, q_len, q_size, q_burst);
                    r_issue <= 5'd0;
                    r_out   <= 8'd0;
                end
                R_ACTIVE: begin
                    if (push_rd_ok) r_issue <= r_issue + 1'b1;
                    if (r_hs) begin
                        if (s_rlast) r_st  <= R_IDLE;
                        else         r_out <= r_out + 1'b1;
                    end
                end
            endcase

            if (r_hs && !r_err) rb_valid[r_out[3:0]] <= 1'b0;
            if (ret_valid) rb_valid[ret_tag] <= 1'b1;
        end
    end

    assign ev_wr_start = aw_hs;
    assign ev_wr_done  = b_hs;
    assign ev_rd_start = arq_pop;
    assign ev_rd_done  = r_hs && s_rlast;
endmodule

// 00 config  04 status  08 refreshes  0c completed  10/14 rd/wr bursts
// 18/1c/20 hit/miss/conflict  24 stalls  28 cycles  2c-38 latency sum/max
// 3c refresh busy  40 beats  44 perf clear  48 refresh overflow
module ddr_ctrl_regs #(
    parameter [0:0] DEFAULT_POLICY = 1'b1,
    parameter [7:0] DEFAULT_STARVE = 8'd64
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_valid,
    input  wire [7:0]  wr_addr,
    input  wire [31:0] wr_data,
    input  wire        rd_valid,
    input  wire [7:0]  rd_addr,
    output reg  [31:0] rd_data,
    output reg         rd_data_valid,

    output reg  [31:0] config_reg,
    output reg         perf_clear,

    input  wire        init_done,
    input  wire        refresh_busy,
    input  wire        queue_empty,
    input  wire [3:0]  refresh_owed,
    input  wire [31:0] refresh_count,
    input  wire [31:0] refresh_overflow,
    input  wire [31:0] completed,
    input  wire [31:0] rd_bursts,
    input  wire [31:0] wr_bursts,
    input  wire [31:0] row_hits,
    input  wire [31:0] row_misses,
    input  wire [31:0] row_conflicts,
    input  wire [31:0] stall_cycles,
    input  wire [31:0] total_cycles,
    input  wire [31:0] rd_lat_sum,
    input  wire [31:0] rd_lat_max,
    input  wire [31:0] wr_lat_sum,
    input  wire [31:0] wr_lat_max,
    input  wire [31:0] refresh_busy_cycles,
    input  wire [31:0] beats
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            config_reg    <= {16'd0, DEFAULT_STARVE, 6'd0, 1'b1, DEFAULT_POLICY};
            rd_data       <= 32'd0;
            rd_data_valid <= 1'b0;
            perf_clear    <= 1'b0;
        end else begin
            perf_clear <= 1'b0;
            if (wr_valid) begin
                case (wr_addr)
                    8'h00: config_reg <= wr_data;
                    8'h44: perf_clear <= wr_data[0];
                    default: ;
                endcase
            end

            rd_data_valid <= rd_valid;
            if (rd_valid) begin
                case (rd_addr)
                    8'h00: rd_data <= config_reg;
                    8'h04: rd_data <= {24'd0, refresh_owed, 1'b0, queue_empty,
                                       refresh_busy, init_done};
                    8'h08: rd_data <= refresh_count;
                    8'h0C: rd_data <= completed;
                    8'h10: rd_data <= rd_bursts;
                    8'h14: rd_data <= wr_bursts;
                    8'h18: rd_data <= row_hits;
                    8'h1C: rd_data <= row_misses;
                    8'h20: rd_data <= row_conflicts;
                    8'h24: rd_data <= stall_cycles;
                    8'h28: rd_data <= total_cycles;
                    8'h2C: rd_data <= rd_lat_sum;
                    8'h30: rd_data <= rd_lat_max;
                    8'h34: rd_data <= wr_lat_sum;
                    8'h38: rd_data <= wr_lat_max;
                    8'h3C: rd_data <= refresh_busy_cycles;
                    8'h40: rd_data <= beats;
                    8'h44: rd_data <= 32'd0;
                    8'h48: rd_data <= refresh_overflow;
                    default: rd_data <= 32'hDEAD0000;
                endcase
            end
        end
    end
endmodule

module ddr_perf_counters (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clear,
    input  wire        rd_accept,
    input  wire        wr_accept,
    input  wire        rd_done,
    input  wire        wr_done,
    input  wire        beat_done,
    input  wire        row_hit,
    input  wire        row_miss,
    input  wire        row_conflict,
    input  wire        refresh_busy,
    input  wire        stall,
    output reg  [31:0] rd_bursts,
    output reg  [31:0] wr_bursts,
    output reg  [31:0] completed,
    output reg  [31:0] beats,
    output reg  [31:0] row_hit_count,
    output reg  [31:0] row_miss_count,
    output reg  [31:0] row_conflict_count,
    output reg  [31:0] refresh_busy_cycles,
    output reg  [31:0] stall_cycles,
    output reg  [31:0] total_cycles,
    output reg  [31:0] rd_lat_sum,
    output reg  [31:0] rd_lat_max,
    output reg  [31:0] wr_lat_sum,
    output reg  [31:0] wr_lat_max
);
    reg [31:0] rd_lat, wr_lat;
    reg        rd_pend, wr_pend;

    wire [31:0] rd_lat_now = rd_lat + 1;
    wire [31:0] wr_lat_now = wr_lat + 1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_bursts <= 0; wr_bursts <= 0; completed <= 0; beats <= 0;
            row_hit_count <= 0; row_miss_count <= 0; row_conflict_count <= 0;
            refresh_busy_cycles <= 0; stall_cycles <= 0; total_cycles <= 0;
            rd_lat_sum <= 0; rd_lat_max <= 0; wr_lat_sum <= 0; wr_lat_max <= 0;
            rd_lat <= 0; wr_lat <= 0; rd_pend <= 1'b0; wr_pend <= 1'b0;
        end else if (clear) begin
            rd_bursts <= 0; wr_bursts <= 0; completed <= 0; beats <= 0;
            row_hit_count <= 0; row_miss_count <= 0; row_conflict_count <= 0;
            refresh_busy_cycles <= 0; stall_cycles <= 0; total_cycles <= 0;
            rd_lat_sum <= 0; rd_lat_max <= 0; wr_lat_sum <= 0; wr_lat_max <= 0;

            rd_lat <= rd_pend ? rd_lat + 1 : 0;
            wr_lat <= wr_pend ? wr_lat + 1 : 0;
        end else begin
            total_cycles <= total_cycles + 1;
            if (beat_done)    beats               <= beats + 1;
            if (row_hit)      row_hit_count       <= row_hit_count + 1;
            if (row_miss)     row_miss_count      <= row_miss_count + 1;
            if (row_conflict) row_conflict_count  <= row_conflict_count + 1;
            if (refresh_busy) refresh_busy_cycles <= refresh_busy_cycles + 1;
            if (stall)        stall_cycles        <= stall_cycles + 1;
            if (rd_done || wr_done)
                completed <= completed + (rd_done ? 1 : 0) + (wr_done ? 1 : 0);

            if (rd_done && rd_pend) begin
                rd_lat_sum <= rd_lat_sum + rd_lat_now;
                if (rd_lat_now > rd_lat_max) rd_lat_max <= rd_lat_now;
            end
            if (rd_accept) begin
                rd_bursts <= rd_bursts + 1;
                rd_pend   <= 1'b1;
                rd_lat    <= 0;
            end else if (rd_done) begin
                rd_pend   <= 1'b0;
                rd_lat    <= 0;
            end else if (rd_pend) begin
                rd_lat    <= rd_lat + 1;
            end

            if (wr_done && wr_pend) begin
                wr_lat_sum <= wr_lat_sum + wr_lat_now;
                if (wr_lat_now > wr_lat_max) wr_lat_max <= wr_lat_now;
            end
            if (wr_accept) begin
                wr_bursts <= wr_bursts + 1;
                wr_pend   <= 1'b1;
                wr_lat    <= 0;
            end else if (wr_done) begin
                wr_pend   <= 1'b0;
                wr_lat    <= 0;
            end else if (wr_pend) begin
                wr_lat    <= wr_lat + 1;
            end
        end
    end
endmodule

module ddr_controller_top #(
    parameter AW            = 32,
    parameter DW            = `DDR4_DATA_W,
    parameter SW            = `DDR4_STRB_W,
    parameter IDW           = 4,
    parameter [31:0] MEM_BYTES = `DDR4_MEM_BYTES,
    parameter QD            = 16,
    parameter QI_W          = 4,
    parameter [0:0] DEFAULT_POLICY = 1'b1,
    parameter [7:0] DEFAULT_STARVE = 8'd64,

    parameter BYTE_BITS = `DDR4_BYTE_BITS,
    parameter COL_BITS  = `DDR4_COL_BITS,
    parameter BA_BITS   = `DDR4_BA_BITS,
    parameter BG_BITS   = `DDR4_BG_BITS,
    parameter ROW_BITS  = `DDR4_ROW_BITS,

    parameter T_RCD     = `DDR4_T_RCD,
    parameter T_RP      = `DDR4_T_RP,
    parameter T_RAS     = `DDR4_T_RAS,
    parameter T_RC      = `DDR4_T_RC,
    parameter T_RRD_S   = `DDR4_T_RRD_S,
    parameter T_RRD_L   = `DDR4_T_RRD_L,
    parameter T_FAW     = `DDR4_T_FAW,
    parameter T_RTP     = `DDR4_T_RTP,
    parameter T_WR2PRE  = `DDR4_T_WR2PRE,
    parameter T_WR2RD_S = `DDR4_T_WR2RD_S,
    parameter T_WR2RD_L = `DDR4_T_WR2RD_L,
    parameter T_RD2WR   = `DDR4_T_RD2WR,
    parameter T_CCD_S   = `DDR4_T_CCD_S,
    parameter T_CCD_L   = `DDR4_T_CCD_L,
    parameter T_RFC     = `DDR4_T_RFC,
    parameter T_REFI    = `DDR4_T_REFI,
    parameter T_RESET   = `DDR4_T_RESET,
    parameter T_CKE     = `DDR4_T_CKE,
    parameter T_XPR     = `DDR4_T_XPR,
    parameter T_MRD     = `DDR4_T_MRD,
    parameter T_MOD     = `DDR4_T_MOD,
    parameter T_ZQINIT  = `DDR4_T_ZQINIT
)(
    input  wire              clk,
    input  wire              rst_n,

    input  wire [IDW-1:0]    s_awid,
    input  wire [AW-1:0]     s_awaddr,
    input  wire [7:0]        s_awlen,
    input  wire [2:0]        s_awsize,
    input  wire [1:0]        s_awburst,
    input  wire              s_awvalid,
    output wire              s_awready,
    input  wire [DW-1:0]     s_wdata,
    input  wire [SW-1:0]     s_wstrb,
    input  wire              s_wlast,
    input  wire              s_wvalid,
    output wire              s_wready,
    output wire [IDW-1:0]    s_bid,
    output wire [1:0]        s_bresp,
    output wire              s_bvalid,
    input  wire              s_bready,
    input  wire [IDW-1:0]    s_arid,
    input  wire [AW-1:0]     s_araddr,
    input  wire [7:0]        s_arlen,
    input  wire [2:0]        s_arsize,
    input  wire [1:0]        s_arburst,
    input  wire              s_arvalid,
    output wire              s_arready,
    output wire [IDW-1:0]    s_rid,
    output wire [DW-1:0]     s_rdata,
    output wire [1:0]        s_rresp,
    output wire              s_rlast,
    output wire              s_rvalid,
    input  wire              s_rready,

    input  wire              reg_wr_valid,
    input  wire [7:0]        reg_wr_addr,
    input  wire [31:0]       reg_wr_data,
    input  wire              reg_rd_valid,
    input  wire [7:0]        reg_rd_addr,
    output wire [31:0]       reg_rd_data,
    output wire              reg_rd_data_valid,

    output wire              phy_reset_n,
    output wire              phy_cke,
    output wire              phy_cmd_valid,
    output wire [`DDR_CMD_W-1:0] phy_cmd,
    output wire [BG_BITS-1:0]  phy_bg,
    output wire [BA_BITS-1:0]  phy_ba,
    output wire [ROW_BITS-1:0] phy_row,
    output wire [COL_BITS-1:0] phy_col,
    output wire [DW-1:0]     phy_wdata,
    output wire [SW-1:0]     phy_wstrb,
    output wire [3:0]        phy_tag,
    input  wire              phy_rvalid,
    input  wire [DW-1:0]     phy_rdata,
    input  wire [3:0]        phy_rtag,

    output wire              init_done,
    output wire              refresh_active
);
    localparam NB   = 1 << (BG_BITS + BA_BITS);
    localparam BI_W = BG_BITS + BA_BITS;
    localparam NG   = 1 << BG_BITS;

    wire [31:0] config_reg;
    wire        perf_clear;
    wire        cfg_policy  = config_reg[0];
    wire        cfg_ref_en  = config_reg[1];
    wire [7:0]  cfg_starve  = config_reg[15:8];

    wire          push_valid, push_ready, push_wr;
    wire [AW-1:0] push_addr;
    wire [DW-1:0] push_data;
    wire [SW-1:0] push_strb;
    wire [3:0]    push_tag;
    wire          wr_issued;
    wire          ret_valid;
    wire [DW-1:0] ret_data;
    wire [3:0]    ret_tag;
    wire          ev_rd_start, ev_wr_start, ev_rd_done, ev_wr_done;

    ddr_axi_frontend #(.AW(AW), .DW(DW), .SW(SW), .IDW(IDW), .OFF_BITS(28),
                       .MEM_BYTES(MEM_BYTES)) u_front (
        .clk(clk), .rst_n(rst_n),
        .s_awid(s_awid), .s_awaddr(s_awaddr), .s_awlen(s_awlen), .s_awsize(s_awsize),
        .s_awburst(s_awburst), .s_awvalid(s_awvalid), .s_awready(s_awready),
        .s_wdata(s_wdata), .s_wstrb(s_wstrb), .s_wlast(s_wlast), .s_wvalid(s_wvalid),
        .s_wready(s_wready), .s_bid(s_bid), .s_bresp(s_bresp), .s_bvalid(s_bvalid),
        .s_bready(s_bready), .s_arid(s_arid), .s_araddr(s_araddr), .s_arlen(s_arlen),
        .s_arsize(s_arsize), .s_arburst(s_arburst), .s_arvalid(s_arvalid),
        .s_arready(s_arready), .s_rid(s_rid), .s_rdata(s_rdata), .s_rresp(s_rresp),
        .s_rlast(s_rlast), .s_rvalid(s_rvalid), .s_rready(s_rready),
        .push_valid(push_valid), .push_ready(push_ready), .push_wr(push_wr),
        .push_addr(push_addr), .push_data(push_data), .push_strb(push_strb),
        .push_tag(push_tag), .wr_issued(wr_issued),
        .ret_valid(ret_valid), .ret_data(ret_data), .ret_tag(ret_tag),
        .ev_rd_start(ev_rd_start), .ev_wr_start(ev_wr_start),
        .ev_rd_done(ev_rd_done), .ev_wr_done(ev_wr_done)
    );

    wire [ROW_BITS-1:0] m_row;
    wire [BG_BITS-1:0]  m_bg;
    wire [BA_BITS-1:0]  m_ba;
    wire [BI_W-1:0]     m_bank;
    wire [COL_BITS-1:0] m_col;

    ddr_addr_mapper #(.AW(AW), .BYTE_BITS(BYTE_BITS), .COL_BITS(COL_BITS),
                      .BA_BITS(BA_BITS), .BG_BITS(BG_BITS), .ROW_BITS(ROW_BITS)) u_map (
        .addr(push_addr), .row(m_row), .bg(m_bg), .ba(m_ba),
        .bank_idx(m_bank), .col(m_col)
    );

    wire                     issue_valid;
    wire [`DDR_CMD_W-1:0]    issue_cmd;
    wire [BI_W-1:0]          issue_bank;
    wire [ROW_BITS-1:0]      issue_row;
    wire [NB-1:0]            open_bits;
    wire [NB*ROW_BITS-1:0]   open_rows;
    wire [NB-1:0]            can_act, can_rd, can_wr, can_pre;
    wire                     can_prea, can_ref;

    ddr_bank_tracker #(.NB(NB), .BI_W(BI_W), .ROW_BITS(ROW_BITS)) u_banks (
        .clk(clk), .rst_n(rst_n),
        .issue_valid(issue_valid), .issue_cmd(issue_cmd),
        .issue_bank(issue_bank), .issue_row(issue_row),
        .open_bits(open_bits), .open_rows(open_rows)
    );

    ddr_timing_guard #(.NB(NB), .BI_W(BI_W), .BA_BITS(BA_BITS), .NG(NG), .CW(12),
        .T_RCD(T_RCD), .T_RP(T_RP), .T_RAS(T_RAS), .T_RC(T_RC),
        .T_RRD_S(T_RRD_S), .T_RRD_L(T_RRD_L), .T_FAW(T_FAW), .T_RTP(T_RTP),
        .T_WR2PRE(T_WR2PRE), .T_WR2RD_S(T_WR2RD_S), .T_WR2RD_L(T_WR2RD_L),
        .T_RD2WR(T_RD2WR), .T_CCD_S(T_CCD_S), .T_CCD_L(T_CCD_L),
        .T_RFC(T_RFC)) u_guard (
        .clk(clk), .rst_n(rst_n),
        .issue_valid(issue_valid), .issue_cmd(issue_cmd), .issue_bank(issue_bank),
        .open_bits(open_bits),
        .can_act(can_act), .can_rd(can_rd), .can_wr(can_wr), .can_pre(can_pre),
        .can_prea(can_prea), .can_ref(can_ref)
    );

    wire                  sched_hold, sel_valid, sel_ack, q_empty;
    wire [`DDR_CMD_W-1:0] sel_cmd;
    wire [BI_W-1:0]       sel_bank;
    wire [ROW_BITS-1:0]   sel_row;
    wire [COL_BITS-1:0]   sel_col;
    wire [DW-1:0]         sel_data;
    wire [SW-1:0]         sel_strb;
    wire [3:0]            sel_tag;
    wire [1:0]            sel_class;
    wire [QI_W:0]         q_count;

    ddr_scheduler #(.QD(QD), .QI_W(QI_W), .NB(NB), .BI_W(BI_W), .ROW_BITS(ROW_BITS),
                    .COL_BITS(COL_BITS), .DW(DW), .SW(SW), .TAG_W(4), .AGE_W(16)) u_sched (
        .clk(clk), .rst_n(rst_n),
        .policy(cfg_policy), .starve_limit(cfg_starve), .hold(sched_hold),
        .push_valid(push_valid), .push_ready(push_ready), .push_wr(push_wr),
        .push_bank(m_bank), .push_row(m_row), .push_col(m_col),
        .push_data(push_data), .push_strb(push_strb), .push_tag(push_tag),
        .open_bits(open_bits), .open_rows(open_rows),
        .can_act(can_act), .can_rd(can_rd), .can_wr(can_wr), .can_pre(can_pre),
        .sel_valid(sel_valid), .sel_cmd(sel_cmd), .sel_bank(sel_bank),
        .sel_row(sel_row), .sel_col(sel_col), .sel_data(sel_data),
        .sel_strb(sel_strb), .sel_tag(sel_tag), .sel_class(sel_class),
        .issue_ack(sel_ack), .q_count(q_count), .q_empty(q_empty)
    );

    wire                  init_cmd_valid;
    wire [`DDR_CMD_W-1:0] init_cmd;
    wire [BI_W-1:0]       init_bank;
    wire [ROW_BITS-1:0]   init_opcode;
    wire                  init_busy;
    wire                  c_reset_n, c_cke;

    ddr_init_fsm #(.BI_W(BI_W), .ROW_BITS(ROW_BITS), .T_RESET(T_RESET), .T_CKE(T_CKE),
                   .T_XPR(T_XPR), .T_MRD(T_MRD), .T_MOD(T_MOD), .T_ZQINIT(T_ZQINIT),
                   .MR0(`DDR4_MR0), .MR1(`DDR4_MR1), .MR2(`DDR4_MR2), .MR3(`DDR4_MR3),
                   .MR4(`DDR4_MR4), .MR5(`DDR4_MR5), .MR6(`DDR4_MR6)) u_init (
        .clk(clk), .rst_n(rst_n), .start(1'b1),
        .phy_reset_n(c_reset_n), .phy_cke(c_cke),
        .cmd_valid(init_cmd_valid), .cmd(init_cmd), .cmd_bank(init_bank),
        .cmd_opcode(init_opcode), .init_done(init_done), .init_busy(init_busy)
    );

    wire        refresh_req, refresh_urgent, refresh_grant, refresh_done, refresh_busy;
    wire [31:0] refresh_count, refresh_overflow;
    wire [3:0]  refresh_owed;

    ddr_refresh_manager #(.T_REFI(T_REFI), .MAX_OWED(`DDR4_REF_POSTPONE), .URGENT(4)) u_ref (
        .clk(clk), .rst_n(rst_n), .enable(init_done && cfg_ref_en),
        .refresh_grant(refresh_grant), .refresh_done(refresh_done),
        .refresh_req(refresh_req), .refresh_urgent(refresh_urgent),
        .refresh_busy(refresh_busy), .refresh_count(refresh_count),
        .owed(refresh_owed), .overflow_count(refresh_overflow)
    );

    wire [`DDR_CMD_W-1:0] c_cmd;
    wire                  c_cmd_valid;
    wire [BG_BITS-1:0]    c_bg;
    wire [BA_BITS-1:0]    c_ba;
    wire [ROW_BITS-1:0]   c_row;
    wire [COL_BITS-1:0]   c_col;
    wire [DW-1:0]         c_wdata;
    wire [SW-1:0]         c_wstrb;
    wire [3:0]            c_tag;

    ddr_command_issuer #(.NB(NB), .BI_W(BI_W), .BA_BITS(BA_BITS), .BG_BITS(BG_BITS),
                         .ROW_BITS(ROW_BITS), .COL_BITS(COL_BITS), .DW(DW), .SW(SW),
                         .TAG_W(4)) u_issue (
        .clk(clk), .rst_n(rst_n),
        .init_done(init_done), .init_cmd_valid(init_cmd_valid), .init_cmd(init_cmd),
        .init_bank(init_bank), .init_opcode(init_opcode),
        .refresh_req(refresh_req), .refresh_urgent(refresh_urgent),
        .refresh_grant(refresh_grant), .refresh_done(refresh_done),
        .refresh_active(refresh_active),
        .q_empty(q_empty), .sched_hold(sched_hold),
        .sel_valid(sel_valid), .sel_cmd(sel_cmd), .sel_bank(sel_bank),
        .sel_row(sel_row), .sel_col(sel_col), .sel_data(sel_data),
        .sel_strb(sel_strb), .sel_tag(sel_tag), .sel_ack(sel_ack),
        .open_bits(open_bits), .can_prea(can_prea), .can_ref(can_ref),
        .issue_valid(issue_valid), .issue_cmd(issue_cmd),
        .issue_bank(issue_bank), .issue_row(issue_row),
        .phy_cmd_valid(c_cmd_valid), .phy_cmd(c_cmd), .phy_bg(c_bg), .phy_ba(c_ba),
        .phy_row(c_row), .phy_col(c_col), .phy_wdata(c_wdata), .phy_wstrb(c_wstrb),
        .phy_tag(c_tag)
    );

    assign wr_issued = issue_valid && (issue_cmd == `DDR_CMD_WR);

    wire          p_rvalid;
    wire [DW-1:0] p_rdata;
    wire [3:0]    p_rtag;

    ddr_phy_if #(.BG_BITS(BG_BITS), .BA_BITS(BA_BITS), .ROW_BITS(ROW_BITS),
                 .COL_BITS(COL_BITS), .DW(DW), .SW(SW), .TAG_W(4)) u_phy (
        .ctrl_reset_n(c_reset_n), .ctrl_cke(c_cke),
        .ctrl_cmd_valid(c_cmd_valid), .ctrl_cmd(c_cmd), .ctrl_bg(c_bg), .ctrl_ba(c_ba),
        .ctrl_row(c_row), .ctrl_col(c_col), .ctrl_wdata(c_wdata), .ctrl_wstrb(c_wstrb),
        .ctrl_tag(c_tag),
        .ctrl_rvalid(p_rvalid), .ctrl_rdata(p_rdata), .ctrl_rtag(p_rtag),
        .phy_reset_n(phy_reset_n), .phy_cke(phy_cke),
        .phy_cmd_valid(phy_cmd_valid), .phy_cmd(phy_cmd), .phy_bg(phy_bg), .phy_ba(phy_ba),
        .phy_row(phy_row), .phy_col(phy_col), .phy_wdata(phy_wdata), .phy_wstrb(phy_wstrb),
        .phy_tag(phy_tag),
        .phy_rvalid(phy_rvalid), .phy_rdata(phy_rdata), .phy_rtag(phy_rtag)
    );

    ddr_read_path #(.DATA_WIDTH(DW), .ID_WIDTH(4)) u_rpath (
        .clk(clk), .rst_n(rst_n),
        .phy_rvalid(p_rvalid), .phy_rdata(p_rdata), .phy_rid(p_rtag), .phy_rready(),
        .rvalid(ret_valid), .rdata(ret_data), .rid(ret_tag), .rready(1'b1)
    );

    wire col_issue = sel_ack && ((sel_cmd == `DDR_CMD_RD) || (sel_cmd == `DDR_CMD_WR));
    wire stall     = init_done && !q_empty && !issue_valid && !refresh_active;

    wire [31:0] p_rd_bursts, p_wr_bursts, p_completed, p_beats, p_hits, p_misses,
                p_conflicts, p_ref_busy, p_stall, p_total, p_rd_sum, p_rd_max,
                p_wr_sum, p_wr_max;

    ddr_perf_counters u_perf (
        .clk(clk), .rst_n(rst_n), .clear(perf_clear),
        .rd_accept(ev_rd_start), .wr_accept(ev_wr_start),
        .rd_done(ev_rd_done), .wr_done(ev_wr_done),
        .beat_done(col_issue),
        .row_hit(col_issue && (sel_class == 2'd0)),
        .row_miss(col_issue && (sel_class == 2'd1)),
        .row_conflict(col_issue && (sel_class == 2'd2)),
        .refresh_busy(refresh_active), .stall(stall),
        .rd_bursts(p_rd_bursts), .wr_bursts(p_wr_bursts), .completed(p_completed),
        .beats(p_beats), .row_hit_count(p_hits), .row_miss_count(p_misses),
        .row_conflict_count(p_conflicts), .refresh_busy_cycles(p_ref_busy),
        .stall_cycles(p_stall), .total_cycles(p_total),
        .rd_lat_sum(p_rd_sum), .rd_lat_max(p_rd_max),
        .wr_lat_sum(p_wr_sum), .wr_lat_max(p_wr_max)
    );

    ddr_ctrl_regs #(.DEFAULT_POLICY(DEFAULT_POLICY), .DEFAULT_STARVE(DEFAULT_STARVE)) u_regs (
        .clk(clk), .rst_n(rst_n),
        .wr_valid(reg_wr_valid), .wr_addr(reg_wr_addr), .wr_data(reg_wr_data),
        .rd_valid(reg_rd_valid), .rd_addr(reg_rd_addr),
        .rd_data(reg_rd_data), .rd_data_valid(reg_rd_data_valid),
        .config_reg(config_reg), .perf_clear(perf_clear),
        .init_done(init_done), .refresh_busy(refresh_busy), .queue_empty(q_empty),
        .refresh_owed(refresh_owed), .refresh_count(refresh_count),
        .refresh_overflow(refresh_overflow), .completed(p_completed),
        .rd_bursts(p_rd_bursts), .wr_bursts(p_wr_bursts),
        .row_hits(p_hits), .row_misses(p_misses), .row_conflicts(p_conflicts),
        .stall_cycles(p_stall), .total_cycles(p_total),
        .rd_lat_sum(p_rd_sum), .rd_lat_max(p_rd_max),
        .wr_lat_sum(p_wr_sum), .wr_lat_max(p_wr_max),
        .refresh_busy_cycles(p_ref_busy), .beats(p_beats)
    );
endmodule
