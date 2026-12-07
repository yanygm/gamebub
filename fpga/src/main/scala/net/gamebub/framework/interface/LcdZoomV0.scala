package net.gamebub.framework.interface

import chisel3._

/** Optional preference for the LCD, retained for the external MegaDrive core.
  * False selects the normal largest fitting integer scale; true selects 1x.
  * HDMI is unaffected.
  */
class LcdZoomV0 extends Bundle {
  val oneX = Output(Bool())
}
