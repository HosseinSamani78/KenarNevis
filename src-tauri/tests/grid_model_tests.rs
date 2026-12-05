use chrono::Utc;
use kenar_nevis_lib::commands::{recalculate_layout, validate_grid_coordinates};
use kenar_nevis_lib::models::ipc::*;
use uuid::Uuid;

#[test]
fn test_grid_coordinates_new() {
    let coords = GridCoordinates::new(1, 1, 2, 3);
    assert_eq!(coords.row_start, 1);
    assert_eq!(coords.col_start, 1);
    assert_eq!(coords.row_span, 2);
    assert_eq!(coords.col_span, 3);
}

#[test]
fn test_grid_coordinates_overlaps_same_position() {
    let a = GridCoordinates::new(1, 1, 2, 2);
    let b = GridCoordinates::new(1, 1, 2, 2);
    assert!(a.overlaps(&b));
    assert!(b.overlaps(&a));
}

#[test]
fn test_grid_coordinates_overlaps_partial_row() {
    let a = GridCoordinates::new(1, 1, 3, 2);
    let b = GridCoordinates::new(2, 1, 2, 2);
    assert!(a.overlaps(&b));
    assert!(b.overlaps(&a));
}

#[test]
fn test_grid_coordinates_overlaps_partial_col() {
    let a = GridCoordinates::new(1, 1, 2, 3);
    let b = GridCoordinates::new(1, 2, 2, 2);
    assert!(a.overlaps(&b));
    assert!(b.overlaps(&a));
}

#[test]
fn test_grid_coordinates_no_overlap_adjacent_row() {
    let a = GridCoordinates::new(1, 1, 2, 2);
    let b = GridCoordinates::new(3, 1, 2, 2);
    assert!(!a.overlaps(&b));
    assert!(!b.overlaps(&a));
}

#[test]
fn test_grid_coordinates_no_overlap_adjacent_col() {
    let a = GridCoordinates::new(1, 1, 2, 2);
    let b = GridCoordinates::new(1, 3, 2, 2);
    assert!(!a.overlaps(&b));
    assert!(!b.overlaps(&a));
}

#[test]
fn test_grid_coordinates_no_overlap_diagonal() {
    let a = GridCoordinates::new(1, 1, 2, 2);
    let b = GridCoordinates::new(3, 3, 2, 2);
    assert!(!a.overlaps(&b));
    assert!(!b.overlaps(&a));
}

#[test]
fn test_grid_coordinates_area() {
    let coords = GridCoordinates::new(1, 1, 3, 4);
    assert_eq!(coords.area(), 12);
}

#[test]
fn test_grid_coordinates_end_row_col() {
    let coords = GridCoordinates::new(2, 3, 4, 5);
    assert_eq!(coords.end_row(), 6);
    assert_eq!(coords.end_col(), 8);
}

#[test]
fn test_breakpoint_defaults() {
    let breakpoints = Breakpoint::default_breakpoints();
    assert_eq!(breakpoints.len(), 4);

    let mobile = breakpoints.iter().find(|b| b.name == "mobile").unwrap();
    assert_eq!(mobile.min_width, 0);
    assert_eq!(mobile.column_count, 4);

    let tablet = breakpoints.iter().find(|b| b.name == "tablet").unwrap();
    assert_eq!(tablet.min_width, 640);
    assert_eq!(tablet.column_count, 8);

    let desktop = breakpoints.iter().find(|b| b.name == "desktop").unwrap();
    assert_eq!(desktop.min_width, 1024);
    assert_eq!(desktop.column_count, 12);

    let wide = breakpoints.iter().find(|b| b.name == "wide").unwrap();
    assert_eq!(wide.min_width, 1440);
    assert_eq!(wide.column_count, 16);
}

#[test]
fn test_breakpoint_from_width_mobile() {
    let bp = Breakpoint::from_width(320);
    assert_eq!(bp.name, "mobile");
    assert_eq!(bp.column_count, 4);
}

