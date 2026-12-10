// See LICENSE for license details.

package net.gamebub.core.megadrive

import chisel3._
import chisel3.util._

/**
 * Centers a narrow MegaDrive video mode (H32, 256 pixels) inside the
 * framework's fixed 320-pixel framebuffer by emitting black pad columns
 * during hblank.
 *
 * The framework (HandheldTop) moves its framebuffer write pointer like this:
 *   - on the single 0->1 edge of hblank: X := 0, Y := Y+1
 *   - while hblank is low and dataEnable is high: write at (Y, X), then X := X+1
 *
 * Therefore the number of 0->1 edges of outHblank MUST equal exactly one per
 * line; otherwise framebufferY overruns and the picture tears/jitters. This
 * module guarantees that by masking hblank with `padWindow`, a stable level
 * that is high for the whole hblank interval once padding starts. Pad pixels
 * (`pad`) are counted explicitly so exactly `narrowPad` of them are emitted.
 */
class MdVideoCentering extends Module {
  val io = IO(new Bundle {
    /// Enable centering (disable for a left-aligned picture).
    val enable = Input(Bool())
    /// One-cycle pulse per DOTCLK while the core is ready.
    val dotclkPulse = Input(Bool())
    /// Core hblank, already synchronized into the system clock domain.
    val hblank = Input(Bool())
    /// Core vblank, already synchronized into the system clock domain.
    val vblank = Input(Bool())
    /// True for real (non-blanking) game pixels.
    val gamePixel = Input(Bool())
    /// hblank to hand to the framework.
    val outHblank = Output(Bool())
    /// True on the DOTCLK cycles that must be written as black pad.
    val pad = Output(Bool())
  })

  val lineActiveCount = RegInit(0.U(10.W))
  val lastLineActive = RegInit(320.U(10.W))
  val enteringHblank = io.hblank && !RegNext(io.hblank, true.B)
  val leavingHblank = !io.hblank && RegNext(io.hblank, true.B)
  when (enteringHblank) {
    when (lineActiveCount =/= 0.U) { lastLineActive := lineActiveCount }
    lineActiveCount := 0.U
  } .elsewhen (io.gamePixel) {
    when (lineActiveCount < 1023.U) { lineActiveCount := lineActiveCount + 1.U }
  }

  val narrowPad = Mux(lastLineActive >= 320.U, 0.U, (320.U - lastLineActive) >> 1)
  val padEnable = io.enable && narrowPad =/= 0.U

  // padWindow is a stable level: set once we are inside hblank (after the real
  // line-end edge) and cleared when the core leaves hblank. Masking hblank with
  // it leaves exactly one rising edge per line. A 320-wide game never enters
  // the window.
  // The !enteringHblank gate is essential: padWindow and outHblank update on
  // the same clock edge, so without it the hblank rising edge would be masked
  // in the very cycle it is born and HandheldTop would never see a line end.
  // Delaying the window by one DOTCLK costs one pad column (31 instead of 32),
  // which is visually irrelevant, and keeps the one-edge-per-line invariant.
  //
  // Do NOT clear padWindow on vblank, and do NOT gate `pad` with !vblank.
  // The pads emitted during a line's hblank are what fill the LEFT columns of
  // the NEXT line (HandheldTop resets X to 0 on the hblank edge, then dataEnable
  // advances X across the pad slots). The top raster row's pads therefore have
  // to come from the last hblank inside vblank. Gating pads off during vblank
  // starves row 0 of its left border: the first game pixel lands at X=0 while
  // every other row starts at X=31, leaving a one-row thin line at the
  // top-left. For those vblank pads to land correctly, HandheldTop's vblank
  // branch must NOT pin framebufferX to 0 every cycle: it now holds Y at 0
  // but rewinds X only on the hblank edge and lets dataEnable advance it,
  // exactly as on visible lines. Cores that emit no pixels in vblank keep
  // X=0 and are unaffected.
  val padWindow = RegInit(false.B)
  when (leavingHblank) {
    padWindow := false.B
  } .elsewhen (padEnable && io.hblank && !enteringHblank) {
    padWindow := true.B
  }

  // Emit exactly narrowPad pad pixels, independent of the previous line's
  // blanking length.
  val padCount = RegInit(0.U(10.W))
  when (!padWindow) {
    padCount := 0.U
  } .elsewhen (padCount < narrowPad && io.dotclkPulse) {
    padCount := padCount + 1.U
  }

  io.pad := padWindow && padCount < narrowPad && io.dotclkPulse
  io.outHblank := io.hblank && !padWindow
}
