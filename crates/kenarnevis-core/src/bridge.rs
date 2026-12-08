use crate::localization::apply_numeral_kind;
use crate::markdown::{detect_first_strong_direction, strip_markdown_to_plain_text};
use crate::models::{
    AccentTint, AppSettings, BlockEditMode, BlockFontOverride, BlockSize, CoreError,
    FolderSortOrder, NumeralKind, WorkspaceSnapshot, WritingDirection,
};
use crate::vault::WorkspaceState;
use std::path::PathBuf;
use std::sync::RwLock;

/// Pure helper exposed across CoreBridge for `BlockEditMode::Rendered` plain-text copy (`⌘C`).
#[uniffi::export]
pub fn markdown_to_plain_text(markdown: String) -> String {
    strip_markdown_to_plain_text(&markdown)
}

/// Pure helper exposed across CoreBridge for UAX #9 first-strong paragraph direction detection.
#[uniffi::export]
pub fn detect_writing_direction(text: String) -> WritingDirection {
    detect_first_strong_direction(&text)
}

/// Pure helper exposed across CoreBridge for formatting numerals in Persian (`۰–۹`) or Latin (`0–9`).
#[uniffi::export]
pub fn format_numerals(text: String, kind: NumeralKind) -> String {
    apply_numeral_kind(&text, kind)
}

/// Authoritative CoreBridge engine managing Vault persistence, Folders, and 2-column BentoGrid state.
#[derive(uniffi::Object)]
pub struct KenarNevisEngine {
    state: RwLock<WorkspaceState>,
}

#[uniffi::export]
impl KenarNevisEngine {
    #[uniffi::constructor]
    pub fn open(
        config_dir: String,
        vault_override: Option<String>,
        seed_if_empty: bool,
    ) -> Result<Self, CoreError> {
        let ws = WorkspaceState::open(
            PathBuf::from(config_dir),
            vault_override.map(PathBuf::from),
            seed_if_empty,
        )?;
        Ok(Self {
            state: RwLock::new(ws),
        })
    }

    pub fn snapshot(&self) -> WorkspaceSnapshot {
        self.state
            .read()
            .expect("KenarNevisEngine lock poisoned")
            .snapshot()
    }

    pub fn reload_from_disk(&self) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .reload_from_disk()
    }

    pub fn set_search_query(&self, query: String) -> WorkspaceSnapshot {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_search_query(query)
    }

    pub fn set_active_folder(&self, folder_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_active_folder(&folder_id)
    }

    pub fn create_folder(&self, name: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .create_folder(&name)
    }

    pub fn rename_folder(
        &self,
        folder_id: String,
        new_name: String,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .rename_folder(&folder_id, &new_name)
    }

    pub fn delete_folder(&self, folder_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .delete_folder(&folder_id)
    }

    pub fn toggle_folder_pin(&self, folder_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .toggle_folder_pin(&folder_id)
    }

    pub fn reorder_folder(
        &self,
        folder_id: String,
        target_visual_index: u32,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .reorder_folder(&folder_id, target_visual_index)
    }

    pub fn set_folder_sort_order(
        &self,
        sort_order: FolderSortOrder,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_folder_sort_order(sort_order)
    }

    pub fn create_block(
        &self,
        folder_id: Option<String>,
        initial_markdown: String,
        size: BlockSize,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .create_block(folder_id.as_deref(), &initial_markdown, size)
    }

    pub fn update_block_markdown(
        &self,
        block_id: String,
        markdown: String,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .update_block_markdown(&block_id, &markdown)
    }

    pub fn toggle_block_checklist_line(
        &self,
        block_id: String,
        line_index: u32,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .toggle_block_checklist_line(&block_id, line_index)
    }

    pub fn cycle_block_size(&self, block_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .cycle_block_size(&block_id)
    }

    pub fn set_block_size(
        &self,
        block_id: String,
        size: BlockSize,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_block_size(&block_id, size)
    }

    pub fn set_block_edit_mode(
        &self,
        block_id: String,
        mode: BlockEditMode,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_block_edit_mode(&block_id, mode)
    }

    pub fn toggle_block_edit_mode(&self, block_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .toggle_block_edit_mode(&block_id)
    }

    pub fn toggle_block_pin(&self, block_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .toggle_block_pin(&block_id)
    }

    pub fn set_block_tint(
        &self,
        block_id: String,
        tint: AccentTint,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_block_tint(&block_id, tint)
    }

    pub fn set_block_font_override(
        &self,
        block_id: String,
        font_override: Option<BlockFontOverride>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .set_block_font_override(&block_id, font_override)
    }

    pub fn reorder_block(
        &self,
        block_id: String,
        target_visual_index: u32,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .reorder_block(&block_id, target_visual_index)
    }

    pub fn move_block_to_folder(
        &self,
        block_id: String,
        target_folder_id: String,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .move_block_to_folder(&block_id, &target_folder_id)
    }

    pub fn delete_block(&self, block_id: String) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .delete_block(&block_id)
    }

    pub fn update_settings(&self, settings: AppSettings) -> Result<WorkspaceSnapshot, CoreError> {
        self.state
            .write()
            .expect("KenarNevisEngine lock poisoned")
            .update_settings(settings)
    }
}
