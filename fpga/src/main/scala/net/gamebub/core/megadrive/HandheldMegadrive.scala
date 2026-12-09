// See LICENSE for license details.

package net.gamebub.core.megadrive

import chisel3._
import chisel3.util._
import chisel3.experimental._

import net.gamebub.framework._
import net.gamebub.framework.interface._
import lib.audio.AudioFilterChain
import lib.mem._
import lib.mem.cache.LineReadCache
import lib.mem.sdram.BurstSdramController
import lib.mem.sram.AsyncSramController
import lib.util.ButtonFilter
import lib.video.ColorCorrection
import net.gamebub.core.snes.SramHostAdapter
import megadrive.MegadriveCore
import xilinx.{BUFG, BUFGCE, MMCM, XpmCdcSyncRst}

// Initial port of the MiSTer Nuked-MD MegaDrive/Genesis core. The MiSTer logic
// core (`md_board`) lives in the Verilog HAL top `main` (fpga/verilog/megadrive/
// rtl/main.v) bound by `MegadriveCore`. This module bridges its cartridge bus to
// the framework-owned SDRAM (ROM) and SRAM (backup / EEPROM RAM), captures the
// conditioned video and routes audio / joypad, in the same way the SNES port
// bridges its ROM_*/BSRAM_*/WRAM_* buses.
//
// This is an initial, unverified port. The cartridge<->SDRAM bridge, DTACK
// timing, the video-frame capture, the clock constraints and the SDRAM read-
// capture phase require iteration on real hardware (see the porting notes).
object HandheldMegadrive {
  val RomMaxBytes     = 0x1000000     // 16 MB addressable cartridge space
  val SaveRamMaxBytes = 0x10000       // 64 KB backup RAM window

  // Clock tree: 50 MHz in -> 1181.25 MHz VCO (x23.625). Outputs:
  //   out0: /22 = 53.693 MHz  framework, SRAM and AV conditioning
  //   out1: /22 = 53.693 MHz  SDRAM (the board pin timing budget is for 53 MHz)
  //   out2: display
  //   out3: /7  = 168.75 MHz   host SPI (> 160 MHz)
  val MmcmVcoHz      = 50_000_000.0 * 23.625
  //   out4: /11 = 107.386 MHz Nuked-MD MCLK2: two steps per MD master cycle
  val SystemDivider  = 22
  val Mclk2Divider   = 11
  val SdramDivider   = 22
  val SpiDivider     = 7
  val ClockSystemHz  = (MmcmVcoHz / SystemDivider).round.toInt  // ~53.69 MHz
  val ClockSdramHz   = (MmcmVcoHz / SdramDivider).round.toInt    // ~53.69 MHz
  val ClockSpiHz     = (MmcmVcoHz / SpiDivider).round.toInt      // 168.75 MHz
  val ClockMdHz      = MmcmVcoHz / Mclk2Divider
  val FramePeriod    = 2.0 * 3420 * 262 / ClockMdHz // NTSC, two MCLK2 steps per master cycle
}

class HandheldMegadrive extends Module with Core {
  import HandheldMegadrive._

  val displayDivider = (MmcmVcoHz / ClocksV0.getClockDisplayHz(FramePeriod)._1).floor.toInt

  val io = IO(new Bundle {
    val clocks = new ClocksV0(
      clockSystemHz  = ClockSystemHz,
      clockDisplayHz = (MmcmVcoHz / displayDivider).toInt,
      clockSpiHz     = ClockSpiHz,
    )
    val video = new VideoV0(
      videoWidth   = 320,
      videoHeight  = 240,
      colorDepthR  = 5,
      colorDepthG  = 5,
      colorDepthB  = 5,
      framePeriod  = FramePeriod,
    )
    val videoFilter = new VideoFilterBasicV0(
      colorInDepthR = 5, colorInDepthG = 5, colorInDepthB = 5, latency = 3,
    )
    val lcdZoom = new LcdZoomV0
    val audio = new AudioV0()
    val host = new HostV0()
    val input = new InputBasicV0()
    val sram = new SramV0()
    val sdram = new SdramV0()
  })

