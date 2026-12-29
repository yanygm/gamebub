import regs_savestates::*;

// Mapper 117 (Future Media) and the two Waixing VRC4-derived boards.
// Register maps and banking follow Mesen2 and FCEUmm.
module Mapper117_25x (
	input clk, ce, m2_inv, enable, paused,
	input [31:0] flags,
	input [15:0] prg_ain,
	input prg_write,
	input [7:0] prg_din,
	input [13:0] chr_ain, chr_ain_o,
	input chr_write,
	output wire [21:0] prg_aout, chr_aout,
	output wire prg_allow, chr_allow, vram_a10, vram_ce, irq,
	input [63:0] SaveStateBus_Din,
	input [9:0] SaveStateBus_Adr,
	input SaveStateBus_wren, SaveStateBus_rst, SaveStateBus_load,
	output wire [63:0] SaveStateBus_Dout
);
	wire m117 = flags[7:0] == 117;
	wire m253 = flags[7:0] == 253;

	typedef struct packed {
		logic [3:0][7:0] prg;
		logic [7:0][9:0] chr;
		logic [1:0] mirror;
		logic mirror_written, prg_swap;
		logic [7:0] latch, counter;
		logic irq_enabled, irq_armed, irq_cpu_mode, irq_pending;
		logic [8:0] irq_phase;
		logic [1:0] a12_low, chr_ram_mode;
	} state_t;
	state_t s;
	wire [191:0] ss_load, ss_read;
	wire [191:0] ss_save = {{(192-$bits(state_t)){1'b0}}, s};
	for (genvar n = 0; n < 3; n = n + 1) begin : save_regs
		eReg_SavestateV #(SSREG_INDEX_MAP1 + 10'(n), 64'd0) state_reg (
			clk, SaveStateBus_Din, SaveStateBus_Adr, SaveStateBus_wren, SaveStateBus_rst,
			ss_read[64*n+:64], ss_save[64*n+:64], ss_load[64*n+:64]
		);
	end
	assign SaveStateBus_Dout = enable ? ss_read[63:0] | ss_read[127:64] | ss_read[191:128] : 64'd0;

	wire chr_a12 = chr_ain_o[12];
	wire a12_rise = chr_a12 && s.a12_low == 3;
	wire [2:0] vrc_chr_slot = {prg_ain[13:12] + 2'd1, prg_ain[3]};
	wire [9:0] vrc_chr = s.chr[vrc_chr_slot];
	wire [9:0] vrc_chr_next = prg_ain[2] ? {prg_din[5:0], vrc_chr[3:0]} :
		{vrc_chr[9:4], prg_din[3:0]};
	wire [9:0] ppu_page = s.chr[chr_ain[12:10]];
	wire [9:0] ppu_page_o = s.chr[chr_ain_o[12:10]];

	always @(posedge clk) begin
		if (!enable) s <= '0;
		else if (SaveStateBus_load) s <= state_t'(ss_load[$bits(state_t)-1:0]);
		else begin
			if (m117 && !paused) begin
				if (chr_a12) s.a12_low <= 0;
				else if (m2_inv && s.a12_low != 3) s.a12_low <= s.a12_low + 1'd1;
				if (a12_rise && s.irq_enabled && s.irq_armed && s.counter != 0) begin
					s.counter <= s.counter - 1'd1;
					if (s.counter == 1) begin
						s.irq_pending <= 1;
						s.irq_armed <= 0;
					end
				end
			end else if (!m117 && chr_write && !chr_ain_o[13]) begin
				// The CHR-RAM window can be moved by writes to selected CHR pages.
				case (ppu_page_o)
					10'h088: s.chr_ram_mode <= 1;
					10'h0C2: s.chr_ram_mode <= 2;
					10'h0C8: s.chr_ram_mode <= 3;
					default: ;
				endcase
			end
			if (ce && !m117 && s.irq_enabled) begin
				if (m253)
					s.irq_phase <= s.irq_phase == 113 ? 9'd0 : s.irq_phase + 1'd1;
				else if (!s.irq_cpu_mode)
					s.irq_phase <= s.irq_phase >= 338 ? s.irq_phase - 9'd338 : s.irq_phase + 9'd3;
				if (m253 ? s.irq_phase == 113 : s.irq_cpu_mode || s.irq_phase >= 338) begin
					s.counter <= s.counter == 255 ? s.latch : s.counter + 1'd1;
					if (s.counter == 255) s.irq_pending <= 1;
				end
			end

			if (ce && prg_write && prg_ain[15]) begin
				if (m117) begin
					if (prg_ain[15:2] == 14'h2000)
						s.prg[prg_ain[1:0]] <= prg_din ^ (8'hFC | {6'd0, prg_ain[1:0]});
					else if (prg_ain[15:3] == 13'h1400)
						s.chr[prg_ain[2:0]] <= {2'd0, prg_din};
					else case (prg_ain)
						16'hC001: s.latch <= prg_din;
						16'hC002: s.irq_pending <= 0;
						16'hC003: begin s.counter <= s.latch; s.irq_armed <= 1; end
						16'hD000: begin s.mirror <= {1'b0, prg_din[0]}; s.mirror_written <= 1; end
						16'hE000: begin s.irq_enabled <= prg_din[0]; s.irq_pending <= 0; end
						default: ;
					endcase
				end else case (prg_ain[15:12])
					4'h8: if (!m253 || prg_ain == 16'h8010) s.prg[0] <= prg_din;
					4'h9: begin
						if (m253 ? prg_ain == 16'h9400 : !prg_ain[3]) begin
							s.mirror <= prg_din[1:0];
							s.mirror_written <= 1;
						end else if (!m253) s.prg_swap <= prg_din[1];
					end
					4'hA: if (!m253 || prg_ain == 16'hA010) s.prg[1] <= prg_din ^ 8'd1;
					4'hB, 4'hC, 4'hD, 4'hE:
						if (!m253 || prg_ain <= 16'hE00C) s.chr[vrc_chr_slot] <= vrc_chr_next;
					4'hF: if (!m253 || (prg_ain[11:4] == 0 && prg_ain[1:0] == 0)) case (prg_ain[3:2])
						0: begin s.latch[3:0] <= prg_din[3:0]; if (m253) s.irq_pending <= 0; end
						1: begin s.latch[7:4] <= prg_din[3:0]; if (m253) s.irq_pending <= 0; end
						2: begin
							s.irq_pending <= 0;
							s.irq_enabled <= prg_din[1];
							s.irq_armed <= prg_din[0];
							s.irq_cpu_mode <= prg_din[2];
							if (m253 || prg_din[1]) begin s.counter <= s.latch; s.irq_phase <= 0; end
						end
						3: if (!m253) begin s.irq_pending <= 0; s.irq_enabled <= s.irq_armed; end
					endcase
					default: ;
				endcase
			end
		end
	end

	wire [1:0] prg_slot = prg_ain[14:13];
	wire [1:0] vrc_prg_slot = prg_slot ^ {s.prg_swap && !prg_slot[0], 1'b0};
	wire [7:0] prg_page = m117 ? s.prg[prg_slot] ^ (8'hFC | {6'd0, prg_slot}) :
		vrc_prg_slot[1] ? {7'h7F, vrc_prg_slot[0]} :
		s.prg[vrc_prg_slot] ^ {7'd0, vrc_prg_slot[0]};
	wire work_ram = !m117 && prg_ain[15:13] == 3'b011;
	wire [1:0] mirror = s.mirror_written ? s.mirror : {1'b0, !flags[14]};
	wire chr_ram_page =
		(s.chr_ram_mode == 1) ? (ppu_page[9:2] == 8'h13) :
		(s.chr_ram_mode == 2) ? (ppu_page[9:1] == 9'h03E) :
		(s.chr_ram_mode == 3 || m253) ? (ppu_page[9:1] == 9'd2) : (ppu_page[9:1] == 9'd3);

	assign prg_aout = work_ram ? {9'h1E0, prg_ain[12:0]} : {1'b0, prg_page, prg_ain[12:0]};
	assign prg_allow = work_ram || (prg_ain[15] && !prg_write);
	assign chr_aout = !m117 && !flags[15] && chr_ram_page ?
		{11'h7FF, ppu_page[0], chr_ain[9:0]} : {2'b10, ppu_page, chr_ain[9:0]};
	assign chr_allow = flags[15] || (!m117 && chr_ram_page);
	assign vram_a10 = mirror[1] ? mirror[0] : mirror[0] ? chr_ain[11] : chr_ain[10];
	assign vram_ce = chr_ain[13];
	assign irq = s.irq_pending;
endmodule
