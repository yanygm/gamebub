package net.gamebub.core.megadrive

import chisel3._
import chisel3.util._
import lib.mem.{MemoryInterface, PipelineMemoryInterface}

/** Cartridge bus runs on a gated copy of this module's clock.  Hold its clock
  * during a fetch: the Mega Drive's ASIC can assert DTACK for its normal ROM
  * window without waiting for the external DTACK input (the VDP can also read ROM).
  */
class MdCartridgeBridge(lineWords: Int = 1) extends Module {
  require(isPow2(lineWords))
  val lineBits = log2Ceil(lineWords * 4)
  val useBuffer = lineWords > 1
  val io = IO(new Bundle {
    val enabled = Input(Bool())
    // A one-cycle watchdog nudge: abandon a stuck fetch and retry it.
    // Unlike !enabled this keeps the cached ROM lines, so an in-flight
    // DMA burst can resume without re-reading the whole line.
    val retry = Input(Bool())
    val masterSystem = Input(Bool())
    val romSize = Input(UInt(25.W))
    val romMask = Input(UInt(24.W))
    val cs = Input(Bool())
    val oe = Input(Bool())
    val lwr = Input(Bool())
    val uwr = Input(Bool())
    val time = Input(Bool())
    val address = Input(UInt(23.W)) // 68k word address
    val dataWrite = Input(UInt(16.W))
    val dataRead = Output(UInt(16.W))
    val dataEnable = Output(Bool())
    val dtack = Output(Bool())
    val stall = Output(Bool())
    val active = Output(Bool())
    val romReturned = Output(Bool())
    val rom = Flipped(new PipelineMemoryInterface(addressWidth = 25, dataWidth = 32 * lineWords))
    val ram = Flipped(new MemoryInterface(addressWidth = 18, dataWidth = 16))
  })

  object State extends ChiselEnum {
    val idle, romIssue, romWait, ramAccess, reply = Value
  }
  val state = RegInit(State.idle)
  val address = Reg(UInt(23.W))
  val mappedAddress = Reg(UInt(23.W))
  val strobes = Reg(UInt(3.W))
  val dataWrite = Reg(UInt(16.W))
  val readData = Reg(UInt(16.W))
  val responseValid = RegInit(false.B)
  // Keep a local copy of the host configuration beside the address-decode FSM.
  // These values feed the combinational path to CART_DATA/VD; registering them
  // here removes the long route from the top-level CDC flops at 107 MHz.
  val romSizeReg = RegInit(0.U(25.W))
  val romMaskReg = RegInit(0.U(24.W))
  romSizeReg := io.romSize
  romMaskReg := io.romMask

  val byteAddress = Cat(io.address, 0.U(1.W))
  val extended = !io.masterSystem && byteAddress >= 0x400000.U && byteAddress < romSizeReg
  val cartridgeRead = io.oe && (io.cs || extended)
  val cartridgeWrite = io.cs && (io.lwr || io.uwr)
  val active = io.enabled && (cartridgeRead || cartridgeWrite)
  val currentStrobes = Cat(cartridgeRead, io.uwr, io.lwr)

  val backupSelected = RegInit(false.B)
  when (!io.enabled) {
    backupSelected := false.B
  } .elsewhen (!io.masterSystem && io.time && io.lwr && io.address === 0x509878.U) {
    // A130F1: select SRAM even if ROM normally occupies that address range.
    backupSelected := io.dataWrite(0)
  }
  val inBackup = !io.masterSystem && byteAddress(23, 21) === 1.U &&
    (backupSelected || (byteAddress >= romSizeReg && !byteAddress(20, 19).andR))

