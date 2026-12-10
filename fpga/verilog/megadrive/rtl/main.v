//============================================================================
//  Game Bub HAL top-level for the MiSTer Nuked-MD MegaDrive/Genesis core.
//
//  This module replaces the MiSTer `emu` top (MegaDrive.sv) and its HPS
//  framework (hps_io / video_mixer / video_freak / cartridge / sdram). It
//  instantiates only the vendored logic core (md_board) together with the
//  video conditioner (video_cond) and the pad shifter (md_io), and exposes a
//  Game-Bub-friendly port list that the Chisel wrapper `megadrive.MegadriveCore`
//  (desiredName "main") binds to.
//
//  Unlike the MiSTer top, the cartridge / SDRAM bridge is NOT here: the
//  framework owns the physical SDRAM and SRAM, so the 68k cartridge bus
//  (CART_*) is exposed as HAL ports and the Chisel side (HandheldMegadrive)
//  implements the bridge (ROM from SDRAM, backup/EEPROM RAM to SRAM, DTACK
//  generation). This mirrors how the SNES port exposes ROM_*/BSRAM_*/WRAM_*.
//
//  The 68k / Z80 work RAM is small (32 KB / 8 KB) and kept as internal block
//  RAM here.
//
//  NOTE: initial port. The cartridge<->SDRAM bridge, DTACK timing and clock
//  domains follow the MiSTer design but are unverified on hardware; see the
//  porting notes.
//============================================================================

module main (
	// ---- clocks ---------------------------------------------------------
	input  RESET_N,        // active-low core reset
	input  MCLK2,          // 107.386 MHz (NTSC): two Nuked-MD steps per master cycle
	input  CLK_SYS,        // 53.693 MHz: video/audio conditioning and pads
	output BOARD_READY,    // work RAM initialized; cartridge bus may run

	// ---- region ---------------------------------------------------------
	input  PAL,            // 1 = PAL, 0 = NTSC
	input  JAP,            // 1 = Japanese, 0 = export

	// ---- video config (subset of MiSTer status bits) --------------------
	input  VIDEO_BORDER,   // status[29]
	input  VIDEO_H40CORR,  // status[30]
	input  VIDEO_BLEND,    // status[46]
	input  VIDEO_CRAMDOT,  // status[10] (0 = dots enabled)

	// ---- misc config ----------------------------------------------------
	input  MD_MODE,        // status[5]  : 6-button mode
	input  CART_MODE,      // 0 = Mega Drive, 1 = Master System / Mark III

	// ---- cartridge bus (bridged by the Chisel side) --------------------
	// md_board outputs (core -> bridge):
	output        CART_CS,
	output        CART_OE,
	output        CART_LWR,
	output        CART_UWR,
	output        CART_TIME,
	output        CART_DMA,
	output [22:0] CART_ADDR,
	output [15:0] CART_DATA_WR,
	// bridge outputs (bridge -> core):
	input  [15:0] CART_DATA,
	input         CART_DATA_EN,
	input         CART_DTACK,
	input         CART_M3_PAUSE,

	// ---- joypad (MiSTer joy[11:0] layout, 2 players) -------------------
	// bits: 0=r 1=l 2=d 3=u 4=A 5=B 6=C 7=Start 8=Mode 9=X 10=Y 11=Z
	input  [11:0] PAD1,
	input  [11:0] PAD2,

	// ---- video out ------------------------------------------------------
	output  [7:0] R,
	output  [7:0] G,
	output  [7:0] B,
	output        HSYNC,
	output        VSYNC,
	output        HBLANK,
	output        VBLANK,
	output        DOTCLK,
	output [23:0] RAW_RGB,
	output        RAW_LINE_ACTIVE,
	output        RAW_FRAME_ACTIVE,

	// ---- audio out (FM + PSG already mixed inside md_board) ------------
	output [15:0] AUDIO_L,
	output [15:0] AUDIO_R
);

// ---------------------------------------------------------------------------
//  Work RAM (68k: 32K words, 16-bit; Z80: 8K bytes) as internal block RAM.
//  Port A is the console's access port (from md_board); port B clears the
//  RAM during reset (mirrors MiSTer's ram_rst_a path).
// ---------------------------------------------------------------------------
reg         rst_active;
reg  [14:0] rst_addr;
assign BOARD_READY = RESET_N && !rst_active;
wire ram_clear = RESET_N && rst_active;
always @(posedge MCLK2) begin
	if (!RESET_N) begin
		rst_active <= 1'b1;
		rst_addr   <= 15'd0;
	end else if (rst_active) begin
		rst_addr <= rst_addr + 1'd1;
		if (&rst_addr) rst_active <= 1'b0;
	end
end

