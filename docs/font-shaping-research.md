# Font Shaping Research: rustybuzz + harfbuzz for KenarNevis

**Issue:** #4  
**Date:** 2026-12-03  
**Status:** Research complete

---

## Executive Summary

KenarNevis already has `rustybuzz 0.10` and `harfbuzz 0.6` as dependencies. This research documents the API surface, patterns for font loading, shaping, fallback resolution, and Tauri command exposure for Vazirmatn, Noto Nastaliq, and fallback fonts with mixed LTR/RTL support.

---

## rustybuzz 0.10 API Overview

### Core Types

| Type | Purpose | Key Methods |
|------|---------|-------------|
| `Face<'a>` | Font face handle | `from_slice(data, index)`, `from_face(ttf_parser::Face)`, `units_per_em()`, `set_pixels_per_em()`, `set_variations()` |
| `UnicodeBuffer` | Input text buffer | `new()`, `push_str()`, `add(char, cluster)`, `set_direction()`, `set_script()`, `set_language()`, `guess_segment_properties()`, `set_cluster_level()` |
| `GlyphBuffer` | Shaped output | `len()`, `glyph_infos()`, `glyph_positions()`, `clear()` → `UnicodeBuffer` |
| `GlyphInfo` | Per-glyph metadata | `glyph_id: u32`, `cluster: u32`, `unsafe_to_break()` |
| `GlyphPosition` | Per-glyph positioning | `x_advance: i32`, `y_advance: i32`, `x_offset: i32`, `y_offset: i32` |
| `Direction` | Text direction | `LeftToRight`, `RightToLeft`, `TopToBottom`, `BottomToTop` |
| `Script` | ISO 15924 script | `from_iso15924_tag(tag)` |
| `Language` | BCP 47 language tag | |

### Shaping Function

```rust
pub fn shape(
    face: &Face<'_>,
    features: &[Feature],
    buffer: UnicodeBuffer,
) -> GlyphBuffer
```

- Consumes `UnicodeBuffer`; call `GlyphBuffer::clear()` to reuse allocation
- Features syntax: `"liga"`, `"-kern"`, `"aalt=2"`, `"smcp[0:5]"`

### Font Loading (ttf_parser)

```rust
use ttf_parser::Face;
let face = Face::parse(font_data, 0)?;  // index 0 for single-face fonts
let rb_face = rustybuzz::Face::from_face(face);
rb_face.set_pixels_per_em(Some((size as u16, size as u16)));
```

- `Face` doesn't own data; font bytes must live longer than `Face`
- For persistent storage, use `owned_ttf_parser` (requires `unsafe`)

---

## Font Fallback Strategy

Based on **cosmic-text** (production-grade Rust text engine using rustybuzz):

### Fallback Trait Pattern

```rust
trait Fallback: Send + Sync {
    fn common_fallback(&self) -> &[&'static str];
    fn forbidden_fallback(&self) -> &[&'static str];
    fn script_fallback(&self, script: Script, locale: &str) -> &[&'static str];
}
```

### Resolution Flow

1. **Default families** — user-configured primary + fallback
2. **Script-specific** — per-script fonts (e.g., Arabic → Vazirmatn/Noto Nastaliq)
3. **Common fallbacks** — platform generic (Noto Sans, DejaVu Sans)
4. **All available fonts** — last resort scan

### Per-Script Fallbacks (Unix example)

| Script | Fonts |
|--------|-------|
| Arabic | Noto Sans Arabic, Vazirmatn, Noto Nastaliq Urdu |
| Latin | Noto Sans, DejaVu Sans, FreeSans |
| Emoji | Noto Color Emoji |
| Symbols | Noto Sans Symbols, Noto Sans Symbols2 |

### Forbidden

- macOS: `.LastResort` (special system fallback glyph font)

---

## Mixed LTR/RTL Handling

### Unicode Bidi Algorithm

- **rustybuzz** does **not** implement UBA — it shapes *runs* given direction
- Application must: split text → determine run directions → shape each run → reassemble
- Options:
  - `unicode-bidi` crate (pure Rust UBA implementation)
  - `harfbuzz` crate's buffer API (but rustybuzz is preferred for pure Rust)
  - `cosmic-text` has `BidiParagraphs` — can vendor the algorithm

