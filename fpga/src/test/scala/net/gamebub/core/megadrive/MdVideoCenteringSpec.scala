package net.gamebub.core.megadrive

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import org.scalatest.freespec.AnyFreeSpec

class MdVideoCenteringSpec extends AnyFreeSpec {
  // Drive one line as the core would: `active` DOTCLKs with game pixels,
  // then `blank` DOTCLKs inside hblank, repeated. Each DOTCLK is a one-cycle
  // pulse of dotclkPulse. Returns (hblank rising edges, pad pulses).
  private def runLine(active: Int, blank: Int, enable: Boolean): (Int, Int) = {
    var edges = 0
    var pads = 0
    simulate(new MdVideoCentering) { dut =>
      dut.reset.poke(true.B)
      dut.io.enable.poke(enable.B)
      dut.io.dotclkPulse.poke(false.B)
      dut.io.hblank.poke(true.B)
      dut.io.vblank.poke(false.B)
      dut.io.gamePixel.poke(false.B)
      dut.clock.step()
      dut.reset.poke(false.B)

      var prevHblank = true
      // Run three lines; count edges over all of them but count pad pulses
      // only in the last (fully warmed-up, steady-state) line.
      var lineNo = 0
      for (_ <- 0 until 3) {
        lineNo += 1
        val countPadsHere = lineNo == 3
        if (countPadsHere) pads = 0
        for (_ <- 0 until active) {
          dut.io.hblank.poke(false.B)
          // gamePixel is a one-DOTCLK pulse in the real core
          // (videoPixelValid = RegNext(DOTCLK)), so keep it in sync with pulse.
          dut.io.gamePixel.poke(true.B)
          dut.io.dotclkPulse.poke(true.B)
          dut.clock.step()
          if (countPadsHere && dut.io.pad.peek().litToBoolean) pads += 1
          val hb1 = dut.io.outHblank.peek().litToBoolean
          if (hb1 && !prevHblank) edges += 1
          prevHblank = hb1
          dut.io.gamePixel.poke(false.B)
          dut.io.dotclkPulse.poke(false.B)
          dut.clock.step()
          if (countPadsHere && dut.io.pad.peek().litToBoolean) pads += 1
          val hb0 = dut.io.outHblank.peek().litToBoolean
          if (hb0 && !prevHblank) edges += 1
          prevHblank = hb0
        }
        for (_ <- 0 until blank) {
          dut.io.hblank.poke(true.B)
          dut.io.gamePixel.poke(false.B)
          dut.io.dotclkPulse.poke(true.B)
          dut.clock.step()
          if (countPadsHere && dut.io.pad.peek().litToBoolean) pads += 1
          val hb1 = dut.io.outHblank.peek().litToBoolean
          if (hb1 && !prevHblank) edges += 1
          prevHblank = hb1
          dut.io.dotclkPulse.poke(false.B)
          dut.clock.step()
          if (countPadsHere && dut.io.pad.peek().litToBoolean) pads += 1
          val hb0 = dut.io.outHblank.peek().litToBoolean
          if (hb0 && !prevHblank) edges += 1
          prevHblank = hb0
        }
      }
    }
    (edges, pads)
  }

  "a 320-wide game emits exactly one hblank edge per line and no pad" in {
    val (edges, pads) = runLine(active = 320, blank = 40, enable = true)
    assert(edges == 3, s"expected 3 hblank edges over 3 lines, got $edges")
    assert(pads == 0, s"expected no pad for a 320-wide game, got $pads")
  }

  "a 256-wide game emits exactly one hblank edge per line" in {
    val (edges, _) = runLine(active = 256, blank = 40, enable = true)
    assert(edges == 3, s"expected 3 hblank edges over 3 lines, got $edges")
  }

  "a 256-wide game pads (320-256)/2 columns per line, minus the window-setup cycle" in {
    val (_, pads) = runLine(active = 256, blank = 40, enable = true)
    // 32 minus the one DOTCLK spent establishing padWindow after the hblank
    // edge (the gate that preserves the single-edge-per-line invariant).
    assert(pads == 31, s"expected 31 pad pulses in a steady-state 256-wide line, got $pads")
  }

  "disabling centering produces no pad" in {
    val (_, pads) = runLine(active = 256, blank = 40, enable = false)
    assert(pads == 0, s"expected no pad when disabled, got $pads")
  }

  // Drive `vblankLines` lines with vblank asserted (hblank still toggles in
  // real hardware), then `activeLines` normal lines. Returns the pad count
  // of the first active line, which is what lands at the TOP of the
  // framebuffer after vblank resets X/Y to zero.
  private def firstActiveLinePads(vblankLines: Int, active: Int, blank: Int): Int = {
    var pads = 0
    simulate(new MdVideoCentering) { dut =>
      dut.reset.poke(true.B)
      dut.io.enable.poke(true.B)
      dut.io.dotclkPulse.poke(false.B)
      dut.io.hblank.poke(true.B)
      dut.io.vblank.poke(true.B)
      dut.io.gamePixel.poke(false.B)
      dut.clock.step()
      dut.reset.poke(false.B)

      def driveLine(activePx: Int, blankPx: Int, inVblank: Boolean, count: Boolean): Unit = {
        for (_ <- 0 until activePx) {
          dut.io.hblank.poke(false.B)
          dut.io.vblank.poke(inVblank.B)
          dut.io.gamePixel.poke((!inVblank).B)
          dut.io.dotclkPulse.poke(true.B)
          dut.clock.step()
          if (count && dut.io.pad.peek().litToBoolean) pads += 1
          dut.io.gamePixel.poke(false.B)
          dut.io.dotclkPulse.poke(false.B)
          dut.clock.step()
          if (count && dut.io.pad.peek().litToBoolean) pads += 1
        }
        for (_ <- 0 until blankPx) {
          dut.io.hblank.poke(true.B)
          dut.io.gamePixel.poke(false.B)
          dut.io.vblank.poke(inVblank.B)
          dut.io.dotclkPulse.poke(true.B)
          dut.clock.step()
          if (count && dut.io.pad.peek().litToBoolean) pads += 1
          dut.io.dotclkPulse.poke(false.B)
          dut.clock.step()
          if (count && dut.io.pad.peek().litToBoolean) pads += 1
        }
      }

      for (_ <- 0 until vblankLines) driveLine(256, 40, inVblank = true, count = false)
      // First active line after vblank: its pads land on the top raster row.
      driveLine(active, blank, inVblank = false, count = true)
    }
    pads
  }

  "the first line after vblank is padded like any other line (no thin line at top-left)" in {
    val pads = firstActiveLinePads(vblankLines = 3, active = 256, blank = 40)
    assert(pads == 31,
      s"first active line after vblank must have 31 pad columns, got $pads " +
      "(missing pads shift the top row left and leave a thin line at the top-left)")
  }
}
