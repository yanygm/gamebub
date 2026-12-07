package nes

import chisel3._
import chisel3.simulator.EphemeralSimulator._
import org.scalatest.freespec.AnyFreeSpec

import scala.collection.mutable

/**
 * Verifies NesRomLoader: RAM clear, iNES/NSF/FDS magic auto-detection,
 * GameLoader byte streaming, FDS BIOS copy, and 2 KiB EEPROM load/save.
 */
class NesRomLoaderSpec extends AnyFreeSpec {
  private def runWithMemory(initWords: Map[Long, Long] = Map.empty)(body: (NesRomLoader, mutable.Map[Long, Long], Array[Int]) => Unit): Unit = {
    val sdram = mutable.Map[Long, Long]() ++ initWords
    val eeprom = Array.fill(2048)(0)

    simulate(new NesRomLoader) { dut =>
      dut.reset.poke(true.B)
      dut.io.start.poke(false.B)
      dut.io.op.poke(NesRomLoader.Op.none)
      dut.io.romSize.poke(0.U)
      dut.io.biosLoaded.poke(false.B)
      dut.io.preserveTrainerRam.poke(false.B)
      dut.io.mem.done.poke(false.B)
      dut.io.mem.dataRead.poke(0.U)
      dut.io.loaderMemAddr.poke(0.U)
      dut.io.loaderMemWrite.poke(false.B)
      dut.io.loaderDone.poke(false.B)
      dut.io.loaderError.poke(false.B)
      dut.io.loaderCartHeaderOk.poke(false.B)
      dut.io.ch0Busy.poke(false.B)
      dut.io.eepromDout.poke(0.U)
      dut.clock.step(2)
      dut.reset.poke(false.B)

      body(dut, sdram, eeprom)
    }
  }

  private def serviceCycle(
    dut: NesRomLoader,
    sdram: mutable.Map[Long, Long],
    eeprom: Array[Int],
    streamed: mutable.ArrayBuffer[Int],
  ): Unit = {
    // 1-cycle memory response
    if (dut.io.mem.enable.peek().litToBoolean) {
      val addr = dut.io.mem.address.peek().litValue.toLong & ~3L
      if (dut.io.mem.write.peek().litToBoolean) {
        sdram(addr) = dut.io.mem.dataWrite.peek().litValue.toLong & 0xFFFFFFFFL
      } else {
        dut.io.mem.dataRead.poke(sdram.getOrElse(addr, 0L).U)
      }
      dut.io.mem.done.poke(true.B)
    } else {
      dut.io.mem.done.poke(false.B)
    }

    // EEPROM BRAM model (synchronous 1-cycle read, write on rising edge)
    val eAddr = dut.io.eepromAddr.peek().litValue.toInt
    val eWr = dut.io.eepromWren.peek().litToBoolean
    val eDin = dut.io.eepromDin.peek().litValue.toInt

    // Capture GameLoader bytes
    if (dut.io.loaderIndataClk.peek().litToBoolean) {
      streamed += dut.io.loaderIndata.peek().litValue.toInt
    }

    dut.clock.step()
    if (eWr) {
      eeprom(eAddr) = eDin
    }
    dut.io.eepromDout.poke(eeprom(eAddr).U)
  }