### Recommended Approach for KenarNevis

```rust
// 1. Split text into paragraphs
// 2. Run UBA per paragraph → Vec<BidiRun { text: &str, direction: Direction, level: u8 }>
// 3. For each run: detect script (unicode-script), select font, shape
// 4. Concatenate glyph runs in visual order
```

### Script Detection

```rust
use unicode_script::Script;
fn detect_script(text: &str) -> Script {
    text.chars()
        .filter(|c| !c.is_whitespace())
        .map(Script::from)
        .max_by_key(|s| text.chars().filter(|c| Script::from(*c) == *s).count())
        .unwrap_or(Script::Common)
}
```

---

## Tauri Command Design

### Types (extend `src-tauri/src/models/ipc.rs`)

```rust
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FontInfo {
    pub family: String,
    pub weight: u16,
    pub style: FontStyle,
    pub path: Option<String>,  // None = system font
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FontStyle {
    Normal,
    Italic,
    Oblique,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShapeTextRequest {
    pub text: String,
    pub font_family: String,
    pub font_size: f32,
    pub font_weight: u16,
    pub font_style: FontStyle,
    pub fallback_families: Vec<String>,
    pub rtl_override: Option<bool>,
    pub language: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GlyphRun {
    pub glyphs: Vec<GlyphInfo>,
    pub positions: Vec<GlyphPosition>,
    pub text_range: (usize, usize),  // byte offsets in original text
    pub direction: Direction,
    pub script: Script,
    pub font_family: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShapeTextResponse {
    pub runs: Vec<GlyphRun>,
    pub bounds: TextBounds,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TextBounds {
    pub width: f32,
    pub height: f32,
    pub ascender: f32,
    pub descender: f32,
    pub leading: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MeasureTextRequest {
    pub text: String,
    pub font_family: String,
    pub font_size: f32,
    pub font_weight: u16,
    pub font_style: FontStyle,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MeasureTextResponse {
    pub width: f32,
    pub height: f32,
    pub ascender: f32,
    pub descender: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FontFallbackRequest {
    pub text: String,
    pub primary_font: String,
    pub font_size: f32,
    pub font_weight: u16,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FontFallbackResponse {
    pub runs: Vec<FallbackRun>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FallbackRun {
    pub text_range: (usize, usize),
    pub font_family: String,
    pub direction: Direction,
    pub script: Script,
}
```

### Commands (in `src-tauri/src/commands/mod.rs`)

```rust
#[tauri::command]
pub async fn list_fonts(state: State<'_, AppState>) -> Result<Vec<FontInfo>, String>;

#[tauri::command]
pub async fn shape_text(
    state: State<'_, AppState>,
    request: ShapeTextRequest,
) -> Result<ShapeTextResponse, String>;

#[tauri::command]
pub async fn measure_text(
    state: State<'_, AppState>,
    request: MeasureTextRequest,
) -> Result<MeasureTextResponse, String>;

#[tauri::command]
pub async fn resolve_font_fallback(
    state: State<'_, AppState>,
    request: FontFallbackRequest,
) -> Result<FontFallbackResponse, String>;
```

---

## Font Loading Implementation

### Font Registry (AppState extension)

