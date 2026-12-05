use crate::font::registry::{FontRegistry, FontStyle};
use crate::models::ipc::*;
use rustybuzz::{Direction, Face, Feature, Script, Tag, UnicodeBuffer, Variation, shape};
use unicode_bidi::BidiInfo;
use unicode_script::Script as UnicodeScript;

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum TextDirection {
    Ltr,
    Rtl,
    Ttb,
    Btt,
}

impl From<Direction> for TextDirection {
    fn from(d: Direction) -> Self {
        match d {
            Direction::LeftToRight => TextDirection::Ltr,
            Direction::RightToLeft => TextDirection::Rtl,
            Direction::TopToBottom => TextDirection::Ttb,
            Direction::BottomToTop => TextDirection::Btt,
            Direction::Invalid => TextDirection::Ltr,
        }
    }
}

impl From<TextDirection> for Direction {
    fn from(d: TextDirection) -> Self {
        match d {
            TextDirection::Ltr => Direction::LeftToRight,
            TextDirection::Rtl => Direction::RightToLeft,
            TextDirection::Ttb => Direction::TopToBottom,
            TextDirection::Btt => Direction::BottomToTop,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum TextScript {
    Arabic,
    Hebrew,
    Latin,
    Common,
    Other,
}

impl From<Script> for TextScript {
    fn from(s: Script) -> Self {
        let tag_val = s.tag().as_u32();
        match tag_val {
            0x41726162 => TextScript::Arabic,
            0x48656272 => TextScript::Hebrew,
            0x4C61746E => TextScript::Latin,
            0x5A797979 => TextScript::Common,
            _ => TextScript::Other,
        }
    }
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct GlyphInfo {
    pub glyph_id: u32,
    pub cluster: u32,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct GlyphPosition {
    pub x_advance: i32,
    pub y_advance: i32,
    pub x_offset: i32,
    pub y_offset: i32,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct GlyphRun {
    pub glyphs: Vec<GlyphInfo>,
    pub positions: Vec<GlyphPosition>,
    pub text_range: (usize, usize),
    pub direction: TextDirection,
    pub script: TextScript,
    pub font_family: String,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct TextBounds {
    pub width: f32,
    pub height: f32,
    pub ascender: f32,
    pub descender: f32,
    pub leading: f32,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct ShapeTextResponse {
    pub runs: Vec<GlyphRun>,
    pub bounds: TextBounds,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct MeasureTextResponse {
    pub width: f32,
    pub height: f32,
    pub ascender: f32,
    pub descender: f32,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct FallbackRun {
    pub text_range: (usize, usize),
    pub font_family: String,
    pub direction: TextDirection,
    pub script: TextScript,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct FontFallbackResponse {
    pub runs: Vec<FallbackRun>,
}

fn detect_script(text: &str) -> UnicodeScript {
    use unicode_script::Script;
    text.chars()
        .filter(|c| !c.is_whitespace())
        .map(Script::from)
        .max_by_key(|s| text.chars().filter(|c| Script::from(*c) == *s).count())
        .unwrap_or(Script::Common)
}

fn detect_scripts_in_text(text: &str) -> Vec<(UnicodeScript, &str)> {
    use unicode_script::Script;
    let mut runs = Vec::new();
    let mut current_script = None;
    let mut current_start = 0;

    for (i, c) in text.char_indices() {
        let script = Script::from(c);
        if script == Script::Common || script == Script::Inherited {
            continue;
        }
        if current_script != Some(script) {
            if let Some(s) = current_script {
                runs.push((s, &text[current_start..i]));
            }
            current_script = Some(script);
            current_start = i;
        }
    }
    if let Some(s) = current_script {
        runs.push((s, &text[current_start..]));
    }
    runs
}

fn script_to_rustybuzz(script: UnicodeScript) -> Script {
    let tag_val = script.as_iso15924_tag();
    let tag_bytes = tag_val.to_be_bytes();
    let tag = Tag::from_bytes(&tag_bytes);
    Script::from_iso15924_tag(tag).unwrap_or_else(|| rustybuzz::script::UNKNOWN)
}

fn script_to_text_script(script: UnicodeScript) -> TextScript {
    match script {
        UnicodeScript::Arabic | UnicodeScript::Syriac | UnicodeScript::Thaana => TextScript::Arabic,
        UnicodeScript::Hebrew => TextScript::Hebrew,
        UnicodeScript::Latin => TextScript::Latin,
        UnicodeScript::Common => TextScript::Common,
        _ => TextScript::Other,
    }
}

fn get_fallback_for_script(script: UnicodeScript) -> Vec<String> {
    match script {
        UnicodeScript::Arabic | UnicodeScript::Syriac | UnicodeScript::Thaana => vec![
            "Vazirmatn".to_string(),
            "Noto Nastaliq Urdu".to_string(),
            "Noto Sans Arabic".to_string(),
            "Noto Sans".to_string(),
        ],
        UnicodeScript::Hebrew => vec!["Noto Sans Hebrew".to_string(), "Noto Sans".to_string()],
        UnicodeScript::Latin => vec![
            "Noto Sans".to_string(),
            "DejaVu Sans".to_string(),
            "FreeSans".to_string(),
        ],
        _ => vec!["Noto Sans".to_string(), "DejaVu Sans".to_string()],
    }
}

fn select_font_for_script(
    registry: &FontRegistry,
    script: UnicodeScript,
    request: &ShapeTextRequest,
) -> String {
    let fallbacks = get_fallback_for_script(script);

    for fam in &fallbacks {
        if registry.has_font(fam) {
            return fam.clone();
        }
    }

    request.font_family.clone()
}

pub fn shape_text_internal(
    registry: &FontRegistry,
    request: &ShapeTextRequest,
) -> Result<ShapeTextResponse, String> {
    let base_direction = if request.rtl_override.unwrap_or(true) {
        Direction::RightToLeft
    } else {
        Direction::LeftToRight
    };

    let bidi_info = BidiInfo::new(
        &request.text,
        Some(if base_direction == Direction::RightToLeft {
            1.into()
        } else {
            0.into()
        }),
    );

    let mut all_runs = Vec::new();
    let mut total_advance = 0.0f32;
    let mut max_ascender = 0.0f32;
    let mut max_descender = 0.0f32;
    let mut line_gap = 0.0f32;

    // Iterate over paragraphs and their visual runs
    for paragraph in bidi_info.paragraphs.iter() {
        // Use the full paragraph range
        let visual_runs = bidi_info.visual_runs(paragraph, paragraph.range.clone());
        for run in visual_runs.1 {
            let run_text = &request.text[run.clone()];
            if run_text.is_empty() {
                continue;
            }

            let direction = if run.start < visual_runs.0.len() && visual_runs.0[run.start].is_rtl()
            {
                Direction::RightToLeft
            } else {
                Direction::LeftToRight
            };

            let script = detect_script(run_text);
            let font_family = select_font_for_script(registry, script, request);

            let font_data = registry
                .get_font_data(&font_family)
                .ok_or_else(|| format!("Font data not found: {}", font_family))?;

            let ttf_face = rustybuzz::ttf_parser::Face::parse(&font_data, 0)
                .map_err(|e| format!("Font parse error: {:?}", e))?;
            let mut face = Face::from_face(ttf_face);
            let ppem = (request.font_size * 64.0) as u16;
            face.set_pixels_per_em(Some((ppem, ppem)));

            if request.font_weight != 400 {
                face.set_variations(&[Variation {
                    tag: Tag::from_bytes(b"wght"),
                    value: request.font_weight as f32,
                }]);
            }

            let metrics = registry
                .get_metrics(&font_family, request.font_weight, &FontStyle::Normal)
                .ok_or_else(|| format!("Font metrics not found: {}", font_family))?;

            let mut buffer = UnicodeBuffer::new();
            buffer.push_str(run_text);
            buffer.set_direction(direction);
            buffer.set_script(script_to_rustybuzz(script));

            if let Some(lang) = &request.language {
                buffer.set_language(lang.parse().unwrap());
            } else {
                buffer.guess_segment_properties();
            }

            let features: &[Feature] = &[];
            let glyph_buffer = shape(&face, features, buffer);

            let glyphs: Vec<GlyphInfo> = glyph_buffer
                .glyph_infos()
                .iter()
                .map(|g| GlyphInfo {
                    glyph_id: g.glyph_id,
                    cluster: g.cluster,
                })
                .collect();

            let positions: Vec<GlyphPosition> = glyph_buffer
                .glyph_positions()
                .iter()
                .map(|p| GlyphPosition {
                    x_advance: p.x_advance,
                    y_advance: p.y_advance,
                    x_offset: p.x_offset,
                    y_offset: p.y_offset,
                })
                .collect();

            let run_advance: i32 = positions.iter().map(|p| p.x_advance).sum();
            let scale = request.font_size / metrics.units_per_em as f32;
            let run_width = run_advance as f32 * scale;

            all_runs.push(GlyphRun {
                glyphs,
                positions,
                text_range: (0, run_text.len()),
                direction: direction.into(),
                script: script_to_text_script(script),
                font_family: font_family.clone(),
            });

            total_advance += run_width;
            max_ascender = max_ascender.max(metrics.ascender as f32 * scale);
            max_descender = max_descender.max(metrics.descender as f32 * scale);
            line_gap = metrics.line_gap as f32 * scale;
        }
    }

    Ok(ShapeTextResponse {
        runs: all_runs,
        bounds: TextBounds {
            width: total_advance,
            height: max_ascender - max_descender + line_gap,
            ascender: max_ascender,
            descender: max_descender,
            leading: line_gap,
        },
    })
}

pub fn measure_text_internal(
    registry: &FontRegistry,
    request: &MeasureTextRequest,
) -> Result<MeasureTextResponse, String> {
    let shape_request = ShapeTextRequest {
        text: request.text.clone(),
        font_family: request.font_family.clone(),
        font_size: request.font_size,
        font_weight: request.font_weight,
        font_style: request.font_style.clone(),
        fallback_families: vec![],
        rtl_override: None,
        language: None,
    };

    let response = shape_text_internal(registry, &shape_request)?;

    Ok(MeasureTextResponse {
        width: response.bounds.width,
        height: response.bounds.height,
        ascender: response.bounds.ascender,
        descender: response.bounds.descender,
    })
}

pub fn resolve_font_fallback_internal(
    registry: &FontRegistry,
    request: &FontFallbackRequest,
) -> Result<FontFallbackResponse, String> {
    let scripts = detect_scripts_in_text(&request.text);
    let mut runs = Vec::new();
    let mut current_pos = 0;

    for (script, text_range) in scripts {
        let mut font_family = request.primary_font.clone();

        if !registry.has_font(&font_family) {
            font_family = get_fallback_for_script(script)
                .into_iter()
                .find(|fam| registry.has_font(fam))
                .unwrap_or_else(|| "Noto Sans".to_string());
        }

        runs.push(FallbackRun {
            text_range: (current_pos, current_pos + text_range.len()),
            font_family,
            direction: if script == UnicodeScript::Arabic || script == UnicodeScript::Hebrew {
                TextDirection::Rtl
            } else {
                TextDirection::Ltr
            },
            script: script_to_text_script(script),
        });

        current_pos += text_range.len();
    }

    Ok(FontFallbackResponse { runs })
}
