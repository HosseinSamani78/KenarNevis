use crate::models::{CalendarKind, LocalizedStrings, NumeralKind, UiLocale};
use chrono::{Datelike, Local, TimeZone, Timelike};

const PERSIAN_MONTHS_FA: [&str; 12] = [
    "فروردین",
    "اردیبهشت",
    "خرداد",
    "تیر",
    "مرداد",
    "شهریور",
    "مهر",
    "آبان",
    "آذر",
    "دی",
    "بهمن",
    "اسفند",
];

const PERSIAN_MONTHS_EN: [&str; 12] = [
    "Farvardin",
    "Ordibehesht",
    "Khordad",
    "Tir",
    "Mordad",
    "Shahrivar",
    "Mehr",
    "Aban",
    "Azar",
    "Dey",
    "Bahman",
    "Esfand",
];

const GREGORIAN_MONTHS_EN: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

const GREGORIAN_MONTHS_FA: [&str; 12] = [
    "ژانویه",
    "فوریه",
    "مارس",
    "آوریل",
    "مه",
    "ژوئن",
    "ژوئیه",
    "اوت",
    "سپتامبر",
    "اکتبر",
    "نوامبر",
    "دسامبر",
];

/// Convert ASCII digits (`0..9`) and Eastern Arabic digits (`٠..٩`) into Persian digits (`۰..۹`).
pub fn to_persian_numerals(input: &str) -> String {
    input
        .chars()
        .map(|c| match c {
            '0' | '٠' => '۰',
            '1' | '١' => '۱',
            '2' | '٢' => '۲',
            '3' | '٣' => '۳',
            '4' | '٤' => '۴',
            '5' | '٥' => '۵',
            '6' | '٦' => '۶',
            '7' | '٧' => '۷',
            '8' | '٨' => '۸',
            '9' | '٩' => '۹',
            _ => c,
        })
        .collect()
}

/// Convert Persian (`۰..۹`) or Eastern Arabic (`٠..٩`) digits into Latin ASCII digits (`0..9`).
pub fn to_latin_numerals(input: &str) -> String {
    input
        .chars()
        .map(|c| match c {
            '۰' | '٠' => '0',
            '۱' | '١' => '1',
            '۲' | '٢' => '2',
            '۳' | '٣' => '3',
            '۴' | '٤' => '4',
            '۵' | '٥' => '5',
            '۶' | '٦' => '6',
            '۷' | '٧' => '7',
            '۸' | '٨' => '8',
            '۹' | '٩' => '9',
            _ => c,
        })
        .collect()
}

pub fn apply_numeral_kind(input: &str, kind: NumeralKind) -> String {
    match kind {
        NumeralKind::Persian => to_persian_numerals(input),
        NumeralKind::Latin => to_latin_numerals(input),
    }
}

/// Convert a Gregorian `(year, month 1..=12, day 1..=31)` civil date into a Solar Hijri (Jalali)
/// `(year, month 1..=12, day 1..=31)` date.
pub fn gregorian_to_jalali(gy: i32, gm: u32, gd: u32) -> (i32, u32, u32) {
    const G_DAYS_BEFORE_MONTH: [i32; 12] = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
    let gm_idx = gm.saturating_sub(1).min(11) as usize;
    let gy2 = if gm > 2 { gy + 1 } else { gy };

    let mut days = 355_666 + 365 * gy + (gy2 + 3).div_euclid(4) - (gy2 + 99).div_euclid(100)
        + (gy2 + 399).div_euclid(400)
        + (gd as i32)
        + G_DAYS_BEFORE_MONTH[gm_idx];

    let mut jy = -1595 + 33 * days.div_euclid(12_053);
    days = days.rem_euclid(12_053);

    jy += 4 * days.div_euclid(1_461);
    days = days.rem_euclid(1_461);

    if days > 365 {
        jy += (days - 1) / 365;
        days = (days - 1) % 365;
    }

    let (jm, jd) = if days < 186 {
        (1 + (days / 31) as u32, 1 + (days % 31) as u32)
    } else {
        let rem = days - 186;
        (7 + (rem / 30) as u32, 1 + (rem % 30) as u32)
    };

    (jy, jm, jd)
}

pub fn format_timestamp_ms(
    timestamp_ms: i64,
    calendar: CalendarKind,
    numerals: NumeralKind,
    locale: UiLocale,
) -> String {
    let dt = Local
        .timestamp_millis_opt(timestamp_ms)
        .single()
        .unwrap_or_else(Local::now);
    format_civil_datetime(
        dt.year(),
        dt.month(),
        dt.day(),
        dt.hour(),
        dt.minute(),
        calendar,
        numerals,
        locale,
    )
}

