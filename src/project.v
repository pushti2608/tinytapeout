`default_nettype none

// ---------------------------------------------------------------------------
// Program counter: holds the current line number.
// Priority: reset > stall > jump > +1
// ---------------------------------------------------------------------------
module pc (
  input  wire       clk,
  input  wire       rst_n,
  input  wire       stall,
  input  wire       jump,
  input  wire [3:0] jump_addr,
  output reg  [3:0] addr
);
  always @(posedge clk) begin
    if (!rst_n)      addr <= 4'd0;
    else if (stall)  addr <= addr;
    else if (jump)   addr <= jump_addr;
    else             addr <= addr + 4'd1;
  end
endmodule

// ---------------------------------------------------------------------------
// Wait timer: loading n makes busy high for exactly n cycles.
// ---------------------------------------------------------------------------
module wait_timer (
  input  wire       clk,
  input  wire       rst_n,
  input  wire       start,
  input  wire [7:0] n,
  output wire       busy
);
  reg [7:0] remaining;
  assign busy = (remaining != 8'd0);

  always @(posedge clk) begin
    if (!rst_n)                 remaining <= 8'd0;
    else if (start)             remaining <= n;
    else if (remaining != 8'd0) remaining <= remaining - 8'd1;
  end
endmodule

// ---------------------------------------------------------------------------
// Top module (Tiny Tapeout interface).
//
// Instruction word = 12 bits: [11:8] opcode, [7:0] argument.
// Every instruction takes 1 cycle. WAIT n takes 1 + n cycles.
//
//  op  name  argument                              effect
//  0   NOP   -                                     nothing
//  1   SET   [2:0]=pin [3]=value                   out[pin] = value
//  2   WAIT  [7:0]=n                               pause n extra cycles
//  3   JMP   [3:0]=addr                            go to addr
//  4   JIF   [3:0]=addr [6:4]=pin [7]=level        if in[pin]==level go to addr
//  5   LDC   [7:0]=count                           loop counter = count
//  6   DJNZ  [3:0]=addr                            counter--; if !=0 go to addr
//  7   LDS   -                                     shift reg = ui_in (all 8 pins)
//  8   OUTB  [2:0]=pin                             out[pin] = shift[0]; shift right
//  9   INB   [2:0]=pin                             shift = {in[pin], shift[7:1]}
//  10  OUTS  -                                     out[7:0] = shift reg
//
// Pins:
//  ui_in[7:0]   protocol inputs (READ side)
//  uo_out[7:0]  protocol outputs (idle high after reset)
//  uio_in[0]    LOAD_EN   (high = loader active, CPU held in reset)
//  uio_in[1]    LOAD_DATA (serial program bit, MSB first, one bit per clk)
// ---------------------------------------------------------------------------
module tt_um_protocol_emulator (
  input  wire [7:0] ui_in,
  output wire [7:0] uo_out,
  input  wire [7:0] uio_in,
  output wire [7:0] uio_out,
  output wire [7:0] uio_oe,
  input  wire       ena,
  input  wire       clk,
  input  wire       rst_n
);
  assign uio_out = 8'd0;
  assign uio_oe  = 8'd0;
  wire _unused = &{ena, uio_in[7:2], 1'b0};

  // ---- 2-flop synchroniser for every external input ----
  reg [9:0] sync1, sync2;
  always @(posedge clk) begin
    sync1 <= {uio_in[1:0], ui_in};
    sync2 <= sync1;
  end
  wire [7:0] in_s     = sync2[7:0];
  wire       ld_data  = sync2[9];
  wire       ld_en    = sync2[8];

  // The chip stays idle after reset until a program has been loaded, so it
  // never executes uninitialised memory.
  reg loaded;
  always @(posedge clk) begin
    if (!rst_n)     loaded <= 1'b0;
    else if (ld_en) loaded <= 1'b1;
  end
  wire       run      = !ld_en && loaded;

  // ---- loader: serial 12-bit words into program memory ----
  reg [11:0] mem [0:15];
  reg [10:0] ld_sh;
  reg [3:0]  ld_bit;
  reg [3:0]  ld_idx;

  always @(posedge clk) begin
    if (!rst_n || !ld_en) begin
      ld_bit <= 4'd0;
      ld_idx <= 4'd0;
    end else begin
      ld_sh <= {ld_sh[9:0], ld_data};
      if (ld_bit == 4'd11) begin
        mem[ld_idx] <= {ld_sh, ld_data};
        ld_idx <= ld_idx + 4'd1;
        ld_bit <= 4'd0;
      end else begin
        ld_bit <= ld_bit + 4'd1;
      end
    end
  end

  // ---- fetch / decode ----
  wire        busy;
  wire [3:0]  addr;
  wire [11:0] instr = mem[addr];
  wire [3:0]  op    = instr[11:8];
  wire [7:0]  arg   = instr[7:0];
  wire        exec  = run && !busy;

  reg  [7:0] out_r, shift_r, cnt_r;
  wire [7:0] cnt_dec = cnt_r - 8'd1;
  wire       in_bit  = in_s[arg[6:4]];

  wire jump  = exec && ((op == 4'd3) ||
                        (op == 4'd4 && in_bit == arg[7]) ||
                        (op == 4'd6 && cnt_dec != 8'd0));
  wire start = exec && (op == 4'd2);

  pc u_pc (
    .clk(clk), .rst_n(rst_n && run), .stall(!exec),
    .jump(jump), .jump_addr(arg[3:0]), .addr(addr)
  );

  wait_timer u_wait (
    .clk(clk), .rst_n(rst_n && run), .start(start), .n(arg), .busy(busy)
  );

  // ---- datapath ----
  always @(posedge clk) begin
    if (!rst_n || !run) begin
      out_r   <= 8'hFF;
      shift_r <= 8'd0;
      cnt_r   <= 8'd0;
    end else if (exec) begin
      case (op)
        4'd1:  out_r[arg[2:0]] <= arg[3];
        4'd5:  cnt_r <= arg;
        4'd6:  cnt_r <= cnt_dec;
        4'd7:  shift_r <= in_s;
        4'd8:  begin
                 out_r[arg[2:0]] <= shift_r[0];
                 shift_r <= {1'b1, shift_r[7:1]};
               end
        4'd9:  shift_r <= {in_s[arg[2:0]], shift_r[7:1]};
        4'd10: out_r <= shift_r;
        default: ;
      endcase
    end
  end

  assign uo_out = out_r;
endmodule
