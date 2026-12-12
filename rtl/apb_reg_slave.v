// 册从：选通桥寄存器从机（可综合）
// 建立相采样 → 访问相齐拍/等待 → 字节掩写合并 → 只读/越界拒写
module apb_reg_slave #(
    parameter integer REG_WORDS   = 16,
    parameter integer WAIT_CYCLES = 0
) (
    input  wire        pclk,
    input  wire        preset_n,
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [31:0] paddr,
    input  wire [31:0] pwdata,
    input  wire [3:0]  pstrb,
    output reg  [31:0] prdata,
    output reg         pready,
    output reg         pslverr,
    output wire [31:0] reg_id,
    output wire [31:0] reg_ver,
    output wire [31:0] reg_status,
    output wire [31:0] reg_ctrl,
    output wire [31:0] reg_data0,
    output wire [31:0] reg_data1,
    output wire [31:0] reg_count,
    output wire [31:0] reg_flags,
    output wire [31:0] reg_shadow,
    output wire [31:0] reg_window,
    output wire [31:0] reg_mask,
    output wire [31:0] reg_aux0,
    output wire [31:0] reg_aux1,
    output wire [31:0] reg_aux2,
    output wire [31:0] reg_scratch,
    output wire [31:0] reg_magic
);
    localparam integer IDX_ID      = 0;
    localparam integer IDX_VER     = 1;
    localparam integer IDX_STATUS  = 2;
    localparam integer IDX_CTRL    = 3;
    localparam integer IDX_DATA0   = 4;
    localparam integer IDX_DATA1   = 5;
    localparam integer IDX_COUNT   = 6;
    localparam integer IDX_FLAGS   = 7;
    localparam integer IDX_SHADOW  = 8;
    localparam integer IDX_WINDOW  = 9;
    localparam integer IDX_MASK    = 10;
    localparam integer IDX_AUX0    = 11;
    localparam integer IDX_AUX1    = 12;
    localparam integer IDX_AUX2    = 13;
    localparam integer IDX_SCRATCH = 14;
    localparam integer IDX_MAGIC   = 15;

    reg [31:0] mem [0:REG_WORDS-1];
    reg [7:0]  wait_left;
    reg        fired;
    reg [3:0]  phase_code; // 0 空闲 1 建立 2 访问

    wire [5:0] word_full = paddr[7:2];
    wire [3:0] word_idx  = word_full[3:0];
    wire       addr_ok   = (paddr[31:8] == 24'd0) && (word_full < REG_WORDS[5:0]);
    wire       is_ro     = (word_idx == 4'd0) || (word_idx == 4'd1) || (word_idx == 4'd15);

    assign reg_id      = mem[IDX_ID];
    assign reg_ver     = mem[IDX_VER];
    assign reg_status  = mem[IDX_STATUS];
    assign reg_ctrl    = mem[IDX_CTRL];
    assign reg_data0   = mem[IDX_DATA0];
    assign reg_data1   = mem[IDX_DATA1];
    assign reg_count   = mem[IDX_COUNT];
    assign reg_flags   = mem[IDX_FLAGS];
    assign reg_shadow  = mem[IDX_SHADOW];
    assign reg_window  = mem[IDX_WINDOW];
    assign reg_mask    = mem[IDX_MASK];
    assign reg_aux0    = mem[IDX_AUX0];
    assign reg_aux1    = mem[IDX_AUX1];
    assign reg_aux2    = mem[IDX_AUX2];
    assign reg_scratch = mem[IDX_SCRATCH];
    assign reg_magic   = mem[IDX_MAGIC];

    function automatic [31:0] merge_strb;
        input [31:0] old_v;
        input [31:0] new_v;
        input [3:0]  strb;
        begin
            merge_strb = old_v;
            if (strb[0]) merge_strb[7:0]   = new_v[7:0];
            if (strb[1]) merge_strb[15:8]  = new_v[15:8];
            if (strb[2]) merge_strb[23:16] = new_v[23:16];
            if (strb[3]) merge_strb[31:24] = new_v[31:24];
        end
    endfunction

    integer i;
    always @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            for (i = 0; i < REG_WORDS; i = i + 1) mem[i] <= 32'h0;
            mem[IDX_ID]     <= 32'hA5B10045;
            mem[IDX_VER]    <= 32'h00010001;
            mem[IDX_MAGIC]  <= 32'hC0FFEE01;
            prdata    <= 32'h0;
            pready    <= 1'b1;
            pslverr   <= 1'b0;
            wait_left <= 8'd0;
            fired     <= 1'b0;
            phase_code <= 4'd0;
        end else begin
            if (!psel) begin
                pready     <= 1'b1;
                pslverr    <= 1'b0;
                fired      <= 1'b0;
                wait_left  <= WAIT_CYCLES[7:0];
                phase_code <= 4'd0;
            end else if (psel && !penable) begin
                // 建立相：武装等待，不落账
                wait_left  <= WAIT_CYCLES[7:0];
                fired      <= 1'b0;
                pslverr    <= 1'b0;
                pready     <= (WAIT_CYCLES == 0);
                phase_code <= 4'd1;
            end else if (psel && penable) begin
                phase_code <= 4'd2;
                if (!fired) begin
                    if (wait_left != 8'd0) begin
                        wait_left <= wait_left - 8'd1;
                        if (wait_left == 8'd1) begin
                            pready  <= 1'b1;
                            fired   <= 1'b1;
                            // 齐拍当拍完成事务
                            if (!addr_ok) begin
                                pslverr <= 1'b1;
                                mem[IDX_FLAGS] <= mem[IDX_FLAGS] | 32'h1;
                                if (!pwrite) prdata <= 32'h0;
                            end else if (pwrite) begin
                                if (is_ro) begin
                                    pslverr <= 1'b1;
                                    mem[IDX_FLAGS] <= mem[IDX_FLAGS] | 32'h2;
                                end else begin
                                    pslverr <= 1'b0;
                                    mem[word_idx] <= merge_strb(mem[word_idx], pwdata, pstrb);
                                    if (word_idx == IDX_DATA0[3:0])
                                        mem[IDX_SHADOW] <= merge_strb(mem[IDX_SHADOW], pwdata, pstrb);
                                    mem[IDX_COUNT] <= mem[IDX_COUNT] + 32'd1;
                                    mem[IDX_STATUS] <= mem[IDX_STATUS] | 32'h1;
                                end
                            end else begin
                                pslverr <= 1'b0;
                                prdata  <= mem[word_idx];
                                mem[IDX_COUNT] <= mem[IDX_COUNT] + 32'd1;
                                mem[IDX_STATUS] <= mem[IDX_STATUS] | 32'h2;
                            end
                        end else begin
                            pready  <= 1'b0;
                            pslverr <= 1'b0;
                        end
                    end else begin
                        // 无等待：访问相首拍齐拍落账
                        pready <= 1'b1;
                        fired  <= 1'b1;
                        if (!addr_ok) begin
                            pslverr <= 1'b1;
                            mem[IDX_FLAGS] <= mem[IDX_FLAGS] | 32'h1;
                            if (!pwrite) prdata <= 32'h0;
                        end else if (pwrite) begin
                            if (is_ro) begin
                                pslverr <= 1'b1;
                                mem[IDX_FLAGS] <= mem[IDX_FLAGS] | 32'h2;
                            end else begin
                                pslverr <= 1'b0;
                                mem[word_idx] <= merge_strb(mem[word_idx], pwdata, pstrb);
                                if (word_idx == IDX_DATA0[3:0])
                                    mem[IDX_SHADOW] <= merge_strb(mem[IDX_SHADOW], pwdata, pstrb);
                                mem[IDX_COUNT] <= mem[IDX_COUNT] + 32'd1;
                                mem[IDX_STATUS] <= mem[IDX_STATUS] | 32'h1;
                            end
                        end else begin
                            pslverr <= 1'b0;
                            prdata  <= mem[word_idx];
                            mem[IDX_COUNT] <= mem[IDX_COUNT] + 32'd1;
                            mem[IDX_STATUS] <= mem[IDX_STATUS] | 32'h2;
                        end
                    end
                end else begin
                    pready <= 1'b1;
                end
            end
        end
    end
endmodule
