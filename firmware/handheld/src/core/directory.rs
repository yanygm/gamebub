use std::{io, path::Path};

// Keep names together rather than allocating one String per row on the ESP.
#[derive(Debug, Default)]
pub struct Directory {
    names: String,
    rows: Vec<Row>,
}

#[derive(Debug)]
struct Row {
    start: u32,
    len: u16,
    directory: bool,
}

impl Row {
    fn name<'a>(&self, names: &'a str) -> &'a str {
        let start = self.start as usize;
        &names[start..start + self.len as usize]
    }
}

impl Directory {
    pub fn len(&self) -> usize {
        self.rows.len()
    }

    pub fn get(&self, index: usize) -> Option<(&str, bool)> {
        let row = self.rows.get(index)?;
        Some((row.name(&self.names), row.directory))
    }

    pub fn position(&self, name: &str) -> Option<usize> {
        self.rows.iter().position(|r| r.name(&self.names) == name)
    }

    fn push(&mut self, name: &str, directory: bool) -> io::Result<()> {
        let oom = |_| io::Error::from(io::ErrorKind::OutOfMemory);
        self.rows.try_reserve(1).map_err(oom)?;
        self.names.try_reserve(name.len()).map_err(oom)?;
        self.rows.push(Row {
            start: self
                .names
                .len()
                .try_into()
                .map_err(|_| io::ErrorKind::OutOfMemory)?,
            len: name
                .len()
                .try_into()
                .map_err(|_| io::ErrorKind::InvalidData)?,
            directory,
        });
        self.names.push_str(name);
        Ok(())
    }

    pub fn scan(path: &Path, optional: bool, accepts: impl Fn(&str) -> bool) -> io::Result<Self> {
        let mut list = Self::default();
        if optional {
            list.push("", false)?;
        }
        let mut first_error = None;
        for entry in path.read_dir()? {
            let entry = match entry {
                Ok(entry) => entry,
                Err(error) => {
                    first_error.get_or_insert(error);
                    continue;
                }
            };
            let filename = entry.file_name();
            let Some(name) = filename.to_str() else {
                continue;
            };
            if name.starts_with('.') {
                continue;
            }
            // Match the core browser: don't depend on FAT dirent.d_type.
            let kind = match entry.metadata() {
                Ok(meta) => meta.file_type(),
                Err(error) => {
                    first_error.get_or_insert(error);
                    continue;
                }
            };
            if kind.is_dir() || (kind.is_file() && accepts(name)) {
                list.push(name, kind.is_dir())?;
            }
        }
        if list.len() == usize::from(optional) {
            if let Some(error) = first_error {
                return Err(error);
            }
        }
        let names = &list.names;
        list.rows[usize::from(optional)..].sort_unstable_by(|a, b| {
            b.directory
                .cmp(&a.directory)
                .then_with(|| natord::compare_ignore_case(a.name(names), b.name(names)))
        });
        Ok(list)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn large_directory_and_restore() -> io::Result<()> {
        let path = std::env::temp_dir().join(format!("gamebub-list-{}", std::process::id()));
        fs::create_dir(&path)?;
        let scan = |optional| Directory::scan(&path, optional, |n| n.ends_with(".nes"));
        assert_eq!(scan(false)?.len(), 0);
        fs::create_dir(path.join("目录"))?;
        for n in (1..=1000).rev() {
            fs::File::create(path.join(format!("游戏{n}.nes")))?;
        }
        for name in [".hidden.nes", "skip.txt"] {
            fs::File::create(path.join(name))?;
        }
        let list = scan(true)?;
        assert_eq!(list.len(), 1002);
        assert_eq!(list.get(0), Some(("", false)));
        assert_eq!(list.get(1), Some(("目录", true)));
        assert_eq!(list.position("游戏101.nes"), Some(102));
        assert_eq!(list.get(1001), Some(("游戏1000.nes", false)));
        assert_eq!(list.get(1002), None);
        fs::remove_dir_all(path)
    }
}