  "detects iNES magic, clears RAM, and streams ROM bytes to GameLoader" in {
    // Put a 20-byte fake .nes file at StagingBase (0x040_0000)
    val romBytes = Seq(
      0x4E, 0x45, 0x53, 0x1A, // "NES\x1A"
      0x01, 0x00, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00,
      0xAA, 0xBB, 0xCC, 0xDD,
    )
    val init = mutable.Map[Long, Long]()
    // Dirty CPU-RAM and CHR-VRAM that must be cleared
    init(NesRomLoader.CpuRamBase) = 0xDEADBEEFL
    init(NesRomLoader.VramBase) = 0x12345678L
    for (i <- romBytes.indices by 4) {
      val w = romBytes(i).toLong | (romBytes(i + 1).toLong << 8) | (romBytes(i + 2).toLong << 16) | (romBytes(i + 3).toLong << 24)
      init(NesRomLoader.StagingBase + i) = w
    }

    runWithMemory(init.toMap) { (dut, sdram, eeprom) =>
      val streamed = mutable.ArrayBuffer[Int]()
      dut.io.start.poke(true.B)
      dut.io.op.poke(NesRomLoader.Op.loadRom)
      dut.io.romSize.poke(romBytes.length.U)
      dut.clock.step()
      dut.io.start.poke(false.B)

      var cycles = 0
      var sawReset = false
      while (dut.io.busy.peek().litToBoolean && cycles < 300000) {
        if (dut.io.loaderReset.peek().litToBoolean) {
          sawReset = true
          assert(dut.io.loaderFiletype.peek().litValue == 2, "expected type_nes (bit 1)")
        }
        // Once all bytes are streamed and downloading drops, assert loaderDone
        if (streamed.length == romBytes.length && !dut.io.loaderDownloading.peek().litToBoolean) {
          dut.io.loaderDone.poke(true.B)
        }
        serviceCycle(dut, sdram, eeprom, streamed)
        cycles += 1
      }
      assert(!dut.io.busy.peek().litToBoolean, "loader did not finish")
      assert(sawReset, "GameLoader was not reset")
      assert(streamed.toSeq == romBytes, s"streamed bytes mismatch: $streamed")
      assert(sdram(NesRomLoader.CpuRamBase) == 0L, "CPU-RAM was not cleared")
      assert(sdram(NesRomLoader.VramBase) == 0L, "CHR-VRAM was not cleared")
      assert(!dut.io.isFds.peek().litToBoolean)
      assert(!dut.io.isNsf.peek().litToBoolean)
    }
  }

  "rejects UNIF and incomplete headers before starting GameLoader" in {
    val init = Map(NesRomLoader.StagingBase -> NesRomLoader.MagicUnif)
    runWithMemory(init) { (dut, sdram, eeprom) =>
      val streamed = mutable.ArrayBuffer[Int]()
      for ((magic, size) <- Seq((NesRomLoader.MagicUnif, 4096), (NesRomLoader.MagicNes, 12))) {
        sdram(NesRomLoader.StagingBase) = magic
        dut.io.op.poke(NesRomLoader.Op.loadRom)
        dut.io.romSize.poke(size.U)
        dut.io.start.poke(true.B)
        dut.clock.step()
        dut.io.start.poke(false.B)
        for (_ <- 0 until 1100 if dut.io.busy.peek().litToBoolean)
          serviceCycle(dut, sdram, eeprom, streamed)
        dut.io.busy.expect(false.B)
        dut.io.error.expect(true.B)
        dut.io.isFds.expect(false.B)
        assert(streamed.isEmpty)
      }
    }
  }

  "allows a Save upload during iNES/NSF ROM loading but waits for FDS disk writes" in {
    import NesRomLoader._
    runWithMemory() { (dut, sdram, eeprom) =>
      val magicFds = 0x1A534446L
      for ((magic, isFds) <- Seq((MagicNes, false), (MagicNsf, false), (magicFds, true))) {
        sdram(StagingBase) = magic
        val streamed = mutable.ArrayBuffer[Int]()
        dut.io.romSize.poke(16.U)
        dut.io.loaderDone.poke(false.B)
        dut.io.op.poke(Op.loadRom)
        dut.io.start.poke(true.B)
        dut.clock.step()
        dut.io.start.poke(false.B)

        // While the header is unknown the MCU cannot race a potential FDS write.
        dut.io.saveUploadConflict.expect(true.B)
        var cycles = 0
        while (streamed.isEmpty && cycles < 1200) {
          serviceCycle(dut, sdram, eeprom, streamed)
          cycles += 1
        }
        assert(streamed.nonEmpty, "ROM streaming did not start")
        dut.io.busy.expect(true.B)
        dut.io.saveUploadConflict.expect(isFds.B)
        // Deliberately keep GameLoader busy for a while, including after the
        // last input byte. Save can proceed even without a ROM completion.
        for (_ <- 0 until 60) {
          dut.io.busy.expect(true.B)
          dut.io.saveUploadConflict.expect(isFds.B)
          serviceCycle(dut, sdram, eeprom, streamed)
        }
        dut.io.loaderDone.poke(true.B)
        dut.clock.step()
        dut.io.busy.expect(false.B)
        dut.io.saveUploadConflict.expect(false.B)
      }
    }
  }