  // ----- MMCM / clock tree -------------------------------------------------
  val mmcm = Module(new MMCM(
    clockInHz   = 50_000_000,
    divide      = 1,
    multiply    = 23.625,
    clockOutConfig = Seq(
      MMCM.ClockOut(SystemDivider),                  // framework / CLK_SYS
      MMCM.ClockOut(SdramDivider, phase = 0.0),      // SDRAM
      MMCM.ClockOut(displayDivider),                 // display
      MMCM.ClockOut(SpiDivider),                     // host SPI
      MMCM.ClockOut(Mclk2Divider),                   // Nuked-MD MCLK2
    ),
  ))
  mmcm.io.clockIn   := io.clocks.clockIn50M
  mmcm.io.powerDown := false.B
  io.clocks.locked  := mmcm.io.locked

  val mclk2     = BUFG(mmcm.io.clockOuts(4))
  val clockSdram = mmcm.io.clockOuts(1)
  io.clocks.clockOutSystem  := BUFG(mmcm.io.clockOuts(0))
  io.clocks.clockOutDisplay := mmcm.io.clockOuts(2)
  io.clocks.clockOutSpi     := mmcm.io.clockOuts(3)

  val resetMd = withClock(mclk2) { XpmCdcSyncRst(reset) }

  // Only md_board uses gated MCLK2. The cartridge bridge uses ungated MCLK2.
  // The host and the video/audio conditioners stay at 53 MHz.
  //
  // CE is driven by a register in the UNGATED MCLK2 domain. Driving BUFGCE/CE0
  // directly from the VDP FSM + cartridge stall logic used to create a 10-level
  // combinational path into a fixed clock macro (6 ns of route alone); the
  // register also removes the self-referential "BOARD_READY gates its own
  // clock" loop and lets the placer put the driver next to the FSM.
  val coreRun   = withClockAndReset(mclk2, resetMd) { RegInit(true.B) }
  val coreClock = BUFGCE(mclk2, coreRun)

  // ----- core instance + reset -------------------------------------------
  val core = Module(new MegadriveCore)
  core.io.MCLK2        := coreClock
  core.io.CLK_SYS      := clock
  core.io.CART_M3_PAUSE := false.B

  val regCoreSetup     = RegInit(false.B)
  val regCoreReset     = RegInit(true.B)
  val regCoreFocus     = RegInit(false.B)
  val regCoreResetOnce = RegInit(false.B)
  regCoreResetOnce := false.B
  val romLoading = RegInit(false.B)
  val romSize = RegInit(0.U(25.W))
  val romMask = RegInit(0.U(24.W))
  val regionPending = RegInit(false.B)
  val headerPal = RegInit(false.B)
  val headerJp = RegInit(false.B)
  val hostReset = reset.asBool || regCoreReset || regCoreResetOnce || romLoading || regionPending
  val hostResetMd = withClockAndReset(mclk2, resetMd) { RegNext(hostReset, true.B) }

  // Host-domain controls are synchronized into the ungated MCLK2 domain before
  // they reach the cartridge bridge. romMask/romSize used to cross 53 -> 107 MHz
  // combinationally and then fan out through address decode all the way to VD;
  // two flops break that path (and the value is stable while the core is held
  // in reset by regionPending/romLoading).
  val focusMd = withClockAndReset(mclk2, resetMd) {
    RegNext(RegNext(regCoreFocus, false.B), false.B)
  }
  val romSizeMd = withClockAndReset(mclk2, resetMd) {
    RegNext(RegNext(romSize, 0.U(25.W)), 0.U(25.W))
  }
  val romMaskMd = withClockAndReset(mclk2, resetMd) {
    RegNext(RegNext(romMask, 0.U(24.W)), 0.U(24.W))
  }

  // The reset-release counter runs on the UNGATED mclk2, not the gated
  // coreClock. Otherwise there is a deadlock: after CoreRun clears
  // regCoreReset, if the firmware has not yet granted focus, coreRun falls,
  // coreClock stops, and a counter living in that domain can never reach its
  // release value -- the core stays in reset forever (black screen, silence).
  // Releasing RESET_N from the always-running domain removes that window.
  val coreResetN = withClockAndReset(mclk2, resetMd) {
    val resetN = RegInit(false.B)
    val cnt    = RegInit(0.U(8.W))
    when (hostResetMd) {
      resetN := false.B
      cnt    := 0.U
    } .elsewhen (!resetN) {
      cnt := cnt + 1.U
      when (cnt === 0xff.U) { resetN := true.B }
    }
    resetN
  }
  core.io.RESET_N := coreResetN

