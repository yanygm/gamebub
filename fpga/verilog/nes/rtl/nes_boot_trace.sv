// Read-only trace of the bytes actually sampled by the 6502 after reset.
module NesBootTrace (
	input wire clk,
	input wire reset,
	input wire sample,
	input wire [15:0] address,
	input wire [7:0] data,
	output reg [31:0] trace
);
	always @(posedge clk) begin
		if (reset) begin
			trace <= 0;
		end else if (sample) begin
			if (address == 16'hFFFC && !trace[29]) begin
				trace[29] <= 1;
				trace[7:0] <= data;
			end else if (address == 16'hFFFD && !trace[30]) begin
				trace[30] <= 1;
				trace[15:8] <= data;
			end else if (&trace[30:29] && !trace[31] && address == trace[15:0]) begin
				trace[31] <= 1;
				trace[23:16] <= data;
			end
		end
	end
endmodule