  "announces a validated iNES header independently of ROM copying and drops trailing bytes" in {
    import NesRomLoader._
    runWithMemory(Map(StagingBase -> MagicNes, (StagingBase + 4) -> 1L)) { (dut, sdram, eeprom) =>
      val streamed = mutable.ArrayBuffer[Int]()
      dut.io.op.poke(Op.loadRom)
      dut.io.romSize.poke(0x20_0010.U) // keep most of the file pending
      dut.io.start.poke(true.B)
      dut.clock.step()
      dut.io.start.poke(false.B)
      for (_ <- 0 until 1200 if streamed.size < 16)
        serviceCycle(dut, sdram, eeprom, streamed)
      assert(streamed.size == 16)
      dut.io.busy.expect(true.B)
      dut.io.cartHeaderAccepted.expect(false.B)
      dut.io.loaderCartHeaderOk.poke(true.B)
      serviceCycle(dut, sdram, eeprom, streamed)
      dut.io.cartHeaderAccepted.expect(true.B)

      // The command layer can acknowledge setup, but this busy signal
      // must remain asserted while ROM data is still being copied.
      dut.clock.step(64)
      dut.io.busy.expect(true.B)
      // Do not skip any bytes or release the CPU until the final SDRAM
      // write is accepted as well as GameLoader being done.
      dut.io.ch0Busy.poke(true.B)
      dut.io.loaderDone.poke(true.B)
      for (_ <- 0 until 12) serviceCycle(dut, sdram, eeprom, streamed)
      dut.io.busy.expect(true.B)
      dut.io.ch0Busy.poke(false.B)
      for (_ <- 0 until 16 if dut.io.busy.peek().litToBoolean)
        serviceCycle(dut, sdram, eeprom, streamed)
      dut.io.busy.expect(false.B)
      assert(streamed.size < 64, "trailing bytes should not be streamed")
      dut.io.start.poke(true.B)
      dut.clock.step()
      dut.io.start.poke(false.B)
      dut.io.cartHeaderAccepted.expect(false.B)

      dut.io.loaderDone.poke(false.B)
      dut.io.loaderCartHeaderOk.poke(false.B)
      streamed.clear()
      for (_ <- 0 until 1200 if streamed.size < 16)
        serviceCycle(dut, sdram, eeprom, streamed)
      assert(streamed.size == 16)
      dut.io.loaderError.poke(true.B)
      dut.io.loaderDone.poke(true.B)
      for (_ <- 0 until 16 if dut.io.busy.peek().litToBoolean)
        serviceCycle(dut, sdram, eeprom, streamed)
      dut.io.cartHeaderAccepted.expect(false.B)
      dut.io.busy.expect(false.B)
      dut.io.error.expect(true.B)
    }
  }

