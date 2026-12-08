use crate::models::{
    MarkdownDocumentSpans, MarkdownInlineKind, MarkdownInlineSpan, MarkdownLineKind,
    MarkdownParsedLine, WritingDirection,
};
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

    let preprocessed = strip_highlights_outside_code(markdown);
    let options =
        Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TASKLISTS | Options::ENABLE_TABLES;
    let parser = Parser::new_ext(&preprocessed, options);

    let mut out = String::with_capacity(preprocessed.len());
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

/// Strip `==highlight==` delimiters outside fenced code blocks and inline code spans so even
/// nested formatting like `==**important**==` strips cleanly while preserving `` `a == b` ``
/// and `#rrggbb` hex strings verbatim.
fn strip_highlights_outside_code(markdown: &str) -> String {
    if !markdown.contains("==") {
        return markdown.to_string();
    }
    let mut out = String::with_capacity(markdown.len());
    let mut in_code_fence = false;

    for (idx, raw_line) in markdown.split('\n').enumerate() {
        if idx > 0 {
            out.push('\n');
        }
        let trimmed = raw_line.trim_start();
        if trimmed.starts_with("```") {
            in_code_fence = !in_code_fence;
            out.push_str(raw_line);
            continue;
        }
        if in_code_fence {
            out.push_str(raw_line);
            continue;
        }
        out.push_str(&strip_highlight_delimiters_in_line(raw_line));
    }
    out
}

