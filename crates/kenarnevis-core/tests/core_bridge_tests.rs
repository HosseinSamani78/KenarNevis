use kenarnevis_core::{
    AccentTint, BlockEditMode, BlockFontOverride, CalendarKind, EdgeSide, FolderSortOrder,
    KenarNevisEngine, NumeralKind, UiLocale, WritingDirection, detect_writing_direction,
    format_numerals, markdown_to_plain_text,
};
use std::fs;
use tempfile::tempdir;

#[test]
fn test_vault_folder_and_single_column_stack_roundtrip_across_reopen() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("config");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open empty vault");

    let snap0 = engine.snapshot();
    assert_eq!(snap0.folders.len(), 1, "default folder created");
    assert_eq!(snap0.blocks.len(), 0, "unseeded vault starts empty");

    let snap1 = engine
        .create_block(None, "# یادداشت اول\n- [ ] خرید کتاب".into())
        .expect("create first block");
    let first_id = snap1.blocks[0].id.clone();

    let snap2 = engine
        .create_block(
            None,
            "**Second note** with [link](https://example.com)".into(),
        )
        .expect("create second block");
    let second_id = snap2.blocks[0].id.clone();

    assert_eq!(snap2.blocks.len(), 2);
    assert_eq!(
        snap2.blocks[0].order_index, 0,
        "newest unpinned block lands at order_index 0"
    );
    assert_eq!(
        snap2.blocks[1].order_index, 1,
        "previous unpinned block shifts to order_index 1"
    );

    // Toggle checklist, pin first_id, and tint it with Green.
    engine
        .toggle_block_checklist_line(first_id.clone(), 1)
        .expect("toggle checklist line");
    engine
        .toggle_block_pin(first_id.clone())
        .expect("pin first block");
    let snap3 = engine
        .set_block_tint(first_id.clone(), AccentTint::Green)
        .expect("set block tint");

    assert_eq!(
        snap3.blocks[0].id, first_id,
        "pinned block floats above unpinned block"
    );
    assert_eq!(
        snap3.blocks[0].order_index, 0,
        "pinned block must take order_index 0"
    );
    assert_eq!(
        snap3.blocks[0].tint,
        AccentTint::Green,
        "pinned block must retain Green tint"
    );
    assert_eq!(
        snap3.blocks[1].id, second_id,
        "unpinned block must follow pinned block"
    );
    assert_eq!(
        snap3.blocks[1].order_index, 1,
        "unpinned block must shift to order_index 1"
    );
    assert!(
        snap3.blocks[0].markdown.contains("- [x] خرید کتاب"),
        "toggled checklist line must persist as checked"
    );

    // Unpinned block cannot be reordered above pinned block.
    let snap_clamped = engine
        .reorder_block(second_id.clone(), 0)
        .expect("reorder unpinned block toward pinned boundary");
    assert_eq!(
        snap_clamped.blocks[0].id, first_id,
        "unpinned block must remain below pinned block"
    );
    assert_eq!(
        snap_clamped.blocks[1].id, second_id,
        "unpinned block must remain at index 1 after clamped reorder"
    );

    // Create a second Persian folder and move second_id into it.
    let snap_folder = engine
        .create_folder("پروژه‌ها".into())
        .expect("create Persian folder");
    let projects_folder_id = snap_folder.active_folder_id.clone();

    let snap_moved = engine
        .move_block_to_folder(second_id.clone(), projects_folder_id.clone())
        .expect("move second block to projects folder");
    assert_eq!(snap_moved.blocks.len(), 1);
    assert_eq!(snap_moved.blocks[0].id, second_id);

    // Reopen engine from disk and confirm full state restoration.
    drop(engine);
    let reopened = KenarNevisEngine::open(config_dir.to_string_lossy().into_owned(), None, false)
        .expect("reopen persisted vault");

    let restored = reopened.snapshot();
    assert_eq!(restored.folders.len(), 2);
    assert_eq!(restored.active_folder_id, projects_folder_id);
    assert_eq!(restored.blocks.len(), 1);
    assert_eq!(
        restored.blocks[0].plain_text, "Second note with link",
        "plain_text strips Markdown markers for Rendered copy"
    );
}

#[test]
fn test_external_finder_markdown_files_adopted_and_path_traversal_rejected() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("config");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    assert!(
        engine.create_folder("../escape".into()).is_err(),
        "path traversal in folder name must fail"
    );

    // Drop an external folder + .md file directly on disk (simulating Finder / Obsidian).
    let external_folder = vault_dir.join("ExternalNotes");
    fs::create_dir_all(&external_folder).expect("mkdir external folder");
    fs::write(
        external_folder.join("hello.md"),
        "# سلام از فایندر\nمتن خارجی",
    )
    .expect("write external md");

    let reloaded = engine.reload_from_disk().expect("reload external files");
    let ext = reloaded
        .folders
        .iter()
        .find(|f| f.name == "ExternalNotes")
        .expect("ExternalNotes folder discovered");
    assert_eq!(ext.block_count, 1);

    let switched = engine
        .set_active_folder(ext.id.clone())
        .expect("switch to ExternalNotes");
    assert_eq!(switched.blocks.len(), 1);
    assert_eq!(switched.blocks[0].title, "سلام از فایندر");
    assert_eq!(
        switched.blocks[0].effective_direction,
        WritingDirection::RightToLeft
    );
}

