package net.gamebub.core.megadrive

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import lib.mem.MemoryInterface
import org.scalatest.freespec.AnyFreeSpec

class MdMemoryCdcSpec extends AnyFreeSpec {
  class Harness extends Module {
    val io = IO(new Bundle {
      val abort = Input(Bool())
      val fast = new MemoryInterface(25, 128)
      val slow = Flipped(new MemoryInterface(25, 128))
    })
    val divider = RegInit(false.B)
    divider := !divider
    val cdc = Module(new MdMemoryCdc(25, 128))
    cdc.io.slowClock := divider.asClock
    cdc.io.slowReset := reset
    cdc.io.abort := io.abort
    cdc.io.fast <> io.fast
    cdc.io.slow <> io.slow
  }

  "crosses consecutive ROM read/SRAM write handshakes once with intact data" in {
    simulate(new Harness) { dut =>
      dut.io.abort.poke(false.B)
      dut.io.fast.enable.poke(false.B)
      dut.io.fast.address.poke(0.U)
      dut.io.fast.write.poke(false.B)
      dut.io.fast.dataWrite.poke(0.U)
      dut.io.fast.writeStrobe.poke(0.U)
      dut.io.slow.done.poke(false.B)
      dut.io.slow.dataRead.poke(0.U)
      dut.clock.step(4)

      for (i <- 0 until 8) {
        val address = 0x200000 + 16 * i
        val write = (i & 1) != 0
        val data = BigInt("fedc1234abcd9001", 16) << 64 | BigInt(i)
        dut.io.fast.enable.poke(true.B)
        dut.io.fast.address.poke(address.U)
        dut.io.fast.write.poke(write.B)
        dut.io.fast.dataWrite.poke(data.U)
        dut.io.fast.writeStrobe.poke(0x55aa.U)
        dut.clock.step(8)
        dut.io.fast.done.expect(false.B)
        dut.io.slow.enable.expect(true.B)
        dut.io.slow.address.expect(address.U)
        dut.io.slow.write.expect(write.B)
        dut.io.slow.dataWrite.expect(data.U)
        dut.io.slow.writeStrobe.expect(0x55aa.U)
        dut.io.slow.dataRead.poke((data ^ 0xff).U)
        dut.io.slow.done.poke(true.B)
        var cycles = 0
        while (!dut.io.fast.done.peek().litToBoolean && cycles < 8) {
          dut.clock.step()
          cycles += 1
        }
        dut.io.fast.done.expect(true.B)
        dut.io.fast.dataRead.expect((data ^ 0xff).U)
        dut.io.slow.enable.expect(false.B)
        dut.io.fast.enable.poke(false.B)
        dut.io.slow.done.poke(false.B)
        dut.clock.step()
        dut.io.fast.done.expect(false.B)
      }
    }
  }

  "abort recovers from a slow side that never asserts done" in {
    simulate(new Harness) { dut =>
      dut.io.abort.poke(false.B)
      dut.io.fast.enable.poke(false.B)
      dut.io.fast.address.poke(0.U)
      dut.io.fast.write.poke(false.B)
      dut.io.fast.dataWrite.poke(0.U)
      dut.io.fast.writeStrobe.poke(0.U)
      dut.io.slow.done.poke(false.B)
      dut.io.slow.dataRead.poke(0.U)
      dut.clock.step(4)

      // Issue a request whose slow side never completes it.
      dut.io.fast.enable.poke(true.B)
      dut.io.fast.address.poke(0x300000.U)
      dut.clock.step(8)
      dut.io.slow.enable.expect(true.B)
      dut.io.fast.done.expect(false.B)

      // Withdraw it via the watchdog abort, held for several fast cycles.
      dut.io.fast.enable.poke(false.B)
      dut.io.abort.poke(true.B)
      dut.clock.step(8)
      dut.io.abort.poke(false.B)
      dut.clock.step(8)
      dut.io.slow.enable.expect(false.B)
      dut.io.fast.done.expect(false.B)

      // A subsequent request must complete normally with intact data.
      val data = BigInt("123456789abcdef0", 16)
      dut.io.fast.enable.poke(true.B)
      dut.io.fast.address.poke(0x300010.U)
      dut.io.fast.dataWrite.poke(data.U)
      dut.clock.step(8)
      dut.io.slow.enable.expect(true.B)
      dut.io.slow.dataRead.poke((data ^ 0xff).U)
      dut.io.slow.done.poke(true.B)
      var cycles = 0
      while (!dut.io.fast.done.peek().litToBoolean && cycles < 12) {
        dut.clock.step()
        cycles += 1
      }
      dut.io.fast.done.expect(true.B)
      dut.io.fast.dataRead.expect((data ^ 0xff).U)
    }
  }
}
