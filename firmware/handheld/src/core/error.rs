use thiserror::Error;

#[derive(Debug, Error)]
pub enum CoreError {
    #[error("无法打开文件 {0}")]
    CannotOpenFile(String),
    #[error("加载文件 {0} 失败：\n{1}")]
    FailedLoadFile(String, String),
    #[error("保存文件 {0} 失败：\n{1}")]
    FailedSaveFile(String, String),
    #[error("文件 {0} 大小错误：\n期望 {1} 字节\n实际 {2} 字节")]
    FileWrongSize(String, u32, u32),
    #[error("文件 {0} 过大：\n最大 {1} 字节\n实际 {2} 字节")]
    FileTooBig(String, u32, u32),
    #[error("核心命令 {0:04X} 超时")]
    CommandTimeout(u32),
    #[error("核心命令 {0:04X} 失败")]
    CommandFailed(u32),
    #[error("等待核心就绪超时")]
    CoreReadyTimeout,
    #[error("{0}")]
    Other(String),
}