#[allow(clippy::too_many_arguments)]
pub fn format_civil_datetime(
    gy: i32,
    gm: u32,
    gd: u32,
    hour: u32,
    minute: u32,
    calendar: CalendarKind,
    numerals: NumeralKind,
    locale: UiLocale,
) -> String {
    let raw = match (calendar, locale) {
        (CalendarKind::Jalali, UiLocale::Fa) => {
            let (jy, jm, jd) = gregorian_to_jalali(gy, gm, gd);
            let month_name = PERSIAN_MONTHS_FA[jm.saturating_sub(1).min(11) as usize];
            format!("{jd} {month_name} {jy}، {hour:02}:{minute:02}")
        }
        (CalendarKind::Jalali, UiLocale::En) => {
            let (jy, jm, jd) = gregorian_to_jalali(gy, gm, gd);
            let month_name = PERSIAN_MONTHS_EN[jm.saturating_sub(1).min(11) as usize];
            format!("{jd} {month_name} {jy}, {hour:02}:{minute:02}")
        }
        (CalendarKind::Gregorian, UiLocale::Fa) => {
            format!("{gd:02}/{gm:02}/{gy:04}، {hour:02}:{minute:02}")
        }
        (CalendarKind::Gregorian, UiLocale::En) => {
            format!("{gd:02}/{gm:02}/{gy:04}, {hour:02}:{minute:02}")
        }
    };
    apply_numeral_kind(&raw, numerals)
}

pub fn format_civil_date(
    gy: i32,
    gm: u32,
    gd: u32,
    calendar: CalendarKind,
    numerals: NumeralKind,
    locale: UiLocale,
) -> String {
    let raw = match (calendar, locale) {
        (CalendarKind::Jalali, UiLocale::Fa) => {
            let (jy, jm, jd) = gregorian_to_jalali(gy, gm, gd);
            let month_name = PERSIAN_MONTHS_FA[jm.saturating_sub(1).min(11) as usize];
            format!("{jd} {month_name} {jy}")
        }
        (CalendarKind::Jalali, UiLocale::En) => {
            let (jy, jm, jd) = gregorian_to_jalali(gy, gm, gd);
            let month_name = PERSIAN_MONTHS_EN[jm.saturating_sub(1).min(11) as usize];
            format!("{jd} {month_name} {jy}")
        }
        (CalendarKind::Gregorian, UiLocale::Fa) => {
            let month_name = GREGORIAN_MONTHS_FA[gm.saturating_sub(1).min(11) as usize];
            format!("{gd} {month_name} {gy}")
        }
        (CalendarKind::Gregorian, UiLocale::En) => {
            let month_name = GREGORIAN_MONTHS_EN[gm.saturating_sub(1).min(11) as usize];
            format!("{month_name} {gd}, {gy}")
        }
    };
    apply_numeral_kind(&raw, numerals)
}