#[test]
fn test_breakpoint_from_width_tablet() {
    let bp = Breakpoint::from_width(800);
    assert_eq!(bp.name, "tablet");
    assert_eq!(bp.column_count, 8);
}

#[test]
fn test_breakpoint_from_width_desktop() {
    let bp = Breakpoint::from_width(1200);
    assert_eq!(bp.name, "desktop");
    assert_eq!(bp.column_count, 12);
}

#[test]
fn test_breakpoint_from_width_wide() {
    let bp = Breakpoint::from_width(1600);
    assert_eq!(bp.name, "wide");
    assert_eq!(bp.column_count, 16);
}

#[test]
fn test_widget_coordinates_per_breakpoint() {
    use std::collections::HashMap;

    let mut widget = Widget {
        id: Uuid::new_v4(),
        note_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: HashMap::new(),
        fragment_id: None,
        created_at: Utc::now(),
        updated_at: Utc::now(),
    };

    assert!(widget.get_coordinates("desktop").is_none());

    widget.set_coordinates("desktop".to_string(), GridCoordinates::new(1, 1, 2, 3));
    let coords = widget.get_coordinates("desktop").unwrap();
    assert_eq!(coords.row_start, 1);
    assert_eq!(coords.col_start, 1);
    assert_eq!(coords.row_span, 2);
    assert_eq!(coords.col_span, 3);

    // Add another breakpoint
    widget.set_coordinates("mobile".to_string(), GridCoordinates::new(1, 1, 4, 4));
    let mobile_coords = widget.get_coordinates("mobile").unwrap();
    assert_eq!(mobile_coords.col_span, 4);

    // Remove a breakpoint
    widget.remove_coordinates("desktop");
    assert!(widget.get_coordinates("desktop").is_none());
    assert!(widget.get_coordinates("mobile").is_some());
}

