use crate::models::WritingDirection;
use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};

/// Convert raw Markdown text into clean, human-readable plain text suitable for
/// copying from `BlockEditMode::Rendered` onto `NSPasteboard`.
///
/// Removes Markdown syntax punctuation (`#`, `**`, `*`, `` ` ``, fences, `- [ ]`,
/// `[label](url)`) while preserving natural line and paragraph breaks.
pub fn strip_markdown_to_plain_text(markdown: &str) -> String {
    if markdown.is_empty() {
        return String::new();
    }

    let options =
        Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TASKLISTS | Options::ENABLE_TABLES;
    let parser = Parser::new_ext(markdown, options);

    let mut out = String::with_capacity(markdown.len());
    let mut need_block_break = false;
    let mut in_list_item = false;

    for event in parser {
        match event {
            Event::Start(tag) => match tag {
                Tag::Paragraph
                | Tag::Heading { .. }
                | Tag::CodeBlock(_)
                | Tag::BlockQuote(_)
                | Tag::List(_) => {
                    if !in_list_item
                        && need_block_break
                        && !out.is_empty()
                        && !out.ends_with("\n\n")
                    {
                        out.push('\n');
                    }
                    need_block_break = false;
                }
                Tag::Item => {
                    if !out.is_empty() && !out.ends_with('\n') {
                        out.push('\n');
                    }
                    in_list_item = true;
                    need_block_break = false;
                }
                _ => {}
            },
            Event::End(tag_end) => match tag_end {
                TagEnd::Paragraph | TagEnd::Heading(_) | TagEnd::BlockQuote(_) => {
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                    need_block_break = true;
                }
                TagEnd::CodeBlock => {
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                    need_block_break = true;
                }
                TagEnd::Item => {
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                    in_list_item = false;
                }
                TagEnd::List(_) => {
                    need_block_break = true;
                }
                TagEnd::TableRow | TagEnd::TableHead => {
                    if !out.ends_with('\n') {
                        out.push('\n');
                    }
                }
                TagEnd::TableCell => {
                    out.push('\t');
                }
                _ => {}
            },
            Event::Text(text) | Event::Code(text) => {
                if need_block_break && !in_list_item && !out.is_empty() {
                    out.push('\n');
                    need_block_break = false;
                }
                out.push_str(&text);
            }
            Event::SoftBreak | Event::HardBreak => {
                out.push('\n');
            }
            Event::TaskListMarker(_) | Event::Rule | Event::Html(_) | Event::InlineHtml(_) => {}
            Event::FootnoteReference(label) => {
                out.push_str(&label);
            }
            Event::InlineMath(math) | Event::DisplayMath(math) => {
                out.push_str(&math);
            }
        }
    }

    while out.ends_with('\n') {
        out.pop();
    }
    out
}

/// Derive a compact single-line title from the first meaningful line of a NoteBlock's Markdown.
pub fn derive_block_title(markdown: &str) -> String {
    for raw_line in markdown.lines() {
        let trimmed = raw_line.trim();
        if trimmed.is_empty() || trimmed.starts_with("```") {
            continue;
        }
        let cleaned = strip_markdown_to_plain_text(trimmed);
        let first_line = cleaned.lines().next().unwrap_or("").trim();
        if !first_line.is_empty() {
            let mut chars = first_line.chars();
            let truncated: String = chars.by_ref().take(56).collect();
            return if chars.next().is_some() {
                format!("{truncated}…")
            } else {
                truncated
            };
        }
    }
    String::new()
}

/// Toggle a Markdown task-list checkbox (`- [ ]` <-> `- [x]`) on a 0-based line index.
/// Returns `Some(updated_markdown)` if the target line is a checklist item, or `None` otherwise.
pub fn toggle_checklist_at_line(markdown: &str, line_index: u32) -> Option<String> {
    let target = line_index as usize;
    let has_trailing_newline = markdown.ends_with('\n');
    let mut lines: Vec<String> = markdown.lines().map(ToOwned::to_owned).collect();
    let line = lines.get_mut(target)?;

    let toggled = toggle_single_task_line(line)?;
    *line = toggled;

    let mut joined = lines.join("\n");
    if has_trailing_newline {
        joined.push('\n');
    }
    Some(joined)
}

