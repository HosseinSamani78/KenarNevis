use kenarnevis_core::{
    AccentTint, BlockEditMode, BlockFontOverride, BlockSize, CalendarKind, EdgeSide, GridSlot,
    KenarNevisEngine, NumeralKind, UiLocale, WritingDirection, detect_writing_direction,
    format_numerals, markdown_to_plain_text,
};
use std::fs;
use tempfile::tempdir;

#[test]
fn test_vault_folder_and_bento_roundtrip_across_reopen() {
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
        .create_block(
            None,
            "# یادداشت اول\n- [ ] خرید کتاب".into(),
            BlockSize::CompactSquare,
        )
        .expect("create first 1x1 block");
    let first_id = snap1.blocks[0].id.clone();

    let snap2 = engine
        .create_block(
            None,
            "**Second note** with [link](https://example.com)".into(),
            BlockSize::CompactSquare,
        )
        .expect("create second 1x1 block");
    let second_id = snap2.blocks[0].id.clone();

    assert_eq!(snap2.blocks.len(), 2);
    assert_eq!(snap2.blocks[0].slot, GridSlot::new(0, 0, 1, 1));
    assert_eq!(snap2.blocks[1].slot, GridSlot::new(0, 1, 1, 1));
    assert_eq!(snap2.grid_row_count, 1);

    // Toggle checklist, pin first_id, tint it, and cycle its size to 2x1.
    engine
        .toggle_block_checklist_line(first_id.clone(), 1)
        .expect("toggle checklist line");
    engine
        .toggle_block_pin(first_id.clone())
        .expect("pin first block");
    engine
        .set_block_tint(first_id.clone(), AccentTint::Sage)
        .expect("set block tint");
    let snap3 = engine
        .cycle_block_size(first_id.clone())
        .expect("cycle 1x1 -> 2x1");

    assert_eq!(
        snap3.blocks[0].id, first_id,
        "pinned block floats above unpinned block"
    );
    assert_eq!(snap3.blocks[0].size, BlockSize::WideCompact);
    assert_eq!(snap3.blocks[0].slot, GridSlot::new(0, 0, 1, 2));
    assert_eq!(snap3.blocks[1].id, second_id);
    assert_eq!(snap3.blocks[1].slot, GridSlot::new(1, 0, 1, 1));
    assert!(snap3.blocks[0].markdown.contains("- [x] خرید کتاب"));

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