#[test]
fn test_edit_mode_font_override_settings_and_exported_helpers() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        true,
    )
    .expect("open seeded vault");

    let seeded = engine.snapshot();
    assert_eq!(
        seeded.blocks.len(),
        3,
        "brand-new seeded vault creates 3 welcome blocks"
    );
    let target_id = seeded.blocks[0].id.clone();
    assert_eq!(seeded.blocks[0].edit_mode, BlockEditMode::Rendered);

    let toggled = engine
        .toggle_block_edit_mode(target_id.clone())
        .expect("toggle edit mode");
    assert_eq!(toggled.blocks[0].edit_mode, BlockEditMode::MarkdownFormat);

    let with_font = engine
        .set_block_font_override(
            target_id.clone(),
            Some(BlockFontOverride {
                persian_family: Some("Dana".into()),
                latin_family: None,
                font_size: Some(16.0),
                writing_direction: Some(WritingDirection::LeftToRight),
            }),
        )
        .expect("set block font override");
    assert_eq!(
        with_font.blocks[0].effective_direction,
        WritingDirection::LeftToRight
    );

    let mut settings = with_font.settings.clone();
    settings.edge_side = EdgeSide::Left;
    settings.ui_locale = UiLocale::En;
    settings.calendar_kind = CalendarKind::Gregorian;
    settings.numeral_kind = NumeralKind::Latin;
    let en_snap = engine.update_settings(settings).expect("update settings");
    assert_eq!(en_snap.strings.app_name, "KenarNevis");
    assert_eq!(en_snap.settings.edge_side, EdgeSide::Left);

    assert_eq!(
        markdown_to_plain_text("## عنوان\n**پررنگ** و `کد`".into()),
        "عنوان\n\nپررنگ و کد"
    );
    assert_eq!(
        detect_writing_direction("فارسی اول".into()),
        WritingDirection::RightToLeft
    );
    assert_eq!(format_numerals("2026".into(), NumeralKind::Persian), "۲۰۲۶");
}

#[test]
fn test_default_global_hotkey_is_opt_cmd_n_and_menu_strings_are_localized() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let fa_snap = engine.snapshot();
    assert_eq!(
        fa_snap.settings.global_hotkey, "opt+cmd+n",
        "default global shortcut must be ⌥⌘N (opt+cmd+n)"
    );
    assert!(
        !fa_snap.strings.menu_show_sidebar.is_empty(),
        "Persian Show menu string must be non-empty"
    );
    assert!(
        !fa_snap.strings.menu_hide_sidebar.is_empty(),
        "Persian Hide menu string must be non-empty"
    );
    assert!(
        !fa_snap.strings.menu_pin_sidebar.is_empty(),
        "Persian Pin menu string must be non-empty"
    );
    assert!(
        !fa_snap.strings.search_button_label.is_empty(),
        "Persian Search accessibility label must be non-empty"
    );

    let mut en_settings = fa_snap.settings;
    en_settings.ui_locale = UiLocale::En;
    let en_snap = engine
        .update_settings(en_settings)
        .expect("switch to English locale");
    assert_eq!(
        en_snap.strings.menu_show_sidebar, "Show KenarNevis",
        "English Show menu label must match"
    );
    assert_eq!(
        en_snap.strings.menu_hide_sidebar, "Hide KenarNevis",
        "English Hide menu label must match"
    );
    assert_eq!(
        en_snap.strings.menu_pin_sidebar, "Pin KenarNevis",
        "English Pin menu label must match"
    );
    assert_eq!(
        en_snap.strings.search_button_label, "Search",
        "English Search accessibility label must match"
    );
}

#[test]
fn test_folder_names_strictly_reject_slashes_and_path_traversal() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let initial_id = engine.snapshot().folders[0].id.clone();

    for bad_name in [
        "",
        "   ",
        ".",
        "..",
        "../outside",
        "nested/folder",
        "nested\\folder",
        "a/../b",
        ".hidden",
    ] {
        assert!(
            engine.create_folder(bad_name.into()).is_err(),
            "create_folder must strictly reject invalid name '{bad_name}'"
        );
        assert!(
            engine
                .rename_folder(initial_id.clone(), bad_name.into())
                .is_err(),
            "rename_folder must strictly reject invalid name '{bad_name}'"
        );
    }

    let ok_snap = engine
        .rename_folder(initial_id.clone(), "Projects 2026".into())
        .expect("valid rename should succeed");
    assert_eq!(ok_snap.folders[0].name, "Projects 2026");
}

#[test]
fn test_folder_pin_sort_reorder_and_persist_across_reopen() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("cfg");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let default_id = engine.snapshot().folders[0].id.clone();
    engine
        .rename_folder(default_id.clone(), "Gamma".into())
        .expect("rename default to Gamma");
    let snap_alpha = engine.create_folder("Alpha".into()).expect("create Alpha");
    let alpha_id = snap_alpha.active_folder_id.clone();
    let snap_beta = engine.create_folder("Beta".into()).expect("create Beta");
    let beta_id = snap_beta.active_folder_id.clone();

    // Initial manual order: Gamma, Alpha, Beta.
    let names_manual: Vec<String> = snap_beta.folders.iter().map(|f| f.name.clone()).collect();
    assert_eq!(names_manual, vec!["Gamma", "Alpha", "Beta"]);
    assert_eq!(snap_beta.folder_sort_order, FolderSortOrder::Manual);

    // Pin Beta -> floats to index 0 ahead of unpinned folders.
    let snap_pinned = engine.toggle_folder_pin(beta_id.clone()).expect("pin Beta");
    assert!(
        snap_pinned.folders[0].pinned && snap_pinned.folders[0].id == beta_id,
        "pinned folder must float to top"
    );

    // Sort by Name -> pinned Beta stays first, unpinned sorted alphabetically: Alpha, Gamma.
    let snap_by_name = engine
        .set_folder_sort_order(FolderSortOrder::Name)
        .expect("sort by name");
    let names_sorted: Vec<String> = snap_by_name
        .folders
        .iter()
        .map(|f| f.name.clone())
        .collect();
    assert_eq!(names_sorted, vec!["Beta", "Alpha", "Gamma"]);
    assert_eq!(snap_by_name.folder_sort_order, FolderSortOrder::Name);

    // Drag unpinned Gamma above Alpha (target index 0 should clamp to index 1 below pinned Beta).
    let snap_reordered = engine
        .reorder_folder(default_id.clone(), 0)
        .expect("reorder Gamma to top of unpinned section");
    let names_reordered: Vec<String> = snap_reordered
        .folders
        .iter()
        .map(|f| f.name.clone())
        .collect();
    assert_eq!(
        names_reordered,
        vec!["Beta", "Gamma", "Alpha"],
        "unpinned folder cannot move above pinned folder, and reorder switches to Manual"
    );
    assert_eq!(snap_reordered.folder_sort_order, FolderSortOrder::Manual);

    // Modify Alpha by adding a note, then sort by Modified -> Beta (pinned), Alpha (newest), Gamma.
    std::thread::sleep(std::time::Duration::from_millis(5));
    engine
        .create_block(Some(alpha_id.clone()), "Fresh note".into())
        .expect("create block in Alpha");
    let snap_by_mod = engine
        .set_folder_sort_order(FolderSortOrder::Modified)
        .expect("sort by modified");
    assert_eq!(snap_by_mod.folders[0].id, beta_id, "pinned stays first");
    assert_eq!(
        snap_by_mod.folders[1].id, alpha_id,
        "most recently modified unpinned folder comes before older unpinned folder"
    );

    // Switch back to Manual and reopen from disk to verify persistence of pin + order.
    engine
        .set_folder_sort_order(FolderSortOrder::Manual)
        .expect("restore manual sort");
    drop(engine);

    let reopened = KenarNevisEngine::open(config_dir.to_string_lossy().into_owned(), None, false)
        .expect("reopen vault");
    let restored = reopened.snapshot();
    let restored_names: Vec<String> = restored.folders.iter().map(|f| f.name.clone()).collect();
    assert_eq!(restored_names, vec!["Beta", "Gamma", "Alpha"]);
    assert!(
        restored.folders[0].pinned,
        "pinned state must persist across relaunch"
    );
    assert!(!restored.folders[1].pinned);
    assert!(
        std::path::Path::new(&restored.folders[0].folder_path).exists(),
        "folder_path must point to the real Vault directory"
    );
}

