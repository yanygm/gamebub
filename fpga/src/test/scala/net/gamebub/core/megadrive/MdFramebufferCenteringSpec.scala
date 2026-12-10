package net.gamebub.core.megadrive

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import org.scalatest.freespec.AnyFreeSpec

// Mirrors the framebuffer write pointer in platform.handheld.HandheldTop
// (the "Framebuffer writes" block). `fixVblankPad` models the corrected
// vblank branch that lets centering pad columns advance X during vblank.
class MdCenteringFbModel(fixVblankPad: Boolean) extends Module {
  val io = IO(new Bundle {
    val enable = Input(Bool())
    val dotclkPulse = Input(Bool())
    val hblank = Input(Bool())
    val vblank = Input(Bool())
    val gamePixel = Input(Bool())
    val fbX = Output(UInt(10.W))
    val fbY = Output(UInt(10.W))
    val pad = Output(Bool())
  })

  val centering = Module(new MdVideoCentering)
  centering.io.enable := io.enable
  centering.io.dotclkPulse := io.dotclkPulse
  centering.io.hblank := io.hblank
  centering.io.vblank := io.vblank
  centering.io.gamePixel := io.gamePixel

  val dataEnable = io.dotclkPulse && (centering.io.pad || io.gamePixel)
  io.pad := centering.io.pad

  val fbX = RegInit(0.U(10.W))
  val fbY = RegInit(0.U(10.W))
  val prevHb = RegInit(true.B)
  val hblankEdge = centering.io.outHblank && !prevHb
  prevHb := centering.io.outHblank

  if (fixVblankPad) {
    // Corrected: vblank holds Y at 0 but no longer pins X. Rewind X on each
    // vblank hblank edge; centering pad columns then advance X to narrowPad
    // and it stays there until the first visible line begins.
    when(io.vblank) {
      fbY := 0.U
      when(hblankEdge) {
        fbX := 0.U
      }.elsewhen(dataEnable) {
        fbX := fbX + 1.U
      }
    }.elsewhen(centering.io.outHblank) {
      when(hblankEdge) {
        fbX := 0.U
        fbY := fbY + 1.U
      }
    }.elsewhen(dataEnable) {
      fbX := fbX + 1.U
    }
  } else {
    // HandheldTop as shipped: vblank pins X=0 and Y=0 every cycle.
    when(io.vblank) {
      fbX := 0.U
      fbY := 0.U
    }.elsewhen(centering.io.outHblank) {
      when(hblankEdge) {
        fbX := 0.U
        fbY := fbY + 1.U
      }
    }.elsewhen(dataEnable) {
      fbX := fbX + 1.U
    }
  }

  io.fbX := fbX
  io.fbY := fbY
}

class MdFramebufferCenteringSpec extends AnyFreeSpec {
  private case class Pixel(x: Int, y: Int)

  // Drive a 256-wide game: several active lines first (so the centering
  // module learns lastLineActive=256 and enables pads), then vblank lines,
  // then two visible lines. Returns fbX/fbY sampled at the first active
  // pixel of each visible line (register value AFTER that write cycle).
  private def firstGamePixels(fix: Boolean): Seq[Pixel] = {
    val out = scala.collection.mutable.ArrayBuffer[Pixel]()
    simulate(new MdCenteringFbModel(fix)) { dut =>
      dut.reset.poke(true.B)
      dut.io.enable.poke(true.B)
      dut.io.dotclkPulse.poke(false.B)
      dut.io.hblank.poke(true.B)
      dut.io.vblank.poke(false.B)
      dut.io.gamePixel.poke(false.B)
      dut.clock.step()
      dut.reset.poke(false.B)

      def driveLine(activePx: Int, blankPx: Int, inVblank: Boolean, capture: Boolean): Unit = {
        var firstOfLine = true
        def one(hb: Boolean, gp: Boolean, pulse: Boolean): Unit = {
          dut.io.hblank.poke(hb.B)
          dut.io.vblank.poke(inVblank.B)
          dut.io.gamePixel.poke(gp.B)
          dut.io.dotclkPulse.poke(pulse.B)
          dut.clock.step()
          if (capture && !inVblank && gp && pulse && firstOfLine) {
            out += Pixel(
              dut.io.fbX.peek().litValue.toInt,
              dut.io.fbY.peek().litValue.toInt)
            firstOfLine = false
          }
        }
        // gamePixel is only valid on the DOTCLK pulse (pulse=true); on the
        // dead cycle it must be false, otherwise lineActiveCount double-counts
        // and narrowPad collapses to 0.
        for (_ <- 0 until activePx) {
          one(hb = false, gp = !inVblank, pulse = true)
          one(hb = false, gp = false, pulse = false)
        }
        for (_ <- 0 until blankPx) {
          one(hb = true, gp = false, pulse = true)
          one(hb = true, gp = false, pulse = false)
        }
      }
      // Warm up: three full 256-wide visible lines establish lastLineActive=256.
      for (_ <- 0 until 3) driveLine(256, 40, inVblank = false, capture = false)
      // Three vblank lines (blank active + hblank).
      for (_ <- 0 until 3) driveLine(256, 40, inVblank = true, capture = false)
      // Two visible lines to compare the top line against a steady-state line.
      driveLine(256, 40, inVblank = false, capture = true)
      driveLine(256, 40, inVblank = false, capture = true)
    }
    out.toSeq
  }

  "baseline: shipped vblank pointer leaves the first visible line uncentered" in {
    val px = firstGamePixels(fix = false)
    assert(px.length == 2, s"expected two visible lines, got ${px.length}")
    assert(px(0).x != px(1).x,
      s"shipped pointer should leave the top line uncentered: top X=${px(0).x}, " +
      s"steady-state X=${px(1).x} (a single thin row shifted left)")
  }

  "fixed: top line starts at the same X as steady-state lines, with Y aligned" in {
    val px = firstGamePixels(fix = true)
    assert(px.length == 2, s"expected two visible lines, got ${px.length}")
    assert(px(0).x == px(1).x,
      s"first visible line must start at the same X as later lines: " +
      s"top X=${px(0).x}, steady-state X=${px(1).x}")
    // The exact column depends on the DOTCLK pulse train in this model; the
    // invariant is that a 256-wide line is indented, not flush at X=0.
    assert(px(0).x > 0, s"centered 256-wide line must be indented from X=0, got ${px(0).x}")
    assert(px(0).y == 0, s"first visible line must write to Y=0, got ${px(0).y}")
    assert(px(1).y == 1, s"second visible line must write to Y=1, got ${px(1).y}")
  }
}
