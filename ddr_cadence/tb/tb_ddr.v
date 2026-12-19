`timescale 1ns/1ps

// quick test for ddr_controller.v with a small ddr4 model

module tb_ddr;

    localparam CL      = 17;
    localparam T_RCD   = 17;
    localparam T_RP    = 17;
    localparam T_RAS   = 39;
    localparam T_RFC   = 420;

    localparam C_ACT = 4'd1, C_RD = 4'd2, C_WR = 4'd3, C_PRE = 4'd4,
               C_REF = 4'd5, C_MRS = 4'd6, C_ZQ = 4'd7, C_PREA = 4'd8;

    reg clk = 1'b0;
    always #5 clk = ~clk;
    reg rst_n = 1'b0;

    reg  [31:0] awaddr = 0, araddr = 0;
    reg  [7:0]  awlen = 0, arlen = 0;
    reg         awvalid = 0, wvalid = 0, wlast = 0, bready = 0, arvalid = 0, rready = 0;
    reg  [63:0] wdata = 0;
    reg  [7:0]  wstrb = 0;
    wire        awready, wready, bvalid, arready, rvalid, rlast;
    wire [1:0]  bresp, rresp;
    wire [63:0] rdata;
    wire [3:0]  bid, rid;

    reg         reg_wr_valid = 0, reg_rd_valid = 0;
    reg  [7:0]  reg_wr_addr = 0, reg_rd_addr = 0;
    reg  [31:0] reg_wr_data = 0;
    wire [31:0] reg_rd_data;
    wire        reg_rd_data_valid;

    wire        phy_reset_n, phy_cke, phy_cmd_valid;
    wire [3:0]  phy_cmd, phy_tag;
    wire [0:0]  phy_bg;
    wire [1:0]  phy_ba;
    wire [15:0] phy_row;
    wire [9:0]  phy_col;
    wire [63:0] phy_wdata;
    wire [7:0]  phy_wstrb;
    reg         phy_rvalid = 0;
    reg  [63:0] phy_rdata = 0;
    reg  [3:0]  phy_rtag = 0;
    wire        init_done, refresh_active;

    // short power-up wait for sim only (the GLS netlist is synthesized with it)
`ifdef GLS
    ddr_controller_top dut (
`else
    ddr_controller_top #(.T_RESET(200), .T_CKE(500)) dut (
`endif
        .clk(clk), .rst_n(rst_n),
        .s_awid(4'd1), .s_awaddr(awaddr), .s_awlen(awlen), .s_awsize(3'd3),
        .s_awburst(2'b01), .s_awvalid(awvalid), .s_awready(awready),
        .s_wdata(wdata), .s_wstrb(wstrb), .s_wlast(wlast), .s_wvalid(wvalid),
        .s_wready(wready), .s_bid(bid), .s_bresp(bresp), .s_bvalid(bvalid),
        .s_bready(bready), .s_arid(4'd2), .s_araddr(araddr), .s_arlen(arlen),
        .s_arsize(3'd3), .s_arburst(2'b01), .s_arvalid(arvalid), .s_arready(arready),
        .s_rid(rid), .s_rdata(rdata), .s_rresp(rresp), .s_rlast(rlast),
        .s_rvalid(rvalid), .s_rready(rready),
        .reg_wr_valid(reg_wr_valid), .reg_wr_addr(reg_wr_addr), .reg_wr_data(reg_wr_data),
        .reg_rd_valid(reg_rd_valid), .reg_rd_addr(reg_rd_addr),
        .reg_rd_data(reg_rd_data), .reg_rd_data_valid(reg_rd_data_valid),
        .phy_reset_n(phy_reset_n), .phy_cke(phy_cke), .phy_cmd_valid(phy_cmd_valid),
        .phy_cmd(phy_cmd), .phy_bg(phy_bg), .phy_ba(phy_ba), .phy_row(phy_row),
        .phy_col(phy_col), .phy_wdata(phy_wdata), .phy_wstrb(phy_wstrb), .phy_tag(phy_tag),
        .phy_rvalid(phy_rvalid), .phy_rdata(phy_rdata), .phy_rtag(phy_rtag),
        .init_done(init_done), .refresh_active(refresh_active)
    );

    // word index = byte offset [19:3]
    reg  [63:0] mem    [0:131071];
    reg  [63:0] shadow [0:131071];
    reg         rq_v [0:31];
    reg  [63:0] rq_d [0:31];
    reg  [3:0]  rq_t [0:31];
    reg         bank_open [0:7];
    reg  [15:0] bank_row  [0:7];
    integer     t_act [0:7];
    integer     t_pre [0:7];
    integer     t_ref, cyc, model_err;
    integer     n_act, n_rd, n_wr, n_pre, n_ref;
    integer     k, b, slot;
    reg  [16:0] widx;

    initial begin
        cyc = 0; model_err = 0; t_ref = -100000;
        n_act = 0; n_rd = 0; n_wr = 0; n_pre = 0; n_ref = 0;
        for (k = 0; k < 131072; k = k + 1) begin mem[k] = 64'd0; shadow[k] = 64'd0; end
        for (k = 0; k < 32; k = k + 1) begin rq_v[k] = 1'b0; rq_d[k] = 64'd0; rq_t[k] = 4'd0; end
        for (k = 0; k < 8; k = k + 1) begin
            bank_open[k] = 1'b0; bank_row[k] = 16'd0; t_act[k] = -100000; t_pre[k] = -100000;
        end
    end

    task model_error;
        input [8*32-1:0] what;
        begin
            model_err = model_err + 1;
            $display("[%0t] MODEL ERROR: %0s (bank %0d row %0h col %0h)",
                     $time, what, {phy_bg, phy_ba}, phy_row, phy_col);
        end
    endtask

    always @(posedge clk) begin
        cyc = cyc + 1;

        slot = cyc % 32;
        phy_rvalid <= rq_v[slot];
        phy_rdata  <= rq_d[slot];
        phy_rtag   <= rq_t[slot];
        rq_v[slot] = 1'b0;

        if (phy_cmd_valid) begin
            b    = {phy_bg, phy_ba};
            widx = {phy_row[3:0], phy_bg, phy_ba, phy_col};
            case (phy_cmd)
                C_ACT: begin
                    n_act = n_act + 1;
                    if (bank_open[b])            model_error("ACT to an open bank");
                    if (cyc - t_pre[b] < T_RP)   model_error("tRP violated");
                    if (cyc - t_ref < T_RFC)     model_error("tRFC violated");
                    bank_open[b] = 1'b1; bank_row[b] = phy_row; t_act[b] = cyc;
                end
                C_RD, C_WR: begin
                    if (!bank_open[b])               model_error("RD/WR to a closed bank");
                    else if (bank_row[b] != phy_row) model_error("RD/WR to the wrong row");
                    if (cyc - t_act[b] < T_RCD)      model_error("tRCD violated");
                    if (phy_cmd == C_RD) begin
                        n_rd = n_rd + 1;
                        slot = (cyc + CL) % 32;
                        rq_v[slot] = 1'b1; rq_d[slot] = mem[widx]; rq_t[slot] = phy_tag;
                    end else begin
                        n_wr = n_wr + 1;
                        for (k = 0; k < 8; k = k + 1)
                            if (phy_wstrb[k]) mem[widx][k*8 +: 8] = phy_wdata[k*8 +: 8];
                    end
                end
                C_PRE: begin
                    n_pre = n_pre + 1;
                    if (bank_open[b] && (cyc - t_act[b] < T_RAS)) model_error("tRAS violated");
                    bank_open[b] = 1'b0; t_pre[b] = cyc;
                end
                C_PREA: begin
                    n_pre = n_pre + 1;
                    for (k = 0; k < 8; k = k + 1) begin
                        if (bank_open[k] && (cyc - t_act[k] < T_RAS)) model_error("tRAS violated (PREA)");
                        bank_open[k] = 1'b0; t_pre[k] = cyc;
                    end
                end
                C_REF: begin
                    n_ref = n_ref + 1;
                    for (k = 0; k < 8; k = k + 1)
                        if (bank_open[k]) model_error("REF with a bank open");
                    t_ref = cyc;
                end
                C_MRS, C_ZQ: ;
                default: model_error("unknown command");
            endcase
        end
    end

    reg  [63:0] wbuf [0:15];
    reg  [7:0]  sbuf [0:15];
    reg  [63:0] rbuf [0:15];
    integer     errors = 0, checks = 0;

    task axi_write;
        input [31:0] addr;
        input [7:0]  len;
        integer i, j;
        begin
            @(negedge clk);
            awaddr = addr; awlen = len; awvalid = 1'b1;
            #1 while (!awready) begin @(negedge clk); #1; end
            @(negedge clk);
            awvalid = 1'b0;
            for (i = 0; i <= len; i = i + 1) begin
                wdata = wbuf[i]; wstrb = sbuf[i]; wlast = (i == len); wvalid = 1'b1;
                #1 while (!wready) begin @(negedge clk); #1; end
                @(negedge clk);
            end
            wvalid = 1'b0; wlast = 1'b0; bready = 1'b1;
            #1 while (!bvalid) begin @(negedge clk); #1; end
            checks = checks + 1;
            if (bresp != 2'b00) begin
                errors = errors + 1;
                $display("[%0t] ERROR: write %h got BRESP %0d", $time, addr, bresp);
            end else begin
                for (i = 0; i <= len; i = i + 1)
                    for (j = 0; j < 8; j = j + 1)
                        if (sbuf[i][j]) shadow[addr[19:3] + i][j*8 +: 8] = wbuf[i][j*8 +: 8];
            end
            if (bid != 4'd1) begin
                errors = errors + 1;
                $display("[%0t] ERROR: BID %0d, expected 1", $time, bid);
            end
            @(negedge clk);
            bready = 1'b0;
        end
    endtask

    task axi_read_check;
        input [31:0] addr;
        input [7:0]  len;
        integer i;
        begin
            @(negedge clk);
            araddr = addr; arlen = len; arvalid = 1'b1;
            #1 while (!arready) begin @(negedge clk); #1; end
            @(negedge clk);
            arvalid = 1'b0; rready = 1'b1;
            i = 0;
            while (i <= len) begin
                #1;
                if (rvalid) begin
                    rbuf[i] = rdata;
                    checks  = checks + 1;
                    if (rresp != 2'b00 || rid != 4'd2 || rlast != (i == len)) begin
                        errors = errors + 1;
                        $display("[%0t] ERROR: read %h beat %0d resp %0d rid %0d rlast %0d",
                                 $time, addr, i, rresp, rid, rlast);
                    end
                    if (rdata !== shadow[addr[19:3] + i]) begin
                        errors = errors + 1;
                        $display("[%0t] ERROR: read %h beat %0d got %h expected %h",
                                 $time, addr, i, rdata, shadow[addr[19:3] + i]);
                    end
                    i = i + 1;
                end
                @(negedge clk);
            end
            rready = 1'b0;
        end
    endtask

    task reg_read;
        input  [7:0]  addr;
        output [31:0] data;
        begin
            @(negedge clk);
            reg_rd_valid = 1'b1; reg_rd_addr = addr;
            @(negedge clk);
            reg_rd_valid = 1'b0;
            #1 data = reg_rd_data;
        end
    endtask

    task fill;
        input [7:0]  len;
        input [31:0] seed;
        integer i;
        begin
            for (i = 0; i <= len; i = i + 1) begin
                wbuf[i] = {seed + i, ~(seed + i)};
                sbuf[i] = 8'hFF;
            end
        end
    endtask

    reg [31:0] v, hits, misses, conflicts;
    integer    wait_cycles;

    initial begin
`ifdef GLS
        $dumpfile("tb_ddr_gls.vcd");
`else
        $dumpfile("tb_ddr.vcd");
`endif
        $dumpvars(0, tb_ddr);
`ifdef SDF
        $sdf_annotate("outputs/ddr_controller.sdf", dut);
`endif

        repeat (5) @(posedge clk);
        @(negedge clk) rst_n = 1'b1;

        wait_cycles = 0;
        while (!init_done && wait_cycles < 20000) begin
            @(posedge clk); wait_cycles = wait_cycles + 1;
        end
        checks = checks + 1;
        if (!init_done) begin
            errors = errors + 1;
            $display("ERROR: init_done never came");
        end else
            $display("[%0t] 1. init done after %0d cycles", $time, wait_cycles);

        fill(0, 32'h1111_0000);
        axi_write(32'h0000_0000, 0);
        axi_read_check(32'h0000_0000, 0);
        $display("[%0t] 2. single-beat write/read done", $time);

        fill(7, 32'h2222_0000);
        axi_write(32'h0000_0100, 7);
        axi_read_check(32'h0000_0100, 7);
        $display("[%0t] 3. 8-beat burst done", $time);

        fill(3, 32'h3333_0000);
        axi_write(32'h0001_0000, 3);
        axi_read_check(32'h0000_0100, 7);
        axi_read_check(32'h0001_0000, 3);
        $display("[%0t] 4. row-conflict traffic done", $time);

        fill(1, 32'h4444_0000);
        axi_write(32'h0000_2000, 1);
        axi_read_check(32'h0000_2000, 1);
        $display("[%0t] 5. second bank done", $time);

        wbuf[0] = 64'hFFFF_FFFF_AAAA_5555;
        sbuf[0] = 8'h0F;
        axi_write(32'h0000_0000, 0);
        axi_read_check(32'h0000_0000, 0);
        $display("[%0t] 6. partial write done", $time);

        reg_read(8'h04, v);
        checks = checks + 1;
        if (v[0] !== 1'b1) begin errors = errors + 1; $display("ERROR: STATUS.init_done = 0"); end
        reg_read(8'h18, hits);
        reg_read(8'h1C, misses);
        reg_read(8'h20, conflicts);
        $display("[%0t] 7. counters: row hits %0d, misses %0d, conflicts %0d",
                 $time, hits, misses, conflicts);
        checks = checks + 1;
        if (conflicts == 0) begin errors = errors + 1; $display("ERROR: expected row conflicts"); end

        repeat (20) @(posedge clk);
        $display("--------------------------------------------------------");
        $display(" DRAM commands: ACT %0d  RD %0d  WR %0d  PRE %0d  REF %0d",
                 n_act, n_rd, n_wr, n_pre, n_ref);
        $display(" checks %0d, errors %0d, model errors %0d", checks, errors, model_err);
        if (errors + model_err == 0) $display(" RESULT: PASS");
        else                         $display(" RESULT: FAIL (%0d)", errors + model_err);
        $display("--------------------------------------------------------");
        $finish;
    end

    initial begin
        #5_000_000;
        $display(" RESULT: FAIL (timeout)");
        $finish;
    end
endmodule