fn strip_highlight_delimiters_in_line(line: &str) -> String {
    if !line.contains("==") {
        return line.to_string();
    }
    let bytes = line.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(len);
    let mut i = 0;

    while i < len {
        // Preserve inline code spans verbatim.
        if bytes[i] == b'`'
            && let Some(rel_close) = line[i + 1..].find('`')
            && rel_close > 0
        {
            let close = i + 1 + rel_close;
            out.push_str(&line[i..=close]);
            i = close + 1;
            continue;
        }
        if i + 1 < len
            && bytes[i] == b'='
            && bytes[i + 1] == b'='
            && let Some(close) = find_closing_double_eq(line, i + 2)
        {
            out.push_str(&line[i + 2..close]);
            i = close + 2;
            continue;
        }
        let ch = line[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn find_closing_double_eq(text: &str, start: usize) -> Option<usize> {
    let bytes = text.as_bytes();
    let len = bytes.len();
    if start >= len || bytes[start] == b'=' {
        return None;
    }
    let mut j = start;
    while j + 1 < len {
        if bytes[j] == b'\n' {
            return None;
        }
        if bytes[j] == b'=' && bytes[j + 1] == b'=' && j > start {
            return Some(j);
        }
        j += 1;
    }
    None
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

/// Detect base writing direction from the first strong directional character (UAX #9 heuristic),
/// ignoring Markdown block prefixes and leading inline-code/shortcut, color-hex, or URL runs
/// so Persian lines starting with Latin shortcuts (e.g. ``- `⌘E` نمای خوانا``) stay RTL.
pub fn detect_first_strong_direction(text: &str) -> WritingDirection {
    let mut in_code_fence = false;
    for raw_line in text.split('\n') {
        let line = raw_line.strip_suffix('\r').unwrap_or(raw_line);
        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            in_code_fence = !in_code_fence;
            continue;
        }
        if in_code_fence {
            continue;
        }
        let (_, prefix_bytes, _) = parse_line_prefix(line);
        let content = &line[prefix_bytes..];
        let dir = detect_line_direction(content);
        if dir != WritingDirection::Auto {
            return dir;
        }
    }
    WritingDirection::Auto
}

fn detect_line_direction(content: &str) -> WritingDirection {
    // Pass 1: scan prose while skipping inline code (`...`), `#rrggbb` swatches, and bare URLs.
    let bytes = content.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i < len {
        // Skip inline code span `` `...` ``
        if bytes[i] == b'`'
            && let Some(rel_close) = content[i + 1..].find('`')
            && rel_close > 0
        {
            i = i + 1 + rel_close + 1;
            continue;
        }
        // Skip `#rrggbb` color swatch token
        if bytes[i] == b'#' && match_color_swatch(content, i).is_some() {
            i += 7;
            continue;
        }
        // Skip bare URL `http://...` or `https://...`
        if bytes[i] == b'h'
            && let Some(url_end) = match_bare_url_end(content, i)
        {
            i = url_end;
            continue;
        }
        // For Markdown link `[label](url)`, skip `(url)` once we pass `](`
        if bytes[i] == b']'
            && i + 1 < len
            && bytes[i + 1] == b'('
            && let Some(rel_close) = content[i + 2..].find(')')
        {
            i = i + 2 + rel_close + 1;
            continue;
        }

        let ch = content[i..].chars().next().unwrap();
        if is_strong_rtl_char(ch) {
            return WritingDirection::RightToLeft;
        }
        if is_strong_ltr_char(ch) {
            return WritingDirection::LeftToRight;
        }
        i += ch.len_utf8();
    }

    // Pass 2 (fallback): if the line had no strong prose characters (e.g. standalone `` `⌘E` ``),
    // scan all characters including inline code and URLs.
    for ch in content.chars() {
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

/// Parse a Markdown document into per-line block kinds, UTF-16 ranges, direction hints,
/// and inline formatting spans for `Rendered` and `MarkdownFormat` styling.
pub fn parse_markdown_document_spans(markdown: &str) -> MarkdownDocumentSpans {
    if markdown.is_empty() {
        return MarkdownDocumentSpans { lines: Vec::new() };
    }

    let mut lines = Vec::new();
    let mut in_code_fence = false;
    let mut cursor_utf16: u32 = 0;

    for (idx, raw_line) in markdown.split('\n').enumerate() {
        let line_utf16_len = raw_line.encode_utf16().count() as u32;
        let line = raw_line.strip_suffix('\r').unwrap_or(raw_line);
        let clean_utf16_len = line.encode_utf16().count() as u32;

        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            in_code_fence = !in_code_fence;
            lines.push(MarkdownParsedLine {
                line_index: idx as u32,
                kind: MarkdownLineKind::CodeFenceDelimiter,
                line_start: cursor_utf16,
                line_len: clean_utf16_len,
                indent_spaces: count_indent_spaces(line).1,
                prefix_start: cursor_utf16,
                prefix_len: clean_utf16_len,
                content_start: cursor_utf16 + clean_utf16_len,
                content_len: 0,
                detected_direction: WritingDirection::LeftToRight,
                spans: Vec::new(),
            });
            cursor_utf16 += line_utf16_len + 1;
            continue;
        }

        if in_code_fence {
            lines.push(MarkdownParsedLine {
                line_index: idx as u32,
                kind: MarkdownLineKind::CodeFenceBody,
                line_start: cursor_utf16,
                line_len: clean_utf16_len,
                indent_spaces: 0,
                prefix_start: cursor_utf16,
                prefix_len: 0,
                content_start: cursor_utf16,
                content_len: clean_utf16_len,
                detected_direction: WritingDirection::LeftToRight,
                spans: Vec::new(),
            });
            cursor_utf16 += line_utf16_len + 1;
            continue;
        }

        let (kind, prefix_bytes, indent_spaces) = parse_line_prefix(line);
        let prefix_utf16_len = line[..prefix_bytes].encode_utf16().count() as u32;
        let content = &line[prefix_bytes..];
        let content_start = cursor_utf16 + prefix_utf16_len;
        let content_utf16_len = clean_utf16_len.saturating_sub(prefix_utf16_len);

        let detected_direction = if kind == MarkdownLineKind::Blank {
            WritingDirection::Auto
        } else {
            detect_line_direction(content)
        };

        let spans = if content.is_empty() {
            Vec::new()
        } else {
            parse_inline_spans(content, content_start)
        };

        lines.push(MarkdownParsedLine {
            line_index: idx as u32,
            kind,
            line_start: cursor_utf16,
            line_len: clean_utf16_len,
            indent_spaces,
            prefix_start: cursor_utf16,
            prefix_len: prefix_utf16_len,
            content_start,
            content_len: content_utf16_len,
            detected_direction,
            spans,
        });

        cursor_utf16 += line_utf16_len + 1;
    }

    MarkdownDocumentSpans { lines }
}

fn count_indent_spaces(line: &str) -> (usize, u32) {
    let mut byte_len = 0;
    let mut spaces = 0u32;
    for b in line.bytes() {
        match b {
            b' ' => {
                byte_len += 1;
                spaces += 1;
            }
            b'\t' => {
                byte_len += 1;
                spaces += 2;
            }
            _ => break,
        }
    }
    (byte_len, spaces)
}

fn parse_line_prefix(line: &str) -> (MarkdownLineKind, usize, u32) {
    let (indent_bytes, indent_spaces) = count_indent_spaces(line);
    let rest = &line[indent_bytes..];

    if rest.is_empty() {
        return (MarkdownLineKind::Blank, line.len(), indent_spaces);
    }

    // Headings (`# ` through `###### `)
    if indent_spaces <= 3 && rest.starts_with('#') {
        let hashes = rest.bytes().take_while(|&b| b == b'#').count();
        if (1..=6).contains(&hashes) {
            let after_hashes = &rest[hashes..];
            if after_hashes.is_empty() {
                return (
                    MarkdownLineKind::Heading {
                        level: hashes as u8,
                    },
                    indent_bytes + hashes,
                    indent_spaces,
                );
            }
            if after_hashes.starts_with(' ') || after_hashes.starts_with('\t') {
                return (
                    MarkdownLineKind::Heading {
                        level: hashes as u8,
                    },
                    indent_bytes + hashes + 1,
                    indent_spaces,
                );
            }
        }
    }

    // Checklists (`- [ ]`, `- [x]`, `* [ ]`, `+ [X]`)
    for bullet in ["-", "*", "+"] {
        if let Some(after_bullet) = rest
            .strip_prefix(bullet)
            .and_then(|s| s.strip_prefix(' ').or_else(|| s.strip_prefix('\t')))
        {
            let checked = if after_bullet.starts_with("[ ]") {
                Some(false)
            } else if after_bullet.starts_with("[x]") || after_bullet.starts_with("[X]") {
                Some(true)
            } else {
                None
            };
            if let Some(is_checked) = checked {
                let tail = &after_bullet[3..];
                let trailing_space = usize::from(tail.starts_with(' ') || tail.starts_with('\t'));
                return (
                    MarkdownLineKind::Checklist {
                        checked: is_checked,
                        bullet: bullet.to_string(),
                    },
                    indent_bytes + 2 + 3 + trailing_space,
                    indent_spaces,
                );
            }
            // Unordered list (`- `, `* `, `+ `)
            return (
                MarkdownLineKind::UnorderedList {
                    bullet: bullet.to_string(),
                },
                indent_bytes + 2,
                indent_spaces,
            );
        }
    }

    // Ordered list (`1. `, `2. `, ...)
    let digit_count = rest.bytes().take_while(|b| b.is_ascii_digit()).count();
    if (1..=9).contains(&digit_count) {
        let after_digits = &rest[digit_count..];
        if (after_digits.starts_with(". ") || after_digits.starts_with(".\t"))
            && let Ok(number) = rest[..digit_count].parse::<u32>()
        {
            return (
                MarkdownLineKind::OrderedList { number },
                indent_bytes + digit_count + 2,
                indent_spaces,
            );
        }
    }

    // Blockquote (`> `, `>> `, `> > `)
    if rest.starts_with('>') {
        let mut pos = 0;
        let mut depth = 0u8;
        let rest_bytes = rest.as_bytes();
        while pos < rest_bytes.len() && rest_bytes[pos] == b'>' {
            depth = depth.saturating_add(1);
            pos += 1;
            if pos < rest_bytes.len() && (rest_bytes[pos] == b' ' || rest_bytes[pos] == b'\t') {
                pos += 1;
            }
        }
        return (
            MarkdownLineKind::Blockquote { depth },
            indent_bytes + pos,
            indent_spaces,
        );
    }

    (MarkdownLineKind::Paragraph, 0, indent_spaces)
}

fn build_byte_to_utf16_map(s: &str) -> Vec<u32> {
    let mut map = vec![0u32; s.len() + 1];
    let mut utf16 = 0u32;
    for (byte_idx, ch) in s.char_indices() {
        map[byte_idx] = utf16;
        utf16 += ch.len_utf16() as u32;
    }
    map[s.len()] = utf16;
    map
}

fn mark_blocked(blocked: &mut [bool], start: usize, end: usize) {
    for slot in &mut blocked[start..end] {
        *slot = true;
    }
}

fn any_blocked(blocked: &[bool], start: usize, end: usize) -> bool {
    blocked[start..end].iter().any(|&b| b)
}

fn parse_inline_spans(content: &str, base_utf16: u32) -> Vec<MarkdownInlineSpan> {
    let bytes = content.as_bytes();
    let len = bytes.len();
    let map = build_byte_to_utf16_map(content);
    let mut blocked = vec![false; len];
    let mut spans = Vec::new();

    let push_span = |spans: &mut Vec<MarkdownInlineSpan>,
                     kind: MarkdownInlineKind,
                     full_b_start: usize,
                     full_b_end: usize,
                     content_b_start: usize,
                     content_b_end: usize| {
        let full_start = base_utf16 + map[full_b_start];
        let full_len = map[full_b_end] - map[full_b_start];
        let content_start = base_utf16 + map[content_b_start];
        let content_len = map[content_b_end] - map[content_b_start];
        spans.push(MarkdownInlineSpan {
            kind,
            full_start,
            full_len,
            content_start,
            content_len,
        });
    };

    // 1. Inline code: `code` (opaque — blocks interior from all other syntax)
    let mut i = 0;
    while i < len {
        if bytes[i] == b'`'
            && let Some(rel_close) = content[i + 1..].find('`')
            && rel_close > 0
        {
            let close = i + 1 + rel_close;
            push_span(
                &mut spans,
                MarkdownInlineKind::Code,
                i,
                close + 1,
                i + 1,
                close,
            );
            mark_blocked(&mut blocked, i, close + 1);
            i = close + 1;
            continue;
        }
        i += 1;
    }

    // 2. Markdown links: [label](url)
    i = 0;
    while i < len {
        if !blocked[i]
            && bytes[i] == b'['
            && let Some((close_bracket, close_paren)) = match_markdown_link(content, i, &blocked)
        {
            let url = content[close_bracket + 2..close_paren].to_string();
            push_span(
                &mut spans,
                MarkdownInlineKind::Link { url },
                i,
                close_paren + 1,
                i + 1,
                close_bracket,
            );
            // Block `[` and `](url)` delimiters while allowing bold/italic inside `label`.
            mark_blocked(&mut blocked, i, i + 1);
            mark_blocked(&mut blocked, close_bracket, close_paren + 1);
            i = close_paren + 1;
            continue;
        }
        i += 1;
    }

    // 3. Bare URLs: https://... or http://...
    i = 0;
    while i < len {
        if !blocked[i]
            && bytes[i] == b'h'
            && let Some(url_end) = match_bare_url_end(content, i)
            && !any_blocked(&blocked, i, url_end)
        {
            let url = content[i..url_end].to_string();
            push_span(
                &mut spans,
                MarkdownInlineKind::BareUrl { url },
                i,
                url_end,
                i,
                url_end,
            );
            mark_blocked(&mut blocked, i, url_end);
            i = url_end;
            continue;
        }
        i += 1;
    }

    // 4. Inline `#rrggbb` color swatches
    i = 0;
    while i < len {
        if !blocked[i]
            && bytes[i] == b'#'
            && let Some(hex) = match_color_swatch(content, i)
            && !any_blocked(&blocked, i, i + 7)
        {
            push_span(
                &mut spans,
                MarkdownInlineKind::ColorSwatch { hex },
                i,
                i + 7,
                i,
                i + 7,
            );
            mark_blocked(&mut blocked, i, i + 7);
            i += 7;
            continue;
        }
        i += 1;
    }

    // 5. Paired delimiters: ==highlight==, ~~strikethrough~~, **bold**, __bold__, *italic*, _italic_
    scan_double_delimiter(
        content,
        b'=',
        false,
        MarkdownInlineKind::Highlight,
        &mut blocked,
        &mut spans,
        &push_span,
    );
    scan_double_delimiter(
        content,
        b'~',
        false,
        MarkdownInlineKind::Strikethrough,
        &mut blocked,
        &mut spans,
        &push_span,
    );
    scan_double_delimiter(
        content,
        b'*',
        false,
        MarkdownInlineKind::Bold,
        &mut blocked,
        &mut spans,
        &push_span,
    );
    scan_double_delimiter(
        content,
        b'_',
        true,
        MarkdownInlineKind::Bold,
        &mut blocked,
        &mut spans,
        &push_span,
    );
    scan_single_delimiter(
        content,
        b'*',
        false,
        MarkdownInlineKind::Italic,
        &mut blocked,
        &mut spans,
        &push_span,
    );
    scan_single_delimiter(
        content,
        b'_',
        true,
        MarkdownInlineKind::Italic,
        &mut blocked,
        &mut spans,
        &push_span,
    );

    spans.sort_by(|a, b| {
        a.full_start
            .cmp(&b.full_start)
            .then_with(|| b.full_len.cmp(&a.full_len))
    });
    spans
}

fn match_markdown_link(
    content: &str,
    open_bracket: usize,
    blocked: &[bool],
) -> Option<(usize, usize)> {
    let bytes = content.as_bytes();
    let len = bytes.len();
    let mut j = open_bracket + 1;
    while j < len {
        if blocked[j] || bytes[j] == b'\n' || bytes[j] == b'[' {
            return None;
        }
        if bytes[j] == b']' {
            if j == open_bracket + 1 {
                return None;
            }
            if j + 1 < len && bytes[j + 1] == b'(' {
                let mut k = j + 2;
                let mut paren_depth = 1usize;
                while k < len {
                    if blocked[k] || bytes[k] == b'\n' || bytes[k].is_ascii_whitespace() {
                        return None;
                    }
                    if bytes[k] == b'(' {
                        paren_depth += 1;
                    } else if bytes[k] == b')' {
                        paren_depth -= 1;
                        if paren_depth == 0 {
                            return if k > j + 2 { Some((j, k)) } else { None };
                        }
                    }
                    k += 1;
                }
            }
            return None;
        }
        j += 1;
    }
    None
}

fn match_bare_url_end(content: &str, start: usize) -> Option<usize> {
    let tail = &content[start..];
    let scheme_len = if tail.starts_with("https://") {
        8
    } else if tail.starts_with("http://") {
        7
    } else {
        return None;
    };

    // Ensure preceding char is not alphanumeric (avoids matching `foohttps://...`).
    if start > 0 {
        let prev = content[..start].chars().next_back()?;
        if prev.is_alphanumeric() {
            return None;
        }
    }

    let mut end = start + scheme_len;
    for (rel_idx, ch) in content[start + scheme_len..].char_indices() {
        if ch.is_whitespace() || matches!(ch, '<' | '>' | '"' | '\'' | '`') {
            end = start + scheme_len + rel_idx;
            break;
        }
        end = start + scheme_len + rel_idx + ch.len_utf8();
    }

    // Trim trailing sentence punctuation while preserving balanced parentheses in URLs.
    while end > start + scheme_len {
        let last_ch = content[start..end].chars().next_back()?;
        let should_trim = match last_ch {
            '.' | ',' | ';' | ':' | '!' | '?' | '،' | '؛' => true,
            ')' => {
                let slice = &content[start..end];
                slice.matches(')').count() > slice.matches('(').count()
            }
            ']' => {
                let slice = &content[start..end];
                slice.matches(']').count() > slice.matches('[').count()
            }
            _ => false,
        };
        if should_trim {
            end -= last_ch.len_utf8();
        } else {
            break;
        }
    }

    if end > start + scheme_len {
        Some(end)
    } else {
        None
    }
}

fn match_color_swatch(content: &str, start: usize) -> Option<String> {
    let bytes = content.as_bytes();
    if start + 7 > bytes.len() || bytes[start] != b'#' {
        return None;
    }
    if start > 0 {
        let prev = content[..start].chars().next_back()?;
        if prev.is_alphanumeric() || prev == '#' {
            return None;
        }
    }
    if !bytes[start + 1..start + 7]
        .iter()
        .all(|b| b.is_ascii_hexdigit())
    {
        return None;
    }
    if start + 7 < bytes.len() {
        let next = content[start + 7..].chars().next()?;
        if next.is_alphanumeric() || next == '_' {
            return None;
        }
    }
    Some(content[start..start + 7].to_string())
}

fn is_word_boundary_before(content: &str, idx: usize) -> bool {
    if idx == 0 {
        return true;
    }
    content[..idx]
        .chars()
        .next_back()
        .is_none_or(|c| !c.is_alphanumeric())
}

fn is_word_boundary_after(content: &str, idx: usize) -> bool {
    if idx >= content.len() {
        return true;
    }
    content[idx..]
        .chars()
        .next()
        .is_none_or(|c| !c.is_alphanumeric())
}

fn scan_double_delimiter<F>(
    content: &str,
    delim: u8,
    require_word_boundary: bool,
    kind: MarkdownInlineKind,
    blocked: &mut [bool],
    spans: &mut Vec<MarkdownInlineSpan>,
    push_span: &F,
) where
    F: Fn(&mut Vec<MarkdownInlineSpan>, MarkdownInlineKind, usize, usize, usize, usize),
{
    let bytes = content.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i + 3 < len {
        // Allow `***text***` (triple delimiter) by matching outer `**` and leaving inner `*`
        // for `scan_single_delimiter`.
        let valid_after_open =
            bytes[i + 2] != delim || (i + 3 < len && bytes[i + 3] != delim && delim == b'*');
        if !blocked[i]
            && !blocked[i + 1]
            && bytes[i] == delim
            && bytes[i + 1] == delim
            && (!require_word_boundary || is_word_boundary_before(content, i))
            && valid_after_open
        {
            let mut j = i + 2;
            let mut matched = None;
            while j + 1 < len {
                if !blocked[j]
                    && !blocked[j + 1]
                    && bytes[j] == delim
                    && bytes[j + 1] == delim
                    && j > i + 2
                {
                    // For a closing `***`, consume the trailing two `*`s so the inner `*` stays paired.
                    let close_pos =
                        if j + 2 < len && bytes[j + 2] == delim && !blocked[j + 2] && delim == b'*'
                        {
                            j + 1
                        } else {
                            j
                        };
                    if !require_word_boundary || is_word_boundary_after(content, close_pos + 2) {
                        matched = Some(close_pos);
                        break;
                    }
                }
                j += 1;
            }
            if let Some(close) = matched {
                push_span(spans, kind.clone(), i, close + 2, i + 2, close);
                mark_blocked(blocked, i, i + 2);
                mark_blocked(blocked, close, close + 2);
                i = close + 2;
                continue;
            }
        }
        i += 1;
    }
}

fn scan_single_delimiter<F>(
    content: &str,
    delim: u8,
    require_word_boundary: bool,
    kind: MarkdownInlineKind,
    blocked: &mut [bool],
    spans: &mut Vec<MarkdownInlineSpan>,
    push_span: &F,
) where
    F: Fn(&mut Vec<MarkdownInlineSpan>, MarkdownInlineKind, usize, usize, usize, usize),
{
    let bytes = content.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    while i + 2 < len {
        if !blocked[i]
            && bytes[i] == delim
            && bytes[i + 1] != delim
            && (i == 0 || bytes[i - 1] != delim || blocked[i - 1])
            && (!require_word_boundary || is_word_boundary_before(content, i))
        {
            let mut j = i + 1;
            let mut matched = None;
            while j < len {
                if !blocked[j]
                    && bytes[j] == delim
                    && j > i + 1
                    && (j + 1 >= len || bytes[j + 1] != delim || blocked[j + 1])
                    && (!require_word_boundary || is_word_boundary_after(content, j + 1))
                {
                    matched = Some(j);
                    break;
                }
                j += 1;
            }
            if let Some(close) = matched {
                push_span(spans, kind.clone(), i, close + 1, i + 1, close);
                mark_blocked(blocked, i, i + 1);
                mark_blocked(blocked, close, close + 1);
                i = close + 1;
                continue;
            }
        }
        i += 1;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn utf16_slice(s: &str, start: u32, len: u32) -> String {
        let units: Vec<u16> = s.encode_utf16().collect();
        let s_idx = start as usize;
        let e_idx = (start + len) as usize;
        String::from_utf16(&units[s_idx..e_idx]).expect("valid UTF-16 slice")
    }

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
    fn test_strip_markdown_strips_highlight_and_preserves_color_hex_verbatim() {
        let md = "این ==نکته **مهم**== است و رنگ #3b82f6 و کد `a == b` و ==Take notes instantly== برای #FF5733";
        let plain = strip_markdown_to_plain_text(md);
        assert_eq!(
            plain, "این نکته مهم است و رنگ #3b82f6 و کد a == b و Take notes instantly برای #FF5733",
            "Rendered plain-text stripping must strip ==highlight== (including nested formatting) outside code and preserve #rrggbb verbatim"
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

    #[test]
    fn test_detect_direction_ignores_markdown_prefixes_and_leading_inline_code() {
        assert_eq!(
            detect_first_strong_direction("- `⌘E` نمای خوانا"),
            WritingDirection::RightToLeft,
            "Persian list item starting with Latin shortcut inline code must remain RTL"
        );
        assert_eq!(
            detect_first_strong_direction("- [ ] `⌘N` یادداشت جدید"),
            WritingDirection::RightToLeft,
            "Persian checklist item starting with Latin shortcut inline code must remain RTL"
        );
        assert_eq!(
            detect_first_strong_direction("- `⌘E` Rendered mode"),
            WritingDirection::LeftToRight,
            "English list item starting with Latin shortcut must remain LTR"
        );
        assert_eq!(
            detect_first_strong_direction("- #3b82f6 آبی آسمانی"),
            WritingDirection::RightToLeft,
            "Persian list item starting with #rrggbb color hex must remain RTL"
        );
        assert_eq!(
            detect_first_strong_direction("`swift test`"),
            WritingDirection::LeftToRight,
            "Standalone Latin inline code with no prose falls back to LTR"
        );
    }

    #[test]
    fn test_parse_markdown_document_spans_blocks_and_inline_utf16_offsets() {
        let md = concat!(
            "###### عنوان شش\n",
            "- [ ] `⌘E` نمای خوانا\n",
            "* [x] انجام شد\n",
            "+ مورد فهرست\n",
            "1. اول\n",
            "> نقل‌قول فارسی\n",
            "متن **ضخیم** __پررنگ__ *کج* _مورب_ ==هایلایت== ~~خط‌خورده~~ #3b82f6 [سایت](https://example.com) و https://kenarnevis.app/docs."
        );
        let doc = parse_markdown_document_spans(md);
        assert_eq!(doc.lines.len(), 7, "should parse all 7 lines");

        assert_eq!(doc.lines[0].kind, MarkdownLineKind::Heading { level: 6 });
        assert_eq!(
            utf16_slice(md, doc.lines[0].prefix_start, doc.lines[0].prefix_len),
            "###### "
        );
        assert_eq!(
            utf16_slice(md, doc.lines[0].content_start, doc.lines[0].content_len),
            "عنوان شش"
        );
        assert_eq!(
            doc.lines[0].detected_direction,
            WritingDirection::RightToLeft
        );

        assert_eq!(
            doc.lines[1].kind,
            MarkdownLineKind::Checklist {
                checked: false,
                bullet: "-".to_string()
            }
        );
        assert_eq!(
            doc.lines[1].detected_direction,
            WritingDirection::RightToLeft
        );
        assert_eq!(doc.lines[1].spans.len(), 1);
        assert_eq!(doc.lines[1].spans[0].kind, MarkdownInlineKind::Code);
        assert_eq!(
            utf16_slice(
                md,
                doc.lines[1].spans[0].content_start,
                doc.lines[1].spans[0].content_len
            ),
            "⌘E"
        );

        assert_eq!(
            doc.lines[2].kind,
            MarkdownLineKind::Checklist {
                checked: true,
                bullet: "*".to_string()
            }
        );
        assert_eq!(
            doc.lines[3].kind,
            MarkdownLineKind::UnorderedList {
                bullet: "+".to_string()
            }
        );
        assert_eq!(
            doc.lines[4].kind,
            MarkdownLineKind::OrderedList { number: 1 }
        );
        assert_eq!(doc.lines[5].kind, MarkdownLineKind::Blockquote { depth: 1 });

        let inline_kinds: Vec<MarkdownInlineKind> =
            doc.lines[6].spans.iter().map(|s| s.kind.clone()).collect();
        assert_eq!(
            inline_kinds,
            vec![
                MarkdownInlineKind::Bold,
                MarkdownInlineKind::Bold,
                MarkdownInlineKind::Italic,
                MarkdownInlineKind::Italic,
                MarkdownInlineKind::Highlight,
                MarkdownInlineKind::Strikethrough,
                MarkdownInlineKind::ColorSwatch {
                    hex: "#3b82f6".to_string()
                },
                MarkdownInlineKind::Link {
                    url: "https://example.com".to_string()
                },
                MarkdownInlineKind::BareUrl {
                    url: "https://kenarnevis.app/docs".to_string()
                },
            ],
            "all inline span kinds must be parsed in order"
        );
        assert_eq!(
            utf16_slice(
                md,
                doc.lines[6].spans[4].content_start,
                doc.lines[6].spans[4].content_len
            ),
            "هایلایت"
        );
        assert_eq!(
            utf16_slice(
                md,
                doc.lines[6].spans[7].content_start,
                doc.lines[6].spans[7].content_len
            ),
            "سایت"
        );
        assert_eq!(
            utf16_slice(
                md,
                doc.lines[6].spans[8].content_start,
                doc.lines[6].spans[8].content_len
            ),
            "https://kenarnevis.app/docs",
            "bare URL span must trim trailing period"
        );

        let triple = parse_markdown_document_spans("***bold italic***");
        let triple_kinds: Vec<MarkdownInlineKind> = triple.lines[0]
            .spans
            .iter()
            .map(|s| s.kind.clone())
            .collect();
        assert_eq!(
            triple_kinds,
            vec![MarkdownInlineKind::Bold, MarkdownInlineKind::Italic],
            "***bold italic*** must parse both Bold and Italic spans without leaving stray asterisks"
        );
    }
}
