use std::{
    cell::RefCell,
    path::{Path, PathBuf},
    rc::Rc,
};

use super::super::slint::Backend;
use slint::{ComponentHandle, Model, ModelRc, SharedString, VecModel};

use crate::{
    device::Device,
    kvs,
    ui::slint::{CoreSubscreen, FileIcon, ScreenId},
    worker,
};

use super::UiState;

pub const BASE_DIR: &str = "/sdcard/";

struct FileListModel {
    data: RefCell<crate::core::directory::Directory>,
}

impl Model for FileListModel {
    type Data = crate::ui::slint::FileListEntry;

    fn row_count(&self) -> usize {
        self.data.borrow().len()
    }

    fn as_any(&self) -> &dyn std::any::Any {
        self
    }

    fn row_data(&self, row: usize) -> Option<Self::Data> {
        let data = self.data.borrow();
        let (name, is_dir) = data.get(row)?;

        if name.is_empty() {
            return Some(crate::ui::slint::FileListEntry {
                name: SharedString::from("[未选择]"),
                icon: FileIcon::Nope,
            });
        }

        Some(crate::ui::slint::FileListEntry {
            name: SharedString::from(name),
            icon: if is_dir {
                FileIcon::Folder
            } else {
                FileIcon::Blank
            },
        })
    }

    fn model_tracker(&self) -> &dyn slint::ModelTracker {
        &()
    }
}

impl UiState {
    /// Set up the "Cores" screen.
    pub(super) fn setup_cores(&mut self, state: &'static RefCell<UiState>, _device: &mut Device) {
        let root = self.root.unwrap();
        let backend = root.global::<Backend>();

        backend.on_core_list_fetch(move || {
            worker::send(worker::Message::FetchCoreList);
        });

        backend.on_core_run(move |core_id| {
            let mut state = state.borrow_mut();
            state.cores_handle_run(core_id);
        });

        backend.on_core_file_select_selected(move |index| {
            let mut state = state.borrow_mut();
            let root: crate::ui::slint::MainWindow = state.root.unwrap();
            let backend = root.global::<Backend>();
            let list = backend.get_core_file_select_list();
            if let Some(data) = list.row_data(index as usize) {
                if data.icon == FileIcon::Nope {
                    // No file
                    state.cores_handle_file_select_selected(PathBuf::new(), "");
                } else {
                    let path = state.core_file_select_directory.join(data.name.as_str());
                    state.cores_handle_file_select_selected(path, data.name.as_str());
                }
            }
        });

        backend.on_core_file_select_up(move || {
            let mut state = state.borrow_mut();
            state.cores_handle_file_select_selected(PathBuf::new(), "..");
        });

        backend.on_core_file_select_cancel(move || {
            state
                .borrow()
                .root
                .unwrap()
                .invoke_set_title("核心".into());
            worker::send(worker::Message::CoreFileCancelled);
        });
    }

    pub fn cores_handle_run(&mut self, core_id: SharedString) {
        self.game_cartridge = false;
        let core_id = core_id.to_string();
        kvs::keys::LAST_CORE.set(&core_id);
        worker::send(worker::Message::RunCore(core_id));
    }

    pub fn cores_list(&mut self, list: Vec<crate::core::CoreListEntry>) {
        let last_core = kvs::keys::LAST_CORE.get();
        let selected_index = last_core
            .and_then(|last_core| list.iter().position(|x| x.id.as_str() == last_core))
            .unwrap_or(0);

        let list = ModelRc::from(Rc::new(VecModel::from(
            list.into_iter()
                .map(|item| crate::ui::slint::CoreListEntry {
                    core_id: item.id.as_str().into(),
                    core_name: item.name.as_str().into(),
                    core_author: item.author.as_str().into(),
                })
                .collect::<Vec<_>>(),
        )));
        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        backend.set_core_list_index(selected_index as i32);
        backend.set_core_list(list);
    }

