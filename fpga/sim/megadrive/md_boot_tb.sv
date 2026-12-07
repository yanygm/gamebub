`timescale 1ns/1ps

module md_boot_tb;
    logic clk = 0;
    always #5 clk = !clk;
    logic clk_sys = 0;
    always @(posedge clk) clk_sys <= !clk_sys;
    logic reset = 1;
    wire board_ready, stall, cs, oe, lwr, uwr, cart_time, data_en, dtack;
    wire [22:0] address;
    wire [15:0] data_in, data_out;
    wire [7:0] r, g, b;
    wire hblank, vblank, dot;
    wire signed [15:0] audio_l;
    reg clock_enable = 1;
    always @(negedge clk) clock_enable <= reset || !board_ready || !stall;

    main console(
        .RESET_N(!reset), .MCLK2(clk && clock_enable), .CLK_SYS(clk_sys), .BOARD_READY(board_ready),
        .PAL(1'b0), .JAP(1'b0), .VIDEO_BORDER(1'b0), .VIDEO_H40CORR(1'b0),
        .VIDEO_BLEND(1'b0), .VIDEO_CRAMDOT(1'b0), .MD_MODE(1'b0), .CART_MODE(1'b0),
        .CART_M3_PAUSE(1'b0), .PAD1(12'd0), .PAD2(12'd0),
        .CART_CS(cs), .CART_OE(oe), .CART_LWR(lwr), .CART_UWR(uwr), .CART_TIME(cart_time),
        .CART_ADDR(address), .CART_DATA_WR(data_out),
        .CART_DATA(data_in), .CART_DATA_EN(data_en), .CART_DTACK(dtack),
        .R(r), .G(g), .B(b), .HBLANK(hblank), .VBLANK(vblank), .DOTCLK(dot), .AUDIO_L(audio_l)
    );

    wire rom_request;
    wire [24:0] rom_address;
    wire [127:0] rom_data;
    logic pending = 0;
    logic [3:0] wait_cycles = 0;
    logic [24:0] fetched_address;
    wire ready = !pending || wait_cycles == 0;
    MdCartridgeBridge bridge(
        .clock(clk), .reset(reset), .io_enabled(board_ready), .io_masterSystem(1'b0),
        .io_romSize(25'd4096), .io_romMask(24'hfff), .io_cs(cs), .io_oe(oe), .io_lwr(lwr), .io_uwr(uwr),
        .io_time(cart_time), .io_address(address), .io_dataWrite(data_out),
        .io_dataRead(data_in), .io_dataEnable(data_en), .io_dtack(dtack), .io_stall(stall),
        .io_rom_enable(rom_request), .io_rom_address(rom_address), .io_rom_ready(ready),
        .io_rom_dataRead(rom_data), .io_ram_done(1'b0), .io_ram_dataRead(16'hffff)
    );

    logic [15:0] rom [0:2047];
    int program_word = 'h100;
    bit direct, use_z80;
    task automatic emit(input logic [15:0] data);
        rom[program_word] = data;
        program_word++;
    endtask
    task automatic write_word(input logic [23:0] address, input logic [15:0] data);
        // MOVE.W #data,(address).L
        emit(16'h33fc);
        emit(data);
        emit({8'd0, address[23:16]});
        emit(address[15:0]);
    endtask
    task automatic ctrl(input logic [15:0] data);
        write_word(24'hc00004, data);
    endtask
    task automatic vdp_data(input logic [15:0] data);
        write_word(24'hc00000, data);
    endtask
    task automatic read_vram_to_wram(input logic [15:0] offset);
        // MOVE.W ($C00000).L,($FFxxxx).L
        emit(16'h33f9); emit(16'h00c0); emit(16'h0000);
        emit(16'h00ff); emit(offset);
    endtask
    task automatic psg_write(input logic [7:0] data);
        write_byte(24'hc00011, data);
    endtask
    task automatic write_byte(input logic [23:0] address, input logic [7:0] data);
        // MOVE.B #data,(address).L
        emit(16'h13fc); emit({8'd0, data}); emit({8'd0, address[23:16]}); emit(address[15:0]);
    endtask
    task automatic start_z80;
        // Z80 LD A,5A; LD (38),A; program the PSG via $7F11; JR -2.
        localparam logic [7:0] program_bytes[22] = '{
            8'h3e,8'h5a,8'h32,8'h38,8'h00,
            8'h3e,8'h80,8'h32,8'h11,8'h7f,
            8'h3e,8'h04,8'h32,8'h11,8'h7f,
            8'h3e,8'h90,8'h32,8'h11,8'h7f,8'h18,8'hfe
        };
        write_word(24'ha11100, 16'h0100); // BUSREQ
        write_word(24'ha11200, 16'h0100); // release RESET while waiting for the bus
        repeat (8) emit(16'h4e71);
        for (int i = 0; i < 22; i++) write_byte(24'ha00000 + 24'(i), program_bytes[i]);
        write_word(24'ha11200, 16'h0000);
        write_word(24'ha11100, 16'h0000);
        repeat (8) emit(16'h4e71);
        write_word(24'ha11200, 16'h0100);
    endtask

    function automatic [31:0] word_at(input [24:0] a);
        // Convert 68000 words into the byte order returned by Game Bub memory.
        logic [15:0] low, high;
        if (a >= 4096) return 32'hffffffff;
        low = rom[a[11:1]];
        high = rom[a[11:1] + 11'd1];
        return {high[7:0], high[15:8], low[7:0], low[15:8]};
    endfunction
    assign rom_data = pending && ready ?
        {word_at(fetched_address + 12), word_at(fetched_address + 8),
         word_at(fetched_address + 4), word_at(fetched_address)} : {4{32'hdeadbeef}};

    int fetches = 0, dma_fetches = 0, cycles = 0, stalled = 0;
    logic marker_written = 0;
    logic [15:0] readback_seen = 0;
    logic [14:0] marker_address;
    always @(posedge console.MCLK2) begin
        if (console.ram_68k.we_a && console.ram_68k.data_a == 16'hBEEF && console.ram_68k.be_a == 2'b11) begin
            assert(console.md_board.VA == 23'h7f8008) else $fatal(1, "wrong CPU address for boot marker");
            marker_address <= console.ram_68k.addr_a;
            marker_written <= 1;
        end
        if (console.ram_68k.we_a && console.ram_68k.be_a == 2'b11 &&
            console.md_board.VA >= 23'h7f8010 && console.md_board.VA < 23'h7f8020) begin
            assert(console.ram_68k.data_a == rom['h300 + int'(console.md_board.VA[3:0])])
                else $fatal(1, "VDP readback mismatch: RAM address=%h got=%h expected=%h",
                    console.md_board.VA, console.ram_68k.data_a, rom['h300 + int'(console.md_board.VA[3:0])]);
            readback_seen[console.md_board.VA[3:0]] <= 1;
        end
    end
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (stall) stalled <= stalled + 1;
        if (pending && wait_cycles != 0) wait_cycles <= wait_cycles - 1'd1;
        if (pending && ready) pending <= 0;
        if (rom_request && ready) begin
            fetched_address <= rom_address;
            pending <= 1;
            wait_cycles <= 12;
            fetches <= fetches + 1;
            assert(rom_address[3:0] == 0) else $fatal(1, "unaligned ROM line");
            if (rom_address >= 'h600 && rom_address < 'h800) dma_fetches <= dma_fetches + 1;
        end
    end

    logic red_seen = 0, green_seen = 0, blue_seen = 0, last_vblank = 1;
    int frame_cycle = 0, frame_stall = 0;
    int frames = 0, gated_frame_cycles = 0, frame_cycles = 0;
    logic signed [15:0] min_audio = 0, max_audio = 0;
    initial begin
        direct = $test$plusargs("direct");
        use_z80 = $test$plusargs("z80");
        rom[0] = 16'h00ff;
        rom[1] = 16'hff00;
        rom[2] = 16'h0000;
        rom[3] = 16'h0200;
        for (int w = 'h300; w < 'h400; w++) begin
            if (w < 'h304) rom[w] = w[0] ? 16'h2222 : 16'h1111;
            else rom[w] = 16'h121e ^ 16'(w * 391);
        end
        write_word(24'hff0010, 16'hbeef);
        ctrl(16'h8004);
        ctrl(16'h8114); // Mode 5, DMA on, display off while initializing
        ctrl(16'h8230); // plane A at $C000
        ctrl(16'h8407); // plane B at $E000
        ctrl(16'h8568); // sprites at $D000
        ctrl(16'h8700); // backdrop is palette color 0
        ctrl(16'h8c81); // H40
        ctrl(16'h8d3f); // HScroll at $FC00
        ctrl(16'h8f02); // two-byte auto-increment
        ctrl(16'h9001); // plane is 64 x 32
        ctrl(16'hc000);
        ctrl(16'h0000);
        vdp_data(16'h000e); // red
        vdp_data(16'h00e0); // green
        vdp_data(16'h0e00); // blue
        if (direct) begin
            ctrl(16'h4020);
            ctrl(16'h0000);
            for (int w = 'h300; w < 'h310; w++) vdp_data(rom[w]);
        end else begin
            ctrl(16'h9300); // 256 words from CPU address $000600
            ctrl(16'h9401);
            ctrl(16'h9500);
            ctrl(16'h9603);
            ctrl(16'h9700);
            ctrl(16'h4020);
            ctrl(16'h0080); // VRAM write to $0020, DMA
        end
        // Verify the exact VRAM tile, not just the presence of a color.
        ctrl(16'h0020); ctrl(16'h0000); // VRAM read address $0020
        for (int w = 0; w < 16; w++) read_vram_to_wram(16'h0020 + 16'(w * 2));
        ctrl(16'h4000);
        ctrl(16'h0003); // plane A name table at $C000
        vdp_data(16'h0001); // tile 1
        ctrl(16'h8154); // display on
        if (use_z80) start_z80();
        else begin
            psg_write(8'h80);
            psg_write(8'h04);
            psg_write(8'h90);
        end
        emit(16'h60fe);
        assert(program_word <= 'h300) else $fatal(1, "68000 test program overlaps DMA data");

        repeat (32) @(negedge clk);
        #1 reset = 0;
        repeat (10000000) begin
            @(negedge clk);
            if (marker_written) begin
                if (audio_l < min_audio) min_audio = audio_l;
                if (audio_l > max_audio) max_audio = audio_l;
            end
            if (marker_written && dot && !hblank && !vblank) begin
                red_seen |= r >= 8'h80 && g < 8'h20 && b < 8'h20;
                green_seen |= g >= 8'h80 && r < 8'h20 && b < 8'h20;
                blue_seen |= b >= 8'h80 && r < 8'h20 && g < 8'h20;
            end
            if (marker_written && vblank && !last_vblank) begin
                if (frame_cycle != 0) begin
                    frame_cycles = cycles - frame_cycle;
                    gated_frame_cycles = frame_cycles - (stalled - frame_stall);
                    frames++;
                end
                frame_cycle = cycles;
                frame_stall = stalled;
                if (frames >= 2 && red_seen && green_seen && blue_seen && (&readback_seen)) break;
            end
            last_vblank = vblank;
        end
        assert(marker_written && console.ram_68k.mem[marker_address] == 16'hBEEF)
            else $fatal(1, "68000 did not run test ROM: ready=%b fetches=%0d ROM address=%h reset_n=%b",
                board_ready, fetches, fetched_address, console.md_board.RESET);
        $display("VDP: direct=%b, colors=%b%b%b, DMA fetches=%0d, frame=%0d clocks (%0d board clocks)",
            direct, red_seen, green_seen, blue_seen, dma_fetches, frame_cycles, gated_frame_cycles);
        assert(red_seen && green_seen && blue_seen && frames >= 2)
            else $fatal(1, "VDP did not render the test tile");
        assert(&readback_seen) else $fatal(1, "missing VDP readbacks: %h", readback_seen);
        assert(direct || dma_fetches == 32)
            else $fatal(1, "VDP did not read the DMA source");
        assert(frame_cycles >= 1790000 && frame_cycles <= 1810000)
            else $fatal(1, "steady-state frame stretched beyond NTSC budget");
        assert(!use_z80 || console.ram_z80.mem['h38] == 8'h5a)
            else $fatal(1, "Z80 did not execute its program from work RAM");
        assert(int'(max_audio) - int'(min_audio) > 256)
            else $fatal(1, "PSG tone did not reach filtered audio output");
        $display("Audio range: %0d through %0d", min_audio, max_audio);
        $finish;
    end
endmodule
