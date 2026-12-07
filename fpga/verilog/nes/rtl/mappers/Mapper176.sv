import regs_savestates::*;

// FK23C / FS005 (mapper 176). The Game Bub PRG window is 2 MiB.
module Mapper176 (
	input clk, ce, m2_inv, enable, paused,
	input [63:0] flags,
	input [15:0] prg_ain,
	input prg_write,
	input [7:0] prg_din,
	input [13:0] chr_ain, chr_ain_o,
	output wire [21:0] prg_aout, chr_aout,
	output wire prg_allow, chr_allow, vram_a10, vram_ce, irq,
	input [63:0] SaveStateBus_Din,
	input [9:0] SaveStateBus_Adr,
	input SaveStateBus_wren, SaveStateBus_rst, SaveStateBus_load,
	output wire [63:0] SaveStateBus_Dout
);
	typedef struct packed {
		logic [11:0][7:0] bank;
		logic [7:0] outer_mode, outer_prg, outer_chr, outer_control;
		logic outer_prg_written;
		logic [7:0] wram_control;
		logic [1:0] mirror;
		logic [3:0] bank_select;
		logic prg_invert, chr_invert;
		logic [2:0] latch;
		logic [7:0] irq_latch, irq_counter;
		logic irq_enabled, irq_reload, irq_pending;
		logic [1:0] irq_delay, a12_low;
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
	wire [7:0] next_irq_counter = s.irq_counter == 0 || s.irq_reload ? s.irq_latch : s.irq_counter - 1'd1;
	wire [3:0] submapper = flags[24:21];
	wire extended_wram = s.wram_control[5] && (submapper == 0 || submapper == 2);
	wire extended_mmc3 = s.outer_control[1];
	wire [3:0] reg_index = extended_mmc3 ? s.bank_select : {1'b0, s.bank_select[2:0]};
	// With the DIP switch at its default, A12 and A4 qualify the four $5xxx registers.
	wire outer_write = prg_ain[15:12] == 4'h5 && (!extended_wram || s.wram_control[6]);

	always @(posedge clk) begin
		if (!enable) begin
			s <= '0;
			s.bank <= {8'hFF, 8'hFF, 8'hFF, 8'hFE, 8'd1, 8'd0, 8'd7, 8'd6, 8'd5, 8'd4, 8'd2, 8'd0};
		end else if (SaveStateBus_load) s <= state_t'(ss_load[$bits(state_t)-1:0]);
		else begin
			if (ce && s.irq_delay != 0) begin
				s.irq_delay <= s.irq_delay - 1'd1;
				if (s.irq_delay == 1) s.irq_pending <= 1;
			end
			if (!paused) begin
				if (chr_a12) s.a12_low <= 0;
				else if (m2_inv && s.a12_low != 3) s.a12_low <= s.a12_low + 1'd1;
				if (a12_rise) begin
					s.irq_counter <= next_irq_counter;
					s.irq_reload <= 0;
					if (next_irq_counter == 0 && s.irq_enabled) s.irq_delay <= 2;
				end
			end
			if (ce && prg_write) begin
				if (outer_write && prg_ain[4]) case (prg_ain[1:0])
					0: begin
						s.outer_mode[7:3] <= prg_din[7:3];
						if (prg_din[2:0] <= 5) s.outer_mode[2:0] <= prg_din[2:0];
					end
					1: begin s.outer_prg <= prg_din; s.outer_prg_written <= 1; end
					2: begin s.outer_chr <= prg_din; s.latch <= 0; end
					3: s.outer_control <= prg_din;
				endcase
				else if (prg_ain[15]) begin
					if (prg_ain[14:13] != 2'b01) s.latch <= prg_din[2:0];
					case ({prg_ain[14:13], prg_ain[0]})
						3'b000: {s.chr_invert, s.prg_invert, s.bank_select} <= {prg_din[7:6], prg_din[3:0]};
						3'b001: if (reg_index < 12) s.bank[reg_index] <= prg_din;
						3'b010: s.mirror <= prg_din[1:0];
						3'b011: s.wram_control <= prg_din;
						3'b100: s.irq_latch <= prg_din;
						3'b101: begin s.irq_counter <= 0; s.irq_reload <= 1; end
						3'b110: begin s.irq_enabled <= 0; s.irq_pending <= 0; s.irq_delay <= 0; end
						3'b111: s.irq_enabled <= 1;
					endcase
				end
			end
		end
	end

	wire [2:0] prg_mode = s.outer_mode[2:0];
	wire [6:0] prg_base = s.outer_prg_written ? s.outer_prg[6:0] : {1'b0, flags[42], 5'd0};
	wire [1:0] prg_slot = prg_ain[14:13];
	wire [1:0] inner_slot = prg_slot ^ {s.prg_invert && !prg_slot[0], 1'b0};
	wire [7:0] inner_prg = extended_mmc3 || !inner_slot[1] ?
		s.bank[{2'b01, inner_slot} + 4'd2] : {7'h7F, inner_slot[0]};
	wire [7:0] prg_inner_mask = extended_mmc3 && prg_mode == 0 ? 8'hFF : (8'h3F >> prg_mode);
	wire [7:0] prg_page = prg_mode == 3 ? {prg_base, prg_slot[0]} :
		prg_mode == 4 ? {prg_base[6:1], prg_slot} :
		prg_mode == 5 ? {prg_base[6:3], (prg_slot[1] ? 3'd7 : s.latch), prg_slot[0]} :
		(inner_prg & prg_inner_mask) | ({prg_base, 1'b0} & ~prg_inner_mask);

	wire [2:0] inner_chr_slot = chr_ain[12:10] ^ {s.chr_invert, 2'b00};
	logic [7:0] inner_chr;
	always_comb case (inner_chr_slot)
		0: inner_chr = extended_mmc3 ? s.bank[0] : {s.bank[0][7:1], 1'b0};
		1: inner_chr = extended_mmc3 ? s.bank[10] : {s.bank[0][7:1], 1'b1};
		2: inner_chr = extended_mmc3 ? s.bank[1] : {s.bank[1][7:1], 1'b0};
		3: inner_chr = extended_mmc3 ? s.bank[11] : {s.bank[1][7:1], 1'b1};
		4: inner_chr = s.bank[2];
		5: inner_chr = s.bank[3];
		6: inner_chr = s.bank[4];
		7: inner_chr = s.bank[5];
	endcase
	wire [9:0] chr_inner_mask = s.outer_mode[4] ? 10'h07F : 10'h0FF;
	wire cnrom = (| (s.outer_control & 8'h44)) || (submapper == 1 && !s.outer_mode[5]);
	wire [7:0] cnrom_latch = cnrom ? {6'b0, !s.outer_mode[4] && s.latch[1], s.latch[0]} : 8'd0;
	wire [9:0] chr_page = s.outer_mode[6] ?
		{(s.outer_chr[6:0] | cnrom_latch[6:0]), chr_ain[12:10]} :
		({2'b00, inner_chr} & chr_inner_mask) | ({s.outer_chr[6:0], 3'b000} & ~chr_inner_mask);
	wire chr_has_rom = flags[41];
	wire [3:0] chr_ram_shift = flags[63:60];
	wire [9:0] chr_ram_mask = ((10'd1 << (chr_ram_shift >= 4 ? chr_ram_shift - 4'd4 : 4'd0)) - 10'd1);
	wire chr_is_ram = (!chr_has_rom || s.outer_mode[5] || (extended_wram && s.wram_control[2] && chr_page < 8))
		&& chr_ram_shift != 0;
	wire [9:0] chr_ram_page = chr_page & chr_ram_mask;
	wire [9:0] chr_low_mask = (10'd1 << (chr_ram_shift < 4 ? chr_ram_shift + 4'd6 : 4'd10)) - 10'd1;

	wire [3:0] wram_shift = flags[34:31] > flags[29:26] ? flags[34:31] : flags[29:26];
	wire wram_present = !flags[35] || wram_shift != 0;
	wire upper_wram = prg_ain[15:13] == 3'b011;
	wire lower_wram = prg_ain >= 16'h4020 && prg_ain < 16'h6000 && !(prg_write && outer_write);
	wire wram_access = wram_present && (extended_wram ? upper_wram || lower_wram :
		upper_wram && s.wram_control[7]);
	wire [1:0] wram_page = extended_wram ? s.wram_control[1:0] + {1'b0, !upper_wram} : 2'd0;
	wire [3:0] wram_bits = !flags[35] || wram_shift >= 9 ? 4'd15 : wram_shift + 4'd6;
	wire [14:0] wram_mask = (15'd1 << wram_bits) - 15'd1;
	wire [14:0] wram_offset = {wram_page, prg_ain[12:0]} & wram_mask;
	wire [1:0] mirror = s.mirror & {extended_wram && s.wram_control[3], 1'b1};

	assign prg_aout = wram_access ? {7'h78, wram_offset} : {1'b0, prg_page, prg_ain[12:0]};
	assign prg_allow = (prg_ain[15] && !prg_write) ||
		(wram_access && (!prg_write || extended_wram || !s.wram_control[6]));
	// Mixed CHR RAM lives above WRAM, inside the existing savestate RAM range.
	assign chr_aout = chr_is_ram ?
		(chr_has_rom ? {5'b11111, chr_ram_page[6:0], chr_ain[9:0] & chr_low_mask} :
			{2'b10, chr_ram_page, chr_ain[9:0] & chr_low_mask}) :
		{2'b10, chr_page, chr_ain[9:0]};
	assign chr_allow = chr_is_ram;
	assign vram_a10 = mirror[1] ? mirror[0] : mirror[0] ? chr_ain[11] : chr_ain[10];
	assign vram_ce = chr_ain[13];
	assign irq = s.irq_pending;
endmodule