  // ----- configuration registers -----------------------------------------
  // Layout (register 0): bit0 regionAuto, bit1 PAL, bit2 JAP, bit3 BLEND,
  // bit4 MD_MODE (6btn), bit5 CART_MODE (0=MD,1=SMS), bit6 BORDER, bit7 CRAMDOT,
  // bit9 LCD_1X (LCD scanout only; 0 = full integer scale).
  // bits11:10 BUTTON_LAYOUT selector:
  //   00 = A=Y, B=X, C=B  (horizontal, Sega-style; default)
  //   01 = A=X, B=Y, C=B  (horizontal, mirrored)
  //   10 = A=A, B=B, C=X  (original vertical/diagonal mapping)
  //   11 = A=A, B=X, C=B  (previous "horizontal" option)
  // bit12 CENTER_NARROW is active-low so a stale settings file with 0 still
  //       centers 256-wide games in the 320-wide framebuffer.
  val configReg = RegInit(0.U(32.W))
  io.lcdZoom.oneX := configReg(9)
  val buttonLayout = configReg(11, 10)
  val centerNarrow = !configReg(12)
  val regionAuto = configReg(0)
  val palManual  = configReg(1)
  val japManual  = configReg(2)
  val blend      = configReg(3)
  val mdMode     = configReg(4)
  val cartMode   = configReg(5)
  val borderEn   = configReg(6)
  val cramdotEn  = configReg(7)
  core.io.PAL           := Mux(regionAuto && !cartMode, headerPal, palManual)
  core.io.JAP           := Mux(regionAuto && !cartMode, headerJp || japManual, japManual)
  core.io.VIDEO_BORDER  := borderEn.asBool
  core.io.VIDEO_H40CORR := false.B
  core.io.VIDEO_BLEND   := blend.asBool
  core.io.VIDEO_CRAMDOT := cramdotEn.asBool
  core.io.MD_MODE       := mdMode.asBool
  core.io.CART_MODE     := cartMode.asBool

  // ----- host memory map (file loads + registers) ------------------------
  val sdramHost = Wire(new MemoryInterface(addressWidth = 25, dataWidth = 32))
  val sramHost  = Wire(new MemoryInterface(addressWidth = 19, dataWidth = 32))
  val regCommandHost = Reg(Vec(3, UInt(32.W)))
  val saveExport = Module(new MdSaveExport)
  saveExport.io.newRom := false.B
  saveExport.io.readStart := false.B
  saveExport.io.readEnd := false.B
  val registerInterface = Wire(new MemoryInterface(addressWidth = 16, dataWidth = 32))
  val commandInterface  = Wire(new MemoryInterface(addressWidth = 16, dataWidth = 32))
  val colorCorrectInterface = Wire(new MemoryInterface(addressWidth = 16, dataWidth = 16))
  val videoTrace = Wire(UInt(32.W))
  registerInterface <> RegisterMap(addressWidth = 16, dataWidth = 32, entries = Seq(
    0x0000 -> RegisterMap.Entry.rw(configReg),
    0x1014 -> RegisterMap.Entry.r(videoTrace),
    0x2000 -> RegisterMap.Entry.w(regCoreResetOnce),
  ))
  commandInterface <> RegisterMap(addressWidth = 16, dataWidth = 32, entries = Seq(
    0x0000 -> RegisterMap.Entry.rw(regCommandHost(0)),
    0x0004 -> RegisterMap.Entry.rw(regCommandHost(1)),
    0x0008 -> RegisterMap.Entry.rw(regCommandHost(2)),
  ))
  val memoryMap = MemoryMap(addressWidth = 32, dataWidth = 32, entries = Seq(
    0x0.U(4.W)  -> registerInterface,
    0x3.U(4.W)  -> sdramHost,
    0x4.U(4.W)  -> sramHost,
    0x5.U(4.W)  -> colorCorrectInterface,
    0xF0.U(8.W) -> commandInterface,
  ))
  io.host.mem.unsafe :<>= memoryMap.unsafe
  memoryMap.writeStrobe := "b1111".U

