# V6: investigating solid-color output with working audio

The V5 smoke test used a Verilog stand-in for the mixed-language VDP VRAM.
V6 uses the same native Verilog, byte-enable, read-first VRAM in Vivado and in
simulation. The 68000 regression now reads all 16 words of the test tile back
through the VDP data port and compares them with the data in ROM. Both
direct VDP writes and ROM-to-VRAM DMA must also render more than one color.

The worktree contained several incomplete source files when reopened. Their
missing tails and the two missing helpers used by `HandheldMegadrive` have
been restored. The previous ROM mapping, audio, save and LCD zoom changes
remain in place.

## Rebuild and test

Build from this worktree rather than reusing a V5 package:

```sh
cd fpga
python3 scripts/build_core.py --target gamebub_rev4 --name megadrive \
  --core-class net.gamebub.core.megadrive.HandheldMegadrive --build-root build/mega-v6
python3 scripts/package_core.py --name megadrive --build-root build/mega-v6 \
  --out build/package-v6
```

Install the entire `cores/yanygm.MegaDrive` directory from the new package.
The bitstream tag is `BuildTag=MD-107MHZ-V6;VideoVRAM=1;LcdZoom=1x2x`.
The generated Chisel/Verilator test does not prove Vivado BRAM inference or
board timing; check BRAM utilization and the post-route timing report.

If the game is still solid after sound starts, enable **Test Pattern** in the
core menu:

- The top is **blue** in V6. Cyan is the previous diagnostic pattern.
- Bottom left is green when the completed raw VDP frame had different colors.
- Bottom right is green when the pixels sent to the Game Bub framebuffer had
  different colors.
- Both red: inspect VDP/VRAM or game graphics data (including cartridge DMA).
- Left green and right red: inspect video conditioning and blanking.
- Both green but normal game output solid: inspect framebuffer/scanout.

The pause log also prints `VDP video trace`: bit 31 = raw colors differed,
bit 30 = conditioned colors differed, bits 18:0 = conditioned active-pixel
count in the last frame. A photo of the pattern or the log value, together
with a ROM filename and LCD/HDMI output, is enough for the next diagnosis.