```rust
use std::collections::HashMap;
use std::sync::{Arc, RwLock};

pub struct FontRegistry {
    faces: RwLock<HashMap<String, Arc<FontFace>>>,
    font_data: RwLock<HashMap<String, Vec<u8>>>,
}

struct FontFace {
    face: rustybuzz::Face<'static>,  // 'static via owned data
    metrics: FontMetrics,
}

struct FontMetrics {
    units_per_em: u16,
    ascender: i16,
    descender: i16,
    line_gap: i16,
    x_height: Option<i16>,
    cap_height: Option<i16>,
}

impl FontRegistry {
    pub fn load_font(&self, family: &str, data: Vec<u8>) -> Result<(), String> {
        let face = ttf_parser::Face::parse(&data, 0)
            .map_err(|e| format!("Font parse error: {:?}", e))?;
        let mut rb_face = rustybuzz::Face::from_face(face);
        rb_face.set_pixels_per_em(None);  // set per-shape
        
        let metrics = FontMetrics {
            units_per_em: face.units_per_em(),
            ascender: face.ascender(),
            descender: face.descender(),
            line_gap: face.line_gap(),
            x_height: face.x_height(),
            cap_height: face.capital_height(),
        };
        
        self.font_data.write().unwrap().insert(family.to_string(), data);
        self.faces.write().unwrap().insert(
            family.to_string(),
            Arc::new(FontFace { face: rb_face, metrics }),
        );
        Ok(())
    }
    
    pub fn get_face(&self, family: &str) -> Option<Arc<FontFace>> {
        self.faces.read().unwrap().get(family).cloned()
    }
}
```

### Font Discovery

For Vazirmatn, Noto Nastaliq, and system fallbacks:

```rust
fn load_default_fonts(registry: &FontRegistry) -> Result<(), String> {
    // Bundle fonts with app (in tauri resources) or load from system
    let bundled = [
        ("Vazirmatn", include_bytes!("../fonts/Vazirmatn-Regular.ttf")),
        ("Vazirmatn-Bold", include_bytes!("../fonts/Vazirmatn-Bold.ttf")),
        ("Noto Nastaliq Urdu", include_bytes!("../fonts/NotoNastaliqUrdu-Regular.ttf")),
        ("Noto Sans Arabic", include_bytes!("../fonts/NotoSansArabic-Regular.ttf")),
    ];
    
    for (name, data) in bundled {
        registry.load_font(name, data.to_vec())?;
    }
    
    // System font discovery (platform-specific)
    #[cfg(target_os = "macos")]
    load_macos_system_fonts(registry);
    
    #[cfg(target_os = "linux")]
    load_linux_system_fonts(registry);
    
    #[cfg(target_os = "windows")]
    load_windows_system_fonts(registry);
    
    Ok(())
}
```

---

## Shaping Pipeline Implementation

```rust
use rustybuzz::{Direction, Script, Language, UnicodeBuffer, GlyphBuffer, Feature, shape};
use unicode_script::Script as UnicodeScript;

fn shape_text_internal(
    registry: &FontRegistry,
    request: &ShapeTextRequest,
) -> Result<ShapeTextResponse, String> {
    // 1. Detect base direction
    let base_direction = if request.rtl_override.unwrap_or(true) {
        Direction::RightToLeft
    } else {
        Direction::LeftToRight
    };
    
    // 2. Run bidi algorithm (use unicode-bidi crate)
    let bidi_runs = run_bidi_algorithm(&request.text, base_direction)?;
    
    let mut all_runs = Vec::new();
    let mut total_advance = 0.0f32;
    let mut max_ascender = 0.0f32;
    let mut max_descender = 0.0f32;
    
    // 3. For each bidi run, detect script, select font, shape
    for run in bidi_runs {
        let script = detect_script(&run.text);
        let font_family = select_font_for_script(&registry, script, &request)?;
        let face = registry.get_face(&font_family)
            .ok_or_else(|| format!("Font not found: {}", font_family))?;
        
        // Configure face for requested size
        let mut face = (*face).clone();
        let ppem = (request.font_size * 64.0) as u16; // 26.6 fixed point
        face.face.set_pixels_per_em(Some((ppem, ppem)));
        if request.font_weight != 400 {
            face.face.set_variations(&[rustybuzz::Variation {
                tag: rustybuzz::Tag::from_bytes(b"wght"),
                value: request.font_weight as f32,
            }]);
        }
        
        // Build buffer
        let mut buffer = UnicodeBuffer::new();
        buffer.push_str(&run.text);
        buffer.set_direction(run.direction);
        buffer.set_script(Script::from_iso15924_tag(
            rustybuzz::Tag::from_bytes(script.iso15924_tag().as_bytes())
        ));
        if let Some(lang) = &request.language {
            buffer.set_language(Language::from_string(lang));
        } else {
            buffer.guess_segment_properties();
        }
        
        // Shape
        let features = []; // TODO: add features from FontSettings
        let glyph_buffer = shape(&face.face, &features, buffer);
        
        // Extract glyphs and positions
        let glyphs: Vec<GlyphInfo> = glyph_buffer.glyph_infos()
            .iter()
            .map(|g| GlyphInfo {
                glyph_id: g.glyph_id,
                cluster: g.cluster,
            })
            .collect();
        let positions: Vec<GlyphPosition> = glyph_buffer.glyph_positions()
            .iter()
            .map(|p| GlyphPosition {
                x_advance: p.x_advance,
                y_advance: p.y_advance,
                x_offset: p.x_offset,
                y_offset: p.y_offset,
            })
            .collect();
        
        // Calculate run advance
        let run_advance: i32 = positions.iter().map(|p| p.x_advance).sum();
        let scale = request.font_size / face.metrics.units_per_em as f32;
        let run_width = run_advance as f32 * scale;
        
        all_runs.push(GlyphRun {
            glyphs,
            positions,
            text_range: run.byte_range,
            direction: run.direction,
            script,
            font_family: font_family.clone(),
        });
        
        total_advance += run_width;
        max_ascender = max_ascender.max(face.metrics.ascender as f32 * scale);
        max_descender = max_descender.max(face.metrics.descender as f32 * scale);
    }
    
    Ok(ShapeTextResponse {
        runs: all_runs,
        bounds: TextBounds {
            width: total_advance,
            height: max_ascender - max_descender + face.metrics.line_gap as f32 * scale,
            ascender: max_ascender,
            descender: max_descender,
            leading: face.metrics.line_gap as f32 * scale,
        },
    })
}
```