  // ----- host command handling -------------------------------------------
  io.host.commandCore.request := false.B
  io.host.commandHost.busy   := false.B
  io.host.commandHost.error  := false.B
  val commandHandled = RegInit(false.B)
  when (io.host.commandHost.request) {
    val command = regCommandHost(0)(15, 0)
    when (!commandHandled) {
      commandHandled := true.B
      when (command === HostV0.CommandGetStatus.U) {
        regCommandHost(0) := Mux(regCoreSetup && !regionPending,
          Mux(regCoreReset, HostV0.StatusCoreHalt.U, HostV0.StatusCoreRun.U),
          HostV0.StatusSetup.U)
      } .elsewhen (command === HostV0.CommandSetupComplete.U) {
        regCoreSetup := true.B
      } .elsewhen (command === HostV0.CommandCoreRun.U) {
        regCoreReset := false.B
      } .elsewhen (command === HostV0.CommandCoreHalt.U) {
        regCoreReset := true.B
      } .elsewhen (command === HostV0.CommandNotifyFocus.U) {
        regCoreFocus := regCommandHost(1)(0)
      } .elsewhen (command === HostV0.CommandFileWriteStart.U && regCommandHost(1)(15, 0) === 0.U) {
        romLoading := true.B
        romSize := 0.U
        regionPending := false.B
        headerPal := false.B
        headerJp := false.B
        saveExport.io.newRom := true.B
      } .elsewhen (command === HostV0.CommandFileWriteEnd.U && regCommandHost(1)(15, 0) === 0.U) {
        val size = regCommandHost(2).min(RomMaxBytes.U)
        val lastByte = (size - 1.U)(23, 0)
        romLoading := false.B
        romSize := size
        romMask := VecInit((0 until 24).map(i => lastByte(23, i).orR)).asUInt
        regionPending := size >= 0x1f4.U
      } .elsewhen (command === HostV0.CommandFileReadStart.U) {
        // The firmware interprets the returned word as a byte count. Returning
        // the command word (0x0302) would truncate an existing save to 770 bytes.
        val isSave = regCommandHost(1)(15, 0) === 1.U
        saveExport.io.readStart := isSave
        regCommandHost(0) := Mux(isSave, saveExport.io.size, 0.U)
      } .elsewhen (command === HostV0.CommandFileReadEnd.U && regCommandHost(1)(15, 0) === 1.U) {
        saveExport.io.readEnd := true.B
      }
    }
  } .otherwise {
    commandHandled := false.B
  }
  io.host.commandHost.done := commandHandled

  // ========================================================================
  //  SDRAM (ROM) controller + ROM read cache.
  //  The controller runs in the SDRAM clock domain (clockSdram); the cache and
  //  arbiter run on the framework system clock, crossed by the SDRAM CDC.
  // ========================================================================
  val sdramArbiter = Module(new PipelineMemoryArbiter(addressWidth = 25, dataWidth = 32, n = 3))
  val bridge = Module(new PipelineInterfaceBridge(addressWidth = 25, dataWidth = 32))
  bridge.io.source <> sdramHost
  bridge.io.dest   <> sdramArbiter.io.initiator(0)
  val headerPort = sdramArbiter.io.initiator(2)
  val headerIssued = RegInit(false.B)
  headerPort.enable := regionPending && !headerIssued
  // SDRAM port addresses are 32-bit words. The region field lives at byte
  // $1F0, so the word address is $1F0 >> 2 = $7C. Using $1F0 read byte $7C0
  // and decoded random code bytes as the region flags.
  headerPort.address := 0x7c.U
  headerPort.isWrite := false.B
  headerPort.dataWrite := 0.U
  headerPort.writeStrobe := 0.U
  when (headerPort.ready) {
    when (headerPort.enable) {
      headerIssued := true.B
    } .elsewhen (headerIssued) {
      val (pal, japan) = MdRomRegion.decode(headerPort.dataRead)
      when (regionPending) {
        headerPal := pal
        headerJp := japan
        regionPending := false.B
      }
      headerIssued := false.B
    }
  }
  // A different upload may reuse every address; invalidate the read cache
  // while uploads are in progress and no cartridge request can be issued.
  val romCache = withReset(reset.asBool || romLoading) {
    Module(new LineReadCache(addressWidth = 25, dataWidth = 32,
      numLines = 512, wordsPerLine = 4, prefetch = true, ways = 1))
  }
  romCache.io.eagerIssue := false.B
  sdramArbiter.io.initiator(1) <> romCache.io.out