#[test]
fn test_delete_last_folder_allows_empty_vault_and_persists_zero_folders() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("cfg");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let only_folder = engine.snapshot().folders[0].clone();
    let folder_dir = std::path::PathBuf::from(&only_folder.folder_path);
    assert!(folder_dir.exists());

    // Simulate Swift moving the folder to macOS Trash before notifying Rust, or Rust deleting it.
    let fake_trash = dir.path().join("trash");
    fs::create_dir_all(&fake_trash).expect("create fake trash");
    fs::rename(&folder_dir, fake_trash.join("trashed-folder")).expect("move to fake trash");

    let after_delete = engine
        .delete_folder(only_folder.id.clone())
        .expect("deleting the last folder must succeed");
    assert!(
        after_delete.folders.is_empty(),
        "vault must support zero folders"
    );
    assert!(
        after_delete.active_folder_id.is_empty(),
        "active_folder_id must clear when zero folders remain"
    );
    assert_eq!(
        after_delete.strings.empty_folders_title,
        "هنوز پوشه‌ای وجود ندارد"
    );

    // Reopen from disk and confirm zero folders stay zero (no forced default folder recreation).
    drop(engine);
    let reopened = KenarNevisEngine::open(config_dir.to_string_lossy().into_owned(), None, false)
        .expect("reopen zero-folder vault");
    let restored = reopened.snapshot();
    assert!(
        restored.folders.is_empty(),
        "zero-folder vault must remain empty across relaunch"
    );
}

