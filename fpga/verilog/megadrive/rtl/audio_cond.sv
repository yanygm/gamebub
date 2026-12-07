//
// audio_cond.sv
//
// Copyright (c) 2023 Alexey Melnikov
// 
// This source file is free software: you can redistribute it and/or modify 
// it under the terms of the GNU General Public License as published 
// by the Free Software Foundation, either version 3 of the License, or 
// (at your option) any later version. 
// 
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of 
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the 
// GNU General Public License for more details.
// 
// You should have received a copy of the GNU General Public License 
// along with this program.  If not, see <http://www.gnu.org/licenses/>. 
//

module audio_cond
(
	input         clk,
	input         reset,
	input         mute,

	input   [1:0] lpf_mode,
	input         fm_mode,

	input         fm_clk1,
	input         fm_sel23,
	input   [8:0] MOL,
	input   [8:0] MOR,
	input   [9:0] MOL_2612,
	input   [9:0] MOR_2612,
	input  [15:0] PSG,
	input  [13:0] sms_fm_audio,

	output [15:0] AUDIO_L,
	output [15:0] AUDIO_R
);

reg  [15:0] md_fm_l, md_fm_r;
always @(posedge clk) begin
	reg [13:0] out_l, out_r;
	reg [13:0] MOL3_s,MOR3_s,MOL2_s,MOR2_s;
	reg [13:0] fm_l,fm_r;
	reg        clk_d1, clk_d2, clk_d3, sel23_d1, sel23_d2;
	
	MOL3_s <= {{6{~MOL[8]}},MOL[7:0]};
	MOR3_s <= {{6{~MOR[8]}},MOR[7:0]};
	MOL2_s <= {{5{MOL_2612[9]}},MOL_2612[8:0]} + {{5{MOL_2612[9]}},MOL_2612[8:0]} + {{5{MOL_2612[9]}},MOL_2612[8:0]};
	MOR2_s <= {{5{MOR_2612[9]}},MOR_2612[8:0]} + {{5{MOR_2612[9]}},MOR_2612[8:0]} + {{5{MOR_2612[9]}},MOR_2612[8:0]};
	fm_l   <= fm_mode ? MOL3_s : MOL2_s;
	fm_r   <= fm_mode ? MOR3_s : MOR2_s;

	clk_d1 <= fm_clk1;
	clk_d2 <= clk_d1;

	sel23_d1 <= fm_sel23;
	sel23_d2 <= sel23_d1;

	clk_d3 <= clk_d2;
	if(reset) begin
		out_l <= 0;
		out_r <= 0;
		md_fm_l <= 0;
		md_fm_r <= 0;
	end else if(clk_d3 & ~clk_d2) begin
		out_l <= out_l + fm_l;
		out_r <= out_r + fm_r;
		if(sel23_d2) begin
			md_fm_l <= {out_l + fm_l,2'b00};
			md_fm_r <= {out_r + fm_r,2'b00};
			out_l <= 0;
			out_r <= 0;
		end
	end
end

wire [15:0] md_fm_lpf_l;
wire [15:0] md_fm_lpf_r;

genesis_fm_lpf fm_lpf_l
(
	.clk(clk),
	.reset(reset),

	.in(md_fm_l),
	.out(md_fm_lpf_l)
);

genesis_fm_lpf fm_lpf_r
(
	.clk(clk),
	.reset(reset),

	.in(md_fm_r),
	.out(md_fm_lpf_r)
);

wire signed [17:0] psg_amp18 = $signed(PSG) + ($signed(PSG) >>> 1);
wire signed [15:0] psg_amp = (psg_amp18 > 18'sd32767) ? 16'sh7fff :
                            (psg_amp18 < -18'sd32768) ? 16'sh8000 : psg_amp18[15:0];
wire [15:0] psg;
// 8 kHz low pass at CLK_SYS/504, using the local fixed-point filter.
iir_1st_order psg_iir (
	.clk(clk), .reset(reset), .div(10'd504),
	.A2(-18'sd20068), .B1(18'sd6350), .B2(18'sd6350),
	.in(psg_amp), .out(psg)
);

reg [15:0] pre_lpf_l,pre_lpf_r;
// Preserve the original 2x gain for normal levels, but compress peaks instead
// of hard-clipping them. Loud FM/PSG mixes (music games) used to hit the
// hard limit every sample and sound distorted.
function automatic [15:0] soft_pcm(input logic signed [19:0] sample);
	logic signed [20:0] s;
	s = {sample, 1'b0};
	if (s > 21'sd24576) s = 21'sd24576 + ((s - 21'sd24576) >>> 2);
	else if (s < -21'sd24576) s = -21'sd24576 + ((s + 21'sd24576) >>> 2);
	if (s > 21'sd32767) s = 21'sd32767;
	if (s < -21'sd32768) s = -21'sd32768;
	return s[15:0];
endfunction

always @(posedge clk) begin
	reg [15:0] sms_fm;
	reg signed [19:0] al,ar;

	sms_fm <= ^sms_fm_audio[13:12] ? {{2{sms_fm_audio[13]}}, {12{sms_fm_audio[12]}}, 2'b00} : {sms_fm_audio[12],sms_fm_audio[12:0], 2'b00};

	al <= 20'($signed((lpf_mode == 1) ? md_fm_lpf_l : md_fm_l)) +
	      20'($signed(sms_fm)) + 20'($signed((lpf_mode == 3) ? psg_amp : psg));
	ar <= 20'($signed((lpf_mode == 1) ? md_fm_lpf_r : md_fm_r)) +
	      20'($signed(sms_fm)) + 20'($signed((lpf_mode == 3) ? psg_amp : psg));

	pre_lpf_l <= reset ? 16'd0 : soft_pcm(al);
	pre_lpf_r <= reset ? 16'd0 : soft_pcm(ar);
end

wire [15:0] audio_l, audio_r;
genesis_lpf lpf_left
(
	.clk(clk),
	.reset(reset),

	.lpf_mode(lpf_mode),
	.in(pre_lpf_l),
	.out(audio_l)
);

genesis_lpf lpf_right
(
	.clk(clk),
	.reset(reset),

	.lpf_mode(lpf_mode),
	.in(pre_lpf_r),
	.out(audio_r)
);

assign AUDIO_L = mute ? 16'd0 : audio_l;
assign AUDIO_R = mute ? 16'd0 : audio_r;

endmodule