  withClock(clockSdram) {
    val config = BurstSdramController.Config(
      clockFrequency = ClockSdramHz,
      accessLength   = 2,
      timeRsc = (2 * 1_000_000_000) / ClockSdramHz,
      timeWr  = (2 * 1_000_000_000) / ClockSdramHz,
      enableBurst = true,
    )
    val controller = Module(new BurstSdramController(config))
    val cdc = Module(new PipelineMemoryBurstCdc(addressWidth = 25, dataWidth = 32,
      addressBurstIncrement = 4, enablePrefetch = true))
    cdc.io.slowClock := clock
    cdc.io.initiator <> sdramArbiter.io.target
    cdc.io.target    <> controller.io.mem

    io.sdram.clock   := clockSdram
    io.sdram.cke     := controller.io.signals.cke
    io.sdram.cs      := controller.io.signals.cs
    io.sdram.ras     := controller.io.signals.ras
    io.sdram.cas     := controller.io.signals.cas
    io.sdram.we      := controller.io.signals.we
    io.sdram.dqm     := controller.io.signals.dqm
    io.sdram.bank    := controller.io.signals.bank
    io.sdram.address := controller.io.signals.address
    controller.io.signals.dataIn := io.sdram.dataIn
    io.sdram.dataOut := controller.io.signals.dataOut
    io.sdram.dataDir := controller.io.signals.dataDir
  }

  // ========================================================================
  //  Cartridge bridge. The base ROM window relies on the ASIC's own DTACK, so
  //  MCLK2 is paused while a line is fetched (same as the MiSTer port). The
  //  extended window and backup RAM answer through the bridge's DTACK.
  //
  //  A stuck fetch must never corrupt an in-flight VDP DMA burst: the old
  //  watchdog disabled the bridge for a cycle, which wiped its line cache and
  //  responseValid, so the DMA FSM resumed with stale/invalid data and the
  //  picture froze with continuous DAC noise. The watchdog now only nudges the
  //  bridge FSM back to idle (retry) while keeping cached lines, and gives the
  //  core one ungated cycle so the access can be retried.
  // ========================================================================
  val cartridge = withClockAndReset(mclk2, resetMd) { Module(new MdCartridgeBridge(lineWords = 4)) }
  val stallWatchdog = withClockAndReset(mclk2, resetMd) {
    // Periodic one-cycle nudge, NOT one-shot. A one-shot that only re-arms
    // after the stall clears can deadlock: if the first retry fails to clear
    // it, armed stays low forever, coreRun stays 0 and the picture freezes.
    // Reloading the counter on fire yields one retry every ~2.4 ms while the
    // stall persists, without nudging on back-to-back cycles.
    val count = RegInit(0.U(18.W))
    val watching = focusMd && !hostResetMd && core.io.BOARD_READY && cartridge.io.stall
    when (!watching || count.andR) {
      count := 0.U
    } .otherwise {
      count := count + 1.U
    }
    count.andR
  }
  cartridge.io.enabled      := !hostResetMd && core.io.BOARD_READY
  cartridge.io.retry        := stallWatchdog
  cartridge.io.masterSystem := cartMode
  cartridge.io.romSize      := romSizeMd
  cartridge.io.romMask      := romMaskMd
  cartridge.io.cs           := core.io.CART_CS
  cartridge.io.oe           := core.io.CART_OE
  cartridge.io.lwr          := core.io.CART_LWR
  cartridge.io.uwr          := core.io.CART_UWR
  cartridge.io.time         := core.io.CART_TIME
  cartridge.io.address      := core.io.CART_ADDR
  cartridge.io.dataWrite    := core.io.CART_DATA_WR
  core.io.CART_DATA         := cartridge.io.dataRead
  core.io.CART_DATA_EN      := cartridge.io.dataEnable
  core.io.CART_DTACK        := cartridge.io.dtack
  // Keep the watchdog's one-cycle grant in coreRun: it is the escape hatch
  // that prevents a persistently stuck stall from stopping the core clock
  // forever (the deadlock fixed in 944dedf). The actual retry handling is in
  // the romLineCdc wrapper below, which also aborts the in-flight CDC
  // transaction so a hung SDRAM read cannot wedge the bridge in romIssue.
  coreRun := hostResetMd || !core.io.BOARD_READY || stallWatchdog ||
    (focusMd && !cartridge.io.stall)
  val romLineCdc = withClockAndReset(mclk2, resetMd) { Module(new MdMemoryCdc(25, 128)) }
  romLineCdc.io.slowClock := clock
  romLineCdc.io.slowReset := reset
  // On a watchdog retry, abort the in-flight ROM-line handshake. Without this
  // the bridge FSM restarts but the CDC's pending/ack pair stays unmatched, so
  // rom.ready never rises again and the core clock stays gated -- a permanent
  // freeze. Hold the abort for several mclk2 cycles so the slow domain sees it.
  val romAbort = withClockAndReset(mclk2, resetMd) {
    val cnt = RegInit(0.U(4.W))
    when (stallWatchdog) { cnt := 15.U }.elsewhen (cnt =/= 0.U) { cnt := cnt - 1.U }
    cnt =/= 0.U
  }
  romLineCdc.io.abort := romAbort
  withClockAndReset(mclk2, resetMd) {
    val pending = RegInit(false.B)
    val address = Reg(UInt(25.W))
    val done = romLineCdc.io.fast.done
    cartridge.io.rom.ready := !pending || done
    cartridge.io.rom.dataRead := romLineCdc.io.fast.dataRead
    romLineCdc.io.fast.enable := pending
    romLineCdc.io.fast.address := address
    romLineCdc.io.fast.write := false.B
    romLineCdc.io.fast.dataWrite := 0.U
    romLineCdc.io.fast.writeStrobe := 0.U
    when (done || romAbort) { pending := false.B }
    when (cartridge.io.rom.ready && cartridge.io.rom.enable) {
      pending := true.B
      address := cartridge.io.rom.address
    }
  }
  val lineAccess = Module(new PipelineInterfaceBridge(25, 32))
  lineAccess.io.dest <> romCache.io.in
  lineAccess.io.source.enable := romLineCdc.io.slow.enable
  lineAccess.io.source.address := romLineCdc.io.slow.address
  lineAccess.io.source.write := false.B
  lineAccess.io.source.dataWrite := 0.U
  lineAccess.io.source.writeStrobe := 0.U
  romLineCdc.io.slow.done := lineAccess.io.source.done
  romLineCdc.io.slow.dataRead := romCache.io.line.asUInt

