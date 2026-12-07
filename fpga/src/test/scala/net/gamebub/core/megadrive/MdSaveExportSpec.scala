package net.gamebub.core.megadrive

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import org.scalatest.freespec.AnyFreeSpec

class MdSaveExportSpec extends AnyFreeSpec {
  "returns a full SRAM byte count, retries aborted reads and tracks writes during exports" in {
    simulate(new MdSaveExport) { dut =>
      for (pin <- Seq(dut.io.newRom, dut.io.ramWritten, dut.io.readStart, dut.io.readEnd))
        pin.poke(false.B)
      def pulse(pin: Bool): Unit = {
        pin.poke(true.B)
        dut.clock.step()
        pin.poke(false.B)
      }
      val size = HandheldMegadrive.SaveRamMaxBytes.U
      dut.io.size.expect(0.U)
      pulse(dut.io.ramWritten)
      dut.io.size.expect(size)
      pulse(dut.io.readStart)
      pulse(dut.io.readStart) // retry without READ_END
      dut.io.size.expect(size)
      pulse(dut.io.ramWritten)
      pulse(dut.io.readEnd)
      dut.io.size.expect(size)
      pulse(dut.io.readStart)
      pulse(dut.io.readEnd)
      dut.io.size.expect(0.U)
      pulse(dut.io.ramWritten)
      pulse(dut.io.newRom)
      dut.io.size.expect(0.U)
    }
  }
}
