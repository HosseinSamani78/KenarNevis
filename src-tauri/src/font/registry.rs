use rustybuzz::Face;
use std::collections::HashMap;
use std::sync::RwLock;

#[derive(Debug, Clone)]
pub struct FontMetrics {
    pub units_per_em: u16,
    pub ascender: i16,
    pub descender: i16,
    pub line_gap: i16,
    pub x_height: Option<i16>,
    pub cap_height: Option<i16>,
}

#[derive(Debug, Clone, serde::Serialize)]
pub struct FontInfo {
    pub family: String,
    pub weight: u16,
    pub style: FontStyle,
    pub path: Option<String>,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FontStyle {
    Normal,
    Italic,
    Oblique,
}

pub struct FontRegistry {
    font_data: RwLock<HashMap<String, Vec<u8>>>,
    font_metrics: RwLock<HashMap<String, FontMetrics>>,
    font_infos: RwLock<Vec<FontInfo>>,
}

impl FontRegistry {
    pub fn new() -> Self {
        Self {
            font_data: RwLock::new(HashMap::new()),
            font_metrics: RwLock::new(HashMap::new()),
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
        let key = format!("{}-{}-{:?}", family, weight, style).to_lowercase();

        // Parse the font data to extract metrics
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

        // Store font data and metrics
        self.font_data.write().unwrap().insert(key.clone(), data);
        self.font_metrics
            .write()
            .unwrap()
            .insert(key.clone(), metrics);

        self.font_infos.write().unwrap().push(FontInfo {
            family: family.to_string(),
            weight,
            style,
            path,
        });

        Ok(())
    }

    pub fn get_font_data(&self, family: &str) -> Option<Vec<u8>> {
        let data = self.font_data.read().unwrap();
        for (key, value) in data.iter() {
            if key.starts_with(&family.to_lowercase()) {
                return Some(value.clone());
            }
        }
        None
    }

    pub fn has_font(&self, family: &str) -> bool {
        let faces = self.font_data.read().unwrap();
        faces.keys().any(|k| k.starts_with(&family.to_lowercase()))
    }

    pub fn list_fonts(&self) -> Vec<FontInfo> {
        self.font_infos.read().unwrap().clone()
    }

    pub fn get_metrics(&self, family: &str, weight: u16, style: &FontStyle) -> Option<FontMetrics> {
        let key = format!("{}-{}-{:?}", family, weight, style).to_lowercase();
        self.font_metrics.read().unwrap().get(&key).cloned()
    }
}

impl Default for FontRegistry {
    fn default() -> Self {
        Self::new()
    }
}