#[test]
fn test_settings_schema_v2_defaults_per_display_widths_offset_hover_and_v1_migration() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("cfg");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open fresh vault");

    let initial = engine.snapshot();
    assert_eq!(
        initial.settings.schema_version, 3,
        "fresh settings must use schema version 3"
    );
    assert_eq!(
        initial.settings.font_pairing.persian_family, "Dastkhat",
        "fresh settings must default Persian font to Dastkhat"
    );
    assert_eq!(
        initial.settings.font_pairing.latin_family, "Dastkhat",
        "fresh settings must default Latin font to Dastkhat"
    );
    assert!(
        (initial.settings.sidebar_width - 300.0).abs() < 0.01,
        "first launch sidebar_width must default to 300pt"
    );
    assert!(
        initial.settings.sidebar_widths_by_display.is_empty(),
        "fresh settings must have empty per-display width map"
    );
    assert!(
        (initial.settings.open_bar_vertical_offset - 0.5).abs() < 0.001,
        "open_bar_vertical_offset must default to 0.5 (vertically centered)"
    );
    assert!(
        initial.settings.edge_hover_reveal,
        "edge_hover_reveal must default to true per D3"
    );
    assert!(
        !initial.strings.settings_edge_hover_reveal_label.is_empty(),
        "localized edge-hover reveal label must be non-empty"
    );
    assert!(
        !initial.strings.open_bar_accessibility_label.is_empty(),
        "localized OpenBar accessibility label must be non-empty"
    );

    // Persist per-display widths, vertical offset, and edge_hover_reveal toggle + verify clamping.
    let mut updated = initial.settings.clone();
    updated.sidebar_width = 180.0; // below 220pt minimum -> clamps to 220.0
    updated
        .sidebar_widths_by_display
        .insert("display-1".into(), 260.0);
    updated
        .sidebar_widths_by_display
        .insert("display-2".into(), 120.0); // below 220pt minimum -> clamps to 220.0
    updated.open_bar_vertical_offset = 0.28;
    updated.edge_hover_reveal = false;

    let after_update = engine
        .update_settings(updated)
        .expect("update settings with v2 fields");
    assert!(
        (after_update.settings.sidebar_width - 220.0).abs() < 0.01,
        "sidebar_width below 220pt must clamp to 220pt"
    );
    assert!(
        (after_update
            .settings
            .sidebar_widths_by_display
            .get("display-1")
            .copied()
            .unwrap_or_default()
            - 260.0)
            .abs()
            < 0.01,
        "display-1 width must preserve valid 260pt value"
    );
    assert!(
        (after_update
            .settings
            .sidebar_widths_by_display
            .get("display-2")
            .copied()
            .unwrap_or_default()
            - 220.0)
            .abs()
            < 0.01,
        "display-2 width below 220pt must clamp to 220pt"
    );
    assert!(
        (after_update.settings.open_bar_vertical_offset - 0.28).abs() < 0.001,
        "open_bar_vertical_offset must update to 0.28"
    );
    assert!(
        !after_update.settings.edge_hover_reveal,
        "edge_hover_reveal must reflect disabled toggle"
    );

    // Clamp out-of-range vertical offsets to 0.0..=1.0.
    let mut clamped_high = after_update.settings.clone();
    clamped_high.open_bar_vertical_offset = 1.75;
    let high_snap = engine
        .update_settings(clamped_high)
        .expect("clamp high offset");
    assert!(
        (high_snap.settings.open_bar_vertical_offset - 1.0).abs() < 0.001,
        "open_bar_vertical_offset above 1.0 must clamp to 1.0"
    );

    let mut restored_offset = high_snap.settings.clone();
    restored_offset.open_bar_vertical_offset = 0.28;
    engine
        .update_settings(restored_offset)
        .expect("restore offset before relaunch");
    drop(engine);

    // Reopen from disk and confirm per-display widths, offset, and hover reveal persisted.
    let reopened = KenarNevisEngine::open(config_dir.to_string_lossy().into_owned(), None, false)
        .expect("reopen vault for v2 settings persistence");
    let persisted = reopened.snapshot().settings;
    assert_eq!(
        persisted.schema_version, 3,
        "persisted settings must retain schema version 3"
    );
    assert_eq!(
        persisted.sidebar_widths_by_display.get("display-1"),
        Some(&260.0),
        "display-1 width must persist across relaunch"
    );
    assert_eq!(
        persisted.sidebar_widths_by_display.get("display-2"),
        Some(&220.0),
        "display-2 clamped width must persist across relaunch"
    );
    assert!(
        (persisted.open_bar_vertical_offset - 0.28).abs() < 0.001,
        "open_bar_vertical_offset must persist across relaunch"
    );
    assert!(
        !persisted.edge_hover_reveal,
        "edge_hover_reveal toggle must persist across relaunch"
    );

    // Verify legacy v1 settings.json (missing v2 fields) migrates cleanly to v2 defaults.
    let legacy_dir = tempdir().expect("create temp root for v1 migration");
    let legacy_cfg = legacy_dir.path().join("cfg");
    let legacy_vault = legacy_dir.path().join("vault");
    fs::create_dir_all(&legacy_cfg).expect("create legacy cfg");
    fs::create_dir_all(&legacy_vault).expect("create legacy vault");
    let legacy_json = format!(
        r#"{{
            "schema_version": 1,
            "vault_path": "{}",
            "edge_side": "right",
            "keep_sidebar_open": false,
            "show_open_bar": true,
            "sidebar_width": 392.0,
            "global_hotkey": "opt+cmd+n",
            "default_edit_mode": "rendered",
            "ui_locale": "fa",
            "calendar_kind": "jalali",
            "numeral_kind": "persian",
            "font_pairing": {{
                "persian_family": "Vazirmatn",
                "latin_family": "SF Pro Text",
                "font_size": 13.5,
                "line_spacing": 5.0,
                "writing_direction": "auto"
            }}
        }}"#,
        legacy_vault.to_string_lossy()
    );
    fs::write(legacy_cfg.join("settings.json"), legacy_json).expect("write v1 settings.json");

    let migrated_engine =
        KenarNevisEngine::open(legacy_cfg.to_string_lossy().into_owned(), None, false)
            .expect("open engine with legacy v1 settings.json");
    let migrated = migrated_engine.snapshot().settings;
    assert_eq!(migrated.schema_version, 3, "v1 settings must migrate to v3");
    assert_eq!(
        migrated.font_pairing.persian_family, "Dastkhat",
        "migrated v1 default Vazirmatn+SF Pro pairing must upgrade to Dastkhat"
    );
    assert_eq!(
        migrated.font_pairing.latin_family, "Dastkhat",
        "migrated v1 default Vazirmatn+SF Pro pairing must upgrade Latin family to Dastkhat"
    );
    assert!(
        migrated.edge_hover_reveal,
        "migrated v1 settings must default edge_hover_reveal to true"
    );
    assert!(
        (migrated.open_bar_vertical_offset - 0.5).abs() < 0.001,
        "migrated v1 settings must default open_bar_vertical_offset to 0.5"
    );
    assert!(
        migrated.sidebar_widths_by_display.is_empty(),
        "migrated v1 settings must start with an empty per-display width map"
    );
}

