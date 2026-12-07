#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
mill_bin=${MILL_BIN:-./mill}
work=${MD_CHECK_DIR:-out/check-megadrive}
mkdir -p "$work"
work=$(cd "$work" && pwd)

"$mill_bin" -i root.test.testOnly 'net.gamebub.core.megadrive.Md*Spec'
"$mill_bin" -i root.runMain platform.handheld.HandheldTop \
    net.gamebub.core.megadrive.HandheldMegadrive 4 --target-dir="$work/rtl"

rtl=verilog/megadrive/rtl
verilator --binary --timing --assert -j "${JOBS:-4}" \
    -Wno-fatal -Wno-PINMISSING -Wno-TIMESCALEMOD \
    --top-module md_boot_tb --Mdir "$work/obj" "$work/rtl/MdCartridgeBridge.sv" \
    "$rtl"/{main.v,ram_md.v,cofi.sv,video_cleaner.sv,video_cond.sv,pad_io.sv,fourway.sv,teamplayer.sv,multitap_sms.sv,md_io.sv,saturn_keyboard.sv,audio_cond.sv,audio_iir_filter.v,genesis_lpf.v} \
    "$rtl"/nuked-md/*.v sim/megadrive/md_boot_tb.sv >"$work/build.log" 2>&1 || {
    tail -n 40 "$work/build.log" >&2
    exit 1
}

(
    cd "$rtl/nuked-md"
    "$work/obj/Vmd_boot_tb" +z80
    "$work/obj/Vmd_boot_tb" +direct
)
