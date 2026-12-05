use crate::font::registry::{FontRegistry, FontStyle};
use crate::models::ipc::*;
use rustybuzz::{Direction, Face, Feature, Script, Tag, UnicodeBuffer, Variation, shape};
use unicode_bidi::{BidiInfo, Level};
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
    let mut counts: Vec<(Script, usize)> = Vec::new();
    for ch in text.chars() {
        if ch.is_whitespace() {
            continue;
        }
        let s = Script::from(ch);
        if s == Script::Common || s == Script::Inherited {
            continue;
        }
        if let Some((_, count)) = counts.iter_mut().find(|(existing, _)| *existing == s) {
            *count += 1;
        } else {
            counts.push((s, 1));
        }
    }

    counts
        .into_iter()
        .max_by_key(|(_, count)| *count)
        .map(|(s, _)| s)
        .unwrap_or(Script::Common)
}

fn detect_scripts_in_text(text: &str) -> Vec<(UnicodeScript, usize, usize, &str)> {
    use unicode_script::Script;
    if text.is_empty() {
        return Vec::new();
    }

    let mut runs = Vec::new();
    let mut current_script: Option<Script> = None;
    let mut current_start = 0usize;

    for (i, c) in text.char_indices() {
        let script = Script::from(c);
        if script == Script::Common || script == Script::Inherited {
            continue;
        }
        match current_script {
            None => {
                // Keep leading neutral/whitespace attached to the first strong script run.
                current_script = Some(script);
            }
            Some(prev) if prev != script => {
                runs.push((prev, current_start, i, &text[current_start..i]));
                current_script = Some(script);
                current_start = i;
            }
            Some(_) => {}
        }
    }

    if let Some(s) = current_script {
        runs.push((s, current_start, text.len(), &text[current_start..]));
    } else {
        runs.push((Script::Common, 0, text.len(), text));
    }

    runs
}

fn script_to_rustybuzz(script: UnicodeScript) -> Script {
    let tag_val = script.as_iso15924_tag();
    let tag_bytes = tag_val.to_be_bytes();
    let tag = Tag::from_bytes(&tag_bytes);
    Script::from_iso15924_tag(tag).unwrap_or(rustybuzz::script::UNKNOWN)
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
            "Vazirmatn".to_string(),
            "DejaVu Sans".to_string(),
            "FreeSans".to_string(),
        ],
        _ => vec![
            "Noto Sans".to_string(),
            "Vazirmatn".to_string(),
            "DejaVu Sans".to_string(),
        ],
    }
}

fn select_font_for_run(
    registry: &FontRegistry,
    script: UnicodeScript,
    run_text: &str,
    primary_font: &str,
    fallback_families: &[String],
    weight: u16,
    style: FontStyle,
) -> String {
    let script_fallbacks = get_fallback_for_script(script);
    let candidates = std::iter::once(primary_font)
        .chain(fallback_families.iter().map(String::as_str))
        .chain(script_fallbacks.iter().map(String::as_str));

    for cand in candidates {
        if registry.supports_text(cand, weight, style, run_text) {
            return cand.to_string();
        }
    }

    // Last resort: any registered font covering the text, or any registered font.
    let registered = registry.list_fonts();
    if let Some(info) = registered
        .iter()
        .find(|info| registry.supports_text(&info.family, weight, style, run_text))
    {
        return info.family.clone();
    }
    if let Some(info) = registered
        .iter()
        .find(|info| info.family.eq_ignore_ascii_case(primary_font))
    {
        return info.family.clone();
    }

    script_fallbacks
        .into_iter()
        .find(|fam| registry.has_font(fam))
        .unwrap_or_else(|| primary_font.to_string())
}

pub fn shape_text_internal(
    registry: &FontRegistry,
    request: &ShapeTextRequest,
) -> Result<ShapeTextResponse, String> {
    if request.text.is_empty() {
        return Ok(ShapeTextResponse {
            runs: Vec::new(),
            bounds: TextBounds {
                width: 0.0,
                height: 0.0,
                ascender: 0.0,
                descender: 0.0,
                leading: 0.0,
            },
        });
    }

    let base_level = match request.rtl_override {
        Some(true) => Some(Level::rtl()),
        Some(false) => Some(Level::ltr()),
        None => None,
    };

    let bidi_info = BidiInfo::new(&request.text, base_level);

    let mut all_runs = Vec::new();
    let mut total_advance = 0.0f32;
    let mut max_ascender = 0.0f32;
    let mut min_descender = 0.0f32;
    let mut max_line_gap = 0.0f32;

    for paragraph in &bidi_info.paragraphs {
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
            let font_family = select_font_for_run(
                registry,
                script,
                run_text,
                &request.font_family,
                &request.fallback_families,
                request.font_weight,
                request.font_style,
            );

            let (resolved_family, font_data, metrics) = registry
                .resolve_font(&font_family, request.font_weight, request.font_style)
                .ok_or_else(|| format!("Font data not found: {}", font_family))?;

            let ttf_face = rustybuzz::ttf_parser::Face::parse(&font_data, 0)
                .map_err(|e| format!("Font parse error: {:?}", e))?;
            let mut face = Face::from_face(ttf_face);
            let ppem = (request.font_size * 64.0).clamp(1.0, u16::MAX as f32) as u16;
            face.set_pixels_per_em(Some((ppem, ppem)));

            if request.font_weight != 400 {
                face.set_variations(&[Variation {
                    tag: Tag::from_bytes(b"wght"),
                    value: request.font_weight as f32,
                }]);
            }

            let mut buffer = UnicodeBuffer::new();
            buffer.push_str(run_text);
            buffer.set_direction(direction);
            buffer.set_script(script_to_rustybuzz(script));

            if let Some(lang) = request.language.as_deref().filter(|l| !l.trim().is_empty()) {
                if let Ok(parsed) = lang.parse() {
                    buffer.set_language(parsed);
                } else {
                    buffer.guess_segment_properties();
                }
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
                text_range: (run.start, run.end),
                direction: direction.into(),
                script: script_to_text_script(script),
                font_family: resolved_family,
            });

            total_advance += run_width;
            max_ascender = max_ascender.max(metrics.ascender as f32 * scale);
            min_descender = min_descender.min(metrics.descender as f32 * scale);
            max_line_gap = max_line_gap.max(metrics.line_gap as f32 * scale);
        }
    }

    Ok(ShapeTextResponse {
        runs: all_runs,
        bounds: TextBounds {
            width: total_advance,
            height: max_ascender - min_descender + max_line_gap,
            ascender: max_ascender,
            descender: min_descender,
            leading: max_line_gap,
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
        font_style: request.font_style,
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

    for (script, start, end, run_text) in scripts {
        let font_family = select_font_for_run(
            registry,
            script,
            run_text,
            &request.primary_font,
            &[],
            request.font_weight,
            FontStyle::Normal,
        );

        runs.push(FallbackRun {
            text_range: (start, end),
            font_family,
            direction: if script == UnicodeScript::Arabic || script == UnicodeScript::Hebrew {
                TextDirection::Rtl
            } else {
                TextDirection::Ltr
            },
            script: script_to_text_script(script),
        });
    }

    Ok(FontFallbackResponse { runs })
}