  "copies a trainer after save initialization without clobbering existing battery data" in {
    import NesRomLoader._
    val header = Map(StagingBase -> MagicNes, (StagingBase + 4) -> 0x00040001L)
    val trainer = (0 until TrainerSize by 4).map(n => (TrainerStageBase + n) -> (0x12340000L + n)).toMap
    val erasedRam = (0 until TrainerSize by 4).map(n => (TrainerDestBase + n) -> 0xFFFFFFFFL).toMap
    runWithMemory(header ++ trainer ++ erasedRam) { (dut, sdram, eeprom) =>
      val streamed = mutable.ArrayBuffer[Int]()
      def start(op: Op.Type): Unit = {
        dut.io.op.poke(op)
        dut.io.start.poke(true.B)
        dut.clock.step()
        dut.io.start.poke(false.B)
      }

      def finish(maxCycles: Int): Unit = {
        for (_ <- 0 until maxCycles if dut.io.busy.peek().litToBoolean)
          serviceCycle(dut, sdram, eeprom, streamed)
        dut.io.busy.expect(false.B)
      }

      // GameLoader is mocked here; the actual trainer/PRG boundary is checked
      // in compat_tb.sv. Verify the raw trainer stays in the staging area.
      dut.io.romSize.poke((16 + TrainerSize).U)
      dut.io.loaderDone.poke(true.B)
      start(Op.loadRom)
      finish(4000)
      dut.io.hasTrainer.expect(true.B)
      assert(streamed(6) == 4 && streamed.length == 16 + TrainerSize)
      assert(sdram(TrainerDestBase) == 0xFFFFFFFFL)

      dut.io.preserveTrainerRam.poke(true.B)
      sdram(TrainerDestBase + 12) = 0xCAFEBABEL
      start(Op.loadTrainer)
      dut.io.saveUploadConflict.expect(true.B)
      finish(400)
      dut.io.saveUploadConflict.expect(false.B)
      assert(sdram(TrainerDestBase) == 0xFFFFFFFFL && sdram(TrainerDestBase + 12) == 0xCAFEBABEL)

      sdram(TrainerDestBase + 12) = 0xFFFFFFFFL
      start(Op.loadTrainer)
      finish(400)
      for (n <- 0 until TrainerSize by 4)
        assert(sdram(TrainerDestBase + n) == trainer(TrainerStageBase + n))
    }
  }

  "copies FDS BIOS and round-trips 2 KiB EEPROM" in {
    val init = mutable.Map[Long, Long]()
    for (i <- 0 until NesRomLoader.FdsBiosSize by 4) {
      init(NesRomLoader.FdsBiosStageBase + i) = (0xA0000000L + i)
    }
    for (i <- 0 until NesRomLoader.EepromSize by 4) {
      init(NesRomLoader.CartRamBase + i) = (0x55000000L + i)
    }

    runWithMemory(init.toMap) { (dut, sdram, eeprom) =>
      val streamed = mutable.ArrayBuffer[Int]()

      // 1. Copy FDS BIOS
      dut.io.start.poke(true.B)
      dut.io.op.poke(NesRomLoader.Op.copyFdsBios)
      dut.clock.step()
      dut.io.start.poke(false.B)
      var c = 0
      while (dut.io.busy.peek().litToBoolean && c < 20000) {
        serviceCycle(dut, sdram, eeprom, streamed); c += 1
      }
      assert(!dut.io.busy.peek().litToBoolean)
      assert(sdram(NesRomLoader.FdsBiosDestBase) == 0xA0000000L)
      assert(sdram(NesRomLoader.FdsBiosDestBase + 0x1FFC) == 0xA0001FFCL)

      // 2. Load EEPROM from SDRAM -> BRAM
      dut.io.start.poke(true.B)
      dut.io.op.poke(NesRomLoader.Op.loadEeprom)
      dut.clock.step()
      dut.io.start.poke(false.B)
      c = 0
      while (dut.io.busy.peek().litToBoolean && c < 20000) {
        serviceCycle(dut, sdram, eeprom, streamed); c += 1
      }
      assert(!dut.io.busy.peek().litToBoolean)
      assert(eeprom(0) == 0x00 && eeprom(3) == 0x55)
      assert(eeprom(4) == 0x04 && eeprom(7) == 0x55)

      // Mutate EEPROM and save back to SDRAM
      eeprom(0) = 0x77
      eeprom(1) = 0x88
      eeprom(2) = 0x99
      eeprom(3) = 0xAA
      sdram(NesRomLoader.CartRamBase) = 0L

      dut.io.start.poke(true.B)
      dut.io.op.poke(NesRomLoader.Op.saveEeprom)
      dut.clock.step()
      dut.io.start.poke(false.B)
      c = 0
      while (dut.io.busy.peek().litToBoolean && c < 20000) {
        serviceCycle(dut, sdram, eeprom, streamed); c += 1
      }
      assert(!dut.io.busy.peek().litToBoolean)
      assert(sdram(NesRomLoader.CartRamBase) == 0xAA998877L)
    }
  }
}