#[test]
fn test_eight_tint_palette_legacy_layout_migration_and_default_typography() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("cfg");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open fresh vault");

    let initial = engine.snapshot();
    assert!(
        (initial.settings.font_pairing.font_size - 14.5).abs() < 0.01,
        "default note body font size must be 14.5pt"
    );

    let all_tints = [
        AccentTint::None,
        AccentTint::Blue,
        AccentTint::Pink,
        AccentTint::Green,
        AccentTint::Yellow,
        AccentTint::Purple,
        AccentTint::Orange,
        AccentTint::Gray,
    ];
    let created = engine
        .create_block(None, "# Tint test\nBody line".into())
        .expect("create block");
    let block_id = created.blocks[0].id.clone();
    assert_eq!(
        created.blocks[0].tint,
        AccentTint::None,
        "new blocks default to AccentTint::None"
    );

    for tint in all_tints {
        let updated = engine
            .set_block_tint(block_id.clone(), tint)
            .expect("set block tint");
        assert_eq!(
            updated.blocks[0].tint, tint,
            "tint {tint:?} must round-trip through CoreBridge"
        );
    }

    // Verify legacy layout.json containing BlockSize and legacy tint names loads cleanly.
    let legacy_dir = tempdir().expect("create legacy temp root");
    let legacy_cfg = legacy_dir.path().join("cfg");
    let legacy_vault = legacy_dir.path().join("vault");
    let folder_path = legacy_vault.join("Notes");
    let meta_path = legacy_vault.join(".kenarnevis");
    fs::create_dir_all(&folder_path).expect("mkdir Notes");
    fs::create_dir_all(&meta_path).expect("mkdir .kenarnevis");
    fs::write(folder_path.join("a.md"), "# Note A").expect("write a.md");
    fs::write(folder_path.join("b.md"), "# Note B").expect("write b.md");

    let legacy_layout = r#"{
        "schema_version": 1,
        "active_folder_id": "f1",
        "folders": [
            { "id": "f1", "dir_name": "Notes", "display_name": "Notes", "order_index": 0 }
        ],
        "blocks": [
            {
                "id": "b1",
                "folder_id": "f1",
                "file_name": "a.md",
                "size": "compact_square",
                "order_index": 0,
                "pinned": true,
                "tint": "sky",
                "edit_mode": "rendered",
                "created_at_ms": 1000,
                "updated_at_ms": 1000
            },
            {
                "id": "b2",
                "folder_id": "f1",
                "file_name": "b.md",
                "size": "wide_tall",
                "order_index": 1,
                "pinned": false,
                "tint": "neutral",
                "edit_mode": "rendered",
                "created_at_ms": 1000,
                "updated_at_ms": 1000
            }
        ]
    }"#;
    fs::write(meta_path.join("layout.json"), legacy_layout).expect("write legacy layout.json");

    let migrated = KenarNevisEngine::open(
        legacy_cfg.to_string_lossy().into_owned(),
        Some(legacy_vault.to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault with legacy layout.json");
    let snap = migrated.snapshot();
    assert_eq!(snap.blocks.len(), 2);
    assert_eq!(
        snap.blocks[0].tint,
        AccentTint::Blue,
        "legacy 'sky' tint must migrate to Blue"
    );
    assert_eq!(
        snap.blocks[1].tint,
        AccentTint::None,
        "legacy 'neutral' tint must migrate to None"
    );
}

#[test]
fn test_move_block_collision_suffix_placement_and_undo() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("cfg");
    let vault_dir = dir.path().join("vault");

    let source_dir = vault_dir.join("Source");
    let dest_dir = vault_dir.join("Dest");
    fs::create_dir_all(&source_dir).expect("mkdir Source");
    fs::create_dir_all(&dest_dir).expect("mkdir Dest");
    fs::write(source_dir.join("shared.md"), "# Source Shared\nBody").expect("write source shared");
    fs::write(dest_dir.join("pinned.md"), "# Pinned Note").expect("write dest pinned");
    fs::write(dest_dir.join("shared.md"), "# Dest Shared").expect("write dest shared");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let snap = engine.snapshot();
    let source_folder = snap
        .folders
        .iter()
        .find(|f| f.name == "Source")
        .expect("Source folder")
        .id
        .clone();
    let dest_folder = snap
        .folders
        .iter()
        .find(|f| f.name == "Dest")
        .expect("Dest folder")
        .id
        .clone();

    // Pin pinned.md in Dest.
    let dest_snap = engine
        .set_active_folder(dest_folder.clone())
        .expect("activate Dest");
    let pinned_id = dest_snap
        .blocks
        .iter()
        .find(|b| b.title == "Pinned Note")
        .expect("pinned note")
        .id
        .clone();
    let existing_dest_id = dest_snap
        .blocks
        .iter()
        .find(|b| b.title == "Dest Shared")
        .expect("dest shared note")
        .id
        .clone();
    engine
        .toggle_block_pin(pinned_id.clone())
        .expect("pin dest note");

    // Style source shared.md with Pink tint and font override.
    let source_snap = engine
        .set_active_folder(source_folder.clone())
        .expect("activate Source");
    let moving_id = source_snap.blocks[0].id.clone();
    engine
        .set_block_tint(moving_id.clone(), AccentTint::Pink)
        .expect("set Pink tint");
    engine
        .set_block_font_override(
            moving_id.clone(),
            Some(BlockFontOverride {
                persian_family: Some("Vazirmatn".into()),
                latin_family: None,
                font_size: Some(16.0),
                writing_direction: Some(WritingDirection::LeftToRight),
            }),
        )
        .expect("set font override");

    // Move source shared.md -> Dest.
    let after_move = engine
        .move_block_to_folder(moving_id.clone(), dest_folder.clone())
        .expect("move block to Dest");
    assert!(after_move.can_undo, "move must be undoable");
    assert_eq!(
        after_move
            .folders
            .iter()
            .find(|f| f.id == source_folder)
            .expect("Source")
            .block_count,
        0,
        "Source folder count must decrement to 0"
    );
    assert_eq!(
        after_move
            .folders
            .iter()
            .find(|f| f.id == dest_folder)
            .expect("Dest")
            .block_count,
        3,
        "Dest folder count must increment to 3"
    );
    assert!(
        !source_dir.join("shared.md").exists(),
        "original file must be removed from Source directory"
    );
    assert!(
        dest_dir.join("shared 2.md").exists(),
        "filename collision in Dest must resolve with ' 2' suffix"
    );

    // Check Dest ordering: pinned first, moved note at top of unpinned section, then existing unpinned.
    let dest_after = engine
        .set_active_folder(dest_folder.clone())
        .expect("activate Dest after move");
    assert_eq!(
        dest_after
            .blocks
            .iter()
            .map(|b| b.id.as_str())
            .collect::<Vec<_>>(),
        vec![
            pinned_id.as_str(),
            moving_id.as_str(),
            existing_dest_id.as_str()
        ],
        "moved note must land at the top of Dest's unpinned section"
    );
    let moved_block = &dest_after.blocks[1];
    assert_eq!(moved_block.tint, AccentTint::Pink, "tint must be preserved");
    assert!(!moved_block.pinned, "pin state must be preserved");
    assert_eq!(
        moved_block
            .font_override
            .as_ref()
            .and_then(|ov| ov.font_size),
        Some(16.0),
        "font override must be preserved"
    );

    // Undo restores the note to Source and updates both folder counts.
    let after_undo = engine.undo_last_action().expect("undo move");
    assert!(
        source_dir.join("shared.md").exists(),
        "undo must move file back to Source/shared.md"
    );
    assert!(
        !dest_dir.join("shared 2.md").exists(),
        "undo must remove Dest/shared 2.md"
    );
    assert_eq!(
        after_undo
            .folders
            .iter()
            .find(|f| f.id == source_folder)
            .expect("Source")
            .block_count,
        1,
        "Source folder count must return to 1 after undo"
    );
    assert_eq!(
        after_undo
            .folders
            .iter()
            .find(|f| f.id == dest_folder)
            .expect("Dest")
            .block_count,
        2,
        "Dest folder count must return to 2 after undo"
    );
}