  // --- SRAM (backup RAM) --------------------------------------------------
  val sramHostAdapter = Module(new SramHostAdapter)
  sramHostAdapter.io.host <> sramHost
  val sramArbiter = Module(new MemoryArbiter(addressWidth = 18, dataWidth = 16, n = 2))
  sramArbiter.io.initiator(0) <> sramHostAdapter.io.sram
  val sramCdc = withClockAndReset(mclk2, resetMd) { Module(new MdMemoryCdc(18, 16)) }
  sramCdc.io.slowClock := clock
  sramCdc.io.slowReset := reset
  sramCdc.io.abort := false.B
  sramCdc.io.fast <> cartridge.io.ram
  sramArbiter.io.initiator(1) <> sramCdc.io.slow
  saveExport.io.ramWritten := sramCdc.io.slow.enable && sramCdc.io.slow.write && sramCdc.io.slow.done

  val sramController = Module(new AsyncSramController(addressWidth = 18, dataWidth = 16, registeredOutputs = true))
  sramController.io.mem <> sramArbiter.io.target
  io.sram.ceN         := false.B
  io.sram.weN         := sramController.io.signals.weN
  io.sram.oeN         := sramController.io.signals.oeN
  io.sram.writeMaskN  := sramController.io.signals.writeMaskN
  io.sram.address     := sramController.io.signals.address
  sramController.io.signals.dataIn := io.sram.dataIn
  io.sram.dataOut     := sramController.io.signals.dataOut
  io.sram.dataDir     := sramController.io.signals.dataDir
  // ========================================================================
  //  Video capture.
  //
  //  DOTCLK is a pixel enable from video_cond. CLK_SYS and the framebuffer
  //  both use the same system clock, so transfer pixels and blanking together.
  // ========================================================================
  val videoPixel = RegEnable(Cat(core.io.R(7, 3), core.io.G(7, 3), core.io.B(7, 3)), core.io.DOTCLK)
  val videoPixelValid = RegNext(core.io.DOTCLK && !hostReset && core.io.BOARD_READY, false.B)
  val videoHblank = RegNext(core.io.HBLANK, true.B)
  val videoVblank = RegNext(core.io.VBLANK, true.B)
  val gamePixel = videoPixelValid && !videoHblank && !videoVblank

