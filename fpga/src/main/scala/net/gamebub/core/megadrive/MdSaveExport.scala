package net.gamebub.core.megadrive

import chisel3._

/** Export raw Game Bub cartridge SRAM only after a game wrote to it. */
class MdSaveExport extends Module {
  val io = IO(new Bundle {
    val newRom = Input(Bool())
    val ramWritten = Input(Bool())
    val readStart = Input(Bool())
    val readEnd = Input(Bool())
    val size = Output(UInt(32.W))
  })

  val dirty = RegInit(false.B)
  val exporting = RegInit(false.B)
  val needed = dirty || exporting || io.ramWritten
  io.size := Mux(needed, HandheldMegadrive.SaveRamMaxBytes.U, 0.U)

  when (io.readStart && needed) {
    exporting := true.B
    dirty := false.B
  }
  when (io.readEnd) { exporting := false.B }
  when (io.ramWritten) { dirty := true.B }
  when (io.newRom) {
    dirty := false.B
    exporting := false.B
  }
}
