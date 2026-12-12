`timescale 1ns/1ps
// 册从测试台：主机相位激励 + 断言 + ROW 导出
module tb_apb_reg;
    reg         pclk;
    reg         preset_n;
    reg         psel;
    reg         penable;
    reg         pwrite;
    reg  [31:0] paddr;
    reg  [31:0] pwdata;
    reg  [3:0]  pstrb;
    wire [31:0] prdata;
    wire        pready;
    wire        pslverr;
    wire [31:0] reg_id, reg_ver, reg_status, reg_ctrl;
    wire [31:0] reg_data0, reg_data1, reg_count, reg_flags, reg_shadow;
    wire [31:0] reg_window, reg_mask, reg_aux0, reg_aux1, reg_aux2, reg_scratch, reg_magic;

    integer fail_count;
    integer row_i;
    integer k;
    reg [31:0] rtmp;
    reg        etmp;
    reg [31:0] before_count;
    reg [31:0] before_data0;

    apb_reg_slave #(
        .REG_WORDS(16),
        .WAIT_CYCLES(0)
    ) dut (
        .pclk(pclk),
        .preset_n(preset_n),
        .psel(psel),
        .penable(penable),
        .pwrite(pwrite),
        .paddr(paddr),
        .pwdata(pwdata),
        .pstrb(pstrb),
        .prdata(prdata),
        .pready(pready),
        .pslverr(pslverr),
        .reg_id(reg_id),
        .reg_ver(reg_ver),
        .reg_status(reg_status),
        .reg_ctrl(reg_ctrl),
        .reg_data0(reg_data0),
        .reg_data1(reg_data1),
        .reg_count(reg_count),
        .reg_flags(reg_flags),
        .reg_shadow(reg_shadow),
        .reg_window(reg_window),
        .reg_mask(reg_mask),
        .reg_aux0(reg_aux0),
        .reg_aux1(reg_aux1),
        .reg_aux2(reg_aux2),
        .reg_scratch(reg_scratch),
        .reg_magic(reg_magic)
    );

    initial pclk = 0;
    always #5 pclk = ~pclk;

    function automatic [3:0] phase_of;
        input sel;
        input en;
        begin
            if (!sel) phase_of = 4'd0;
            else if (!en) phase_of = 4'd1;
            else phase_of = 4'd2;
        end
    endfunction

    task dump_row;
        begin
            $display(
                "ROW %0d sel=%0d en=%0d wr=%0d rdy=%0d err=%0d ph=%0d addr=%08h wdata=%08h rdata=%08h strb=%01h id=%08h ve=%08h st=%08h ct=%08h d0=%08h d1=%08h cn=%08h fl=%08h sh=%08h mg=%08h",
                row_i, psel, penable, pwrite, pready, pslverr, phase_of(psel, penable),
                paddr, pwdata, prdata, pstrb,
                reg_id, reg_ver, reg_status, reg_ctrl, reg_data0, reg_data1,
                reg_count, reg_flags, reg_shadow, reg_magic
            );
            row_i = row_i + 1;
        end
    endtask

    task wait_clk;
        input integer n;
        begin
            for (k = 0; k < n; k = k + 1) @(posedge pclk);
        end
    endtask

    task bus_idle;
        begin
            psel = 0; penable = 0; pwrite = 0;
            paddr = 0; pwdata = 0; pstrb = 4'h0;
            wait_clk(2);
            dump_row;
        end
    endtask

    // 完整一笔：建立 → 访问（等齐拍）→ 采样 → 释放
    task do_xfer;
        input        is_write;
        input [31:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        output [31:0] rdata_o;
        output        err_o;
        integer guard;
        begin
            // 建立相
            @(negedge pclk);
            psel = 1; penable = 0; pwrite = is_write;
            paddr = addr; pwdata = data; pstrb = strb;
            @(posedge pclk);
            dump_row;
            // 访问相
            @(negedge pclk);
            penable = 1;
            guard = 0;
            @(posedge pclk);
            dump_row;
            while (!pready && guard < 64) begin
                @(posedge pclk);
                dump_row;
                guard = guard + 1;
            end
            // 等非阻塞赋值落稳后再采样读数/拒写
            #1;
            rdata_o = prdata;
            err_o = pslverr;
            // 释放
            @(negedge pclk);
            psel = 0; penable = 0; pwrite = 0; pstrb = 4'h0;
            @(posedge pclk);
            dump_row;
        end
    endtask

    task expect_eq;
        input [255:0] tag;
        input [31:0]  got;
        input [31:0]  exp;
        begin
            if (got !== exp) begin
                $display("FAIL %0s got=%08h exp=%08h", tag, got, exp);
                fail_count = fail_count + 1;
            end
        end
    endtask

    task expect_true;
        input [255:0] tag;
        input         cond;
        begin
            if (!cond) begin
                $display("FAIL %0s", tag);
                fail_count = fail_count + 1;
            end
        end
    endtask

    initial begin
        fail_count = 0;
        row_i = 0;
        psel = 0; penable = 0; pwrite = 0;
        paddr = 0; pwdata = 0; pstrb = 4'h0;
        preset_n = 0;
        wait_clk(4);
        preset_n = 1;
        wait_clk(2);
        bus_idle;

        // C01 身份字读回
        do_xfer(0, 32'h00, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("id_read", rtmp, 32'hA5B10045);
        expect_true("id_no_err", !etmp);

        // C02 版本字读回
        do_xfer(0, 32'h04, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("ver_read", rtmp, 32'h00010001);

        // C03 魔术字读回
        do_xfer(0, 32'h3C, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("magic_read", rtmp, 32'hC0FFEE01);

        // C04 数据甲写后读
        do_xfer(1, 32'h10, 32'h11223344, 4'hF, rtmp, etmp);
        expect_true("data0_wr_ok", !etmp);
        do_xfer(0, 32'h10, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("data0_rd", rtmp, 32'h11223344);

        // C05 影子跟随数据甲
        do_xfer(0, 32'h20, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("shadow_follow", rtmp, 32'h11223344);

        // C06 数据乙写通
        do_xfer(1, 32'h14, 32'hAABBCCDD, 4'hF, rtmp, etmp);
        do_xfer(0, 32'h14, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("data1_rd", rtmp, 32'hAABBCCDD);

        // C07 字节掩：只改低字节
        before_data0 = reg_data0;
        do_xfer(1, 32'h10, 32'h000000EE, 4'h1, rtmp, etmp);
        do_xfer(0, 32'h10, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("strb_low", rtmp, (before_data0 & 32'hFFFFFF00) | 32'h000000EE);

        // C08 身份字禁写
        before_count = reg_id;
        do_xfer(1, 32'h00, 32'hDEADBEEF, 4'hF, rtmp, etmp);
        expect_true("id_wr_err", etmp);
        expect_eq("id_unchanged", reg_id, 32'hA5B10045);

        // C09 版本字禁写
        do_xfer(1, 32'h04, 32'hFFFFFFFF, 4'hF, rtmp, etmp);
        expect_true("ver_wr_err", etmp);
        expect_eq("ver_unchanged", reg_ver, 32'h00010001);

        // C10 越界址拒写
        do_xfer(1, 32'h0000_0100, 32'h55, 4'hF, rtmp, etmp);
        expect_true("oor_err", etmp);
        expect_true("oor_flag", (reg_flags & 32'h1) != 0);

        // C11 控制字写通
        do_xfer(1, 32'h0C, 32'h00000007, 4'hF, rtmp, etmp);
        do_xfer(0, 32'h0C, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("ctrl_rd", rtmp, 32'h00000007);

        // C12 窗格与掩码
        do_xfer(1, 32'h24, 32'h0000_1000, 4'hF, rtmp, etmp);
        do_xfer(1, 32'h28, 32'hFFFF_0000, 4'hF, rtmp, etmp);
        do_xfer(0, 32'h24, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("window_rd", rtmp, 32'h0000_1000);
        do_xfer(0, 32'h28, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("mask_rd", rtmp, 32'hFFFF_0000);

        // C13 辅格三联写
        do_xfer(1, 32'h2C, 32'h11111111, 4'hF, rtmp, etmp);
        do_xfer(1, 32'h30, 32'h22222222, 4'hF, rtmp, etmp);
        do_xfer(1, 32'h34, 32'h33333333, 4'hF, rtmp, etmp);
        do_xfer(0, 32'h2C, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("aux0", rtmp, 32'h11111111);
        do_xfer(0, 32'h30, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("aux1", rtmp, 32'h22222222);
        do_xfer(0, 32'h34, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("aux2", rtmp, 32'h33333333);

        // C14 草稿格
        do_xfer(1, 32'h38, 32'hCAFEBABE, 4'hF, rtmp, etmp);
        do_xfer(0, 32'h38, 32'h0, 4'hF, rtmp, etmp);
        expect_eq("scratch", rtmp, 32'hCAFEBABE);

        // C15 事务计数前进（相对复位后已有多次）
        expect_true("count_nonzero", reg_count != 32'h0);

        // C16 空闲后选通熄灭
        bus_idle;
        expect_true("idle_sel_low", psel == 0);
        expect_true("idle_ready_high", pready == 1);

        // C17 高字节掩
        do_xfer(1, 32'h10, 32'h99000000, 4'h8, rtmp, etmp);
        do_xfer(0, 32'h10, 32'h0, 4'hF, rtmp, etmp);
        expect_true("strb_high_nibble", rtmp[31:24] == 8'h99);

        // C18 中两字节掩
        before_data0 = reg_data0;
        do_xfer(1, 32'h10, 32'h00ABCD00, 4'h6, rtmp, etmp);
        do_xfer(0, 32'h10, 32'h0, 4'hF, rtmp, etmp);
        expect_eq(
            "strb_mid",
            rtmp,
            (before_data0 & 32'hFF0000FF) | 32'h00ABCD00
        );

        if (fail_count == 0) begin
            $display("PASS all");
            $display("FAIL count=0");
        end else begin
            $display("FAIL count=%0d", fail_count);
        end
        $finish;
    end
endmodule
