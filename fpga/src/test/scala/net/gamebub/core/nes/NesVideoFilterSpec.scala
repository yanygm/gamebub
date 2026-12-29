package net.gamebub.core.nes

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import lib.video.Crt
import net.gamebub.framework.interface.VideoScalerV0
import org.scalatest.freespec.AnyFreeSpec

import scala.util.Random

/**
 * Checks the pixel-perfect zoom modes: each source pixel is shown by N x N
 * screen pixels, nearest-neighbor sampled, with the CRT effect suppressed
 * even when its settings ask for blur, scanlines and a shadow mask.
 */
class NesVideoFilterSpec extends AnyFreeSpec {
  import NesVideoFilter._

  case class Screen(width: Int, columnMajor: Boolean, hdmi: Boolean)
  val Lcd = Screen(800, columnMajor = true, hdmi = false)
  val Hdmi = Screen(720, columnMajor = false, hdmi = true)

  /** Source pixel at a frame coordinate, as an 8-bit RGB triple. */
  def frame(seed: Int): Seq[Seq[Seq[Int]]] = {
    val random = new Random(seed)
    Seq.fill(Height, Width)(Seq.fill(3)(random.nextInt(256)))
  }

  /** Integer reference independent of the scaler's fixed-point tables. */
  def model(image: Seq[Seq[Seq[Int]]], zoom: Int, screen: Screen)(x: Int, y: Int): Seq[Int] = {
    val left = (screen.width - Width * zoom) / 2
    val top = (ScreenRows - Height * zoom) / 2
    if (x < 0 || x >= screen.width || y < 0 || y >= ScreenRows ||
        x < left || x >= left + Width * zoom || y < top || y >= top + Height * zoom)
      Seq(0, 0, 0)
    else image((y - top) / zoom)((x - left) / zoom)
  }

  /**
   * Runs one screen position per cycle as the framework does, with the
   * framebuffer read [[VideoScalerV0.ReadLatency]] cycles after `frameX/Y`.
   */
  def run(image: Seq[Seq[Seq[Int]]], zoom: Int, screen: Screen, scan: Seq[(Int, Int)],
          crtEffects: Boolean = true): Seq[Seq[Int]] = {
    var out = Seq[Seq[Int]]()
    simulate(new NesVideoFilter(colorDepth = 8)) { dut =>
      dut.io.settings.zoom.poke(zoom.U)
      dut.io.settings.fullOverscan.poke(false.B)
      dut.io.settings.aspect.poke(Aspect43.U)
      // Ask for every CRT effect, to check that pixel-perfect disables them.
      dut.io.crt.blur.poke(1.U)
      dut.io.crt.scanlines.poke((if (crtEffects) 3 else 0).U)
      dut.io.crt.mask.poke((if (crtEffects) 3 else 0).U)
      dut.io.crt.maskPattern.poke(1.U)
      dut.io.screenWidth.poke(screen.width.U)
      dut.io.screenHeight.poke(480.U)
      dut.io.columnMajor.poke(screen.columnMajor.B)
      dut.io.hdmi.poke(screen.hdmi.B)
      val garbage = new Random(99)
      val reads = scala.collection.mutable.ArrayBuffer[Seq[Int]]()
      val results = Seq.newBuilder[Seq[Int]]
      for ((at, i) <- (scan ++ Seq.fill(Latency)((1000, 1000))).zipWithIndex) {
        dut.io.x.poke(at._1.U)
        dut.io.y.poke(at._2.U)
        val fx = dut.io.frameX.peek().litValue.toInt
        val fy = dut.io.frameY.peek().litValue.toInt
        reads += (if (fx < Width && fy < Height) image(fy)(fx)
                  else Seq.fill(3)(garbage.nextInt(256)))
        // frameX/frameY are LookupLatency cycles after x/y, and the frame data
        // is read ReadLatency cycles after frameX/frameY: feed the pixel that
        // was named ReadLatency cycles ago, as the framework does.
        val c = if (i >= VideoScalerV0.ReadLatency) reads(i - VideoScalerV0.ReadLatency)
                else Seq.fill(3)(garbage.nextInt(256))
        dut.io.dataIn.r.poke(c(0).U)
        dut.io.dataIn.g.poke(c(1).U)
        dut.io.dataIn.b.poke(c(2).U)
        if (i >= Latency) {
          val o = dut.io.dataOut
          results += Seq(o.r.peek().litValue.toInt, o.g.peek().litValue.toInt, o.b.peek().litValue.toInt)
        }
        dut.clock.step()
      }
      out = results.result()
    }
    out
  }

  def check(zoom: Int, screen: Screen, seed: Int): Unit = {
    val image = frame(seed)
    val s = Scalings(zoom * 16 + (if (screen.hdmi) 8 else 0))
    // Sample every position along each axis for pixel replication and borders.
    val scan = (0 to screen.width).map(x => (x, ScreenRows / 2)) ++
      (0 to ScreenRows).map(y => (screen.width / 2, y))
    val got = run(image, zoom, screen, scan)
    val wrong = got.zip(scan).collect {
      case (g, at) if g != model(image, zoom, screen)(at._1, at._2) => (g, at)
    }
    assert(wrong.isEmpty, s"zoom $zoom ${if (screen.hdmi) "HDMI" else "LCD"}: " +
      s"${wrong.size} of ${scan.size} pixels wrong, first: ${wrong.take(3)}")
    assert(s.stepX == s.stepY, s"zoom $zoom must have square pixels")
    assert(s.integer && s.pixelPerfect)
  }

  "pixel-perfect sizes: one source pixel is N screen pixels wide and tall" in {
    for (zoom <- Zoom1 to Zoom4; screen <- Seq(Lcd, Hdmi)) {
      val s = Scalings(zoom * 16 + (if (screen.hdmi) 8 else 0))
      assert(s.width == Width * zoom)
      assert(s.bottom - s.top == math.min(Height, ScreenRows / zoom))
      assert(s.stepX == 1.0 / zoom && s.stepY == 1.0 / zoom)
    }
  }

  "LCD, 1x: 256x240 pixels centered, with black border" in {
    check(Zoom1, Lcd, 1)
  }

  "LCD, 2x: 512x480, two screen pixels per source pixel" in {
    check(Zoom2, Lcd, 2)
    val image = frame(2)
    // At 2x the 512-column picture starts at screen x=144 and ends at x=655.
    val got = run(image, Zoom2, Lcd, Seq((144, 0), (145, 0), (143, 0), (655, 479), (656, 479)))
    assert(got(0) == image(0)(0) && got(1) == image(0)(0))
    assert(got(2) == Seq(0, 0, 0))              // left border
    assert(got(3) == image(239)(255))           // bottom-right source pixel
    assert(got(4) == Seq(0, 0, 0))              // right border
  }

  "LCD, 3x: 768x480, a centered 160-row window" in {
    check(Zoom3, Lcd, 3)
  }

  "LCD, 4x: a centered 120-row window, cropped horizontally" in {
    check(Zoom4, Lcd, 4)
  }

  "HDMI, all zooms: nearest-neighbor, no CRT effect" in {
    for (zoom <- Zoom1 to Zoom4) check(zoom, Hdmi, 10 + zoom)
  }

  "out-of-range zoom falls back to ordinary scaling" in {
    val image = frame(17)
    val scan = for (x <- 395 to 405; y <- 235 to 245) yield (x, y)
    // Blur on, scanlines off: this checks that vertical interpolation is
    // restored too, rather than silently treating reserved values as integer.
    assert(run(image, 7, Lcd, scan, crtEffects = false) ==
      run(image, ZoomOff, Lcd, scan, crtEffects = false))
  }
}