  // --- Narrow-game centering --------------------------------------------
  // The framework advances the framebuffer X pointer only on dataEnable while
  // hblank is low (see HandheldTop: the hblank branch wins over dataEnable),
  // and resets X at the start of hblank. Emit the left pad during the LAST
  // slots of hblank and deassert our hblank for those slots, so X advances
  // across the pad and the game pixels begin at column (320 - width) / 2.
  // Keeping hblank high during the pad would write every pad pixel to column
  // 0 and leave the game at column 0, i.e. all the empty space on the right.
  val lineActiveCount = RegInit(0.U(10.W))
  val lastLineActive = RegInit(320.U(10.W))
  val enteringHblank = videoHblank && !RegNext(videoHblank, true.B)
  val leavingHblank = !videoHblank && RegNext(videoHblank, true.B)
  when (enteringHblank) {
    when (lineActiveCount =/= 0.U) { lastLineActive := lineActiveCount }
    lineActiveCount := 0.U
  } .elsewhen (gamePixel) {
    when (lineActiveCount < 1023.U) { lineActiveCount := lineActiveCount + 1.U }
  }
  val hblankCount = RegInit(0.U(10.W))
  val lastHblankCount = RegInit(0.U(10.W))
  when (enteringHblank) {
    hblankCount := 0.U
  } .elsewhen (leavingHblank) {
    lastHblankCount := hblankCount
  } .elsewhen (videoHblank && videoPixelValid && hblankCount < 1023.U) {
    hblankCount := hblankCount + 1.U
  }
  val outX = RegInit(0.U(10.W))
  when (enteringHblank || videoVblank) {
    outX := 0.U
  } .elsewhen (videoPixelValid) {
    when (outX < 1023.U) { outX := outX + 1.U }
  }
  val narrowPad = Mux(lastLineActive >= 320.U, 0.U, (320.U - lastLineActive) >> 1)
  val padInHblank = lastHblankCount > narrowPad &&
    hblankCount >= (lastHblankCount - narrowPad)
  val padSlot = centerNarrow && videoHblank && !videoVblank &&
    videoPixelValid && padInHblank

  // Compare only pixels in the same frame so a changing solid backdrop
  // across frames doesn't look like working tile rendering.
  def varied(frame: Bool, sample: Bool, rgb: UInt): Bool = {
    val first = Reg(UInt(rgb.getWidth.W))
    val seen = RegInit(false.B)
    val mixed = RegInit(false.B)
    val last = RegInit(false.B)
    when (!frame) {
      when (RegNext(frame, false.B)) { last := mixed }
      seen := false.B
      mixed := false.B
    } .elsewhen (sample) {
      when (!seen) {
        first := rgb
        seen := true.B
      } .elsewhen (first =/= rgb) { mixed := true.B }
    }
    when (hostReset) {
      seen := false.B
      mixed := false.B
      last := false.B
    }
    last
  }
  val rawMixed = varied(core.io.RAW_FRAME_ACTIVE, core.io.RAW_LINE_ACTIVE, core.io.RAW_RGB)
  val videoMixed = varied(!videoVblank, gamePixel, videoPixel)
  val activePixels = RegInit(0.U(19.W))
  val lastActivePixels = RegInit(0.U(19.W))
  val enteredVblank = videoVblank && !RegNext(videoVblank, true.B)
  when (enteredVblank) {
    lastActivePixels := activePixels
    activePixels := 0.U
  } .elsewhen (gamePixel && !activePixels.andR) {
    activePixels := activePixels + 1.U
  }
  when (hostReset) {
    activePixels := 0.U
    lastActivePixels := 0.U
  }
  videoTrace := Cat(rawMixed, videoMixed, 0.U(11.W), lastActivePixels)

  io.video.dataEnable := videoPixelValid && (padSlot || gamePixel)
  io.video.data.r := Mux(padSlot, 0.U(5.W), videoPixel(14, 10))
  io.video.data.g := Mux(padSlot, 0.U(5.W), videoPixel(9, 5))
  io.video.data.b := Mux(padSlot, 0.U(5.W), videoPixel(4, 0))
  // Deassert hblank for the padding slots so the framework counts them into
  // framebufferX. The core's own HBLANK is still high, so no game pixel is
  // dropped and the hblank edge at line end still resets X/increments Y.
  io.video.hblank := videoHblank && !padSlot
  io.video.vblank := videoVblank