#[test]
fn test_duplicate_block_preserves_content_tint_and_font_override() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let snap1 = engine
        .create_block(None, "# Original\nLine 2".into())
        .expect("create block");
    let orig_id = snap1.blocks[0].id.clone();
    engine
        .set_block_tint(orig_id.clone(), AccentTint::Purple)
        .expect("tint");
    engine
        .set_block_edit_mode(orig_id.clone(), BlockEditMode::MarkdownFormat)
        .expect("edit mode");
    engine
        .set_block_font_override(
            orig_id.clone(),
            Some(BlockFontOverride {
                persian_family: None,
                latin_family: Some("Menlo".into()),
                font_size: Some(15.5),
                writing_direction: None,
            }),
        )
        .expect("font override");

    let snap2 = engine
        .duplicate_block(orig_id.clone())
        .expect("duplicate block");
    assert_eq!(snap2.blocks.len(), 2, "duplicate must add a second block");
    let dup = snap2
        .blocks
        .iter()
        .find(|b| b.id != orig_id)
        .expect("duplicated block");
    assert_eq!(
        dup.markdown, "# Original\nLine 2",
        "duplicated note must preserve markdown content"
    );
    assert_eq!(
        dup.tint,
        AccentTint::Purple,
        "duplicated note must preserve accent tint"
    );
    assert_eq!(
        dup.edit_mode,
        BlockEditMode::MarkdownFormat,
        "duplicated note must preserve edit mode"
    );
    assert_eq!(
        dup.font_override
            .as_ref()
            .and_then(|ov| ov.latin_family.as_deref()),
        Some("Menlo"),
        "duplicated note must preserve per-note font override"
    );
    assert!(
        std::path::Path::new(&dup.file_path).exists(),
        "duplicated note must exist on disk"
    );
}

#[test]
fn test_delete_block_moves_to_trash_and_undo_restores_block() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let s1 = engine
        .create_block(None, "# Keep Me".into())
        .expect("create first");
    let keep_id = s1.blocks[0].id.clone();
    let s2 = engine
        .create_block(None, "# Trash Me\nImportant body".into())
        .expect("create second");
    let trash_id = s2.blocks[0].id.clone();
    let trash_file_path = s2.blocks[0].file_path.clone();

    engine
        .set_block_tint(trash_id.clone(), AccentTint::Orange)
        .expect("set Orange tint");

    let after_delete = engine
        .delete_block(trash_id.clone())
        .expect("delete block to Trash");
    assert_eq!(
        after_delete.blocks.len(),
        1,
        "folder must have 1 remaining block after delete"
    );
    assert_eq!(
        after_delete.blocks[0].id, keep_id,
        "non-deleted block must remain in folder"
    );
    assert!(after_delete.can_undo, "delete must be undoable");
    assert!(
        !std::path::Path::new(&trash_file_path).exists(),
        "deleted file must no longer exist in Vault"
    );

    // Undo restores the note from Trash back into the Vault with original metadata and order.
    let after_undo = engine.undo_last_action().expect("undo delete");
    assert_eq!(
        after_undo.blocks.len(),
        2,
        "undoing delete must restore both blocks in folder"
    );
    assert_eq!(
        after_undo.blocks[0].id, trash_id,
        "restored block must return to its original order"
    );
    assert_eq!(
        after_undo.blocks[0].markdown, "# Trash Me\nImportant body",
        "restored block must preserve original markdown content"
    );
    assert_eq!(
        after_undo.blocks[0].tint,
        AccentTint::Orange,
        "restored block must preserve accent tint"
    );
    assert!(
        std::path::Path::new(&after_undo.blocks[0].file_path).exists(),
        "restored note file must exist in Vault again"
    );
}

#[test]
fn test_reorder_block_undo_restores_previous_order() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let _ = engine.create_block(None, "# Third".into()).expect("third");
    let _ = engine
        .create_block(None, "# Second".into())
        .expect("second");
    let snap = engine.create_block(None, "# First".into()).expect("first");
    let initial_ids: Vec<String> = snap.blocks.iter().map(|b| b.id.clone()).collect();
    assert_eq!(initial_ids.len(), 3, "test setup must create 3 blocks");

    let reordered = engine
        .reorder_block(initial_ids[2].clone(), 0)
        .expect("reorder last to top");
    assert!(reordered.can_undo, "reorder must be undoable");
    assert_eq!(
        reordered.blocks[0].id, initial_ids[2],
        "reordered block must move to index 0"
    );

    let undone = engine.undo_last_action().expect("undo reorder");
    let restored_ids: Vec<String> = undone.blocks.iter().map(|b| b.id.clone()).collect();
    assert_eq!(
        restored_ids, initial_ids,
        "undo must restore the exact previous block order"
    );
}

