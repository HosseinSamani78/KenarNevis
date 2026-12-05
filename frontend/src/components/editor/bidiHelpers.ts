const RTL_CHAR = /[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]/;
const LTR_CHAR = /[A-Za-z\u00C0-\u024F\u0370-\u052F]/;

/**
 * Determine base direction ('rtl' | 'ltr') from the first strong directional
 * character in `text`, matching Unicode Bidi Algorithm rules P2/P3.
 */
export function resolveBidiDirection(text: string): 'ltr' | 'rtl' {
  for (const ch of text) {
    if (RTL_CHAR.test(ch)) return 'rtl';
    if (LTR_CHAR.test(ch)) return 'ltr';
  }
  return 'ltr';
}

/**
 * Add `dir="auto"` to rendered markdown block tags so mixed Persian/Latin
 * paragraphs render each block in its own natural script direction.
 */
export function applyAutoBidiBlocks(html: string): string {
  return html.replace(/<(p|h[1-6]|li|blockquote)(?=[\s>])/gi, (_match, tag) => {
    return `<${tag} dir="auto"`;
  });
}
