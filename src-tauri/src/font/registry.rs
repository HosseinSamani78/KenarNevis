use std::collections::HashMap;
use std::sync::{Arc, RwLock};

#[derive(Debug, Clone)]
pub struct FontMetrics {
    pub units_per_em: u16,
    pub ascender: i16,
    pub descender: i16,
    pub line_gap: i16,
    pub x_height: Option<i16>,
    pub cap_height: Option<i16>,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct FontInfo {
    pub family: String,
    pub weight: u16,
    pub style: FontStyle,
    pub path: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FontStyle {
    Normal,
    Italic,
    Oblique,
}

#[derive(Clone)]
struct FontEntry {
    info: FontInfo,
    data: Arc<Vec<u8>>,
    metrics: FontMetrics,
}

pub struct FontRegistry {
    entries: RwLock<HashMap<(String, u16, FontStyle), FontEntry>>,
    font_infos: RwLock<Vec<FontInfo>>,
}

impl FontRegistry {
    pub fn new() -> Self {
        Self {
            entries: RwLock::new(HashMap::new()),
            font_infos: RwLock::new(Vec::new()),
        }
    }

    pub fn load_font(
        &self,
        family: &str,
        weight: u16,
        style: FontStyle,
        data: Vec<u8>,
        path: Option<String>,
    ) -> Result<(), String> {
        let ttf_face = rustybuzz::ttf_parser::Face::parse(&data, 0)
            .map_err(|e| format!("Font parse error: {:?}", e))?;

        let metrics = FontMetrics {
            units_per_em: ttf_face.units_per_em(),
            ascender: ttf_face.ascender(),
            descender: ttf_face.descender(),
            line_gap: ttf_face.line_gap(),
            x_height: ttf_face.x_height(),
            cap_height: ttf_face.capital_height(),
        };

        let info = FontInfo {
            family: family.to_string(),
            weight,
            style,
            path,
        };
        let key = (family.to_lowercase(), weight, style);

        let mut entries = self.entries.write().unwrap();
        let replaced = entries.insert(
            key,
            FontEntry {
                info: info.clone(),
                data: Arc::new(data),
                metrics,
            },
        );
        drop(entries);

        let mut infos = self.font_infos.write().unwrap();
        if replaced.is_some() {
            infos.retain(|existing| {
                !(existing.family.eq_ignore_ascii_case(family)
                    && existing.weight == weight
                    && existing.style == style)
            });
        }
        infos.push(info);

        Ok(())
    }

    fn find_best_entry(
        entries: &HashMap<(String, u16, FontStyle), FontEntry>,
        family: &str,
        weight: u16,
        style: FontStyle,
    ) -> Option<FontEntry> {
        let family_lower = family.to_lowercase();
        if let Some(exact) = entries.get(&(family_lower.clone(), weight, style)) {
            return Some(exact.clone());
        }

        // Fall back to same family + style with closest weight, then any style.
        let matching_family: Vec<&FontEntry> = entries
            .values()
            .filter(|e| e.info.family.to_lowercase() == family_lower)
            .collect();

        matching_family
            .iter()
            .copied()
            .filter(|e| e.info.style == style)
            .min_by_key(|e| e.info.weight.abs_diff(weight))
            .or_else(|| {
                matching_family
                    .iter()
                    .copied()
                    .min_by_key(|e| e.info.weight.abs_diff(weight))
            })
            .cloned()
    }

    pub fn resolve_font(
        &self,
        family: &str,
        weight: u16,
        style: FontStyle,
    ) -> Option<(String, Arc<Vec<u8>>, FontMetrics)> {
        let entries = self.entries.read().unwrap();
        Self::find_best_entry(&entries, family, weight, style)
            .map(|entry| (entry.info.family, Arc::clone(&entry.data), entry.metrics))
    }

    pub fn get_font_data(&self, family: &str) -> Option<Vec<u8>> {
        self.resolve_font(family, 400, FontStyle::Normal)
            .map(|(_, data, _)| (*data).clone())
    }

    pub fn has_font(&self, family: &str) -> bool {
        let family_lower = family.to_lowercase();
        self.entries
            .read()
            .unwrap()
            .keys()
            .any(|(f, _, _)| f == &family_lower)
    }

    /// Check whether `family` is registered and has glyphs for all non-whitespace/non-format chars in `text`.
    pub fn supports_text(&self, family: &str, weight: u16, style: FontStyle, text: &str) -> bool {
        let Some((_, data, _)) = self.resolve_font(family, weight, style) else {
            return false;
        };
        let Ok(face) = rustybuzz::ttf_parser::Face::parse(&data, 0) else {
            return false;
        };

        for ch in text.chars() {
            if ch.is_whitespace() || ch.is_control() || is_bidi_format_char(ch) {
                continue;
            }
            if face.glyph_index(ch).is_none() {
                return false;
            }
        }
        true
    }

    pub fn list_fonts(&self) -> Vec<FontInfo> {
        self.font_infos.read().unwrap().clone()
    }

    pub fn get_metrics(&self, family: &str, weight: u16, style: &FontStyle) -> Option<FontMetrics> {
        self.resolve_font(family, weight, *style)
            .map(|(_, _, metrics)| metrics)
    }
}

fn is_bidi_format_char(ch: char) -> bool {
    matches!(
        ch,
        '\u{200E}' | '\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}'
    )
}

impl Default for FontRegistry {
    fn default() -> Self {
        Self::new()
    }
}