#[test]
fn test_file_shortcut_create_append_refresh_remove_and_persist_across_reopen() {
    let dir = tempdir().expect("create temp root");
    let config_dir = dir.path().join("cfg");
    let vault_dir = dir.path().join("vault");

    let engine = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let pdf_bookmark = vec![0x62, 0x6F, 0x6F, 0x6B, 0x01, 0x02, 0x03];
    let after_create = engine
        .create_block_with_file_shortcut(
            None,
            "invoice.pages".into(),
            "/Users/demo/The Project/invoice.pages".into(),
            false,
            pdf_bookmark.clone(),
            None,
        )
        .expect("create block with file shortcut");

    assert_eq!(
        after_create.blocks.len(),
        1,
        "dropping one Finder file must create exactly one NoteBlock"
    );
    let created = &after_create.blocks[0];
    assert_eq!(
        created.title, "invoice.pages",
        "dropped Finder file note must be titled with the file name"
    );
    assert_eq!(
        created.file_shortcuts.len(),
        1,
        "created NoteBlock must hold one linked FileShortcut"
    );
    assert_eq!(
        created.file_shortcuts[0].display_name, "invoice.pages",
        "FileShortcut display_name must match the dropped filename"
    );
    assert_eq!(
        created.file_shortcuts[0].original_path, "/Users/demo/The Project/invoice.pages",
        "FileShortcut original_path must match the dropped source path"
    );
    assert!(
        !created.file_shortcuts[0].is_image,
        "non-image file shortcut must have is_image = false"
    );
    assert_eq!(
        created.file_shortcuts[0].bookmark_data, pdf_bookmark,
        "FileShortcut must preserve opaque security-scoped bookmark bytes verbatim"
    );

    // Append an image shortcut onto the existing note card.
    let img_bookmark = vec![0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    let after_append = engine
        .add_file_shortcut(
            created.id.clone(),
            "mountains.png".into(),
            "/Users/demo/The Project/mountains.png".into(),
            true,
            img_bookmark.clone(),
        )
        .expect("append image shortcut to existing block");

    let updated = after_append
        .blocks
        .iter()
        .find(|b| b.id == created.id)
        .expect("updated block");
    assert_eq!(
        updated.file_shortcuts.len(),
        2,
        "appending a file to an existing note must preserve prior shortcuts"
    );
    assert!(
        updated.file_shortcuts[1].is_image,
        "appended PNG shortcut must be flagged as an image"
    );
    assert_eq!(
        updated.file_shortcuts[1].display_name, "mountains.png",
        "appended image shortcut must store its filename"
    );
    assert_eq!(
        updated.file_shortcuts[1].bookmark_data, img_bookmark,
        "appended image shortcut must store its opaque bookmark bytes"
    );

    // Vault must remain text-only (no binary image or dropped file copied into folder).
    let folder_path = std::path::PathBuf::from(&after_append.folders[0].folder_path);
    let folder_files: Vec<String> = fs::read_dir(&folder_path)
        .expect("read folder dir")
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    assert!(
        folder_files.iter().all(|name| name.ends_with(".md")),
        "Vault folder must stay text-only; found non-markdown files: {folder_files:?}"
    );

    // Refresh stale bookmark after file move.
    let refreshed_bookmark = vec![0x62, 0x6F, 0x6F, 0x6B, 0xFF, 0xEE];
    let shortcut_id = updated.file_shortcuts[1].id.clone();
    let after_refresh = engine
        .update_file_shortcut_bookmark(
            created.id.clone(),
            shortcut_id.clone(),
            "mountains-moved.png".into(),
            "/Users/demo/Archive/mountains-moved.png".into(),
            refreshed_bookmark.clone(),
        )
        .expect("refresh stale bookmark");
    let refreshed_shortcut = after_refresh.blocks[0]
        .file_shortcuts
        .iter()
        .find(|s| s.id == shortcut_id)
        .expect("refreshed shortcut");
    assert_eq!(
        refreshed_shortcut.display_name, "mountains-moved.png",
        "stale bookmark refresh must update display_name"
    );
    assert_eq!(
        refreshed_shortcut.original_path, "/Users/demo/Archive/mountains-moved.png",
        "stale bookmark refresh must update original_path"
    );
    assert_eq!(
        refreshed_shortcut.bookmark_data, refreshed_bookmark,
        "stale bookmark refresh must persist updated bookmark bytes"
    );

    // Duplicate must clone shortcuts with distinct IDs.
    let after_dup = engine
        .duplicate_block(created.id.clone())
        .expect("duplicate block with shortcuts");
    assert_eq!(
        after_dup.blocks.len(),
        2,
        "duplicating a block must produce 2 blocks in the folder"
    );
    let dup = after_dup
        .blocks
        .iter()
        .find(|b| b.id != created.id)
        .expect("duplicated block");
    assert_eq!(
        dup.file_shortcuts.len(),
        2,
        "duplicated block must clone all file shortcuts"
    );
    assert_ne!(
        dup.file_shortcuts[0].id, created.file_shortcuts[0].id,
        "duplicated block shortcuts must have distinct UUIDs"
    );

    // Delete + undo must restore file_shortcuts.
    let _ = engine
        .delete_block(dup.id.clone())
        .expect("delete duplicated block");
    let after_undo = engine.undo_last_action().expect("undo delete");
    let restored = after_undo
        .blocks
        .iter()
        .find(|b| b.id == dup.id)
        .expect("restored block");
    assert_eq!(
        restored.file_shortcuts.len(),
        2,
        "undoing delete must restore file shortcuts"
    );

    // Remove shortcut from original block.
    let after_remove = engine
        .remove_file_shortcut(created.id.clone(), shortcut_id)
        .expect("remove shortcut");
    let orig_after_remove = after_remove
        .blocks
        .iter()
        .find(|b| b.id == created.id)
        .expect("original block");
    assert_eq!(
        orig_after_remove.file_shortcuts.len(),
        1,
        "removing a shortcut must leave only the remaining shortcut"
    );

    // Reopen engine and verify opaque bookmark data persisted across relaunch.
    drop(engine);
    let reopened = KenarNevisEngine::open(
        config_dir.to_string_lossy().into_owned(),
        Some(vault_dir.to_string_lossy().into_owned()),
        false,
    )
    .expect("reopen vault");
    let reopened_snap = reopened.snapshot();
    let persisted_orig = reopened_snap
        .blocks
        .iter()
        .find(|b| b.id == created.id)
        .expect("persisted original block");
    assert_eq!(
        persisted_orig.file_shortcuts.len(),
        1,
        "remaining file shortcut must persist across engine reopen"
    );
    assert_eq!(
        persisted_orig.file_shortcuts[0].bookmark_data, pdf_bookmark,
        "opaque bookmark bytes must round-trip intact across engine reopen"
    );
}

#[test]
fn test_create_block_at_index_respects_pinned_boundary_and_gap_position() {
    let dir = tempdir().expect("create temp root");
    let engine = KenarNevisEngine::open(
        dir.path().join("cfg").to_string_lossy().into_owned(),
        Some(dir.path().join("vault").to_string_lossy().into_owned()),
        false,
    )
    .expect("open vault");

    let _ = engine.create_block(None, "# Unpinned B".into()).expect("B");
    let _ = engine.create_block(None, "# Unpinned A".into()).expect("A");
    let snap = engine
        .create_block(None, "# Pinned Top".into())
        .expect("pinned");
    let pinned_id = snap.blocks[0].id.clone();
    let _ = engine.toggle_block_pin(pinned_id.clone()).expect("pin");

    // Dropping external text at visual index 0 must clamp below the pinned card (index 1).
    let after_text_drop = engine
        .create_block_at_index(None, "https://example.com".into(), Some(0))
        .expect("drop URL at index 0");
    assert_eq!(
        after_text_drop.blocks[0].id, pinned_id,
        "pinned card must remain at visual index 0"
    );
    assert_eq!(
        after_text_drop.blocks[1].markdown, "https://example.com",
        "dropped URL at index 0 must land right below pinned cards"
    );

    // Dropping a file at gap index 3 must place it at visual index 3.
    let after_file_drop = engine
        .create_block_with_file_shortcut(
            None,
            "diagram.png".into(),
            "/tmp/diagram.png".into(),
            true,
            vec![1, 2, 3, 4],
            Some(3),
        )
        .expect("drop file at index 3");
    assert_eq!(
        after_file_drop.blocks[3].title, "diagram.png",
        "file dropped at gap index 3 must land at visual index 3"
    );
}

#[test]
fn test_block_latin_font_override_persists_across_reload_and_clears() {
    let dir = tempdir().expect("create temp root");
    let cfg_path = dir.path().join("cfg").to_string_lossy().into_owned();
    let vault_path = dir.path().join("vault").to_string_lossy().into_owned();

    let engine = KenarNevisEngine::open(cfg_path.clone(), Some(vault_path.clone()), false)
        .expect("open vault");
    let created = engine
        .create_block(None, "# Bilingual\nسلام Hello".into())
        .expect("create block");
    let block_id = created.blocks[0].id.clone();

    let after_latin = engine
        .set_block_font_override(
            block_id.clone(),
            Some(BlockFontOverride {
                persian_family: None,
                latin_family: Some("Georgia".into()),
                font_size: None,
                writing_direction: None,
            }),
        )
        .expect("set latin font override");
    let block_override = after_latin.blocks[0]
        .font_override
        .as_ref()
        .expect("latin font override should be present");
    assert_eq!(
        block_override.latin_family.as_deref(),
        Some("Georgia"),
        "per-note Latin font override must be stored in snapshot"
    );
    assert_eq!(
        block_override.persian_family, None,
        "setting Latin font override alone must leave Persian family unset"
    );

    // Reload from disk in a fresh engine instance to verify persistence.
    drop(engine);
    let reopened = KenarNevisEngine::open(cfg_path.clone(), Some(vault_path.clone()), false)
        .expect("reopen vault");
    let reopened_snap = reopened.snapshot();
    let persisted = reopened_snap
        .blocks
        .iter()
        .find(|b| b.id == block_id)
        .expect("persisted block after reload");
    assert_eq!(
        persisted
            .font_override
            .as_ref()
            .and_then(|ov| ov.latin_family.as_deref()),
        Some("Georgia"),
        "per-note Latin font override must survive engine reload"
    );

    // Combine with Persian override, then clear only Latin family back to global default.
    let combined = reopened
        .set_block_font_override(
            block_id.clone(),
            Some(BlockFontOverride {
                persian_family: Some("Dana".into()),
                latin_family: Some("Georgia".into()),
                font_size: None,
                writing_direction: None,
            }),
        )
        .expect("set combined override");
    assert_eq!(
        combined.blocks[0]
            .font_override
            .as_ref()
            .and_then(|ov| ov.persian_family.as_deref()),
        Some("Dana"),
        "combined override must preserve Persian family"
    );

    let cleared_latin = reopened
        .set_block_font_override(
            block_id.clone(),
            Some(BlockFontOverride {
                persian_family: Some("Dana".into()),
                latin_family: None,
                font_size: None,
                writing_direction: None,
            }),
        )
        .expect("clear latin override while keeping persian");
    let kept = cleared_latin.blocks[0]
        .font_override
        .as_ref()
        .expect("override should remain while Persian family is set");
    assert_eq!(
        kept.latin_family, None,
        "clearing Latin family must revert it to global default"
    );
    assert_eq!(
        kept.persian_family.as_deref(),
        Some("Dana"),
        "clearing Latin family must preserve existing Persian override"
    );

    // Clearing all fields normalizes the override to None and persists across reload.
    let cleared_all = reopened
        .set_block_font_override(block_id.clone(), Some(BlockFontOverride::default()))
        .expect("clear all font override fields");
    assert_eq!(
        cleared_all.blocks[0].font_override, None,
        "all-empty BlockFontOverride must normalize to None"
    );

    drop(reopened);
    let reopened_after_clear =
        KenarNevisEngine::open(cfg_path, Some(vault_path), false).expect("reopen after clear");
    let persisted_after_clear = reopened_after_clear
        .snapshot()
        .blocks
        .into_iter()
        .find(|b| b.id == block_id)
        .expect("block after clear reload");
    assert_eq!(
        persisted_after_clear.font_override, None,
        "cleared per-note font override must persist as None across reload"
    );
}
