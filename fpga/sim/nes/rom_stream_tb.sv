`timescale 1ns/1ps

// Read-only replay of a local iNES 1.0 file (Verilator +ROM=/path/to/file.nes).
// Verifies the write address and value of every PRG/CHR byte. No ROM data is
// saved by the test. This is a loader check, not a game boot test.
module rom_stream_tb;
	logic clk = 0, reset = 1, downloading = 0, valid_byte = 0;
	logic [24:0] file_size;
	logic [7:0] data;
	wire [7:0] mem_data;
	wire [24:0] mem_addr;
	wire mem_write, done, error, header_ok;
	wire [63:0] flags;
	byte unsigned rom[0:3146255]; // 2 MiB PRG + 1 MiB CHR + 512 trainer + 16 header

	GameLoader loader(
		.clk(clk), .reset(reset), .file_size(file_size), .downloading(downloading),
		.filetype(8'd2), .is_bios(1'b1), .indata(data), .indata_clk(valid_byte),
		.clearval(1'b0), .cleardata(8'd0), .mem_addr(mem_addr),
		.mem_data(mem_data), .mem_write(mem_write), .mapper_flags(flags),
		.done(done), .error(error), .cart_header_ok(header_ok)
	);

	task automatic tick;
		#5 clk = 1;
		#5 clk = 0;
	endtask

	initial begin
		string path;
		int fd, bytes, payload, prg, chr, written;
		int expected_addr;
		assert($value$plusargs("ROM=%s", path)) else $fatal(1, "expected +ROM=...");
		fd = $fopen(path, "rb");
		assert(fd != 0) else $fatal(1, "could not open ROM");
		bytes = $fread(rom, fd);
		assert($fgetc(fd) < 0) else $fatal(1, "ROM exceeds test buffer");
		$fclose(fd);
		assert(bytes >= 16 && {rom[0], rom[1], rom[2], rom[3]} == 32'h4e45531a)
			else $fatal(1, "not an iNES file");
		assert(rom[7][3:2] != 2'b10) else $fatal(1, "replay tests iNES 1.0 only");
		payload = rom[6][2] ? 528 : 16;
		prg = int'(rom[4]) * 16384;
		chr = int'(rom[5]) * 8192;
		assert(bytes >= payload + prg + chr) else $fatal(1, "truncated input");
		file_size = 25'(bytes);
		written = 0;
		tick();
		reset = 0;
		downloading = 1;
		for (int n = 0; n < bytes && !done; n++) begin
			data = rom[n];
			valid_byte = 1;
			#1;
			if (n < payload || n >= payload + prg + chr) begin
				assert(!mem_write) else $fatal(1, "non-payload byte written");
			end else begin
				expected_addr = n - payload;
				if (expected_addr >= prg) expected_addr = expected_addr - prg + 'h200000;
				assert(mem_write && mem_addr == 25'(expected_addr) && mem_data == rom[n])
					else $fatal(1, "incorrect SDRAM write at input offset %h", n);
				written++;
			end
			tick();
			valid_byte = 0;
			tick();
			if (n == 15) assert(header_ok && !done) else $fatal(1, "header not accepted up front");
		end
		downloading = 0;
		repeat (64) tick();
		assert(done && !error && written == prg + chr) else $fatal(1, "ROM copy did not complete");
		$display("ROM stream verified: %s (%0d PRG bytes, %0d CHR bytes, mapper %0d)",
			path, prg, chr, flags[7:0]);
		$finish;
	end
endmodule