---

## Font Fallback Resolution

```rust
fn resolve_font_fallback(
    registry: &FontRegistry,
    request: &FontFallbackRequest,
) -> Result<FontFallbackResponse, String> {
    // 1. Detect scripts in text
    let scripts = detect_scripts_in_text(&request.text);
    
    // 2. For each script, find best font
    let mut runs = Vec::new();
    let mut current_pos = 0;
    
    for (script, text_range) in scripts {
        // Try primary font first
        let mut font_family = request.primary_font.clone();
        
        if !registry.get_face(&font_family).map(|f| {
            f.face.tables().cmap.map(|cmap| cmap.map_glyphs(text_range.text())).is_some()
        }).unwrap_or(false) {
            // Fallback
            font_family = get_fallback_for_script(script)
                .into_iter()
                .find(|fam| registry.get_face(fam).is_some())
                .unwrap_or_else(|| "Noto Sans".to_string());
        }
        
        runs.push(FallbackRun {
            text_range: (current_pos, current_pos + text_range.len()),
            font_family,
            direction: if script == UnicodeScript::Arabic || script == UnicodeScript::Hebrew {
                Direction::RightToLeft
            } else {
                Direction::LeftToRight
            },
            script: script.into(),
        });
        
        current_pos += text_range.len();
    }
    
    Ok(FontFallbackResponse { runs })
}
```

---

## Platform Font Fallback Lists

### macOS (from cosmic-text)

| Priority | Font | Purpose |
|----------|------|---------|
| 1 | `.SF NS` | Primary system |
| 2 | `Menlo` | Monospace |
| 3 | `Apple Color Emoji` | Emoji |
| 4 | `Geneva` | Additional |
| 5 | `Arial Unicode MS` | Unicode |

Forbidden: `.LastResort`

### Linux/Unix

| Priority | Font | Purpose |
|----------|------|---------|
| 1 | `Noto Sans` | Primary |
| 2 | `DejaVu Sans` | Additional |
| 3 | `FreeSans` | Additional |
| 4 | `Noto Sans Mono` | Mono |
| 5 | `DejaVu Sans Mono` | Mono |
| 6 | `FreeMono` | Mono |
| 7 | `Noto Sans Symbols/Symbols2` | Symbols |
| 8 | `Noto Color Emoji` | Emoji |

### Windows

| Priority | Font | Purpose |
|----------|------|---------|
| 1 | `Segoe UI` | Primary |
| 2 | `Segoe UI Emoji` | Emoji |
| 3 | `Segoe UI Symbol` | Symbols |
| 4 | `Segoe UI Historic` | Historic |

