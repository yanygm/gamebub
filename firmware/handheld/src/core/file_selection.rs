use std::path::{Path, PathBuf};

use crate::ui;

use super::{CoreManager, Stage, DIR_SDCARD};

use super::directory::Directory;

impl CoreManager {
    pub(super) fn next_file_select(&mut self) {
        let core = self.core_info.as_ref().unwrap();
        let index = loop {
            // Find the index of the next file to load.
            let index = match self.stage {
                Stage::LoadInit => 0,
                Stage::LoadSelectFile(i) => i + 1,
                _ => panic!(),
            };
            if index >= core.files.len() {
                log::info!("File selection complete");
                self.stage = Stage::LoadBitstream;
                self.finish_loading();
                return;
            }
            self.stage = Stage::LoadSelectFile(index);
            let file = &core.files[index];
            if !file.user_selected {
                continue;
            }
            if self.run_cartridge && (file.id == 0 || file.dependent_on_0) {
                // TODO: validate and make sure there's a file 0
                continue;
            }
            break index;
        };
        let file = &core.files[index];

        // Get the starting path for the file browser.
        let last_path = self
            .core_settings
            .as_ref()
            .and_then(|x| x.file_paths.iter().find(|(id, _)| *id == file.id))
            .map(|(_, path)| path.as_path());
        let (initial_path, initial_dir) = browse_start(last_path);

        ui::send(ui::Message::CoreFileSelectBegin {
            label: file.label.to_string(),
            path: initial_path.to_path_buf(),
            in_game: false,
        });
        self.send_core_file_list(initial_dir);
    }

    /// Called when a file has been selected for the core.
    /// This could be a file or a directory.
    pub fn handle_file_selected(&mut self, path: PathBuf) {
        let is_none = path.as_os_str().is_empty();
        if is_none || path.is_file() {
            log::info!("File selected: {}", path.display());
            if self.stage == Stage::Running && self.changing_disc.is_some() {
                self.change_disc(path);
                return;
            }
            let Stage::LoadSelectFile(file_index) = self.stage else {
                panic!()
            };

            // Update settings
            if is_none {
                let settings = self.core_settings.as_mut().unwrap();
                let file_id = self.core_info.as_ref().unwrap().files[file_index].id;
                settings.file_paths.retain(|x| x.0 != file_id);
                self.selected_files[file_index] = None;
            } else {
                self.remember_path(file_index, &path);
                self.selected_files[file_index] = Some(path);
            }

            self.next_file_select();
        } else if path.is_dir() {
            self.send_core_file_list(&path);
        }
    }

    /// Called if a file selection is cancelled.
    pub fn cancel_file_select(&mut self) {
        if self.stage == Stage::Running && self.changing_disc.is_some() {
            // Choosing another disc: the old one stays in.
            log::info!("File select cancelled");
            self.changing_disc = None;
            return;
        }
        if !matches!(self.stage, Stage::LoadSelectFile(_)) {
            return;
        }
        // TODO support multiple file select (go back to previous file)
        log::info!("File select cancelled");
        self.reset_state();
    }

    pub(super) fn send_core_file_list(&self, path: &Path) {
        let files = match self.list_core_files(path) {
            Ok(files) => files,
            Err(e) => {
                log::warn!("Error listing directory: {:?}", e);
                ui::send(ui::Message::CoreFileSelectError(format!(
                    "读取目录失败：\n{}",
                    e,
                )));
                Directory::default()
            }
        };
        ui::send(ui::Message::CoreFileSelectList(files));
    }

    /// Get the list of eligible files for the file select menu at the given directory
    fn list_core_files(&self, path: &Path) -> std::io::Result<Directory> {
        // Assumes we're in a valid file selection stage.
        let file_index = match (self.stage, self.changing_disc) {
            (Stage::LoadSelectFile(i), _) => i,
            (Stage::Running, Some(i)) => i,
            _ => panic!(),
        };

        // Prepend . to extensions to make matching easier
        let extensions = self.core_info.as_ref().unwrap().files[file_index]
            .extensions
            .iter()
            .map(|e| {
                let mut extension = arrayvec::ArrayString::<9>::new();
                extension.push('.');
                extension.push_str(e.as_str());
                extension
            })
            .collect::<arrayvec::ArrayVec<_, 4>>();

        let core = self.core_info.as_ref().unwrap();
        let slot = &core.files[file_index];
        let allow_smd = core.id.as_str() == "yanygm.MegaDrive" && slot.id == 0;
        Directory::scan(path, slot.optional, |name| {
            let matches = |ext: &str| {
                name.as_bytes()[name.len().saturating_sub(ext.len())..]
                    .eq_ignore_ascii_case(ext.as_bytes())
            };
            (allow_smd && matches(".smd")) || extensions.iter().any(|ext| matches(ext.as_str()))
        })
    }
}

/// Where the file browser starts for a file last loaded from `last_path`:
/// on that file, or in its directory, or finally at the root (the path to
/// highlight, the directory to list).
pub(super) fn browse_start(last_path: Option<&Path>) -> (&Path, &Path) {
    let last_dir = last_path.and_then(|p| p.parent());
    match (last_path, last_dir) {
        (Some(file), Some(parent)) if file.is_file() => (file, parent),
        (_, Some(parent)) if parent.is_dir() => (parent, parent),
        _ => (Path::new(DIR_SDCARD), Path::new(DIR_SDCARD)),
    }
}
