package net.gamebub.core.megadrive

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import org.scalatest.freespec.AnyFreeSpec

class MdCartridgeBridgeSpec extends AnyFreeSpec {
  private def run(lineWords: Int = 1)(body: MdCartridgeBridge => Unit): Unit =
    simulate(new MdCartridgeBridge(lineWords)) { dut =>
    dut.reset.poke(true.B)
    dut.io.enabled.poke(false.B)
    dut.io.masterSystem.poke(false.B)
    dut.io.romSize.poke(0x600000.U)
    dut.io.romMask.poke(0xffffff.U)
    dut.io.cs.poke(false.B)
    dut.io.oe.poke(false.B)
    dut.io.lwr.poke(false.B)
    dut.io.uwr.poke(false.B)
    dut.io.time.poke(false.B)
    dut.io.address.poke(0.U)
    dut.io.dataWrite.poke(0.U)
    dut.io.rom.ready.poke(true.B)
    dut.io.rom.dataRead.poke("hdeadbeef".U)
    dut.io.ram.done.poke(false.B)
    dut.io.ram.dataRead.poke(0.U)
    dut.clock.step()
    dut.reset.poke(false.B)
    dut.io.enabled.poke(true.B)
    body(dut)
  }

  "returns all four big-endian reset vector words, once per access" in {
    run() { dut =>
      dut.io.cs.poke(true.B)
      dut.io.oe.poke(true.B)
      val words = Seq(0x00ff, 0xff00, 0x0000, 0x0200)
      for ((word, i) <- words.zipWithIndex) {
        dut.io.address.poke(i.U) // keep OE high across consecutive reads
        dut.io.stall.expect(true.B)
        dut.io.dataEnable.expect(false.B)
        dut.clock.step()
        dut.io.rom.enable.expect(true.B)
        dut.io.rom.address.expect((i / 2 * 4).U)
        dut.clock.step() // ready: command accepted, no reply yet
        dut.io.rom.ready.poke(false.B)
        for (_ <- 0 until 3) {
          dut.io.rom.enable.expect(false.B)
          dut.io.stall.expect(true.B)
          dut.io.dataEnable.expect(false.B)
          dut.clock.step()
        }
        val raw = if (i < 2) 0x00ffff00L else 0x00020000L
        dut.io.rom.dataRead.poke(raw.U)
        dut.io.rom.ready.poke(true.B)
        dut.clock.step()
        dut.io.dataRead.expect(word.U)
        dut.io.dataEnable.expect(true.B)
        dut.io.dtack.expect(false.B) // base ROM uses internal DTACK
        dut.io.stall.expect(false.B)
        dut.clock.step(4)
        dut.io.rom.enable.expect(false.B)
      }
      dut.io.oe.poke(false.B)
      dut.io.dataEnable.expect(false.B)
      dut.io.stall.expect(false.B)
    }
  }

  "keeps large-ROM reads out of backup RAM, and only DTACKs extended ROM after a reply" in {
    run() { dut =>
      dut.clock.step() // latch host ROM size/mask after reset release
      dut.io.cs.poke(true.B)
      dut.io.oe.poke(true.B)
      dut.io.address.poke(0x100000.U) // byte $200000, still in ROM
      dut.clock.step()
      dut.io.ram.enable.expect(false.B)
      dut.io.rom.enable.expect(true.B)
      dut.io.rom.address.expect(0x200000.U)
      dut.clock.step()
      dut.io.rom.dataRead.poke(0x56781234.U)
      dut.clock.step() // zero wait states, but still a separate response cycle
      dut.io.dataRead.expect(0x3412.U)

      dut.io.cs.poke(false.B)
      dut.io.address.poke(0x200000.U) // byte $400000: beyond the ASIC ROM select
      dut.io.stall.expect(true.B)
      dut.io.dtack.expect(false.B)
      dut.clock.step()
      dut.io.rom.address.expect(0x400000.U)
      dut.clock.step(2)
      dut.io.dtack.expect(true.B)
      dut.io.oe.poke(false.B)
      dut.io.dtack.expect(false.B)
    }
  }

  "preserves backup word addresses and CPU byte lanes" in {
    run() { dut =>
      dut.io.romSize.poke(0x100000.U)
      dut.io.cs.poke(true.B)
      dut.io.address.poke(0x100003.U)
      dut.io.uwr.poke(true.B)
      dut.io.dataWrite.poke(0xabcd.U)
      dut.clock.step()
      dut.io.rom.enable.expect(false.B)
      dut.io.ram.enable.expect(true.B)
      dut.io.ram.address.expect(3.U)
      dut.io.ram.dataWrite.expect(0xcdab.U)
      dut.io.ram.writeStrobe.expect(1.U)
      dut.io.ram.done.poke(true.B)
      dut.clock.step()
      dut.io.ram.enable.expect(false.B)
      dut.io.stall.expect(false.B)
    }
  }

  "serves every word of a cached line without stopping MCLK2 and drops it on reset/reload" in {
    run(lineWords = 4) { dut =>
      dut.io.cs.poke(true.B)
      dut.io.oe.poke(true.B)
      dut.io.address.poke(3.U)
      dut.io.stall.expect(true.B)
      dut.clock.step()
      dut.io.rom.enable.expect(true.B)
      dut.io.rom.address.expect(0.U)
      dut.clock.step()
      val words = Seq(0x0011, 0x2233, 0x4455, 0x6677, 0x8899, 0xaabb, 0xccdd, 0xeeff)
      val line = words.zipWithIndex.foldLeft(BigInt(0)) { case (bits, (w, i)) =>
        val little = (w & 255) << 8 | (w >> 8)
        bits | (BigInt(little) << (16 * i))
      }
      dut.io.rom.dataRead.poke(line.U)
      dut.clock.step()
      for ((w, i) <- words.zipWithIndex) {
        dut.io.address.poke(i.U)
        dut.io.stall.expect(false.B)
        dut.io.dataEnable.expect(true.B)
        dut.io.dataRead.expect(w.U)
        dut.io.rom.enable.expect(false.B)
        dut.clock.step()
      }
      dut.io.enabled.poke(false.B)
      dut.clock.step()
      dut.io.enabled.poke(true.B)
      dut.io.stall.expect(true.B)
    }
  }

  "mirrors short ROMs to the same SDRAM line and doesn't issue a second fetch for an alias" in {
    run(lineWords = 4) { dut =>
      dut.io.romSize.poke(0x40000.U)
      dut.io.romMask.poke(0x3ffff.U)
      dut.io.cs.poke(true.B)
      dut.io.oe.poke(true.B)
      dut.io.address.poke(0x20001.U)
      dut.clock.step()
      dut.io.rom.enable.expect(true.B)
      dut.io.rom.address.expect(0.U)
      dut.clock.step()
      dut.io.rom.dataRead.poke(0x34120000.U)
      dut.clock.step()
      dut.io.dataRead.expect(0x1234.U)
      dut.io.stall.expect(false.B)
      dut.io.address.poke(1.U)
      dut.io.dataRead.expect(0x1234.U)
      dut.io.stall.expect(false.B)
      dut.io.rom.enable.expect(false.B)
    }
  }
}