---

## Dependencies to Add

```toml
# Cargo.toml additions
unicode-bidi = "0.3"      # UBA implementation
unicode-script = "0.5"    # Already in rustybuzz deps
fontdb = "0.6"            # System font discovery (optional)
```

---

## Frontend TypeScript Types

```typescript
// frontend/src/types/font.ts
export interface FontInfo {
  family: string;
  weight: number;
  style: 'normal' | 'italic' | 'oblique';
  path?: string;
}

export interface ShapeTextRequest {
  text: string;
  font_family: string;
  font_size: number;
  font_weight: number;
  font_style: 'normal' | 'italic' | 'oblique';
  fallback_families: string[];
  rtl_override?: boolean;
  language?: string;
}

export interface GlyphInfo {
  glyph_id: number;
  cluster: number;
}

export interface GlyphPosition {
  x_advance: number;
  y_advance: number;
  x_offset: number;
  y_offset: number;
}

export interface GlyphRun {
  glyphs: GlyphInfo[];
  positions: GlyphPosition[];
  text_range: [number, number];
  direction: 'ltr' | 'rtl' | 'ttb' | 'btt';
  script: string;
  font_family: string;
}

export interface TextBounds {
  width: number;
  height: number;
  ascender: number;
  descender: number;
  leading: number;
}

export interface ShapeTextResponse {
  runs: GlyphRun[];
  bounds: TextBounds;
}

export interface MeasureTextRequest {
  text: string;
  font_family: string;
  font_size: number;
  font_weight: number;
  font_style: 'normal' | 'italic' | 'oblique';
}

export interface MeasureTextResponse {
  width: number;
  height: number;
  ascender: number;
  descender: number;
}

export interface FontFallbackRequest {
  text: string;
  primary_font: string;
  font_size: number;
  font_weight: number;
}

export interface FallbackRun {
  text_range: [number, number];
  font_family: string;
  direction: 'ltr' | 'rtl' | 'ttb' | 'btt';
  script: string;
}

export interface FontFallbackResponse {
  runs: FallbackRun[];
}
```

---

## Verification Checklist

- [ ] `rustybuzz::Face::from_slice` loads Vazirmatn TTF
- [ ] `shape()` produces correct Arabic ligatures (lam-alef, etc.)
- [ ] RTL direction reverses glyph order correctly
- [ ] Mixed LTR/RTL text splits into correct runs via UBA
- [ ] Fallback selects Noto Nastaliq for Nastaliq-script text
- [ ] `measure_text` returns bounds matching shaped output
- [ ] Font list command returns bundled + system fonts
- [ ] Tauri commands round-trip serialize/deserialize

---

## References

1. [rustybuzz GitHub](https://github.com/harfbuzz/rustybuzz)
2. [rustybuzz Basic Usage](https://deepwiki.com/harfbuzz/rustybuzz/2.2-basic-usage-examples)
3. [rustybuzz Fallback Shaping](https://deepwiki.com/harfbuzz/rustybuzz/6.4-fallback-shaping)
4. [cosmic-text Font Fallback](https://deepwiki.com/pop-os/cosmic-text/5.2-font-fallback-mechanism)
5. [cosmic-text Bidi Support](https://deepwiki.com/pop-os/cosmic-text/5.1-bidirectional-text-support)
6. [ttf-parser docs](https://docs.rs/ttf-parser)
7. [unicode-bidi crate](https://crates.io/crates/unicode-bidi)
8. [unicode-script crate](https://crates.io/crates/unicode-script)

---

## Next Steps

1. Add `unicode-bidi` and `fontdb` to Cargo.toml
2. Create `src-tauri/src/font/` module with `registry.rs`, `shaping.rs`, `fallback.rs`
3. Extend `AppState` with `FontRegistry`
4. Implement 4 Tauri commands in `commands/mod.rs`
5. Add TypeScript types in `frontend/src/types/font.ts`
6. Add invoke calls in `frontend/src/api/tauri.ts`
7. Write integration tests for Arabic shaping + fallback