package net.gamebub.core.megadrive

import chisel3._
import chisel3.util._

/** Cartridge region field at $1F0. Like MiSTer, default to US, then EU, then JP. */
object MdRomRegion {
  def decode(word: UInt): (Bool, Bool) = {
    val chars = (0 until 3).map(i => word(8 * i + 7, 8 * i))
    val first = chars.head
    val digit = first >= '0'.U && first <= '9'.U
    val hex = first >= 'A'.U && first <= 'F'.U && first =/= 'E'.U
    val flags = Mux(digit, first(3, 0), Mux(hex, (first - 'A'.U + 10.U)(3, 0), 0.U(4.W)))
    val us = flags(2) || chars.map(_ === 'U'.U).reduce(_ || _)
    val eu = flags(3) || chars.map(_ === 'E'.U).reduce(_ || _)
    val jp = flags(0) || chars.map(_ === 'J'.U).reduce(_ || _)
    (!us && eu, !us && !eu && jp)
  }
}
