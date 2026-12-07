
module vram_ip
(
	input	  [7:0] address,
	input	 [31:0] byteena,
	input	        clock,
	input	[255:0] data,
	input	        wren,
	output reg [255:0] q
);

// Wide read-first RAM with byte enables. Use this same RTL in synthesis and
// simulation instead of relying on default VHDL enable/select ports across
// the language boundary. Keep the lanes in one memory for BRAM packing.
(* ram_style = "block" *) reg [255:0] mem [0:255];
integer row;
initial begin
	for (row = 0; row < 256; row = row + 1)
		mem[row] = 256'd0;
end

integer lane;
always @(posedge clock) begin
	q <= mem[address];
	if (wren)
		for (lane = 0; lane < 32; lane = lane + 1)
			if (byteena[lane]) mem[address][lane*8+:8] <= data[lane*8+:8];
end

endmodule
