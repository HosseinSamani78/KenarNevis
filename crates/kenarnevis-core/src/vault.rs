use crate::localization::{format_timestamp_ms, localized_strings};
use crate::markdown::{
    derive_block_title, resolve_effective_direction, strip_markdown_to_plain_text,
    toggle_checklist_at_line,
};
use crate::models::{
    APP_SETTINGS_SCHEMA_VERSION, AccentTint, AppSettings, BlockEditMode, BlockFontOverride,
    CoreError, FileShortcut, FolderSortOrder, FolderSummary, NoteBlock, UiLocale,
    VAULT_LAYOUT_SCHEMA_VERSION, WorkspaceSnapshot,
};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Component, Path, PathBuf};
use uuid::Uuid;

const METADATA_DIR_NAME: &str = ".kenarnevis";
const LAYOUT_FILE_NAME: &str = "layout.json";
const SETTINGS_FILE_NAME: &str = "settings.json";

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PersistedFolder {
    id: String,
    dir_name: String,
    display_name: String,
    order_index: u32,
    #[serde(default)]
    pinned: bool,
    #[serde(default)]
    modified_at_ms: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PersistedBlockMeta {
    id: String,
    folder_id: String,
    file_name: String,
    order_index: u32,
    pinned: bool,
    tint: AccentTint,
    edit_mode: BlockEditMode,
    #[serde(default)]
    font_override: Option<BlockFontOverride>,
    #[serde(default)]
    file_shortcuts: Vec<FileShortcut>,
    created_at_ms: i64,
    updated_at_ms: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct VaultLayout {
    schema_version: u32,
    active_folder_id: String,
    #[serde(default)]
    folder_sort_order: FolderSortOrder,
    folders: Vec<PersistedFolder>,
    blocks: Vec<PersistedBlockMeta>,
}

impl Default for VaultLayout {
    fn default() -> Self {
        Self {
            schema_version: VAULT_LAYOUT_SCHEMA_VERSION,
            active_folder_id: String::new(),
            folder_sort_order: FolderSortOrder::Manual,
            folders: Vec::new(),
            blocks: Vec::new(),
        }
    }
}

const MAX_UNDO_ENTRIES: usize = 50;

#[derive(Debug, Clone)]
enum BlockUndoEntry {
    Delete {
        meta: PersistedBlockMeta,
        markdown: String,
        trashed_path: Option<PathBuf>,
        previous_folder_orders: Vec<(String, u32)>,
    },
    Move {
        block_id: String,
        from_folder_id: String,
        to_folder_id: String,
        previous_file_name: String,
        previous_updated_at_ms: i64,
        previous_source_orders: Vec<(String, u32)>,
        previous_target_orders: Vec<(String, u32)>,
    },
    Reorder {
        folder_id: String,
        previous_orders: Vec<(String, u32)>,
    },
}

pub struct WorkspaceState {
    config_dir: PathBuf,
    settings: AppSettings,
    vault_root: PathBuf,
    layout: VaultLayout,
    block_contents: HashMap<String, String>,
    search_query: String,
    undo_stack: Vec<BlockUndoEntry>,
}

impl WorkspaceState {
    pub fn open(
        config_dir: PathBuf,
        vault_override: Option<PathBuf>,
        seed_if_empty: bool,
    ) -> Result<Self, CoreError> {
        ensure_dir(&config_dir)?;
        let mut settings = load_or_init_settings(&config_dir, vault_override.as_deref())?;
        if let Some(override_dir) = vault_override {
            settings.vault_path = override_dir.to_string_lossy().into_owned();
            save_settings(&config_dir, &settings)?;
        }

        let vault_root = PathBuf::from(&settings.vault_path);
        ensure_dir(&vault_root)?;

        let is_brand_new_vault =
            !layout_path(&vault_root).exists() && !vault_has_any_md(&vault_root);
        let layout = load_or_default_layout(&vault_root)?;

        let mut state = Self {
            config_dir,
            settings,
            vault_root,
            layout,
            block_contents: HashMap::new(),
            search_query: String::new(),
            undo_stack: Vec::new(),
        };

        state.reconcile_with_disk(is_brand_new_vault)?;

        if is_brand_new_vault && seed_if_empty && state.layout.blocks.is_empty() {
            state.seed_welcome_blocks()?;
        }

        Ok(state)
    }

    fn effective_folder_modified_ms(&self, folder: &PersistedFolder) -> i64 {
        self.layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == folder.id)
            .map(|b| b.updated_at_ms)
            .max()
            .map_or(folder.modified_at_ms, |max_block| {
                max_block.max(folder.modified_at_ms)
            })
    }

    fn sorted_folders(&self) -> Vec<PersistedFolder> {
        let mut sorted = self.layout.folders.clone();
        let sort_order = self.layout.folder_sort_order;
        let mod_times: HashMap<String, i64> = sorted
            .iter()
            .map(|f| (f.id.clone(), self.effective_folder_modified_ms(f)))
            .collect();

        sorted.sort_by(|a, b| {
            b.pinned
                .cmp(&a.pinned)
                .then_with(|| match sort_order {
                    FolderSortOrder::Manual => a.order_index.cmp(&b.order_index),
                    FolderSortOrder::Name => a
                        .display_name
                        .to_lowercase()
                        .cmp(&b.display_name.to_lowercase())
                        .then_with(|| a.order_index.cmp(&b.order_index)),
                    FolderSortOrder::Modified => {
                        let a_mod = mod_times.get(&a.id).copied().unwrap_or(0);
                        let b_mod = mod_times.get(&b.id).copied().unwrap_or(0);
                        b_mod
                            .cmp(&a_mod)
                            .then_with(|| a.order_index.cmp(&b.order_index))
                    }
                })
                .then_with(|| a.id.cmp(&b.id))
        });
        sorted
    }

    pub fn snapshot(&self) -> WorkspaceSnapshot {
        let sorted_folders = self.sorted_folders();

        let folders: Vec<FolderSummary> = sorted_folders
            .iter()
            .map(|f| {
                let count = self
                    .layout
                    .blocks
                    .iter()
                    .filter(|b| b.folder_id == f.id)
                    .count() as u32;
                let modified_at_ms = self.effective_folder_modified_ms(f);
                let folder_path = self
                    .vault_root
                    .join(&f.dir_name)
                    .to_string_lossy()
                    .into_owned();
                FolderSummary {
                    id: f.id.clone(),
                    name: f.display_name.clone(),
                    order_index: f.order_index,
                    block_count: count,
                    pinned: f.pinned,
                    modified_at_ms,
                    folder_path,
                }
            })
            .collect();

        let query_norm = self.search_query.trim().to_lowercase();
        let mut matching_metas: Vec<&PersistedBlockMeta> = self
            .layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == self.layout.active_folder_id)
            .filter(|b| {
                if query_norm.is_empty() {
                    return true;
                }
                let content = self
                    .block_contents
                    .get(&b.id)
                    .map(String::as_str)
                    .unwrap_or("");
                content.to_lowercase().contains(&query_norm)
                    || b.file_shortcuts
                        .iter()
                        .any(|s| s.display_name.to_lowercase().contains(&query_norm))
            })
            .collect();

        matching_metas.sort_by(|a, b| {
            b.pinned
                .cmp(&a.pinned)
                .then_with(|| a.order_index.cmp(&b.order_index))
                .then_with(|| a.id.cmp(&b.id))
        });

        let fallback_rtl = self.settings.ui_locale == UiLocale::Fa;

        let blocks: Vec<NoteBlock> = matching_metas
            .into_iter()
            .enumerate()
            .map(|(idx, meta)| self.build_note_block(meta, idx as u32, fallback_rtl))
            .collect();

        WorkspaceSnapshot {
            settings: self.settings.clone(),
            folders,
            folder_sort_order: self.layout.folder_sort_order,
            active_folder_id: self.layout.active_folder_id.clone(),
            search_query: self.search_query.clone(),
            blocks,
            strings: localized_strings(self.settings.ui_locale),
            can_undo: !self.undo_stack.is_empty(),
        }
    }

    pub fn reload_from_disk(&mut self) -> Result<WorkspaceSnapshot, CoreError> {
        self.reconcile_with_disk(false)?;
        Ok(self.snapshot())
    }

    pub fn set_search_query(&mut self, query: String) -> WorkspaceSnapshot {
        self.search_query = query;
        self.snapshot()
    }

    pub fn set_active_folder(&mut self, folder_id: &str) -> Result<WorkspaceSnapshot, CoreError> {
        if !self.layout.folders.iter().any(|f| f.id == folder_id) {
            return Err(CoreError::NotFound {
                message: format!("folder '{folder_id}' does not exist"),
            });
        }
        self.layout.active_folder_id = folder_id.to_string();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn create_folder(&mut self, name: &str) -> Result<WorkspaceSnapshot, CoreError> {
        let trimmed = name.trim();
        let dir_name = validate_folder_name_for_fs(trimmed)?;
        let unique_dir = self.unique_folder_dir_name(&dir_name);

        let folder_path = self.confined_vault_subpath(&unique_dir)?;
        ensure_dir(&folder_path)?;

        let id = Uuid::new_v4().to_string();
        let now_ms = Utc::now().timestamp_millis();
        let next_order = self
            .layout
            .folders
            .iter()
            .map(|f| f.order_index)
            .max()
            .map_or(0, |m| m + 1);

        self.layout.folders.push(PersistedFolder {
            id: id.clone(),
            dir_name: unique_dir,
            display_name: trimmed.to_string(),
            order_index: next_order,
            pinned: false,
            modified_at_ms: now_ms,
        });
        self.layout.active_folder_id = id;
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn rename_folder(
        &mut self,
        folder_id: &str,
        new_name: &str,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let trimmed = new_name.trim();
        let desired_dir = validate_folder_name_for_fs(trimmed)?;

        let idx = self
            .layout
            .folders
            .iter()
            .position(|f| f.id == folder_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("folder '{folder_id}' not found"),
            })?;

        let old_dir = self.layout.folders[idx].dir_name.clone();
        if desired_dir != old_dir {
            let unique_dir = self.unique_folder_dir_name(&desired_dir);
            let old_path = self.confined_vault_subpath(&old_dir)?;
            let new_path = self.confined_vault_subpath(&unique_dir)?;
            if old_path.exists() {
                fs::rename(&old_path, &new_path).map_err(|e| CoreError::Storage {
                    message: format!("rename folder directory: {e}"),
                })?;
            } else {
                ensure_dir(&new_path)?;
            }
            self.layout.folders[idx].dir_name = unique_dir;
        }
        self.layout.folders[idx].display_name = trimmed.to_string();
        self.layout.folders[idx].modified_at_ms = Utc::now().timestamp_millis();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn delete_folder(&mut self, folder_id: &str) -> Result<WorkspaceSnapshot, CoreError> {
        let idx = self
            .layout
            .folders
            .iter()
            .position(|f| f.id == folder_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("folder '{folder_id}' not found"),
            })?;

        let removed = self.layout.folders.remove(idx);
        let dir_path = self.confined_vault_subpath(&removed.dir_name)?;
        if dir_path.exists() {
            move_dir_to_trash(&dir_path)?;
        }

        let removed_block_ids: Vec<String> = self
            .layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == folder_id)
            .map(|b| b.id.clone())
            .collect();
        for bid in removed_block_ids {
            self.block_contents.remove(&bid);
        }
        self.layout.blocks.retain(|b| b.folder_id != folder_id);

        if self.layout.active_folder_id == folder_id {
            self.layout.active_folder_id = self
                .sorted_folders()
                .first()
                .map(|f| f.id.clone())
                .unwrap_or_default();
        }

        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn toggle_folder_pin(&mut self, folder_id: &str) -> Result<WorkspaceSnapshot, CoreError> {
        let folder = self
            .layout
            .folders
            .iter_mut()
            .find(|f| f.id == folder_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("folder '{folder_id}' not found"),
            })?;
        folder.pinned = !folder.pinned;
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn reorder_folder(
        &mut self,
        folder_id: &str,
        target_visual_index: u32,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let mut ordered = self.sorted_folders();
        let from_idx = ordered
            .iter()
            .position(|f| f.id == folder_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("folder '{folder_id}' not found"),
            })?;

        let moved = ordered.remove(from_idx);
        let pinned_count = ordered.iter().filter(|f| f.pinned).count();
        let clamped_target = if moved.pinned {
            (target_visual_index as usize).min(pinned_count)
        } else {
            (target_visual_index as usize)
                .max(pinned_count)
                .min(ordered.len())
        };
        ordered.insert(clamped_target, moved);

        let updated_orders: HashMap<String, u32> = ordered
            .into_iter()
            .enumerate()
            .map(|(idx, f)| (f.id, idx as u32))
            .collect();

        for folder in &mut self.layout.folders {
            if let Some(&new_order) = updated_orders.get(&folder.id) {
                folder.order_index = new_order;
            }
        }
        self.layout.folder_sort_order = FolderSortOrder::Manual;
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn set_folder_sort_order(
        &mut self,
        sort_order: FolderSortOrder,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.layout.folder_sort_order = sort_order;
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn create_block(
        &mut self,
        folder_id: Option<&str>,
        initial_markdown: &str,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.create_block_internal(folder_id, initial_markdown, Vec::new(), None)
    }

    pub fn create_block_at_index(
        &mut self,
        folder_id: Option<&str>,
        initial_markdown: &str,
        target_visual_index: Option<u32>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        self.create_block_internal(folder_id, initial_markdown, Vec::new(), target_visual_index)
    }

    pub fn create_block_with_file_shortcut(
        &mut self,
        folder_id: Option<&str>,
        display_name: &str,
        original_path: &str,
        is_image: bool,
        bookmark_data: Vec<u8>,
        target_visual_index: Option<u32>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let trimmed_name = display_name.trim();
        if trimmed_name.is_empty() {
            return Err(CoreError::InvalidInput {
                message: "file shortcut display_name must not be empty".into(),
            });
        }
        let initial_markdown = format!("# {trimmed_name}");
        let shortcut = FileShortcut {
            id: Uuid::new_v4().to_string(),
            display_name: trimmed_name.to_string(),
            original_path: original_path.to_string(),
            is_image,
            bookmark_data,
        };
        self.create_block_internal(
            folder_id,
            &initial_markdown,
            vec![shortcut],
            target_visual_index,
        )
    }

    pub fn add_file_shortcut(
        &mut self,
        block_id: &str,
        display_name: &str,
        original_path: &str,
        is_image: bool,
        bookmark_data: Vec<u8>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let trimmed_name = display_name.trim();
        if trimmed_name.is_empty() {
            return Err(CoreError::InvalidInput {
                message: "file shortcut display_name must not be empty".into(),
            });
        }
        let meta = self.find_block_mut(block_id)?;
        meta.file_shortcuts.push(FileShortcut {
            id: Uuid::new_v4().to_string(),
            display_name: trimmed_name.to_string(),
            original_path: original_path.to_string(),
            is_image,
            bookmark_data,
        });
        meta.updated_at_ms = Utc::now().timestamp_millis();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn update_file_shortcut_bookmark(
        &mut self,
        block_id: &str,
        shortcut_id: &str,
        display_name: &str,
        original_path: &str,
        bookmark_data: Vec<u8>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let meta = self.find_block_mut(block_id)?;
        let shortcut = meta
            .file_shortcuts
            .iter_mut()
            .find(|s| s.id == shortcut_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("file shortcut '{shortcut_id}' not found on block '{block_id}'"),
            })?;
        let trimmed_name = display_name.trim();
        if !trimmed_name.is_empty() {
            shortcut.display_name = trimmed_name.to_string();
        }
        shortcut.original_path = original_path.to_string();
        shortcut.bookmark_data = bookmark_data;
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn remove_file_shortcut(
        &mut self,
        block_id: &str,
        shortcut_id: &str,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let meta = self.find_block_mut(block_id)?;
        let before_len = meta.file_shortcuts.len();
        meta.file_shortcuts.retain(|s| s.id != shortcut_id);
        if meta.file_shortcuts.len() == before_len {
            return Err(CoreError::NotFound {
                message: format!("file shortcut '{shortcut_id}' not found on block '{block_id}'"),
            });
        }
        meta.updated_at_ms = Utc::now().timestamp_millis();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    fn create_block_internal(
        &mut self,
        folder_id: Option<&str>,
        initial_markdown: &str,
        file_shortcuts: Vec<FileShortcut>,
        target_visual_index: Option<u32>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let target_folder_id = folder_id
            .map(ToOwned::to_owned)
            .unwrap_or_else(|| self.layout.active_folder_id.clone());

        let folder_dir = self.folder_dir_name(&target_folder_id)?;
        let now_ms = Utc::now().timestamp_millis();
        let id = Uuid::new_v4().to_string();
        let short_id = &id[..8];
        let title_slug = derive_slug_from_markdown(initial_markdown);
        let base_stem = if title_slug.is_empty() {
            format!("note-{short_id}")
        } else {
            format!("{title_slug}-{short_id}")
        };
        let file_name = self.unique_note_file_name(&folder_dir, &base_stem)?;

        let file_path = self.confined_note_path(&folder_dir, &file_name)?;
        write_atomic(&file_path, initial_markdown.as_bytes())?;

        let meta = PersistedBlockMeta {
            id: id.clone(),
            folder_id: target_folder_id.clone(),
            file_name,
            order_index: 0,
            pinned: false,
            tint: AccentTint::None,
            edit_mode: self.settings.default_edit_mode,
            font_override: None,
            file_shortcuts,
            created_at_ms: now_ms,
            updated_at_ms: now_ms,
        };

        let mut folder_blocks: Vec<(String, bool, u32)> = self
            .layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == target_folder_id)
            .map(|b| (b.id.clone(), b.pinned, b.order_index))
            .collect();
        folder_blocks.sort_by(|a, b| {
            b.1.cmp(&a.1)
                .then_with(|| a.2.cmp(&b.2))
                .then_with(|| a.0.cmp(&b.0))
        });

        let pinned_count = folder_blocks.iter().filter(|b| b.1).count();
        let insert_pos = match target_visual_index {
            Some(visual_idx) => (visual_idx as usize)
                .max(pinned_count)
                .min(folder_blocks.len()),
            None => pinned_count,
        };
        folder_blocks.insert(insert_pos, (id.clone(), false, 0));

        self.block_contents.insert(id, initial_markdown.to_string());
        self.layout.blocks.push(meta);

        let rank_map: HashMap<String, u32> = folder_blocks
            .into_iter()
            .enumerate()
            .map(|(idx, (bid, _, _))| (bid, idx as u32))
            .collect();
        for block in &mut self.layout.blocks {
            if let Some(&rank) = rank_map.get(&block.id) {
                block.order_index = rank;
            }
        }

        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn update_block_markdown(
        &mut self,
        block_id: &str,
        markdown: &str,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let (folder_id, file_name) = {
            let meta = self.find_block_mut(block_id)?;
            meta.updated_at_ms = Utc::now().timestamp_millis();
            (meta.folder_id.clone(), meta.file_name.clone())
        };
        let folder_dir = self.folder_dir_name(&folder_id)?;
        let file_path = self.confined_note_path(&folder_dir, &file_name)?;
        write_atomic(&file_path, markdown.as_bytes())?;
        self.block_contents
            .insert(block_id.to_string(), markdown.to_string());
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn toggle_block_checklist_line(
        &mut self,
        block_id: &str,
        line_index: u32,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let current =
            self.block_contents
                .get(block_id)
                .cloned()
                .ok_or_else(|| CoreError::NotFound {
                    message: format!("block '{block_id}' not found"),
                })?;

        if let Some(updated) = toggle_checklist_at_line(&current, line_index) {
            return self.update_block_markdown(block_id, &updated);
        }
        Ok(self.snapshot())
    }

    pub fn set_block_edit_mode(
        &mut self,
        block_id: &str,
        mode: BlockEditMode,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let meta = self.find_block_mut(block_id)?;
        meta.edit_mode = mode;
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn toggle_block_edit_mode(
        &mut self,
        block_id: &str,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let meta = self.find_block_mut(block_id)?;
        meta.edit_mode = meta.edit_mode.toggled();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn toggle_block_pin(&mut self, block_id: &str) -> Result<WorkspaceSnapshot, CoreError> {
        let folder_id = {
            let meta = self.find_block_mut(block_id)?;
            meta.pinned = !meta.pinned;
            meta.updated_at_ms = Utc::now().timestamp_millis();
            meta.folder_id.clone()
        };
        self.normalize_folder_order(&folder_id);
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn set_block_tint(
        &mut self,
        block_id: &str,
        tint: AccentTint,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let meta = self.find_block_mut(block_id)?;
        meta.tint = tint;
        meta.updated_at_ms = Utc::now().timestamp_millis();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn set_block_font_override(
        &mut self,
        block_id: &str,
        font_override: Option<BlockFontOverride>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let cleaned = font_override.filter(|ov| !ov.is_empty());
        let meta = self.find_block_mut(block_id)?;
        meta.font_override = cleaned;
        meta.updated_at_ms = Utc::now().timestamp_millis();
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn reorder_block(
        &mut self,
        block_id: &str,
        target_visual_index: u32,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let folder_id = self
            .layout
            .blocks
            .iter()
            .find(|b| b.id == block_id)
            .map(|b| b.folder_id.clone())
            .ok_or_else(|| CoreError::NotFound {
                message: format!("block '{block_id}' not found"),
            })?;

        let mut folder_blocks: Vec<PersistedBlockMeta> = self
            .layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == folder_id)
            .cloned()
            .collect();

        folder_blocks.sort_by(|a, b| {
            b.pinned
                .cmp(&a.pinned)
                .then_with(|| a.order_index.cmp(&b.order_index))
                .then_with(|| a.id.cmp(&b.id))
        });

        let from_idx = folder_blocks
            .iter()
            .position(|b| b.id == block_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("block '{block_id}' not found in folder"),
            })?;

        let previous_orders = self.folder_order_snapshot(&folder_id);

        let moved = folder_blocks.remove(from_idx);
        let pinned_count = folder_blocks.iter().filter(|b| b.pinned).count();
        let clamped_target = if moved.pinned {
            (target_visual_index as usize).min(pinned_count)
        } else {
            (target_visual_index as usize)
                .max(pinned_count)
                .min(folder_blocks.len())
        };
        folder_blocks.insert(clamped_target, moved);

        let updated_orders: HashMap<String, u32> = folder_blocks
            .into_iter()
            .enumerate()
            .map(|(idx, b)| (b.id, idx as u32))
            .collect();

        let order_changed = self.layout.blocks.iter().any(|block| {
            updated_orders
                .get(&block.id)
                .is_some_and(|&new_order| new_order != block.order_index)
        });

        for block in &mut self.layout.blocks {
            if let Some(&new_order) = updated_orders.get(&block.id) {
                block.order_index = new_order;
            }
        }

        if order_changed {
            self.push_undo(BlockUndoEntry::Reorder {
                folder_id,
                previous_orders,
            });
        }

        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn duplicate_block(&mut self, block_id: &str) -> Result<WorkspaceSnapshot, CoreError> {
        let source = self
            .layout
            .blocks
            .iter()
            .find(|b| b.id == block_id)
            .cloned()
            .ok_or_else(|| CoreError::NotFound {
                message: format!("block '{block_id}' not found"),
            })?;
        let markdown = self
            .block_contents
            .get(block_id)
            .cloned()
            .unwrap_or_default();

        let folder_dir = self.folder_dir_name(&source.folder_id)?;
        let stem = Path::new(&source.file_name)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("note");
        let new_file_name = self.unique_note_file_name(&folder_dir, stem)?;
        let new_path = self.confined_note_path(&folder_dir, &new_file_name)?;
        write_atomic(&new_path, markdown.as_bytes())?;

        let now_ms = Utc::now().timestamp_millis();
        let new_id = Uuid::new_v4().to_string();
        let insert_order = if source.pinned {
            for existing in &mut self.layout.blocks {
                if existing.folder_id == source.folder_id && !existing.pinned {
                    existing.order_index += 1;
                }
            }
            0
        } else {
            for existing in &mut self.layout.blocks {
                if existing.folder_id == source.folder_id
                    && !existing.pinned
                    && existing.order_index > source.order_index
                {
                    existing.order_index += 1;
                }
            }
            source.order_index + 1
        };

        let cloned_shortcuts: Vec<FileShortcut> = source
            .file_shortcuts
            .iter()
            .map(|s| FileShortcut {
                id: Uuid::new_v4().to_string(),
                display_name: s.display_name.clone(),
                original_path: s.original_path.clone(),
                is_image: s.is_image,
                bookmark_data: s.bookmark_data.clone(),
            })
            .collect();

        let duplicated = PersistedBlockMeta {
            id: new_id.clone(),
            folder_id: source.folder_id.clone(),
            file_name: new_file_name,
            order_index: insert_order,
            pinned: false,
            tint: source.tint,
            edit_mode: source.edit_mode,
            font_override: source.font_override.clone(),
            file_shortcuts: cloned_shortcuts,
            created_at_ms: now_ms,
            updated_at_ms: now_ms,
        };

        self.block_contents.insert(new_id, markdown);
        self.layout.blocks.push(duplicated);
        self.normalize_folder_order(&source.folder_id);
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn move_block_to_folder(
        &mut self,
        block_id: &str,
        target_folder_id: &str,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let target_dir = self.folder_dir_name(target_folder_id)?;
        let (source_folder_id, old_file_name, moving_pinned, old_updated_at_ms) = {
            let meta = self.find_block_mut(block_id)?;
            (
                meta.folder_id.clone(),
                meta.file_name.clone(),
                meta.pinned,
                meta.updated_at_ms,
            )
        };
        if source_folder_id == target_folder_id {
            return Ok(self.snapshot());
        }

        let previous_source_orders = self.folder_order_snapshot(&source_folder_id);
        let previous_target_orders = self.folder_order_snapshot(target_folder_id);

        let source_dir = self.folder_dir_name(&source_folder_id)?;
        let old_path = self.confined_note_path(&source_dir, &old_file_name)?;
        let stem = Path::new(&old_file_name)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("note");
        let new_file_name = self.unique_note_file_name(&target_dir, stem)?;
        let new_path = self.confined_note_path(&target_dir, &new_file_name)?;

        if old_path.exists() {
            fs::rename(&old_path, &new_path).map_err(|e| CoreError::Storage {
                message: format!("move note file across folders: {e}"),
            })?;
        } else {
            let content = self
                .block_contents
                .get(block_id)
                .map(String::as_str)
                .unwrap_or("");
            write_atomic(&new_path, content.as_bytes())?;
        }

        // Shift existing blocks in the destination's matching pin section so the moved note
        // lands at the very top of its section (top of unpinned section for unpinned notes).
        for existing in &mut self.layout.blocks {
            if existing.folder_id == target_folder_id && existing.pinned == moving_pinned {
                existing.order_index += 1;
            }
        }

        let meta = self.find_block_mut(block_id)?;
        meta.folder_id = target_folder_id.to_string();
        meta.file_name = new_file_name;
        meta.order_index = 0;
        meta.updated_at_ms = Utc::now().timestamp_millis();

        self.normalize_folder_order(&source_folder_id);
        self.normalize_folder_order(target_folder_id);
        self.push_undo(BlockUndoEntry::Move {
            block_id: block_id.to_string(),
            from_folder_id: source_folder_id,
            to_folder_id: target_folder_id.to_string(),
            previous_file_name: old_file_name,
            previous_updated_at_ms: old_updated_at_ms,
            previous_source_orders,
            previous_target_orders,
        });
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn delete_block(&mut self, block_id: &str) -> Result<WorkspaceSnapshot, CoreError> {
        self.delete_block_with_trash_path(block_id, None)
    }

    pub fn delete_block_with_trash_path(
        &mut self,
        block_id: &str,
        external_trashed_path: Option<String>,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        let idx = self
            .layout
            .blocks
            .iter()
            .position(|b| b.id == block_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("block '{block_id}' not found"),
            })?;

        let folder_id = self.layout.blocks[idx].folder_id.clone();
        let previous_folder_orders = self.folder_order_snapshot(&folder_id);
        let removed = self.layout.blocks.remove(idx);
        let markdown = self.block_contents.remove(block_id).unwrap_or_default();

        let mut trashed_path = external_trashed_path
            .filter(|raw| !raw.contains('\0'))
            .map(PathBuf::from)
            .filter(|p| {
                p.is_absolute() && !p.components().any(|c| matches!(c, Component::ParentDir))
            });
        if let Ok(folder_dir) = self.folder_dir_name(&removed.folder_id)
            && let Ok(file_path) = self.confined_note_path(&folder_dir, &removed.file_name)
            && file_path.exists()
        {
            trashed_path = Some(move_path_to_trash(&file_path)?);
        }

        self.normalize_folder_order(&removed.folder_id);
        self.push_undo(BlockUndoEntry::Delete {
            meta: removed,
            markdown,
            trashed_path,
            previous_folder_orders,
        });
        self.save_layout()?;
        Ok(self.snapshot())
    }

    pub fn undo_last_action(&mut self) -> Result<WorkspaceSnapshot, CoreError> {
        let Some(entry) = self.undo_stack.pop() else {
            return Ok(self.snapshot());
        };

        match entry {
            BlockUndoEntry::Delete {
                mut meta,
                markdown,
                trashed_path,
                previous_folder_orders,
            } => {
                let folder_dir = self.folder_dir_name(&meta.folder_id)?;
                let restored_file_name =
                    self.resolve_restore_file_name(&folder_dir, &meta.file_name)?;
                let restored_path = self.confined_note_path(&folder_dir, &restored_file_name)?;

                if let Some(trash_src) = trashed_path.filter(|p| p.exists()) {
                    if fs::rename(&trash_src, &restored_path).is_err() {
                        write_atomic(&restored_path, markdown.as_bytes())?;
                    }
                } else {
                    write_atomic(&restored_path, markdown.as_bytes())?;
                }

                meta.file_name = restored_file_name;
                let restored_folder_id = meta.folder_id.clone();
                self.block_contents.insert(meta.id.clone(), markdown);
                self.layout.blocks.push(meta);
                self.restore_folder_orders(&restored_folder_id, &previous_folder_orders);
                self.normalize_folder_order(&restored_folder_id);
                self.save_layout()?;
            }
            BlockUndoEntry::Move {
                block_id,
                from_folder_id,
                to_folder_id,
                previous_file_name,
                previous_updated_at_ms,
                previous_source_orders,
                previous_target_orders,
            } => {
                let source_dir = self.folder_dir_name(&from_folder_id)?;
                let current_folder_id = self.find_block_mut(&block_id)?.folder_id.clone();
                let current_file_name = self.find_block_mut(&block_id)?.file_name.clone();
                let current_dir = self.folder_dir_name(&current_folder_id)?;
                let current_path = self.confined_note_path(&current_dir, &current_file_name)?;

                let restored_file_name =
                    self.resolve_restore_file_name(&source_dir, &previous_file_name)?;
                let restored_path = self.confined_note_path(&source_dir, &restored_file_name)?;

                if current_path.exists() {
                    fs::rename(&current_path, &restored_path).map_err(|e| CoreError::Storage {
                        message: format!("undo move note file: {e}"),
                    })?;
                } else {
                    let content = self
                        .block_contents
                        .get(&block_id)
                        .map(String::as_str)
                        .unwrap_or("");
                    write_atomic(&restored_path, content.as_bytes())?;
                }

                let meta = self.find_block_mut(&block_id)?;
                meta.folder_id = from_folder_id.clone();
                meta.file_name = restored_file_name;
                meta.updated_at_ms = previous_updated_at_ms;

                self.restore_folder_orders(&from_folder_id, &previous_source_orders);
                self.restore_folder_orders(&to_folder_id, &previous_target_orders);
                self.normalize_folder_order(&from_folder_id);
                self.normalize_folder_order(&to_folder_id);
                self.save_layout()?;
            }
            BlockUndoEntry::Reorder {
                folder_id,
                previous_orders,
            } => {
                self.restore_folder_orders(&folder_id, &previous_orders);
                self.normalize_folder_order(&folder_id);
                self.save_layout()?;
            }
        }

        Ok(self.snapshot())
    }

    fn resolve_restore_file_name(
        &self,
        folder_dir: &str,
        preferred_file_name: &str,
    ) -> Result<String, CoreError> {
        let preferred_path = self.confined_note_path(folder_dir, preferred_file_name)?;
        if !preferred_path.exists() {
            return Ok(preferred_file_name.to_string());
        }
        let stem = Path::new(preferred_file_name)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("note");
        self.unique_note_file_name(folder_dir, stem)
    }

    fn push_undo(&mut self, entry: BlockUndoEntry) {
        self.undo_stack.push(entry);
        if self.undo_stack.len() > MAX_UNDO_ENTRIES {
            let overflow = self.undo_stack.len() - MAX_UNDO_ENTRIES;
            self.undo_stack.drain(0..overflow);
        }
    }

    fn folder_order_snapshot(&self, folder_id: &str) -> Vec<(String, u32)> {
        self.layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == folder_id)
            .map(|b| (b.id.clone(), b.order_index))
            .collect()
    }

    fn restore_folder_orders(&mut self, folder_id: &str, saved: &[(String, u32)]) {
        let map: HashMap<&str, u32> = saved.iter().map(|(id, idx)| (id.as_str(), *idx)).collect();
        for block in &mut self.layout.blocks {
            if block.folder_id == folder_id
                && let Some(&order) = map.get(block.id.as_str())
            {
                block.order_index = order;
            }
        }
    }

    pub fn update_settings(
        &mut self,
        mut new_settings: AppSettings,
    ) -> Result<WorkspaceSnapshot, CoreError> {
        new_settings.migrate();
        let new_vault_root = PathBuf::from(new_settings.vault_path.trim());
        if new_vault_root.as_os_str().is_empty() {
            return Err(CoreError::InvalidInput {
                message: "vault_path must not be empty".into(),
            });
        }

        let vault_changed = new_vault_root != self.vault_root;
        if vault_changed {
            ensure_dir(&new_vault_root)?;
            let is_brand_new =
                !layout_path(&new_vault_root).exists() && !vault_has_any_md(&new_vault_root);
            self.vault_root = new_vault_root;
            self.layout = load_or_default_layout(&self.vault_root)?;
            self.block_contents.clear();
            self.undo_stack.clear();
            self.reconcile_with_disk(is_brand_new)?;
        }

        self.settings = new_settings;
        save_settings(&self.config_dir, &self.settings)?;
        Ok(self.snapshot())
    }

    fn build_note_block(
        &self,
        meta: &PersistedBlockMeta,
        order_index: u32,
        fallback_rtl: bool,
    ) -> NoteBlock {
        let markdown = self
            .block_contents
            .get(&meta.id)
            .cloned()
            .unwrap_or_default();
        let plain_text = strip_markdown_to_plain_text(&markdown);
        let title = derive_block_title(&markdown);

        let dir_policy = meta
            .font_override
            .as_ref()
            .and_then(|ov| ov.writing_direction)
            .unwrap_or(self.settings.font_pairing.writing_direction);
        let effective_direction = resolve_effective_direction(dir_policy, &markdown, fallback_rtl);

        let folder_dir = self
            .layout
            .folders
            .iter()
            .find(|f| f.id == meta.folder_id)
            .map(|f| f.dir_name.as_str())
            .unwrap_or("");
        let file_path = self
            .vault_root
            .join(folder_dir)
            .join(&meta.file_name)
            .to_string_lossy()
            .into_owned();

        let formatted_date = format_timestamp_ms(
            meta.updated_at_ms,
            self.settings.calendar_kind,
            self.settings.numeral_kind,
            self.settings.ui_locale,
        );

        NoteBlock {
            id: meta.id.clone(),
            folder_id: meta.folder_id.clone(),
            title,
            markdown,
            plain_text,
            order_index,
            pinned: meta.pinned,
            tint: meta.tint,
            edit_mode: meta.edit_mode,
            font_override: meta.font_override.clone(),
            effective_direction,
            created_at_ms: meta.created_at_ms,
            updated_at_ms: meta.updated_at_ms,
            formatted_date,
            file_path,
            file_shortcuts: meta.file_shortcuts.clone(),
        }
    }

    fn reconcile_with_disk(&mut self, create_default_if_empty: bool) -> Result<(), CoreError> {
        ensure_dir(&self.vault_root)?;
        ensure_dir(&self.vault_root.join(METADATA_DIR_NAME))?;

        // 1. Prune persisted folders whose directories disappeared, and adopt new subdirectories.
        let mut disk_dirs: Vec<String> = Vec::new();
        let entries = fs::read_dir(&self.vault_root).map_err(|e| CoreError::Storage {
            message: format!("read vault root: {e}"),
        })?;
        for entry in entries.flatten() {
            let file_type = match entry.file_type() {
                Ok(ft) => ft,
                Err(_) => continue,
            };
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.starts_with('.') {
                continue;
            }
            if file_type.is_dir() {
                disk_dirs.push(name);
            }
        }
        disk_dirs.sort();

        if create_default_if_empty && self.layout.folders.is_empty() && disk_dirs.is_empty() {
            let default_name = match self.settings.ui_locale {
                UiLocale::Fa => "یادداشت‌ها",
                UiLocale::En => "Notes",
            };
            ensure_dir(&self.vault_root.join(default_name))?;
            disk_dirs.push(default_name.to_string());
        }

        let disk_dir_set: HashSet<&str> = disk_dirs.iter().map(String::as_str).collect();
        self.layout
            .folders
            .retain(|f| disk_dir_set.contains(f.dir_name.as_str()));

        let now_ms = Utc::now().timestamp_millis();
        for dir_name in &disk_dirs {
            if !self.layout.folders.iter().any(|f| &f.dir_name == dir_name) {
                let next_order = self
                    .layout
                    .folders
                    .iter()
                    .map(|f| f.order_index)
                    .max()
                    .map_or(0, |m| m + 1);
                self.layout.folders.push(PersistedFolder {
                    id: Uuid::new_v4().to_string(),
                    dir_name: dir_name.clone(),
                    display_name: dir_name.clone(),
                    order_index: next_order,
                    pinned: false,
                    modified_at_ms: now_ms,
                });
            }
        }

        if self.layout.folders.is_empty() {
            self.layout.active_folder_id.clear();
        } else if !self
            .layout
            .folders
            .iter()
            .any(|f| f.id == self.layout.active_folder_id)
            && let Some(first) = self.sorted_folders().first()
        {
            self.layout.active_folder_id = first.id.clone();
        }

        // 2. Scan `.md` files inside each folder, load contents, prune deleted blocks, adopt new files.
        let valid_folder_ids: HashSet<String> =
            self.layout.folders.iter().map(|f| f.id.clone()).collect();
        self.layout
            .blocks
            .retain(|b| valid_folder_ids.contains(&b.folder_id));

        self.block_contents.clear();
        let now_ms = Utc::now().timestamp_millis();

        let folders_snapshot = self.layout.folders.clone();
        for folder in &folders_snapshot {
            let folder_path = self.vault_root.join(&folder.dir_name);
            let mut found_files: HashSet<String> = HashSet::new();
            if let Ok(entries) = fs::read_dir(&folder_path) {
                let mut md_names: Vec<String> = entries
                    .flatten()
                    .filter_map(|e| {
                        let name = e.file_name().to_string_lossy().into_owned();
                        if !name.starts_with('.') && name.ends_with(".md") {
                            Some(name)
                        } else {
                            None
                        }
                    })
                    .collect();
                md_names.sort();

                for file_name in md_names {
                    let full_path = folder_path.join(&file_name);
                    let Ok(raw) = fs::read_to_string(&full_path) else {
                        continue;
                    };
                    found_files.insert(file_name.clone());

                    if let Some(existing) = self
                        .layout
                        .blocks
                        .iter()
                        .find(|b| b.folder_id == folder.id && b.file_name == file_name)
                    {
                        self.block_contents.insert(existing.id.clone(), raw);
                    } else {
                        let id = Uuid::new_v4().to_string();
                        let next_order = self
                            .layout
                            .blocks
                            .iter()
                            .filter(|b| b.folder_id == folder.id)
                            .map(|b| b.order_index)
                            .max()
                            .map_or(0, |m| m + 1);
                        self.layout.blocks.push(PersistedBlockMeta {
                            id: id.clone(),
                            folder_id: folder.id.clone(),
                            file_name,
                            order_index: next_order,
                            pinned: false,
                            tint: AccentTint::None,
                            edit_mode: self.settings.default_edit_mode,
                            font_override: None,
                            file_shortcuts: Vec::new(),
                            created_at_ms: now_ms,
                            updated_at_ms: now_ms,
                        });
                        self.block_contents.insert(id, raw);
                    }
                }
            }

            self.layout
                .blocks
                .retain(|b| b.folder_id != folder.id || found_files.contains(&b.file_name));
            self.normalize_folder_order(&folder.id);
        }

        self.save_layout()
    }

    fn seed_welcome_blocks(&mut self) -> Result<(), CoreError> {
        let folder_id = self.layout.active_folder_id.clone();
        let welcome_md = "# به کنارنویس خوش آمدید\n\nیادداشت‌های سریع شما همیشه در لبه صفحه مک آماده هستند. هر یادداشت یک فایل `.md` واقعی در پوشه شماست.";
        let tasks_md = "### کارهای امروز\n- [x] نصب کنارنویس\n- [ ] تغییر نما با `⌘E`\n- [ ] ساخت یادداشت با `⌘N`";
        let tips_md =
            "### میانبرها\n- `⌥⌘N` باز و بسته\n- `⌘E` نمای خوانا / مارک‌داون\n- `⌘C` کپی هوشمند";

        self.create_block(Some(&folder_id), tips_md)?;
        self.create_block(Some(&folder_id), tasks_md)?;
        self.create_block(Some(&folder_id), welcome_md)?;

        if let Some(first) = self
            .layout
            .blocks
            .iter_mut()
            .find(|b| b.order_index == 0 && b.folder_id == folder_id)
        {
            first.pinned = true;
            first.tint = AccentTint::Blue;
        }
        self.save_layout()
    }

    fn find_block_mut(&mut self, block_id: &str) -> Result<&mut PersistedBlockMeta, CoreError> {
        self.layout
            .blocks
            .iter_mut()
            .find(|b| b.id == block_id)
            .ok_or_else(|| CoreError::NotFound {
                message: format!("block '{block_id}' not found"),
            })
    }

    fn folder_dir_name(&self, folder_id: &str) -> Result<String, CoreError> {
        self.layout
            .folders
            .iter()
            .find(|f| f.id == folder_id)
            .map(|f| f.dir_name.clone())
            .ok_or_else(|| CoreError::NotFound {
                message: format!("folder '{folder_id}' not found"),
            })
    }

    fn normalize_folder_order(&mut self, folder_id: &str) {
        let mut indices: Vec<(String, bool, u32)> = self
            .layout
            .blocks
            .iter()
            .filter(|b| b.folder_id == folder_id)
            .map(|b| (b.id.clone(), b.pinned, b.order_index))
            .collect();

        indices.sort_by(|a, b| {
            b.1.cmp(&a.1)
                .then_with(|| a.2.cmp(&b.2))
                .then_with(|| a.0.cmp(&b.0))
        });

        let rank_map: HashMap<String, u32> = indices
            .into_iter()
            .enumerate()
            .map(|(idx, (id, _, _))| (id, idx as u32))
            .collect();

        for block in &mut self.layout.blocks {
            if let Some(&rank) = rank_map.get(&block.id) {
                block.order_index = rank;
            }
        }
    }

    fn unique_folder_dir_name(&self, base: &str) -> String {
        if !self.layout.folders.iter().any(|f| f.dir_name == base)
            && !self.vault_root.join(base).exists()
        {
            return base.to_string();
        }
        let mut suffix = 2u32;
        loop {
            let candidate = format!("{base}-{suffix}");
            if !self.layout.folders.iter().any(|f| f.dir_name == candidate)
                && !self.vault_root.join(&candidate).exists()
            {
                return candidate;
            }
            suffix += 1;
        }
    }

    fn unique_note_file_name(&self, folder_dir: &str, stem: &str) -> Result<String, CoreError> {
        let safe_stem = sanitize_name_for_fs(stem)?;
        let candidate = format!("{safe_stem}.md");
        let folder_path = self.confined_vault_subpath(folder_dir)?;
        if !folder_path.join(&candidate).exists() {
            return Ok(candidate);
        }
        let mut suffix = 2u32;
        loop {
            let next = format!("{safe_stem} {suffix}.md");
            if !folder_path.join(&next).exists() {
                return Ok(next);
            }
            suffix += 1;
        }
    }

    fn confined_vault_subpath(&self, single_component: &str) -> Result<PathBuf, CoreError> {
        validate_single_path_component(single_component)?;
        Ok(self.vault_root.join(single_component))
    }

    fn confined_note_path(&self, folder_dir: &str, file_name: &str) -> Result<PathBuf, CoreError> {
        validate_single_path_component(folder_dir)?;
        validate_single_path_component(file_name)?;
        Ok(self.vault_root.join(folder_dir).join(file_name))
    }

    fn save_layout(&self) -> Result<(), CoreError> {
        let mut out = self.layout.clone();
        out.schema_version = VAULT_LAYOUT_SCHEMA_VERSION;
        let json = serde_json::to_string_pretty(&out).map_err(|e| CoreError::Storage {
            message: format!("serialize vault layout: {e}"),
        })?;
        write_atomic(&layout_path(&self.vault_root), json.as_bytes())
    }
}

fn layout_path(vault_root: &Path) -> PathBuf {
    vault_root.join(METADATA_DIR_NAME).join(LAYOUT_FILE_NAME)
}

fn settings_path(config_dir: &Path) -> PathBuf {
    config_dir.join(SETTINGS_FILE_NAME)
}

pub fn default_vault_dir(fallback_base: &Path) -> PathBuf {
    if let Ok(home) = std::env::var("HOME")
        && !home.trim().is_empty()
    {
        return PathBuf::from(home).join("Documents").join("KenarNevis");
    }
    fallback_base.join("Vault")
}

fn load_or_init_settings(
    config_dir: &Path,
    vault_override: Option<&Path>,
) -> Result<AppSettings, CoreError> {
    let path = settings_path(config_dir);
    if path.exists() {
        let raw = fs::read_to_string(&path).map_err(|e| CoreError::Storage {
            message: format!("read settings.json: {e}"),
        })?;
        let mut parsed: AppSettings =
            serde_json::from_str(&raw).map_err(|e| CoreError::Storage {
                message: format!("parse settings.json: {e}"),
            })?;
        parsed.migrate();
        return Ok(parsed);
    }

    let default_vault = vault_override
        .map(Path::to_path_buf)
        .unwrap_or_else(|| default_vault_dir(config_dir));
    let mut initial = AppSettings::with_vault_path(default_vault.to_string_lossy().into_owned());
    initial.schema_version = APP_SETTINGS_SCHEMA_VERSION;
    save_settings(config_dir, &initial)?;
    Ok(initial)
}

fn save_settings(config_dir: &Path, settings: &AppSettings) -> Result<(), CoreError> {
    let mut out = settings.clone();
    out.schema_version = APP_SETTINGS_SCHEMA_VERSION;
    let json = serde_json::to_string_pretty(&out).map_err(|e| CoreError::Storage {
        message: format!("serialize settings.json: {e}"),
    })?;
    write_atomic(&settings_path(config_dir), json.as_bytes())
}

fn load_or_default_layout(vault_root: &Path) -> Result<VaultLayout, CoreError> {
    let path = layout_path(vault_root);
    if !path.exists() {
        return Ok(VaultLayout::default());
    }
    let raw = fs::read_to_string(&path).map_err(|e| CoreError::Storage {
        message: format!("read layout.json: {e}"),
    })?;
    serde_json::from_str(&raw).map_err(|e| CoreError::Storage {
        message: format!("parse layout.json: {e}"),
    })
}

fn vault_has_any_md(vault_root: &Path) -> bool {
    let Ok(entries) = fs::read_dir(vault_root) else {
        return false;
    };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let path = entry.path();
        if path.is_dir()
            && let Ok(sub) = fs::read_dir(&path)
            && sub
                .flatten()
                .any(|f| f.file_name().to_string_lossy().ends_with(".md"))
        {
            return true;
        }
    }
    false
}

pub fn ensure_dir(dir: &Path) -> Result<(), CoreError> {
    fs::create_dir_all(dir).map_err(|e| CoreError::Storage {
        message: format!("create directory {}: {e}", dir.display()),
    })
}

pub fn write_atomic(path: &Path, contents: &[u8]) -> Result<(), CoreError> {
    if let Some(parent) = path.parent() {
        ensure_dir(parent)?;
    }
    let file_name = path.file_name().and_then(|n| n.to_str()).unwrap_or("file");
    let temp_path = path.with_file_name(format!(".{file_name}.tmp.{}", Uuid::new_v4()));

    if let Err(e) = fs::write(&temp_path, contents) {
        let _ = fs::remove_file(&temp_path);
        return Err(CoreError::Storage {
            message: format!("write temporary file: {e}"),
        });
    }
    if let Err(e) = fs::rename(&temp_path, path) {
        let _ = fs::remove_file(&temp_path);
        return Err(CoreError::Storage {
            message: format!("atomic rename to {}: {e}", path.display()),
        });
    }
    Ok(())
}

fn validate_folder_name_for_fs(input: &str) -> Result<String, CoreError> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput {
            message: "folder name must not be empty".into(),
        });
    }
    if trimmed == "."
        || trimmed == ".."
        || trimmed.contains("..")
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains('\0')
        || trimmed.starts_with('.')
    {
        return Err(CoreError::InvalidInput {
            message: "folder name cannot contain '/', '\\', '..', or start with '.'".into(),
        });
    }
    sanitize_name_for_fs(trimmed)
}

fn move_dir_to_trash(dir_path: &Path) -> Result<(), CoreError> {
    let _ = move_path_to_trash(dir_path)?;
    Ok(())
}

fn move_path_to_trash(path: &Path) -> Result<PathBuf, CoreError> {
    let home = std::env::var("HOME").map_err(|_| CoreError::Storage {
        message: "HOME is unset; cannot locate macOS Trash".into(),
    })?;
    let trash_dir = PathBuf::from(home).join(".Trash");
    ensure_dir(&trash_dir)?;

    let file_name = path.file_name().and_then(|n| n.to_str()).unwrap_or("item");
    let mut target = trash_dir.join(file_name);
    let mut suffix = 2u32;
    while target.exists() {
        let candidate = match (
            path.is_file(),
            path.file_stem().and_then(|s| s.to_str()),
            path.extension().and_then(|e| e.to_str()),
        ) {
            (true, Some(stem), Some(ext)) => format!("{stem} {suffix}.{ext}"),
            _ => format!("{file_name} {suffix}"),
        };
        target = trash_dir.join(candidate);
        suffix += 1;
    }

    fs::rename(path, &target).map_err(|e| CoreError::Storage {
        message: format!("move item to macOS Trash: {e}"),
    })?;
    Ok(target)
}

fn sanitize_name_for_fs(input: &str) -> Result<String, CoreError> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return Err(CoreError::InvalidInput {
            message: "name must not be empty".into(),
        });
    }
    if trimmed == "." || trimmed == ".." || trimmed.contains("..") {
        return Err(CoreError::InvalidInput {
            message: "path traversal tokens are not allowed".into(),
        });
    }

    let cleaned: String = trimmed
        .chars()
        .map(|c| match c {
            '/' | '\\' | ':' | '\0' | '<' | '>' | '"' | '|' | '?' | '*' => '-',
            c if c.is_control() => ' ',
            other => other,
        })
        .collect::<String>()
        .trim()
        .trim_start_matches('.')
        .trim()
        .to_string();

    if cleaned.is_empty() {
        return Err(CoreError::InvalidInput {
            message: "name contains no valid filesystem characters".into(),
        });
    }
    validate_single_path_component(&cleaned)?;
    Ok(cleaned)
}

fn validate_single_path_component(component: &str) -> Result<(), CoreError> {
    if component.is_empty() || component.starts_with('.') {
        return Err(CoreError::InvalidInput {
            message: format!("invalid path component '{component}'"),
        });
    }
    let mut components = Path::new(component).components();
    match (components.next(), components.next()) {
        (Some(Component::Normal(_)), None) => Ok(()),
        _ => Err(CoreError::InvalidInput {
            message: format!("confined Vault path rejected '{component}'"),
        }),
    }
}

fn derive_slug_from_markdown(markdown: &str) -> String {
    let title = derive_block_title(markdown);
    let filtered: String = title
        .chars()
        .filter(|c| c.is_alphanumeric() || *c == ' ' || *c == '-' || *c == '\u{200C}')
        .take(28)
        .collect();
    filtered
        .split_whitespace()
        .collect::<Vec<_>>()
        .join("-")
        .trim_matches('-')
        .to_string()
}