#[test]
fn test_grid_layout_sidecar() {
    let note_id = Uuid::new_v4();
    let mut sidecar = GridLayoutSidecar::new(note_id);

    assert_eq!(sidecar.note_id, note_id);
    assert!(sidecar.layouts.is_empty());

    let widgets = vec![
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Note,
            coordinates: GridCoordinates::new(1, 1, 2, 3),
            fragment_id: None,
        },
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Embed,
            coordinates: GridCoordinates::new(1, 4, 2, 2),
            fragment_id: None,
        },
    ];

    sidecar.set_layout("desktop".to_string(), widgets.clone());
    assert_eq!(sidecar.get_layout("desktop"), Some(&widgets));
    assert!(sidecar.get_layout("mobile").is_none());
}
#[test]
fn test_validate_grid_coordinates_in_bounds() {
    let breakpoint = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    // Valid coordinates within bounds
    let coords = GridCoordinates::new(1, 1, 2, 3);
    let existing: Vec<Widget> = vec![];
    assert!(validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop").is_ok());

    // At edge of bounds (col_start + col_span = column_count + 1 is allowed for 1-indexed)
    let coords = GridCoordinates::new(1, 10, 2, 3); // 10 + 3 = 13 > 12 + 1? No, 10+3=13, 12+1=13, equal so OK
    assert!(validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop").is_ok());
}

#[test]
fn test_validate_grid_coordinates_out_of_bounds() {
    let breakpoint = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    // Exceeds column count
    let coords = GridCoordinates::new(1, 11, 2, 3); // 11 + 3 = 14 > 13
    let existing: Vec<Widget> = vec![];
    let result = validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop");
    assert!(result.is_err());
    assert!(result.unwrap_err().contains("exceeds grid columns"));
}

#[test]
fn test_validate_grid_coordinates_collision_detected() {
    let breakpoint = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    let mut existing_widget = Widget {
        id: Uuid::new_v4(),
        note_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: {
            let mut map = std::collections::HashMap::new();
            map.insert("desktop".to_string(), GridCoordinates::new(2, 2, 2, 3));
            map
        },
        fragment_id: None,
        created_at: chrono::Utc::now(),
        updated_at: chrono::Utc::now(),
    };

    let existing = vec![existing_widget.clone()];

    // Try to place overlapping widget
    let coords = GridCoordinates::new(3, 3, 2, 2); // Overlaps with existing at (2,2) to (4,5)
    let result = validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop");
    assert!(result.is_err());
    assert!(result.unwrap_err().contains("overlaps"));
}

#[test]
fn test_validate_grid_coordinates_no_collision_adjacent() {
    let breakpoint = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    let mut existing_widget = Widget {
        id: Uuid::new_v4(),
        note_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: {
            let mut map = std::collections::HashMap::new();
            map.insert("desktop".to_string(), GridCoordinates::new(1, 1, 2, 3));
            map
        },
        fragment_id: None,
        created_at: chrono::Utc::now(),
        updated_at: chrono::Utc::now(),
    };

    let existing = vec![existing_widget];

    // Place adjacent - no overlap
    let coords = GridCoordinates::new(1, 4, 2, 3); // Starts at col 4, existing ends at col 3
    assert!(validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop").is_ok());

    let coords = GridCoordinates::new(3, 1, 2, 3); // Starts at row 3, existing ends at row 2
    assert!(validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop").is_ok());
}

#[test]
fn test_validate_grid_coordinates_exclude_self() {
    let breakpoint = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    let widget_id = Uuid::new_v4();
    let mut existing_widget = Widget {
        id: widget_id,
        note_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: {
            let mut map = std::collections::HashMap::new();
            map.insert("desktop".to_string(), GridCoordinates::new(2, 2, 2, 3));
            map
        },
        fragment_id: None,
        created_at: chrono::Utc::now(),
        updated_at: chrono::Utc::now(),
    };

    let existing = vec![existing_widget];

    // Moving the same widget to a position that would overlap with itself should be allowed
    let coords = GridCoordinates::new(3, 3, 2, 2);
    let result =
        validate_grid_coordinates(&coords, &breakpoint, &existing, Some(widget_id), "desktop");
    assert!(result.is_ok());
}

#[test]
fn test_validate_grid_coordinates_ignores_widgets_without_breakpoint() {
    let breakpoint = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    // Widget without desktop coordinates
    let mut existing_widget = Widget {
        id: Uuid::new_v4(),
        note_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: {
            let mut map = std::collections::HashMap::new();
            map.insert("mobile".to_string(), GridCoordinates::new(1, 1, 4, 4));
            map
        },
        fragment_id: None,
        created_at: chrono::Utc::now(),
        updated_at: chrono::Utc::now(),
    };

    let existing = vec![existing_widget];

    // Should not collide because widget doesn't have desktop coordinates
    let coords = GridCoordinates::new(1, 1, 2, 2);
    assert!(validate_grid_coordinates(&coords, &breakpoint, &existing, None, "desktop").is_ok());
}
#[test]
fn test_recalculate_layout_preserves_widgets() {
    let source = vec![
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Note,
            coordinates: GridCoordinates::new(1, 1, 2, 3),
            fragment_id: None,
        },
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Embed,
            coordinates: GridCoordinates::new(1, 4, 2, 2),
            fragment_id: None,
        },
    ];

    let target = Breakpoint {
        name: "mobile".to_string(),
        min_width: 0,
        column_count: 4,
    };

    let result = recalculate_layout(source.clone(), &target);

    assert_eq!(result.len(), 2);
    // Both widgets should have valid coordinates
    for wc in &result {
        assert!(wc.coordinates.row_start >= 1);
        assert!(wc.coordinates.col_start >= 1);
        assert!(wc.coordinates.col_start + wc.coordinates.col_span <= target.column_count + 1);
    }
}

#[test]
fn test_recalculate_layout_no_overlaps() {
    let source = vec![
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Note,
            coordinates: GridCoordinates::new(1, 1, 2, 6),
            fragment_id: None,
        },
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Note,
            coordinates: GridCoordinates::new(1, 7, 2, 6),
            fragment_id: None,
        },
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Embed,
            coordinates: GridCoordinates::new(3, 1, 1, 12),
            fragment_id: None,
        },
    ];

    let target = Breakpoint {
        name: "tablet".to_string(),
        min_width: 640,
        column_count: 8,
    };

    let result = recalculate_layout(source, &target);

    // Check no overlaps
    for i in 0..result.len() {
        for j in i + 1..result.len() {
            assert!(
                !result[i].coordinates.overlaps(&result[j].coordinates),
                "Widgets {} and {} overlap",
                result[i].widget_id,
                result[j].widget_id
            );
        }
    }
}

