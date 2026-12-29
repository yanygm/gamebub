`timescale 1ns/1ps

// Simulation model of bus_savestates.vhd; production uses the VHDL entity.
module eReg_SavestateV #(parameter logic [9:0] Adr = 0, parameter logic [63:0] def = 0) (
	input logic clk, input logic [63:0] BUS_Din, input logic [9:0] BUS_Adr,
	input logic BUS_wren, BUS_rst, output wire [63:0] BUS_Dout,
	input logic [63:0] Din, output logic [63:0] Dout = def
);
	always @(posedge clk)
		if (BUS_rst) Dout <= def;
		else if (BUS_wren && BUS_Adr == Adr) Dout <= BUS_Din;
	assign BUS_Dout = BUS_Adr == Adr ? Din : 0;
endmodule

module compat_tb;
	import regs_savestates::*;
	logic clk = 0;
	logic trace_reset = 1, trace_sample = 0;
	logic [15:0] trace_addr;
	logic [7:0] trace_data;
	wire [31:0] boot_trace;
	NesBootTrace tracer(
		.clk(clk), .reset(trace_reset), .sample(trace_sample),
		.address(trace_addr), .data(trace_data), .trace(boot_trace)
	);
	task automatic tick;
		#5 clk = 1;
		#5 clk = 0;
	endtask

	logic [31:0] flags = 0;
	logic simple_en = 0, mmc_en = 0, wr = 0;
	logic [15:0] cpu = 0;
	logic [13:0] ppu = 0;
	logic [7:0] din = 0;
	wire [21:0] simple_prg, mmc_prg, mmc_chr;
	wire simple_prg_allow, simple_mirror, mmc_chr_allow, mmc_irq;
	wire [7:0] mmc_dout;
	wire [15:0] mmc_flags;
	logic [63:0] state_in = 0;
	wire [63:0] simple_state;
	logic state_write = 0, state_load = 0;
	logic fk_en = 0, waixing_en = 0, chr_wr = 0;
	logic [63:0] fk_flags = 0;
	logic [9:0] fk_ss_addr = SSREG_INDEX_MAP1;
	wire [63:0] fk_state;
	wire [21:0] fk_prg, fk_chr, waixing_prg, waixing_chr;
	wire fk_prg_allow, fk_chr_allow, fk_irq, waixing_chr_allow, waixing_irq;

	Mapper66 generic_mapper(
		.clk(clk), .ce(1'b1), .enable(simple_en), .flags(flags),
		.prg_ain(cpu), .prg_read(!wr), .prg_write(wr), .prg_din(din),
		.prg_aout_b(simple_prg), .prg_allow_b(simple_prg_allow),
		.chr_ain(ppu), .chr_read(1'b1), .vram_a10_b(simple_mirror), .audio_in(16'd0),
		.SaveStateBus_Din(state_in), .SaveStateBus_Adr(SSREG_INDEX_MAP1),
		.SaveStateBus_wren(state_write), .SaveStateBus_rst(1'b0),
		.SaveStateBus_load(state_load), .SaveStateBus_Dout(simple_state)
	);
	MMC3 mmc_mapper(
		.clk(clk), .ce(1'b1), .enable(mmc_en), .flags(flags),
		.prg_ain(cpu), .prg_read(!wr), .prg_write(wr), .prg_din(din),
		.prg_aout_b(mmc_prg), .prg_dout_b(mmc_dout), .flags_out_b(mmc_flags),
		.chr_ain(ppu), .chr_read(1'b1), .chr_aout_b(mmc_chr), .chr_allow_b(mmc_chr_allow),
		.audio_in(16'd0), .chr_ain_o(ppu), .m2_inv(1'b0), .paused(1'b0), .irq_b(mmc_irq),
		.m198_last_bank(8'h4F),
		.SaveStateBus_Din(64'd0), .SaveStateBus_Adr(10'd0), .SaveStateBus_wren(1'b0),
		.SaveStateBus_rst(1'b0), .SaveStateBus_load(1'b0)
	);
	Mapper176 fk23c(
		.clk(clk), .ce(1'b1), .m2_inv(1'b1), .enable(fk_en), .paused(1'b0),
		.flags(fk_flags), .prg_ain(cpu), .prg_write(wr), .prg_din(din),
		.chr_ain(ppu), .chr_ain_o(ppu), .prg_aout(fk_prg), .chr_aout(fk_chr),
		.prg_allow(fk_prg_allow), .chr_allow(fk_chr_allow), .irq(fk_irq),
		.SaveStateBus_Din(state_in), .SaveStateBus_Adr(fk_ss_addr), .SaveStateBus_wren(state_write),
		.SaveStateBus_rst(1'b0), .SaveStateBus_load(state_load), .SaveStateBus_Dout(fk_state)
	);
	Mapper117_25x waixing(
		.clk(clk), .ce(1'b1), .m2_inv(1'b1), .enable(waixing_en), .paused(1'b0),
		.flags(flags), .prg_ain(cpu), .prg_write(wr), .prg_din(din), .chr_write(chr_wr),
		.chr_ain(ppu), .chr_ain_o(ppu), .prg_aout(waixing_prg), .chr_aout(waixing_chr),
		.chr_allow(waixing_chr_allow), .irq(waixing_irq),
		.SaveStateBus_Din(64'd0), .SaveStateBus_Adr(10'd0), .SaveStateBus_wren(1'b0),
		.SaveStateBus_rst(1'b0), .SaveStateBus_load(1'b0)
	);
	task automatic select_mapper(input logic [31:0] config_flags, input bit mmc);
		simple_en = 0;
		mmc_en = 0;
		flags = 0; // the mapper ID is not yet available during the loader's reset
		tick();
		flags = config_flags;
		mmc_en = mmc;
		simple_en = !mmc;
		#1;
	endtask
	task automatic rise_a12;
		ppu = 0;
		repeat (3) tick();
		ppu = 14'h1000;
		tick();
	endtask
	task automatic write_cpu(input logic [15:0] addr, input logic [7:0] value);
		cpu = addr;
		din = value;
		wr = 1;
		tick();
		wr = 0;
	endtask

	logic loader_reset = 1, downloading = 0, indata_clk = 0;
	logic [7:0] indata = 0;
	wire [63:0] loader_flags;
	logic [24:0] loader_file_size = 25'h1ffffff;
	wire cart_header_ok;
	wire [24:0] mem_addr;
	wire [9:0] prg_mask;
	wire mem_write, done, error;
	GameLoader loader(
		.file_size(loader_file_size), .cart_header_ok(cart_header_ok),
		.clk(clk), .reset(loader_reset), .downloading(downloading), .filetype(8'd2),
		.is_bios(1'b1), .indata(indata), .indata_clk(indata_clk),
		.clearval(1'b0), .cleardata(8'd0), .mapper_flags(loader_flags),
		.mem_addr(mem_addr), .mem_write(mem_write), .prg_mask(prg_mask), .done(done), .error(error)
	);
	// 同时验证掌机使用的 16 字节头 + DMA 路径。
	wire dma_header_ok, dma_done, dma_error, dma_write;
	wire [21:0] dma_prg, dma_chr;
	wire [24:0] dma_extra;
	GameLoader #(.CART_DMA(1'b1)) dma_loader(
		.file_size(loader_file_size), .cart_header_ok(dma_header_ok),
		.clk(clk), .reset(loader_reset), .downloading(downloading), .filetype(8'd2),
		.is_bios(1'b1), .indata(indata), .indata_clk(indata_clk),
		.clearval(1'b0), .cleardata(8'd0), .mem_write(dma_write),
		.prg_size_out(dma_prg), .chr_size_out(dma_chr), .extra_size_out(dma_extra),
		.done(dma_done), .error(dma_error)
	);
	task automatic send_byte(input logic [7:0] value);
		indata = value;
		indata_clk = 1;
		tick();
		indata_clk = 0;
		tick();
	endtask
	task automatic header(input logic [7:0] prg, input logic [7:0] chr,
	                      input logic [7:0] flags6, input logic [7:0] flags7,
	                      input logic [7:0] byte8 = 0, input logic [7:0] byte9 = 0);
		loader_reset = 1;
		downloading = 0;
		tick();
		loader_reset = 0;
		downloading = 1;
		send_byte(8'h4E);
		send_byte(8'h45);
		send_byte(8'h53);
		send_byte(8'h1A);
		send_byte(prg);
		send_byte(chr);
		send_byte(flags6);
		send_byte(flags7);
		send_byte(byte8);
		send_byte(byte9);
		repeat (6) send_byte(0);
	endtask
	task automatic expect_loader(input bit expected_error);
		downloading = 0;
		repeat (4) tick();
		assert(done && error == expected_error) else $fatal(1, "GameLoader error=%d, expected %d", error, expected_error);
	endtask

	initial begin
		logic [63:0] saved [3];
		tick();
		trace_reset = 0;
		trace_addr = 16'hFFFC; trace_data = 8'hFF; tick(); // not a CPU sample
		assert(boot_trace == 0) else $fatal(1, "ignored unsampled reset vector");
		trace_sample = 1;
		trace_addr = 16'hFFFC; trace_data = 8'h23; tick();
		trace_addr = 16'hFFFD; trace_data = 8'h81; tick();
		trace_addr = 16'h8123; trace_data = 8'h78; tick();
		assert(boot_trace == 32'hE0788123) else $fatal(1, "captured vector and first opcode");
		trace_addr = 16'hFFFC; trace_data = 8'h55; tick();
		assert(boot_trace == 32'hE0788123) else $fatal(1, "sticky trace after start");
		trace_reset = 1; tick();
		assert(boot_trace == 0) else $fatal(1, "trace clears for the next boot");

		select_mapper(32'h80B2, 0); // Mapper 178, CHR RAM
		write_cpu(16'h4801, 8'd5);
		write_cpu(16'h4802, 8'd2);
		cpu = 16'h8000; #1;
		assert(simple_prg == 22'h50000) else $fatal(1, "178 aligned PRG pair");
		cpu = 16'hC000; #1;
		assert(simple_prg == 22'h54000) else $fatal(1, "178 aligned PRG pair upper");
		write_cpu(16'h4800, 8'd3);
		cpu = 16'hC000; ppu = 14'h2800; #1;
		assert(simple_prg == 22'h5C000 && simple_mirror) else $fatal(1, "178 UNROM and mirroring");
		write_cpu(16'h4FFF, 8'd3);
		cpu = 16'h7000; #1;
		assert(simple_prg == 22'h3C7000 && simple_prg_allow) else $fatal(1, "178 WRAM bank");
		state_in = simple_state;
		state_write = 1; tick(); state_write = 0;
		write_cpu(16'h4803, 0);
		state_load = 1; tick(); state_load = 0;
		cpu = 16'h7000; #1;
		assert(simple_prg == 22'h3C7000) else $fatal(1, "178 WRAM savestate");

		select_mapper(32'd241, 0);
		cpu = 16'h7123; #1;
		assert(simple_prg_allow && simple_prg == 22'h3C1123) else $fatal(1, "241 WRAM");
		select_mapper(32'd240, 0);
		write_cpu(16'h401F, 8'h10);
		cpu = 16'h8000; #1;
		assert(simple_prg == 0) else $fatal(1, "240 ignores $401F");
		write_cpu(16'h4020, 8'h10);
		cpu = 16'h8000; #1;
		assert(simple_prg == 22'h8000) else $fatal(1, "240 accepts $4020");

		select_mapper(32'h80C6, 1); // Mapper 198, 640 KiB PRG
		cpu = 16'hA000; #1;
		assert(mmc_prg == 22'h2000) else $fatal(1, "198 power-on R7");
		cpu = 16'hFFFC; #1;
		assert(mmc_prg == 22'h9FFFC) else $fatal(1, "198 reset vector in actual last bank");
		write_cpu(16'h8000, 8'h46);
		write_cpu(16'h8001, 8'h4D);
		cpu = 16'h8000; #1;
		assert(mmc_prg == 22'h9A000) else $fatal(1, "198 PRG does not follow MMC3 inversion");

		select_mapper(32'd199, 1);
		cpu = 16'hE000; ppu = 14'h0400; #1;
		assert(mmc_prg == 22'h1FE000 && mmc_chr == 22'h3FE400 && mmc_chr_allow)
			else $fatal(1, "199 power-on fixed PRG and CHR RAM");
		write_cpu(16'h8000, 8'h0A);
		write_cpu(16'h8001, 8'h11);
		#1;
		assert(mmc_chr == 22'h204400 && !mmc_chr_allow) else $fatal(1, "199 extended CHR-ROM page");

		select_mapper(32'd248, 1);
		write_cpu(16'h6000, 8'h85);
		cpu = 16'hE000; #1;
		assert(mmc_prg == 22'h16000) else $fatal(1, "248 legacy mapper 115 mirrored PRG");
		write_cpu(16'h5080, 8'hA6);
		cpu = 16'h5000; #1;
		assert(mmc_flags[1] && mmc_dout == 8'hA6) else $fatal(1, "248 protection read");

		select_mapper(32'd245, 1);
		write_cpu(16'h8000, 0);
		write_cpu(16'h8001, 8'h02);
		cpu = 16'hE000; ppu = 0; #1;
		assert(mmc_prg == 22'hFE000 && mmc_chr == 22'h200800)
			else $fatal(1, "245 fixed bank uses R0 D1 and CHR-ROM is banked");
		write_cpu(16'hC000, 0);
		write_cpu(16'hC001, 0);
		write_cpu(16'hE001, 0);
		ppu = 14'h1000; tick();
		assert(mmc_irq) else $fatal(1, "245 MMC3 IRQ on PPU A12");

		select_mapper(32'd249, 1);
		write_cpu(16'h5000, 8'h02);
		cpu = 16'hE000; #1;
		assert(mmc_prg[17:13] == 5'h1F) else $fatal(1, "249 fixed bank survives scrambling");

		fk_flags = 64'h70000000000080B0; // 8 KiB CHR RAM, legacy 32 KiB WRAM
		fk_en = 1;
		cpu = 16'hE000; #1;
		assert(fk_prg == 22'h7E000) else $fatal(1, "176 defaults to first 512 KiB PRG block");
		write_cpu(16'h5011, 8'h23);
		cpu = 16'hE000; #1;
		assert(fk_prg == 22'hFE000) else $fatal(1, "176 outer PRG in MMC3 mode");
		write_cpu(16'h5010, 3);
		cpu = 16'hC000; #1;
		assert(fk_prg == 22'h8C000) else $fatal(1, "176 NROM-128 upper half mirror");
		write_cpu(16'h5010, 4);
		cpu = 16'h8000; #1;
		assert(fk_prg == 22'h88000) else $fatal(1, "176 NROM-256 aligns outer PRG");
		write_cpu(16'hA001, 8'hE3);
		cpu = 16'h7000; #1;
		assert(fk_prg_allow && fk_prg == 22'h3C7000) else $fatal(1, "176 WRAM bank 3");
		cpu = 16'h5000; #1;
		assert(fk_prg_allow && fk_prg == 22'h3C1000) else $fatal(1, "176 lower WRAM bank wraps to 0");
		for (int n = 0; n < 3; n++) begin
			fk_ss_addr = SSREG_INDEX_MAP1 + 10'(n); #1;
			saved[n] = fk_state;
		end
		write_cpu(16'hA001, 0);
		write_cpu(16'h5011, 0);
		for (int n = 0; n < 3; n++) begin
			fk_ss_addr = SSREG_INDEX_MAP1 + 10'(n);
			state_in = saved[n];
			state_write = 1; tick(); state_write = 0;
		end
		state_load = 1; tick(); state_load = 0;
		cpu = 16'h7000; #1;
		assert(fk_prg_allow && fk_prg == 22'h3C7000) else $fatal(1, "176 savestate restores WRAM");
		write_cpu(16'h5010, 0);
		write_cpu(16'h5013, 2);
		write_cpu(16'h8000, 10);
		write_cpu(16'h8001, 5);
		ppu = 14'h0400; #1;
		assert(fk_chr_allow && fk_chr == 22'h201400) else $fatal(1, "176 extended CHR bank 10");
		fk_flags[41] = 1;
		write_cpu(16'h5010, 8'h20);
		assert(fk_chr_allow && fk_chr == 22'h3E1400) else $fatal(1, "176 mixed CHR RAM is separate");
		write_cpu(16'hC000, 0);
		write_cpu(16'hE001, 0);
		rise_a12();
		assert(!fk_irq) else $fatal(1, "176 IRQ delay");
		repeat (2) tick();
		assert(fk_irq) else $fatal(1, "176 delayed MMC3 IRQ");
		fk_en = 0;

		waixing_en = 1;
		flags = 32'd117;
		cpu = 16'h8000; #1;
		assert(waixing_prg == 22'h1F8000) else $fatal(1, "117 boot is last 32 KiB");
		write_cpu(16'h8003, 2);
		cpu = 16'hE000; #1;
		assert(waixing_prg == 22'h004000) else $fatal(1, "117 fourth PRG bank is writable");
		write_cpu(16'hA006, 8'h17);
		ppu = 14'h1800; #1;
		assert(waixing_chr == 22'h205C00) else $fatal(1, "117 independent CHR bank");
		write_cpu(16'hC001, 2);
		write_cpu(16'hC003, 0);
		write_cpu(16'hE000, 1);
		rise_a12();
		assert(!waixing_irq) else $fatal(1, "117 first scanline");
		rise_a12();
		assert(waixing_irq) else $fatal(1, "117 second scanline IRQ");
		write_cpu(16'hC002, 0);
		rise_a12();
		assert(!waixing_irq) else $fatal(1, "117 IRQ is one-shot");

		waixing_en = 0; tick(); waixing_en = 1; flags = 32'd252;
		write_cpu(16'hA000, 4);
		cpu = 16'hA000; #1;
		assert(waixing_prg == 22'h8000) else $fatal(1, "252 PRG bank");
		write_cpu(16'hB008, 7); // CHR slot 1, low nibble
		ppu = 14'h0400; #1;
		assert(waixing_chr_allow && waixing_chr == 22'h3FFC00) else $fatal(1, "252 CHR RAM page 7");
		write_cpu(16'hB00C, 1);
		assert(!waixing_chr_allow && waixing_chr == 22'h205C00) else $fatal(1, "252 CHR ROM nibble wiring");
		write_cpu(16'hF000, 15);
		write_cpu(16'hF004, 15);
		write_cpu(16'hF008, 6);
		tick();
		assert(waixing_irq) else $fatal(1, "252 VRC4 CPU mode IRQ");
		write_cpu(16'hF00C, 0);
		assert(!waixing_irq) else $fatal(1, "252 IRQ acknowledge");

		waixing_en = 0; tick(); waixing_en = 1; flags = 32'd253;
		write_cpu(16'h8010, 7);
		write_cpu(16'h8000, 3);
		cpu = 16'h8000; #1;
		assert(waixing_prg == 22'hE000) else $fatal(1, "253 exact PRG register");
		write_cpu(16'hB000, 4);
		ppu = 0; #1;
		assert(waixing_chr_allow && waixing_chr == 22'h3FF800) else $fatal(1, "253 CHR RAM page 4");
		write_cpu(16'hF000, 15);
		write_cpu(16'hF004, 15);
		write_cpu(16'hF008, 2);
		repeat (113) tick();
		assert(!waixing_irq) else $fatal(1, "253 IRQ waits 114 CPU cycles");
		tick();
		assert(waixing_irq) else $fatal(1, "253 IRQ on 114th CPU cycle");
		waixing_en = 0;

		header(64, 0, 8'h02, 8'hB0);
		assert(loader_flags[63:60] == 7 && !loader_flags[41]) else $fatal(1, "176 iNES CHR RAM default");
		expect_loader(1);

		header(8'd40, 0, 8'h60, 8'hC0);
		assert({loader_flags[63:60], loader_flags[41:38]} == 8'h4F)
			else $fatal(1, "198 loader exports exact last PRG bank");
		downloading = 0;
		repeat (4) tick();
		assert(done && error) else $fatal(1, "truncated PRG rejected");

		header(1, 1, 0, 0);
		repeat (16384) send_byte(8'hAA);
		assert(mem_addr == 25'h200000) else $fatal(1, "CHR starts at SDRAM base");
		downloading = 0;
		repeat (4) tick();
		assert(done && error) else $fatal(1, "truncated CHR rejected");

		header(1, 1, 0, 0);
		repeat (16384) send_byte(8'hAA);
		repeat (8192) send_byte(8'h55);
		downloading = 0;
		repeat (4) tick();
		assert(done && !error) else $fatal(1, "complete PRG and CHR accepted");

		header(1, 0, 0, 0);
		repeat (16384) send_byte(8'hAA);
		downloading = 0;
		repeat (4) tick();
		assert(done && !error) else $fatal(1, "valid CHR-RAM ROM completes");

		header(1, 0, 8'h04, 0);
		repeat (512) begin
			indata_clk = 1; #1;
			assert(!mem_write) else $fatal(1, "trainer must not write into PRG");
			tick();
		end
		assert(mem_addr == 0) else $fatal(1, "PRG follows trainer at address zero");
		send_byte(8'hAA);
		repeat (16383) send_byte(8'hAA);
		expect_loader(0);

		header(1, 0, 8'h04, 0);
		repeat (511) send_byte(0);
		expect_loader(1);

		// 24 KiB (3 * 2^13) PRG and 8 KiB (1 * 2^13) CHR exponent encoding.
		header(8'h35, 8'h34, 0, 8'h08, 0, 8'hFF);
		repeat (24576) send_byte(8'hAA);
		assert(mem_addr == 25'h200000) else $fatal(1, "NES 2.0 exponent byte count");
		repeat (8192) send_byte(8'h55);
		expect_loader(0);
		header(1, 0, 0, 8'h08, 0, 1); // 257 x 16 KiB, not 1 x 16 KiB
		expect_loader(1);
		header(1, 0, 0, 8'h08, 4, 0); // Mapper 1024 cannot alias NROM
		expect_loader(1);
		header(128, 0, 8'h20, 8'hA8); // 2 MiB NES 2.0 FS304 conversion
		assert(cart_header_ok && !done && loader_flags[7:0] == 162 && prg_mask == 10'h3ff)
			else $fatal(1, "2 MiB PRG announces header validity before ROM copying");
		repeat (2097152) send_byte(8'hAA);
		expect_loader(0);
		header(1, 0, 0, 0, 0, 1);
		assert(loader_flags[37:36] == 1) else $fatal(1, "clean iNES PAL bit");
		expect_loader(1);
		loader_file_size = 25'd16;
		header(1, 0, 0, 0);
		assert(!cart_header_ok) else $fatal(1, "header-only dump accepted before copying");
		expect_loader(1);
		loader_file_size = 25'd24592; // PRG + CHR + header, missing trainer
		header(1, 1, 8'h04, 0);
		assert(!cart_header_ok) else $fatal(1, "declared trainer missing from file size");
		expect_loader(1);
		assert(dma_done && dma_error && !dma_header_ok) else $fatal(1, "DMA 未拒绝缺失的 Trainer");
		loader_file_size = 25'd25104;
		header(1, 1, 8'h04, 0);
		downloading = 0;
		repeat (4) tick();
		assert(dma_done && dma_header_ok && !dma_error && !dma_write &&
		       dma_prg == 16384 && dma_chr == 8192 && dma_extra == 0)
			else $fatal(1, "DMA 头解析或长度错误");
		loader_file_size = 25'h200010;
		header(96, 64, 8'h40, 8'hE8);
		downloading = 0;
		repeat (4) tick();
		assert(dma_done && dma_header_ok && !dma_error && dma_prg == 22'h180000 && dma_chr == 22'h80000)
			else $fatal(1, "DMA 大 ROM 解析失败");
		$display("NES compatibility checks passed");
		$finish;
	end
endmodule
