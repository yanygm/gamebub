package net.gamebub.core.megadrive

import chisel3._
import lib.mem.MemoryInterface

/** One outstanding request between the related 107 and 53 MHz MMCM clocks.
  * Payloads are held in registers across the entire toggle handshake. Do not
  * mark these related clocks asynchronous in XDC.
  */
class MdMemoryCdc(addressWidth: Int, dataWidth: Int) extends Module {
  val io = IO(new Bundle {
    val slowClock = Input(Clock())
    val slowReset = Input(Reset())
    val fast = new MemoryInterface(addressWidth, dataWidth)
    val slow = Flipped(new MemoryInterface(addressWidth, dataWidth))
  })

  val request = RegInit(false.B)
  val address = Reg(UInt(addressWidth.W))
  val write = Reg(Bool())
  val writeData = Reg(UInt(dataWidth.W))
  val strobe = Reg(UInt((dataWidth / 8).W))
  val pending = RegInit(false.B)
  val (ack, result) = withClockAndReset(io.slowClock, io.slowReset) {
    val req = RegNext(RegNext(request, false.B), false.B)
    val ack = RegInit(false.B)
    val data = Reg(UInt(dataWidth.W))
    io.slow.enable := req =/= ack
    io.slow.address := address
    io.slow.write := write
    io.slow.dataWrite := writeData
    io.slow.writeStrobe := strobe
    when (io.slow.enable && io.slow.done) {
      data := io.slow.dataRead
      ack := req
    }
    (ack, data)
  }
  val ackFast = RegNext(RegNext(ack, false.B), false.B)
  io.fast.done := pending && ackFast === request
  io.fast.dataRead := result
  when (io.fast.done) {
    pending := false.B
  } .elsewhen (!pending && io.fast.enable) {
    address := io.fast.address
    write := io.fast.write
    writeData := io.fast.dataWrite
    strobe := io.fast.writeStrobe
    request := !request
    pending := true.B
  }
}