wire [15:0] ram_68k_o;
wire [14:0] ram_68k_address;
wire [15:0] ram_68k_data;
wire [1:0] ram_68k_byteena;
wire ram_68k_wren;
md_ram_68k ram_68k (
	.clk    (MCLK2),
	.addr_a (ram_68k_address),
	.data_a (ram_68k_data),
	.be_a   (ram_68k_byteena),
	.we_a   (BOARD_READY && ram_68k_wren),
	.q_a    (ram_68k_o),
	.addr_b (rst_addr),
	.data_b (16'd0),
	.we_b   (ram_clear)
);

wire  [7:0] ram_z80_o;
wire [12:0] ram_z80_address;
wire [7:0] ram_z80_data;
wire ram_z80_wren;
md_ram_z80 ram_z80 (
	.clk    (MCLK2),
	.addr_a (ram_z80_address),
	.data_a (ram_z80_data),
	.we_a   (BOARD_READY && ram_z80_wren),
	.q_a    (ram_z80_o),
	.addr_b (rst_addr[12:0]),
	.data_b (8'hC7),          // reset instruction, fixes Titan 2 bug
	.we_b   (ram_clear && rst_addr[14:13] == 0)
);

// ---------------------------------------------------------------------------
//  MD logic core
// ---------------------------------------------------------------------------
wire [6:0] pad_port1_out, pad_port2_out;
wire [6:0] pad_port1_in, pad_port2_in, pc_out;
wire [6:0] pad_port1_dir, pad_port2_dir, pc_dir;
wire [7:0] board_r, board_g, board_b;
wire board_hs, board_vs, vdp_hclk1, vdp_intfield, vdp_de_h, vdp_de_v, vdp_m5, vdp_rs1, vdp_m2;
wire [8:0] fm_l, fm_r;
wire [9:0] fm_2612_l, fm_2612_r;
wire [15:0] psg;
wire fm_clk1, fm_sel23;

md_board md_board
(
	.MCLK2        (MCLK2),
	.ext_reset    (~BOARD_READY),
	.reset_button (1'b0),
	.ext_vres     (1'b0),
	.ext_zres     (1'b0),

	.ram_68k_address (ram_68k_address),
	.ram_68k_byteena (ram_68k_byteena),
	.ram_68k_data    (ram_68k_data),
	.ram_68k_wren    (ram_68k_wren),
	.ram_68k_o       (ram_68k_o),
	.ram_z80_address (ram_z80_address),
	.ram_z80_data    (ram_z80_data),
	.ram_z80_wren    (ram_z80_wren),
	.ram_z80_o       (ram_z80_o),

	.M3            (~CART_MODE),   // MD=0 -> M3=1
	.cart_data     (CART_DATA),
	.cart_data_en  (CART_DATA_EN),
	.cart_address  (CART_ADDR),
	.cart_cs       (CART_CS),
	.cart_oe       (),
	.cart_lwr      (CART_LWR),
	.cart_uwr      (CART_UWR),
	.cart_time     (CART_TIME),
	.cart_cas2     (),
	.cart_data_wr  (CART_DATA_WR),
	.cart_dma      (),
	.cart_m3_pause (CART_M3_PAUSE),
	.ext_dtack     (CART_DTACK),
	.pal           (PAL),
	.jap           (JAP),

	.tmss_enable   (1'b0),
	.tmss_data     (16'd0),
	.tmss_address  (),

	.V_R       (board_r),
	.V_G       (board_g),
	.V_B       (board_b),
	.V_HS      (board_hs),
	.V_VS      (),

	.A_L       (),
	.A_R       (),
	.MOL       (fm_l),
	.MOR       (fm_r),
	.A_L_2612  (),
	.A_R_2612  (),
	.MOL_2612  (fm_2612_l),
	.MOR_2612  (fm_2612_r),
	.PSG       (psg),
	.DAC_ch_index (),
	.fm_sel23  (fm_sel23),

	.PA_i (pad_port1_out),
	.PA_o (pad_port1_in),
	.PA_d (pad_port1_dir),
	.PB_i (pad_port2_out),
	.PB_o (pad_port2_in),
	.PB_d (pad_port2_dir),
	.PC_i (pc_dir | pc_out),
	.PC_o (pc_out),
	.PC_d (pc_dir),

	.vdp_hclk1     (vdp_hclk1),
	.vdp_intfield  (vdp_intfield),
	.vdp_de_h      (vdp_de_h),
	.vdp_de_v      (vdp_de_v),
	.vdp_m5        (vdp_m5),
	.vdp_rs1       (vdp_rs1),
	.vdp_m2        (vdp_m2),
	.vdp_lcb       (),
	.vdp_psg_clk1  (),
	.vdp_cramdot_dis (~VIDEO_CRAMDOT),
	.fm_clk1       (fm_clk1),
	.vdp_hsync2    (),
	.vdp_vsync2    (board_vs),
	.ym2612_status_enable (1'b0),
	.dma_68k_req   (1'b0),
	.dma_z80_req   (1'b0),
	.dma_z80_ack   (),
	.res_z80       (),
	.vdp_dma_oe_early (CART_OE),
	.vdp_dma       (CART_DMA)
);

// Sum the multiplexed FM channels at their slot clock, then filter the
// FM/PSG mix instead of feeding the board's unfiltered raw DAC directly.
audio_cond sound (
	.clk(CLK_SYS), .reset(~BOARD_READY), .mute(~BOARD_READY),
	// fm_mode=0 selects MOL_2612/MOR_2612, the YM2612 DAC-emulation path.
	// Channel 6 PCM (used by every music/rhythm game) is only present there:
	// in the YM3438 path (fm_mode=1) MOL/MOR are gated to the silent value
	// 9'h100 during fsm_dac_load.  MiSTer's status[11] defaults to 0.
	.lpf_mode(2'd0), .fm_mode(1'b0),
	.fm_clk1(fm_clk1), .fm_sel23(fm_sel23),
	.MOL(fm_l), .MOR(fm_r), .MOL_2612(fm_2612_l), .MOR_2612(fm_2612_r),
	.PSG(psg), .sms_fm_audio(14'd0), .AUDIO_L(AUDIO_L), .AUDIO_R(AUDIO_R)
);

// ---------------------------------------------------------------------------
//  Joypad shifter (MegaDrive 3/6-button pad protocol)
// ---------------------------------------------------------------------------
md_io md_io
(
	.clk    (CLK_SYS),
	.reset  (~RESET_N),

	.MODE      (MD_MODE),
	.SMS       (CART_MODE),
	.MULTITAP  (2'b00),

	.P1_UP(PAD1[3]), .P1_DOWN(PAD1[2]), .P1_LEFT(PAD1[1]), .P1_RIGHT(PAD1[0]),
	.P1_A(PAD1[4]),  .P1_B(PAD1[5]),   .P1_C(PAD1[6]),
	.P1_START(PAD1[7]), .P1_MODE(PAD1[8]),
	.P1_X(PAD1[9]),  .P1_Y(PAD1[10]),  .P1_Z(PAD1[11]),

	.P2_UP(PAD2[3]), .P2_DOWN(PAD2[2]), .P2_LEFT(PAD2[1]), .P2_RIGHT(PAD2[0]),
	.P2_A(PAD2[4]),  .P2_B(PAD2[5]),   .P2_C(PAD2[6]),
	.P2_START(PAD2[7]), .P2_MODE(PAD2[8]),
	.P2_X(PAD2[9]),  .P2_Y(PAD2[10]),  .P2_Z(PAD2[11]),

	.P3_UP(1'b0), .P3_DOWN(1'b0), .P3_LEFT(1'b0), .P3_RIGHT(1'b0),
	.P3_A(1'b0),  .P3_B(1'b0),   .P3_C(1'b0),
	.P3_START(1'b0), .P3_MODE(1'b0), .P3_X(1'b0), .P3_Y(1'b0), .P3_Z(1'b0),

	.P4_UP(1'b0), .P4_DOWN(1'b0), .P4_LEFT(1'b0), .P4_RIGHT(1'b0),
	.P4_A(1'b0),  .P4_B(1'b0),   .P4_C(1'b0),
	.P4_START(1'b0), .P4_MODE(1'b0), .P4_X(1'b0), .P4_Y(1'b0), .P4_Z(1'b0),

	.P5_UP(1'b0), .P5_DOWN(1'b0), .P5_LEFT(1'b0), .P5_RIGHT(1'b0),
	.P5_A(1'b0),  .P5_B(1'b0),   .P5_C(1'b0),
	.P5_START(1'b0), .P5_MODE(1'b0), .P5_X(1'b0), .P5_Y(1'b0), .P5_Z(1'b0),

	.GUN_OPT(1'b0), .GUN_TYPE(1'b0),
	.GUN_SENSOR(1'b0), .GUN_A(1'b0), .GUN_B(1'b0), .GUN_C(1'b0), .GUN_START(1'b0),
	.MOUSE(27'b0), .MOUSE_OPT(3'b0),

	.port1_out(pad_port1_out), .port1_in(pad_port1_in), .port1_dir(pad_port1_dir),
	.port2_out(pad_port2_out), .port2_in(pad_port2_in), .port2_dir(pad_port2_dir),

	.PS2_KEY(11'b0), .PS2_LED(), .KEYBOARD_OPT(2'b0)
);

// ---------------------------------------------------------------------------
//  Video: capture VDP signals at MCLK2, then condition at CLK_SYS.
//  Mirrors MiSTer's vh_* sampling so video_cond sees stable pixel values.
// ---------------------------------------------------------------------------
reg  [7:0] vh_r, vh_g, vh_b;
reg        vh_hs, vh_vs, vh_hclk1, vh_de_h, vh_de_v, vh_intfield, vh_m2, vh_m5, vh_rs1;
reg        vh_ph;
reg        vh_h1d;
assign RAW_RGB = {vh_r, vh_g, vh_b};
assign RAW_LINE_ACTIVE = vh_de_h;
assign RAW_FRAME_ACTIVE = vh_de_v;
always @(posedge MCLK2) begin
	vh_h1d <= vdp_hclk1;
	vh_ph  <= RESET_N && ~vh_ph && (vh_h1d == vdp_hclk1);
	if (!RESET_N)
		{vh_r, vh_g, vh_b, vh_hs, vh_vs, vh_hclk1, vh_de_h, vh_de_v, vh_intfield, vh_m2, vh_m5, vh_rs1} <= 0;
	else if (vh_ph)
		{vh_r, vh_g, vh_b, vh_hs, vh_vs, vh_hclk1, vh_de_h, vh_de_v, vh_intfield, vh_m2, vh_m5, vh_rs1}
			<= {board_r, board_g, board_b, board_hs, board_vs, vdp_hclk1, vdp_de_h, vdp_de_v,
			    vdp_intfield, vdp_m2, vdp_m5, vdp_rs1};
end

wire [7:0] vc_r, vc_g, vc_b;
wire       vc_hs, vc_vs, vc_hbl, vc_vbl, vc_ce;
video_cond video_cond
(
	.clk        (CLK_SYS),
	.vdp_hclk1  (vh_hclk1),
	.vdp_de_h   (vh_de_h),
	.vdp_de_v   (vh_de_v),
	.vdp_intfield (vh_intfield),
	.vdp_m2     (vh_m2),
	.vdp_m5     (vh_m5),
	.vdp_rs1    (vh_rs1),
	.r_in       (vh_r),
	.g_in       (vh_g),
	.b_in       (vh_b),
	.hs_in      (vh_hs),
	.vs_in      (vh_vs),
	.pal        (PAL),
	.border_en  (VIDEO_BORDER),
	.h40corr    (VIDEO_H40CORR),
	.blender    (VIDEO_BLEND),
	.arx        (),
	.ary        (),
	.ce_pix     (vc_ce),
	.interlace  (),
	.f1         (),
	.r_out      (vc_r),
	.g_out      (vc_g),
	.b_out      (vc_b),
	.hs_out     (vc_hs),
	.vs_out     (vc_vs),
	.hbl_out    (vc_hbl),
	.vbl_out    (vc_vbl)
);

assign R = vc_r;
assign G = vc_g;
assign B = vc_b;
assign HSYNC  = vc_hs;
assign VSYNC  = vc_vs;
assign HBLANK = vc_hbl;
assign VBLANK = vc_vbl;
assign DOTCLK = vc_ce;

endmodule


// ---------------------------------------------------------------------------
//  68k work RAM: true dual-port block RAM.
// ---------------------------------------------------------------------------
module md_ram_68k
(
	input             clk,
	// port A: console
	input      [14:0] addr_a,
	input      [15:0] data_a,
	input       [1:0] be_a,
	input             we_a,
	output reg [15:0] q_a,
	// port B: reset clear
	input      [14:0] addr_b,
	input      [15:0] data_b,
	input             we_b
);
	reg [15:0] mem [0:32767];
	always @(posedge clk) begin
		q_a <= mem[addr_a];
		if (we_a) begin
			if (be_a[1]) mem[addr_a][15:8] <= data_a[15:8];
			if (be_a[0]) mem[addr_a][ 7:0] <= data_a[ 7:0];
		end
	end
	always @(posedge clk) begin
		if (we_b) mem[addr_b] <= data_b;
	end
endmodule

// ---------------------------------------------------------------------------
//  Z80 work RAM: true dual-port block RAM.
// ---------------------------------------------------------------------------
module md_ram_z80
(
	input             clk,
	input      [12:0] addr_a,
	input       [7:0] data_a,
	input             we_a,
	output reg  [7:0] q_a,
	input      [12:0] addr_b,
	input       [7:0] data_b,
	input             we_b
);
	reg [7:0] mem [0:8191];
	always @(posedge clk) begin
		q_a <= mem[addr_a];
		if (we_a) mem[addr_a] <= data_a;
	end
	always @(posedge clk) begin
		if (we_b) mem[addr_b] <= data_b;
	end
endmodule