    pub fn cores_file_select_begin(&mut self, label: String, path: PathBuf, in_game: bool) {
        // `path` may be either a specific file (in which case
        // that file should be selected), or a directory.
        if path.is_file() {
            self.core_file_select_filename =
                path.file_name().unwrap().to_str().unwrap().to_string();
            self.core_file_select_directory = {
                let mut path = path;
                path.pop();
                path
            };
        } else {
            self.core_file_select_filename.clear();
            self.core_file_select_directory = path;
        }

        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        if !in_game {
            root.invoke_set_title(format!("选择{label}").into());
        }
        backend.set_core_file_select_label(label.into());
        backend.set_core_file_select_list(slint::ModelRc::default());
        backend.set_core_file_select_index(-1);
        backend.set_core_file_select_is_loading(true);
        self.cores_file_select_update_path();
        if !in_game {
            backend.set_core_subscreen(CoreSubscreen::FileSelect);
        }
    }

    pub fn cores_file_select_list(&mut self, files: crate::core::directory::Directory) {
        // TODO: add .. (or do that in worker)

        let selected = files.position(&self.core_file_select_filename).unwrap_or(0);

        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        let index = if files.len() == 0 { -1 } else { selected as i32 };
        let files = ModelRc::new(FileListModel { data: RefCell::new(files) });
        backend.set_core_file_select_list(files);
        backend.set_core_file_select_index(index);
        backend.set_core_file_select_is_loading(false);
    }

    pub fn cores_file_select_update_path(&self) {
        // Remove base directory from name before displaying.
        let path = &self.core_file_select_directory;
        let mut directory = path
            .strip_prefix(BASE_DIR)
            .unwrap_or(path)
            .to_string_lossy()
            .into_owned();
        if !directory.starts_with("/") {
            directory.insert(0, '/');
        }

        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        backend.set_core_file_select_path(directory.into());
    }

    pub fn cores_handle_file_select_selected(&mut self, path: PathBuf, filename: &str) {
        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        if backend.get_core_file_select_is_loading() {
            return;
        }
        if filename == ".." {
            if self.core_file_select_directory == Path::new(BASE_DIR) {
                return;
            }
            let Some(name) = self.core_file_select_directory.file_name().and_then(|s| s.to_str()) else {
                return;
            };
            self.core_file_select_filename = name.to_owned();
        }
        // Slint and the selection callback can still hold clones of the old model.
        // Release its name pool before the worker starts allocating the next index.
        backend.set_core_file_select_is_loading(true);
        let entering_dir = filename != ".." && !filename.is_empty() && path.is_dir();
        if filename == ".." || entering_dir {
            let previous = backend.get_core_file_select_list();
            backend.set_core_file_select_list(ModelRc::default());
            backend.set_core_file_select_index(-1);
            if let Some(model) = previous.as_any().downcast_ref::<FileListModel>() {
                drop(model.data.take());
            }
        }
        if filename == ".." {
            self.core_file_select_directory.pop();
            worker::send(worker::Message::CoreFileSelected(
                self.core_file_select_directory.clone(),
            ));
        } else if filename.is_empty() {
            worker::send(worker::Message::CoreFileSelected(PathBuf::new()));
        } else if entering_dir {
            log::info!("Entering subdirectory {}", filename);
            self.core_file_select_filename.clear();
            self.core_file_select_directory.push(filename);
            worker::send(worker::Message::CoreFileSelected(
                self.core_file_select_directory.clone(),
            ));
        } else {
            worker::send(worker::Message::CoreFileSelected(path));
        }

        self.cores_file_select_update_path();
    }

    pub fn cores_file_select_set_error(&mut self, error: String) {
        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        backend.set_core_file_select_is_loading(false);
        backend.set_core_file_select_error(error.into());
        self.cores_file_select_update_path();
    }

    pub fn cores_set_error(&mut self, error: String) {
        let root = self.root.unwrap();
        let backend = root.global::<Backend>();
        root.invoke_set_title("核心".into());
        backend.set_core_error(error.into());
        backend.set_core_subscreen(CoreSubscreen::Error);
        root.invoke_set_screen(ScreenId::Cores);
    }
}