fn toggle_single_task_line(line: &str) -> Option<String> {
    let indent_len = line.len() - line.trim_start_matches([' ', '\t']).len();
    let indent = &line[..indent_len];
    let rest = &line[indent_len..];

    for bullet in ["- ", "* ", "+ "] {
        if let Some(after_bullet) = rest.strip_prefix(bullet) {
            if let Some(tail) = after_bullet.strip_prefix("[ ]") {
                return Some(format!("{indent}{bullet}[x]{tail}"));
            }
            if let Some(tail) = after_bullet
                .strip_prefix("[x]")
                .or_else(|| after_bullet.strip_prefix("[X]"))
            {
                return Some(format!("{indent}{bullet}[ ]{tail}"));
            }
        }
    }
    None
}

/// Detect base writing direction from the first strong directional character (UAX #9 heuristic).
pub fn detect_first_strong_direction(text: &str) -> WritingDirection {
    for ch in text.chars() {
        if is_strong_rtl_char(ch) {
            return WritingDirection::RightToLeft;
        }
        if is_strong_ltr_char(ch) {
            return WritingDirection::LeftToRight;
        }
    }
    WritingDirection::Auto
}

pub fn resolve_effective_direction(
    explicit: WritingDirection,
    text: &str,
    fallback_rtl: bool,
) -> WritingDirection {
    match explicit {
        WritingDirection::RightToLeft => WritingDirection::RightToLeft,
        WritingDirection::LeftToRight => WritingDirection::LeftToRight,
        WritingDirection::Auto => match detect_first_strong_direction(text) {
            WritingDirection::Auto => {
                if fallback_rtl {
                    WritingDirection::RightToLeft
                } else {
                    WritingDirection::LeftToRight
                }
            }
            detected => detected,
        },
    }
}

fn is_strong_rtl_char(ch: char) -> bool {
    let code = ch as u32;
    matches!(
        code,
        0x0590..=0x08FF // Hebrew, Arabic, Persian, Syriac, Thaana, NKo, Extended Arabic
        | 0xFB1D..=0xFDFF // Hebrew & Arabic presentation forms A
        | 0xFE70..=0xFEFF // Arabic presentation forms B
        | 0x10800..=0x10FFF
        | 0x1E800..=0x1EEFF
    )
}

fn is_strong_ltr_char(ch: char) -> bool {
    ch.is_alphabetic() && !is_strong_rtl_char(ch)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_strip_markdown_preserves_clean_persian_and_english_plain_text() {
        let md = "# کنارنویس\n\nاین یک **متن مهم** با `کد` و [پیوند](https://apptorium.com) است.\n\n- [ ] خرید نان\n- [x] ارسال پیام";
        let plain = strip_markdown_to_plain_text(md);
        assert_eq!(
            plain,
            "کنارنویس\n\nاین یک متن مهم با کد و پیوند است.\n\nخرید نان\nارسال پیام"
        );
    }

    #[test]
    fn test_toggle_checklist_at_line_flips_unchecked_and_checked() {
        let md = "# Tasks\n- [ ] First\n  * [X] Second\n";
        let after_first = toggle_checklist_at_line(md, 1).expect("line 1 should toggle");
        assert_eq!(after_first, "# Tasks\n- [x] First\n  * [X] Second\n");

        let after_second = toggle_checklist_at_line(&after_first, 2).expect("line 2 should toggle");
        assert_eq!(after_second, "# Tasks\n- [x] First\n  * [ ] Second\n");
        assert!(toggle_checklist_at_line(&after_second, 0).is_none());
    }

    #[test]
    fn test_detect_first_strong_direction_handles_persian_and_latin() {
        assert_eq!(
            detect_first_strong_direction("  # سلام دنیا"),
            WritingDirection::RightToLeft
        );
        assert_eq!(
            detect_first_strong_direction("123 Swift + Rust"),
            WritingDirection::LeftToRight
        );
        assert_eq!(
            detect_first_strong_direction("123 !?"),
            WritingDirection::Auto
        );
    }
}