  // FM and PSG have already passed through the HAL conditioner.
  //
  // Do NOT mute on every ROM stall: MiSTer's mute is ~clk_en | dma_z80_req
  // (core download / OSD pause only) and never fires on a normal ROM wait.
  // Music games stream PCM from ROM and stall on nearly every note, so the
  // previous stall-based mute chopped the DAC and produced the reported
  // grainy/silent sound. The conditioner holds its last filtered sample
  // across a short stall, so leaving the DAC alone is correct.
  //
  // Keep a safety mute only for a SUSTAINED stall (a genuine hang, not PCM
  // streaming): 18 mclk2 cycles of count is ~2.4 ms at 107 MHz, so a normal
  // SDRAM fetch never reaches it. This retains the old fix's benefit during
  // a real freeze without touching normal playback.
  val longStallMd = withClockAndReset(mclk2, resetMd) {
    val cnt = RegInit(0.U(18.W))
    when (cartridge.io.stall) {
      when (!cnt.andR) { cnt := cnt + 1.U }
    } .otherwise { cnt := 0.U }
    cnt.andR
  }
  val longStallSys = RegNext(RegNext(longStallMd, false.B), false.B)
  val audioReady = RegNext(core.io.BOARD_READY && !hostReset && !longStallSys, false.B)

  // AudioV0's DAC takes one sample per 48 kHz audio frame directly from the
  // bus. The conditioner updates it at the 53.69 MHz system clock, so without
  // resampling its images fold back into the audio band. Use the same chain as
  // the SNES/NES/GB/GBA cores: CIC decimation, FIR anti-alias low-pass, then
  // Catmull-Rom interpolation to 48 kHz. Mute before the filter so the DC
  // blocker rides out a sustained-stall mute instead of clicking.
  val audioIn = Wire(Vec(2, SInt(16.W)))
  audioIn(0) := Mux(audioReady, RegNext(core.io.AUDIO_L).asSInt, 0.S(16.W))
  audioIn(1) := Mux(audioReady, RegNext(core.io.AUDIO_R).asSInt, 0.S(16.W))
  val audioFilter = Module(new AudioFilterChain(
    inputRateHz = ClockSystemHz,
    cicR = (ClockSystemHz.toFloat / (4 * 48000)).ceil.toInt,
    dataBits = 16,
    outputRateHz = 48000,
  ))
  audioFilter.io.in := audioIn
  io.audio.left := audioFilter.io.out(0)
  io.audio.right := audioFilter.io.out(1)

  val buttonFilter = Module(new ButtonFilter(new InputBasicV0.Buttons))
  buttonFilter.io.enable := true.B
  buttonFilter.io.input := io.input.buttons
  val b = buttonFilter.io.output
  // MD pad bits: [11:9]=Z,Y,X, [8]=Mode, [7]=Start, [6:4]=C,B,A.
  // The default layout maps MD A/B to the two horizontally adjacent face
  // buttons (host Y/X) instead of the vertical A/B pair. Both horizontal
  // orientations are selectable at runtime because the device's ABXY labels
  // can be interpreted either way.
  val mdA = MuxLookup(buttonLayout, b.y)(Seq(
    0.U -> b.y, 1.U -> b.x, 2.U -> b.a, 3.U -> b.a))
  val mdB = MuxLookup(buttonLayout, b.x)(Seq(
    0.U -> b.x, 1.U -> b.y, 2.U -> b.b, 3.U -> b.x))
  val mdC = MuxLookup(buttonLayout, b.b)(Seq(
    0.U -> b.b, 1.U -> b.b, 2.U -> b.x, 3.U -> b.b))
  core.io.PAD1 := RegNext(Cat(b.r, b.l, b.y, b.select, b.start, mdC, mdB, mdA,
    b.up, b.down, b.left, b.right))
  core.io.PAD2 := 0.U

  ColorCorrection.setup(
    clock = clock,
    reset = reset,
    videoFilter = io.videoFilter,
    memInterface = colorCorrectInterface,
    passThroughUntilLoaded = true,
  )
}
