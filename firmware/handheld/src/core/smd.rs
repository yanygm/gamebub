use std::io::{self, Read, Seek, SeekFrom};

pub(crate) const HEADER_SIZE: u64 = 512;
const BLOCK_SIZE: usize = 16 * 1024;

/// 仅对 Mega Drive 的 ROM 槽探测 SMD；未命中时从文件开头原样加载。
pub(crate) fn detect(
    core_id: &str,
    file_id: u16,
    file: &mut (impl Read + Seek),
    size: u64,
) -> io::Result<bool> {
    if core_id != "yanygm.MegaDrive" || file_id != 0 {
        return Ok(false);
    }
    if size <= HEADER_SIZE || !(size - HEADER_SIZE).is_multiple_of(BLOCK_SIZE as u64) {
        return Ok(false);
    }
    let mut header = [0; 10];
    file.read_exact(&mut header)?;
    let smd = header[8..10] == [0xaa, 0xbb];
    file.seek(SeekFrom::Start(if smd { HEADER_SIZE } else { 0 }))?;
    Ok(smd)
}

#[derive(Default)]
pub(crate) struct Decoder {
    pending: Vec<u8>,
    linear: Vec<u8>,
}

impl Decoder {
    pub(crate) fn push(&mut self, mut data: &[u8], mut send: impl FnMut(&[u8])) {
        while !data.is_empty() {
            let n = data.len().min(BLOCK_SIZE - self.pending.len());
            self.pending.extend_from_slice(&data[..n]);
            data = &data[n..];
            if self.pending.len() == BLOCK_SIZE {
                // 每块前半段是奇地址字节，后半段是偶地址字节。
                let (odd, even) = self.pending.split_at(BLOCK_SIZE / 2);
                self.linear.resize(BLOCK_SIZE, 0);
                for (i, pair) in self.linear.chunks_exact_mut(2).enumerate() {
                    pair[0] = even[i];
                    pair[1] = odd[i];
                }
                send(&self.linear);
                self.pending.clear();
            }
        }
    }
}
