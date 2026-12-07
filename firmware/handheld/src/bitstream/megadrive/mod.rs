//! Mega Drive / Genesis core support.
//!
//! The main job of this handler is transparently converting Sega Super Magic
//! Drive (`.smd`) dumps to the linear ROM layout the core expects. Firmware
//! streams ROM files in small chunks straight to SDRAM, so the conversion is
//! done incrementally as chunks arrive.

use std::{
    fs::File,
    io::{Read, Seek, SeekFrom},
    path::PathBuf,
};

use crate::core::CoreHandler;

use super::Bitstream;

const FILE_ROM: u16 = 0;

const SMD_HEADER_SIZE: usize = 512;
const SMD_BLOCK_SIZE: usize = 16 * 1024;
const SMD_MAGIC_OFFSET: usize = 8;
const SMD_MAGIC: u16 = 0xBBAA;

/// Mega Drive bitstream handle with incremental SMD conversion state.
pub struct Megadrive {
    smd_remaining: Option<usize>,
    smd_buffer: Vec<u8>,
}

impl Megadrive {
    pub fn new() -> Self {
        Self {
            smd_remaining: None,
            smd_buffer: Vec::with_capacity(SMD_BLOCK_SIZE),
        }
    }

    /// De-interleave one 16 KiB SMD block into a linear 16 KiB ROM block.
    /// SMD stores the low bytes in the first half and the high bytes in the
    /// second half of each block; the ROM expects them interleaved.
    fn convert_smd_block(block: &[u8], out: &mut Vec<u8>) {
        debug_assert_eq!(block.len(), SMD_BLOCK_SIZE);
        let half = SMD_BLOCK_SIZE / 2;
        let start = out.len();
        out.resize(start + SMD_BLOCK_SIZE, 0);
        for i in 0..half {
            out[start + i * 2] = block[half + i];
            out[start + i * 2 + 1] = block[i];
        }
    }

    fn flush_smd(&mut self, out: &mut Vec<u8>) {
        while self.smd_buffer.len() >= SMD_BLOCK_SIZE {
            let block: Vec<u8> = self.smd_buffer.drain(..SMD_BLOCK_SIZE).collect();
            Self::convert_smd_block(&block, out);
            if let Some(remaining) = self.smd_remaining.as_mut() {
                *remaining = remaining.saturating_sub(SMD_BLOCK_SIZE);
            }
        }
    }
}

impl Default for Megadrive {
    fn default() -> Self {
        Self::new()
    }
}

impl Bitstream for Megadrive {
    fn on_vblank_irq(&mut self) {}
}

impl CoreHandler for Megadrive {
    fn as_legacy_bitstream(&mut self) -> &mut dyn Bitstream {
        self
    }

    fn on_after_program(&mut self) {}

    fn get_file_path_override(&mut self, _id: u16) -> Option<PathBuf> {
        None
    }

    fn on_before_file_load(&mut self, id: u16, file: &mut File) -> Result<(), String> {
        if id != FILE_ROM {
            return Ok(());
        }

        self.smd_buffer.clear();
        self.smd_remaining = None;

        // Detect the Super Magic Drive signature at offset 8 of the 512-byte
        // SMD header. A linear .md/.bin/.gen dump has 68k vectors there.
        let mut header = [0u8; SMD_MAGIC_OFFSET + 2];
        file.read_exact(&mut header)
            .map_err(|_| "无法读取 ROM 头".to_string())?;
        file.seek(SeekFrom::Start(0))
            .map_err(|_| "无法定位 ROM 文件".to_string())?;

        let magic = u16::from_le_bytes([header[SMD_MAGIC_OFFSET], header[SMD_MAGIC_OFFSET + 1]]);
        if magic != SMD_MAGIC {
            return Ok(());
        }

        let file_size = file
            .metadata()
            .map_err(|_| "无法读取 ROM 文件大小".to_string())?
            .len() as usize;

        // Only treat it as SMD when the size matches whole 16 KiB blocks plus
        // the 512-byte header. Otherwise leave the file untouched.
        if file_size <= SMD_HEADER_SIZE || (file_size - SMD_HEADER_SIZE) % SMD_BLOCK_SIZE != 0 {
            log::warn!(
                "SMD 签名匹配但文件长度异常 ({} 字节)，按原始 ROM 加载",
                file_size
            );
            return Ok(());
        }

        let data_size = file_size - SMD_HEADER_SIZE;
        self.smd_remaining = Some(data_size);
        file.seek(SeekFrom::Start(SMD_HEADER_SIZE as u64))
            .map_err(|_| "无法跳过 SMD 头".to_string())?;
        log::info!("检测到 SMD 交错 ROM ({} 字节)，加载时自动转换", data_size);
        Ok(())
    }

    fn transform_file_chunk(&mut self, id: u16, data: &[u8]) -> Option<Vec<u8>> {
        if id != FILE_ROM || self.smd_remaining.is_none() {
            return None;
        }

        self.smd_buffer.extend_from_slice(data);
        let mut out = Vec::with_capacity(self.smd_buffer.len());
        self.flush_smd(&mut out);
        Some(out)
    }

    fn on_after_file_load(&mut self, _id: u16) {
        self.smd_buffer.clear();
        self.smd_remaining = None;
    }

    fn on_before_run(&mut self) -> Result<(), String> {
        Ok(())
    }

    fn on_focus_changed(&mut self, _has_focus: bool) {}

    fn get_file_size(&mut self, _id: u16) -> Option<u32> {
        None
    }

    fn on_after_file_save(&mut self, _id: u16, _file: &mut File) -> Result<(), String> {
        Ok(())
    }

    fn load_settings(&mut self) -> Vec<(u16, u32)> {
        Vec::new()
    }

    fn on_setting_changed(&mut self, _id: u16, _value: u32) {}
}