  // Keep the most recent aligned lines beside the cartridge bus. The
  // combinational hit path avoids stretching even a single clock on hits.
  val valid = RegInit(VecInit.fill(4)(false.B))
  val tags = Reg(Vec(4, UInt((24 - lineBits).W)))
  val lines = Reg(Vec(4, UInt((32 * lineWords).W)))
  val replace = RegInit(0.U(2.W))
  // Match the upstream cartridge address mask: unused ROM address lines
  // mirror the dump instead of fetching uninitialized SDRAM.
  val romWordAddress = io.address & romMaskReg(23, 1)
  val lineTag = romWordAddress(22, lineBits - 1)
  val responseTag = mappedAddress(22, lineBits - 1)
  // The CPU and VDP can alternate aliases during DMA; don't force them
  // into the same slot just because their low line-address bits match.
  val hits = VecInit((0 until 4).map(i => valid(i) && tags(i) === lineTag))
  val bufferHit = useBuffer.B && active && cartridgeRead && !inBackup &&
    hits.asUInt.orR
  def byteSwap(word: UInt): UInt = Cat(word(7, 0), word(15, 8))
  def lineWord(line: UInt, a: UInt): UInt = {
    val words = line.asTypeOf(Vec(lineWords * 2, UInt(16.W)))
    byteSwap(words(a(lineBits - 2, 0)))
  }
  val matchingResponse = state === State.reply && responseValid && address === io.address &&
    strobes === currentStrobes
  io.active := active
  io.stall := active && !matchingResponse && !bufferHit
  io.dataEnable := active && cartridgeRead && (matchingResponse || bufferHit)
  // Only the extended ROM window needs external DTACK; base ROM/SRAM use
  // the ASIC's own bus timing once the missing data is ready.
  io.dtack := io.dataEnable && extended && !io.cs
  io.dataRead := Mux(bufferHit, lineWord(Mux1H(hits, lines), romWordAddress), readData)
  io.romReturned := false.B

  io.rom.enable := state === State.romIssue && io.enabled
  io.rom.address := Cat(0.U(1.W), responseTag, 0.U(lineBits.W))
  io.rom.isWrite := false.B
  io.rom.dataWrite := 0.U
  io.rom.writeStrobe := 0.U

  io.ram.enable := state === State.ramAccess
  io.ram.address := Cat(0.U(3.W), address(14, 0))
  io.ram.write := !strobes(2)
  io.ram.dataWrite := byteSwap(dataWrite)
  io.ram.writeStrobe := Cat(strobes(0), strobes(1)) // CPU upper byte = low host byte

  def start(): Unit = {
    address := io.address
    mappedAddress := romWordAddress
    strobes := currentStrobes
    dataWrite := io.dataWrite
    responseValid := true.B
    when (inBackup) {
      state := State.ramAccess
    } .elsewhen (cartridgeRead) {
      state := State.romIssue
    } .otherwise {
      readData := "hffff".U
      state := State.reply
    }
  }

  when (!io.enabled) {
    responseValid := false.B
    valid.foreach(_ := false.B)
    replace := 0.U
  } .elsewhen (io.retry) {
    // Only unwind the FSM. Keep responseValid and the cached lines so
    // the interrupted ROM/DMA access is retried against warm cache.
    state := State.idle
  } .otherwise {
  switch (state) {
    is (State.idle) {
      when (active && !bufferHit) { start() }
    }
    is (State.romIssue) {
      when (!io.enabled) { state := State.idle }
        .elsewhen (io.rom.ready) { state := State.romWait }
    }
    is (State.romWait) {
      // On the issue cycle ready is acceptance, not a read result. This wait
      // also drains a request if the host halts the core before it finishes.
      when (io.rom.ready) {
        readData := lineWord(io.rom.dataRead, mappedAddress)
        when (useBuffer.B && responseValid && io.enabled) {
          valid(replace) := true.B
          tags(replace) := responseTag
          lines(replace) := io.rom.dataRead
          replace := replace + 1.U
        }
        io.romReturned := responseValid && io.enabled
        state := State.reply
      }
    }
    is (State.ramAccess) {
      when (io.ram.done) {
        readData := byteSwap(io.ram.dataRead)
        state := State.reply
      }
    }
    is (State.reply) {
      // Held strobes must not fetch twice; a changed address is a new fetch.
      when (!active || bufferHit) { state := State.idle }
        .elsewhen (!matchingResponse) { start() }
    }
  }
  }
}
