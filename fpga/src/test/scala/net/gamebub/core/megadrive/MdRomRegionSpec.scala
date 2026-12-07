package net.gamebub.core.megadrive

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import org.scalatest.freespec.AnyFreeSpec

class MdRomRegionSpec extends AnyFreeSpec {
  class Decoder extends Module {
    val word = IO(Input(UInt(32.W)))
    val pal = IO(Output(Bool()))
    val japan = IO(Output(Bool()))
    val (p, j) = MdRomRegion.decode(word)
    pal := p
    japan := j
  }

  "recognizes J/U/E and hex masks in uploaded byte order" in {
    simulate(new Decoder) { dut =>
      for ((field, pal, japan) <- Seq(
        ("J   ", false, true), (" E  ", true, false), ("E   ", true, false), ("JUE ", false, false),
        ("1   ", false, true), ("8   ", true, false), ("C   ", false, false),
        ("    ", false, false)
      )) {
        val littleEndian = field.zipWithIndex.foldLeft(BigInt(0)) {
          case (word, (c, i)) => word | (BigInt(c.toInt) << (8 * i))
        }
        dut.word.poke(littleEndian.U)
        dut.pal.expect(pal.B)
        dut.japan.expect(japan.B)
      }
    }
  }
}
