use fluent_bundle::{FluentBundle, FluentResource};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::Arc;
use unic_langid::LanguageIdentifier;

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default, Hash)]
#[serde(rename_all = "lowercase")]
pub enum Locale {
    #[default]
    En,
    Fa,
}

impl Locale {
    pub fn lang_id(&self) -> LanguageIdentifier {
        match self {
            Locale::En => "en-US".parse().unwrap(),
            Locale::Fa => "fa-IR".parse().unwrap(),
        }
    }

    pub fn from_lang_id(lang_id: &LanguageIdentifier) -> Self {
        if lang_id.language == "fa" {
            Locale::Fa
        } else {
            Locale::En
        }
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "lowercase")]
pub enum NumeralSystem {
    #[default]
    Latin,
    ArabicIndic,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "lowercase")]
pub enum CalendarSystem {
    #[default]
    Gregorian,
    Jalali,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct LocaleSettings {
    pub locale: Locale,
    pub numeral_system: NumeralSystem,
    pub calendar_system: CalendarSystem,
}

impl Default for LocaleSettings {
    fn default() -> Self {
        Self {
            locale: Locale::default(),
            numeral_system: NumeralSystem::default(),
            calendar_system: CalendarSystem::default(),
        }
    }
}

impl LocaleSettings {
    pub fn persian_default() -> Self {
        Self {
            locale: Locale::Fa,
            numeral_system: NumeralSystem::ArabicIndic,
            calendar_system: CalendarSystem::Jalali,
        }
    }
}

/// Fluent localization manager
pub struct LocalizationManager {
    bundles: HashMap<Locale, Arc<FluentBundle<FluentResource>>>,
}

impl LocalizationManager {
    pub fn new() -> Result<Self, Box<dyn std::error::Error + Send + Sync>> {
        let mut bundles = HashMap::new();

        // Load English resources
        let en_ftl = include_str!("../../locales/en.ftl");
        let en_res = FluentResource::try_new(en_ftl.to_string())
            .map_err(|e| format!("Failed to parse en.ftl: {:?}", e))?;
        let mut en_bundle = FluentBundle::new(vec!["en-US".parse().unwrap()]);
        en_bundle
            .add_resource(en_res)
            .map_err(|e| format!("Failed to add en resource: {:?}", e))?;
        bundles.insert(Locale::En, Arc::new(en_bundle));

        // Load Persian resources
        let fa_ftl = include_str!("../../locales/fa.ftl");
        let fa_res = FluentResource::try_new(fa_ftl.to_string())
            .map_err(|e| format!("Failed to parse fa.ftl: {:?}", e))?;
        let mut fa_bundle = FluentBundle::new(vec!["fa-IR".parse().unwrap()]);
        fa_bundle
            .add_resource(fa_res)
            .map_err(|e| format!("Failed to add fa resource: {:?}", e))?;
        bundles.insert(Locale::Fa, Arc::new(fa_bundle));

        Ok(Self { bundles })
    }

    pub fn get_bundle(&self, locale: Locale) -> Option<&Arc<FluentBundle<FluentResource>>> {
        self.bundles.get(&locale)
    }

    pub fn format(
        &self,
        locale: Locale,
        key: &str,
        args: Option<&fluent_bundle::FluentArgs>,
    ) -> String {
        if let Some(bundle) = self.get_bundle(locale) {
            if let Some(msg) = bundle.get_message(key) {
                if let Some(pattern) = msg.value() {
                    let mut errors = vec![];
                    let formatted = bundle.format_pattern(pattern, args, &mut errors);
                    if errors.is_empty() {
                        return formatted.into_owned();
                    }
                }
            }
        }
        // Fallback to key if not found
        key.to_string()
    }
}

impl Default for LocalizationManager {
    fn default() -> Self {
        Self::new().expect("Failed to create LocalizationManager")
    }
}

/// Convert Western (Latin) numerals to Arabic-Indic numerals
pub fn to_arabic_indic_numerals(input: &str) -> String {
    input
        .chars()
        .map(|c| match c {
            '0' => '۰',
            '1' => '۱',
            '2' => '۲',
            '3' => '۳',
            '4' => '۴',
            '5' => '۵',
            '6' => '۶',
            '7' => '۷',
            '8' => '۸',
            '9' => '۹',
            _ => c,
        })
        .collect()
}

/// Convert Arabic-Indic numerals to Western (Latin) numerals
pub fn to_latin_numerals(input: &str) -> String {
    input
        .chars()
        .map(|c| match c {
            '۰' => '0',
            '۱' => '1',
            '۲' => '2',
            '۳' => '3',
            '۴' => '4',
            '۵' => '5',
            '۶' => '6',
            '۷' => '7',
            '۸' => '8',
            '۹' => '9',
            _ => c,
        })
        .collect()
}

/// Format numerals based on the numeral system setting
pub fn format_numerals(input: &str, system: NumeralSystem) -> String {
    match system {
        NumeralSystem::Latin => to_latin_numerals(input),
        NumeralSystem::ArabicIndic => to_arabic_indic_numerals(input),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_arabic_indic_conversion() {
        assert_eq!(to_arabic_indic_numerals("123"), "۱۲۳");
        assert_eq!(to_arabic_indic_numerals("0"), "۰");
        assert_eq!(to_arabic_indic_numerals("2024-01-15"), "۲۰۲۴-۰۱-۱۵");
    }

    #[test]
    fn test_latin_conversion() {
        assert_eq!(to_latin_numerals("۱۲۳"), "123");
        assert_eq!(to_latin_numerals("۰"), "0");
        assert_eq!(to_latin_numerals("۲۰۲۴-۰۱-۱۵"), "2024-01-15");
    }

    #[test]
    fn test_format_numerals() {
        assert_eq!(format_numerals("123", NumeralSystem::ArabicIndic), "۱۲۳");
        assert_eq!(format_numerals("۱۲۳", NumeralSystem::Latin), "123");
    }
}