pub fn localized_strings(locale: UiLocale) -> LocalizedStrings {
    match locale {
        UiLocale::Fa => LocalizedStrings {
            app_name: "کنارنویس".into(),
            search_placeholder: "جستجو در یادداشت‌ها…".into(),
            new_block_label: "یادداشت جدید".into(),
            new_folder_label: "پوشه جدید".into(),
            rename_folder_label: "تغییر نام پوشه".into(),
            delete_folder_label: "حذف پوشه".into(),
            keep_open_label: "سنجاق نوار کناری".into(),
            auto_hide_label: "پنهان شدن خودکار".into(),
            settings_label: "تنظیمات".into(),
            rendered_mode_label: "نمای خوانا".into(),
            markdown_mode_label: "نمای مارک‌داون".into(),
            copy_plain_label: "کپی متن ساده".into(),
            copy_markdown_label: "کپی مارک‌داون".into(),
            pin_label: "سنجاق به بالا".into(),
            unpin_label: "برداشتن سنجاق".into(),
            delete_label: "حذف یادداشت".into(),
            empty_folder_title: "این پوشه هنوز خالی است".into(),
            empty_folder_hint: "با ⌘N یک یادداشت تازه بسازید.".into(),
            empty_search_title: "یادداشتی با این عبارت پیدا نشد".into(),
            settings_edge_label: "لبه صفحه".into(),
            settings_edge_right: "راست".into(),
            settings_edge_left: "چپ".into(),
            settings_open_bar_label: "نوار بازکننده لبه صفحه".into(),
            settings_edge_hover_reveal_label: "نمایش با نزدیک کردن نشانگر به لبه".into(),
            open_bar_accessibility_label: "نوار بازکننده کنارنویس".into(),
            settings_language_label: "زبان رابط".into(),
            settings_calendar_label: "تقویم".into(),
            settings_numerals_label: "ارقام".into(),
            settings_persian_font_label: "فونت فارسی".into(),
            settings_latin_font_label: "فونت لاتین".into(),
            settings_font_size_label: "اندازه قلم".into(),
            settings_line_spacing_label: "فاصله خطوط".into(),
            settings_direction_label: "جهت نوشتار".into(),
            settings_vault_label: "مسیر پوشه یادداشت‌ها".into(),
            settings_hotkey_label: "میانبر سراسری".into(),
            search_button_label: "جستجو".into(),
            clear_search_label: "پاک کردن جستجو".into(),
            close_label: "بستن".into(),
            more_actions_label: "گزینه‌های بیشتر".into(),
            reorder_label: "جابه‌جایی یادداشت".into(),
            menu_show_sidebar: "نمایش کنارنویس".into(),
            menu_hide_sidebar: "پنهان کردن کنارنویس".into(),
            menu_pin_sidebar: "سنجاق کنارنویس".into(),
            menu_new_block: "یادداشت جدید".into(),
            menu_quit: "خروج از کنارنویس".into(),
            empty_folders_title: "هنوز پوشه‌ای وجود ندارد".into(),
            back_label: "بازگشت".into(),
            reveal_in_finder_label: "نمایش در فایندر".into(),
            sort_by_label: "مرتب‌سازی بر اساس".into(),
            sort_manual_label: "دستی".into(),
            sort_name_label: "نام".into(),
            sort_modified_label: "تاریخ ویرایش".into(),
            delete_folder_confirm_title: "انتقال پوشه به سطل زباله؟".into(),
            delete_folder_confirm_message:
                "این پوشه و یادداشت‌های داخل آن به سطل زباله مک منتقل می‌شوند.".into(),
            move_to_trash_label: "انتقال به سطل زباله".into(),
            cancel_label: "انصراف".into(),
            font_override_label: "تنظیم فونت یادداشت".into(),
            share_label: "اشتراک‌گذاری".into(),
            tint_label: "رنگ کارت".into(),
            duplicate_label: "تکثیر یادداشت".into(),
            move_to_folder_label: "انتقال به پوشه".into(),
            new_folder_ellipsis_label: "پوشه جدید…".into(),
            moved_to_prefix: "منتقل شد به".into(),
            moved_to_trash_toast: "به سطل زباله منتقل شد".into(),
            undo_label: "بازگردانی".into(),
            missing_file_label: "فایل پیدا نشد".into(),
            open_file_label: "باز کردن فایل".into(),
            drop_here_label: "اینجا رها کنید".into(),
        },
        UiLocale::En => LocalizedStrings {
            app_name: "KenarNevis".into(),
            search_placeholder: "Filter notes…".into(),
            new_block_label: "New Note".into(),
            new_folder_label: "New Folder".into(),
            rename_folder_label: "Rename Folder".into(),
            delete_folder_label: "Delete Folder".into(),
            keep_open_label: "Keep Sidebar Open".into(),
            auto_hide_label: "Auto-Hide Sidebar".into(),
            settings_label: "Settings".into(),
            rendered_mode_label: "Rendered View".into(),
            markdown_mode_label: "Markdown View".into(),
            copy_plain_label: "Copy Plain Text".into(),
            copy_markdown_label: "Copy Markdown".into(),
            pin_label: "Pin to Top".into(),
            unpin_label: "Unpin".into(),
            delete_label: "Delete Note".into(),
            empty_folder_title: "No notes in this folder".into(),
            empty_folder_hint: "Press ⌘N to create a new note block.".into(),
            empty_search_title: "No matching notes".into(),
            settings_edge_label: "Screen Edge".into(),
            settings_edge_right: "Right".into(),
            settings_edge_left: "Left".into(),
            settings_open_bar_label: "Screen-Edge Open Bar".into(),
            settings_edge_hover_reveal_label: "Reveal on Screen-Edge Hover".into(),
            open_bar_accessibility_label: "Toggle KenarNevis Sidebar".into(),
            settings_language_label: "Interface Language".into(),
            settings_calendar_label: "Calendar".into(),
            settings_numerals_label: "Numerals".into(),
            settings_persian_font_label: "Persian Font".into(),
            settings_latin_font_label: "Latin Font".into(),
            settings_font_size_label: "Font Size".into(),
            settings_line_spacing_label: "Line Spacing".into(),
            settings_direction_label: "Writing Direction".into(),
            settings_vault_label: "Vault Folder".into(),
            settings_hotkey_label: "Global Shortcut".into(),
            search_button_label: "Search".into(),
            clear_search_label: "Clear Search".into(),
            close_label: "Close".into(),
            more_actions_label: "More Actions".into(),
            reorder_label: "Reorder Note".into(),
            menu_show_sidebar: "Show KenarNevis".into(),
            menu_hide_sidebar: "Hide KenarNevis".into(),
            menu_pin_sidebar: "Pin KenarNevis".into(),
            menu_new_block: "New Note Block".into(),
            menu_quit: "Quit KenarNevis".into(),
            empty_folders_title: "No folders yet".into(),
            back_label: "Back".into(),
            reveal_in_finder_label: "Reveal in Finder".into(),
            sort_by_label: "Sort by".into(),
            sort_manual_label: "Manual".into(),
            sort_name_label: "Name".into(),
            sort_modified_label: "Modified".into(),
            delete_folder_confirm_title: "Move Folder to Trash?".into(),
            delete_folder_confirm_message:
                "This folder and its notes will be moved to the macOS Trash.".into(),
            move_to_trash_label: "Move to Trash".into(),
            cancel_label: "Cancel".into(),
            font_override_label: "Note Font".into(),
            share_label: "Share".into(),
            tint_label: "Tint".into(),
            duplicate_label: "Duplicate".into(),
            move_to_folder_label: "Move to Folder".into(),
            new_folder_ellipsis_label: "New Folder…".into(),
            moved_to_prefix: "Moved to".into(),
            moved_to_trash_toast: "Moved to Trash".into(),
            undo_label: "Undo".into(),
            missing_file_label: "Missing file".into(),
            open_file_label: "Open File".into(),
            drop_here_label: "Drop here".into(),
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_gregorian_to_jalali_exact_reference_dates() {
        assert_eq!(
            gregorian_to_jalali(2026, 3, 21),
            (1405, 1, 1),
            "Nowruz 1405 should map to 1 Farvardin 1405"
        );
        assert_eq!(
            gregorian_to_jalali(2026, 12, 8),
            (1405, 9, 17),
            "2026-12-08 should map to 17 Azar 1405"
        );
    }

    #[test]
    fn test_format_civil_date_persian_and_english() {
        let fa_date = format_civil_date(
            2026,
            12,
            8,
            CalendarKind::Jalali,
            NumeralKind::Persian,
            UiLocale::Fa,
        );
        assert_eq!(fa_date, "۱۷ آذر ۱۴۰۵");

        let en_greg = format_civil_date(
            2026,
            12,
            8,
            CalendarKind::Gregorian,
            NumeralKind::Latin,
            UiLocale::En,
        );
        assert_eq!(en_greg, "Dec 8, 2026");
    }

    #[test]
    fn test_format_civil_datetime_gregorian_and_jalali_with_time() {
        let fa_jalali = format_civil_datetime(
            2026,
            12,
            8,
            14,
            5,
            CalendarKind::Jalali,
            NumeralKind::Persian,
            UiLocale::Fa,
        );
        assert_eq!(
            fa_jalali, "۱۷ آذر ۱۴۰۵، ۱۴:۰۵",
            "fa Jalali timestamp must include Persian date and HH:mm time with Persian digits"
        );

        let en_greg = format_civil_datetime(
            2026,
            12,
            8,
            9,
            7,
            CalendarKind::Gregorian,
            NumeralKind::Latin,
            UiLocale::En,
        );
        assert_eq!(
            en_greg, "08/12/2026, 09:07",
            "Gregorian timestamp must format as dd/MM/yyyy, HH:mm"
        );

        let fa_greg = format_civil_datetime(
            2026,
            12,
            8,
            18,
            30,
            CalendarKind::Gregorian,
            NumeralKind::Persian,
            UiLocale::Fa,
        );
        assert_eq!(
            fa_greg, "۰۸/۱۲/۲۰۲۶، ۱۸:۳۰",
            "fa Gregorian timestamp must format dd/MM/yyyy with Persian digits and time"
        );

        let en_jalali = format_civil_datetime(
            2026,
            12,
            8,
            14,
            5,
            CalendarKind::Jalali,
            NumeralKind::Latin,
            UiLocale::En,
        );
        assert_eq!(
            en_jalali, "17 Azar 1405, 14:05",
            "en Jalali timestamp must include Jalali date and HH:mm time"
        );
    }

    #[test]
    fn test_numeral_roundtrip() {
        assert_eq!(to_persian_numerals("1405/09/17"), "۱۴۰۵/۰۹/۱۷");
        assert_eq!(to_latin_numerals("۱۴۰۵/۰۹/۱۷"), "1405/09/17");
    }
}