#[test]
fn test_recalculate_layout_respects_column_count() {
    let source = vec![WidgetCoordinates {
        widget_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: GridCoordinates::new(1, 1, 2, 10),
        fragment_id: None,
    }];

    let target = Breakpoint {
        name: "mobile".to_string(),
        min_width: 0,
        column_count: 4,
    };

    let result = recalculate_layout(source, &target);

    assert_eq!(result.len(), 1);
    // Column span should be clamped to target column count
    assert!(result[0].coordinates.col_span <= target.column_count);
    assert!(
        result[0].coordinates.col_start + result[0].coordinates.col_span <= target.column_count + 1
    );
}

#[test]
fn test_recalculate_layout_empty_input() {
    let source = vec![];
    let target = Breakpoint {
        name: "desktop".to_string(),
        min_width: 1024,
        column_count: 12,
    };

    let result = recalculate_layout(source, &target);
    assert!(result.is_empty());
}

#[test]
fn test_recalculate_layout_single_widget() {
    let source = vec![WidgetCoordinates {
        widget_id: Uuid::new_v4(),
        widget_type: WidgetType::Callout,
        coordinates: GridCoordinates::new(5, 5, 3, 4),
        fragment_id: None,
    }];

    let target = Breakpoint {
        name: "wide".to_string(),
        min_width: 1440,
        column_count: 16,
    };

    let result = recalculate_layout(source, &target);
    assert_eq!(result.len(), 1);
    // Should be placed at a valid position
    assert!(result[0].coordinates.row_start >= 1);
    assert!(result[0].coordinates.col_start >= 1);
}
#[test]
fn test_grid_layout_sidecar_serialization() {
    let note_id = Uuid::new_v4();
    let mut sidecar = GridLayoutSidecar::new(note_id);

    let widgets = vec![
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Note,
            coordinates: GridCoordinates::new(1, 1, 2, 3),
            fragment_id: None,
        },
        WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Embed,
            coordinates: GridCoordinates::new(1, 4, 2, 2),
            fragment_id: None,
        },
    ];

    sidecar.set_layout("desktop".to_string(), widgets.clone());
    sidecar.set_layout(
        "mobile".to_string(),
        vec![WidgetCoordinates {
            widget_id: Uuid::new_v4(),
            widget_type: WidgetType::Note,
            coordinates: GridCoordinates::new(1, 1, 4, 4),
            fragment_id: None,
        }],
    );

    // Serialize to JSON
    let json = serde_json::to_string(&sidecar).unwrap();
    assert!(json.contains("desktop"));
    assert!(json.contains("mobile"));

    // Deserialize back
    let deserialized: GridLayoutSidecar = serde_json::from_str(&json).unwrap();
    assert_eq!(deserialized.note_id, note_id);
    assert_eq!(deserialized.layouts.len(), 2);
    assert_eq!(deserialized.get_layout("desktop").unwrap().len(), 2);
    assert_eq!(deserialized.get_layout("mobile").unwrap().len(), 1);
}

#[test]
fn test_grid_layout_sidecar_roundtrip_multiple_breakpoints() {
    let note_id = Uuid::new_v4();
    let mut sidecar = GridLayoutSidecar::new(note_id);

    // Add layouts for all breakpoints
    let breakpoints = ["mobile", "tablet", "desktop", "wide"];
    for bp in breakpoints {
        sidecar.set_layout(
            bp.to_string(),
            vec![WidgetCoordinates {
                widget_id: Uuid::new_v4(),
                widget_type: WidgetType::Note,
                coordinates: GridCoordinates::new(1, 1, 2, 2),
                fragment_id: None,
            }],
        );
    }

    let json = serde_json::to_string(&sidecar).unwrap();
    let deserialized: GridLayoutSidecar = serde_json::from_str(&json).unwrap();

    for bp in breakpoints {
        assert!(deserialized.get_layout(bp).is_some());
        assert_eq!(deserialized.get_layout(bp).unwrap().len(), 1);
    }
}

#[test]
fn test_widget_coordinates_serialization() {
    let wc = WidgetCoordinates {
        widget_id: Uuid::new_v4(),
        widget_type: WidgetType::Mermaid,
        coordinates: GridCoordinates::new(3, 5, 4, 6),
        fragment_id: Some("fragment-123".to_string()),
    };

    let json = serde_json::to_string(&wc).unwrap();
    let deserialized: WidgetCoordinates = serde_json::from_str(&json).unwrap();

    assert_eq!(deserialized.widget_id, wc.widget_id);
    assert_eq!(deserialized.widget_type, WidgetType::Mermaid);
    assert_eq!(deserialized.coordinates, wc.coordinates);
    assert_eq!(deserialized.fragment_id, Some("fragment-123".to_string()));
}

#[test]
fn test_grid_coordinates_serialization() {
    let coords = GridCoordinates::new(2, 4, 3, 5);

    let json = serde_json::to_string(&coords).unwrap();
    let deserialized: GridCoordinates = serde_json::from_str(&json).unwrap();

    assert_eq!(deserialized, coords);
}

#[test]
fn test_breakpoint_serialization() {
    let bp = Breakpoint {
        name: "tablet".to_string(),
        min_width: 640,
        column_count: 8,
    };

    let json = serde_json::to_string(&bp).unwrap();
    let deserialized: Breakpoint = serde_json::from_str(&json).unwrap();

    assert_eq!(deserialized, bp);
}

#[test]
fn test_widget_type_serialization() {
    let types = [
        WidgetType::Note,
        WidgetType::NoteFragment,
        WidgetType::Embed,
        WidgetType::Callout,
        WidgetType::Mermaid,
        WidgetType::Math,
    ];

    for wt in types {
        let json = serde_json::to_string(&wt).unwrap();
        let deserialized: WidgetType = serde_json::from_str(&json).unwrap();
        assert_eq!(deserialized, wt);
    }
}
use kenar_nevis_lib::commands::{read_sidecar, sidecar_path, write_sidecar};

#[test]
fn test_sidecar_write_read_roundtrip() {
    let tmp = std::env::temp_dir().join(format!("kenar-grid-test-{}", Uuid::new_v4()));
    std::fs::create_dir_all(&tmp).unwrap();

    let note_id = Uuid::new_v4();
    let coords = GridCoordinates::new(1, 2, 3, 4);
    let widgets = vec![WidgetCoordinates {
        widget_id: Uuid::new_v4(),
        widget_type: WidgetType::Note,
        coordinates: coords.clone(),
        fragment_id: None,
    }];

    let mut sidecar = GridLayoutSidecar::new(note_id);
    sidecar.set_layout("desktop".to_string(), widgets.clone());

    assert_eq!(
        sidecar_path(&tmp, note_id),
        tmp.join(format!("{note_id}.json"))
    );
    write_sidecar(&tmp, &sidecar).unwrap();

    let loaded = read_sidecar(&tmp, note_id)
        .unwrap()
        .expect("sidecar should exist");
    assert_eq!(loaded.note_id, note_id);
    let layout = loaded
        .get_layout("desktop")
        .expect("desktop layout should exist");
    assert_eq!(layout.len(), 1);
    assert_eq!(layout[0].coordinates, coords);

    // Missing sidecar returns None
    let missing = read_sidecar(&tmp, Uuid::new_v4()).unwrap();
    assert!(missing.is_none());

    std::fs::remove_dir_all(&tmp).unwrap();
}
