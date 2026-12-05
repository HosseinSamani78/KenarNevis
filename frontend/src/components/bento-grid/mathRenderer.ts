const GREEK_AND_SYMBOLS: Record<string, string> = {
  alpha: 'α',
  beta: 'β',
  gamma: 'γ',
  delta: 'δ',
  epsilon: 'ε',
  varepsilon: 'ɛ',
  zeta: 'ζ',
  eta: 'η',
  theta: 'θ',
  iota: 'ι',
  kappa: 'κ',
  lambda: 'λ',
  mu: 'μ',
  nu: 'ν',
  xi: 'ξ',
  pi: 'π',
  rho: 'ρ',
  sigma: 'σ',
  tau: 'τ',
  upsilon: 'υ',
  phi: 'φ',
  varphi: 'ϕ',
  chi: 'χ',
  psi: 'ψ',
  omega: 'ω',
  Gamma: 'Γ',
  Delta: 'Δ',
  Theta: 'Θ',
  Lambda: 'Λ',
  Xi: 'Ξ',
  Pi: 'Π',
  Sigma: 'Σ',
  Phi: 'Φ',
  Psi: 'Ψ',
  Omega: 'Ω',
  infty: '∞',
  partial: '∂',
  nabla: '∇',
  sum: '∑',
  prod: '∏',
  int: '∫',
  cdot: '·',
  times: '×',
  div: '÷',
  pm: '±',
  mp: '∓',
  leq: '≤',
  le: '≤',
  geq: '≥',
  ge: '≥',
  neq: '≠',
  ne: '≠',
  approx: '≈',
  equiv: '≡',
  to: '→',
  rightarrow: '→',
  leftarrow: '←',
  Rightarrow: '⇒',
  Leftarrow: '⇐',
  leftrightarrow: '↔',
  in: '∈',
  notin: '∉',
  subset: '⊂',
  subseteq: '⊆',
  cup: '∪',
  cap: '∩',
  forall: '∀',
  exists: '∃',
  therefore: '∴',
  because: '∵',
  dots: '…',
  ldots: '…',
  cdots: '⋯',
};

const FUNCTION_NAMES = new Set([
  'sin',
  'cos',
  'tan',
  'cot',
  'sec',
  'csc',
  'log',
  'ln',
  'exp',
  'lim',
  'max',
  'min',
  'sup',
  'inf',
  'det',
  'gcd',
  'mod',
]);

const LARGE_OPERATORS = new Set(['sum', 'prod', 'int']);

function escapeXml(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

class LatexParser {
  private pos = 0;
  private readonly src: string;

  constructor(src: string) {
    this.src = src.trim();
  }

  private skipSpaces(): void {
    while (this.pos < this.src.length && /\s/.test(this.src[this.pos])) {
      this.pos += 1;
    }
  }

  private peek(): string {
    this.skipSpaces();
    return this.src[this.pos] ?? '';
  }

  private parseGroup(): string {
    this.skipSpaces();
    if (this.src[this.pos] === '{') {
      this.pos += 1;
      const inner = this.parseSequence('}');
      if (this.src[this.pos] === '}') this.pos += 1;
      return `<mrow>${inner}</mrow>`;
    }
    return this.parseAtom();
  }

  private parseRawBraceText(): string {
    this.skipSpaces();
    if (this.src[this.pos] !== '{') return '';
    this.pos += 1;
    let depth = 1;
    let out = '';
    while (this.pos < this.src.length && depth > 0) {
      const ch = this.src[this.pos++];
      if (ch === '{') depth += 1;
      else if (ch === '}') {
        depth -= 1;
        if (depth === 0) break;
      }
      out += ch;
    }
    return out;
  }

  private parseOptionalBracket(): string | null {
    this.skipSpaces();
    if (this.src[this.pos] !== '[') return null;
    this.pos += 1;
    let out = '';
    while (this.pos < this.src.length && this.src[this.pos] !== ']') {
      out += this.src[this.pos++];
    }
    if (this.src[this.pos] === ']') this.pos += 1;
    return out;
  }

  private parseCommand(): string {
    this.pos += 1; // consume '\'
    if (this.pos >= this.src.length) return '';

    // Escaped spacing/punctuation like \, \; \{ \} \|
    const next = this.src[this.pos];
    if (!/[A-Za-z]/.test(next)) {
      this.pos += 1;
      if (next === ',' || next === ';' || next === ':' || next === ' ') {
        return '<mspace width="0.167em" />';
      }
      if (next === '!') return '';
      return `<mo>${escapeXml(next)}</mo>`;
    }

    let name = '';
    while (this.pos < this.src.length && /[A-Za-z]/.test(this.src[this.pos])) {
      name += this.src[this.pos++];
    }

    if (name === 'frac' || name === 'dfrac' || name === 'tfrac') {
      const num = this.parseGroup();
      const den = this.parseGroup();
      return `<mfrac>${num}${den}</mfrac>`;
    }

    if (name === 'sqrt') {
      const opt = this.parseOptionalBracket();
      const body = this.parseGroup();
      if (opt !== null) {
        return `<mroot>${body}<mn>${escapeXml(opt)}</mn></mroot>`;
      }
      return `<msqrt>${body}</msqrt>`;
    }

    if (name === 'text' || name === 'textrm') {
      return `<mtext>${escapeXml(this.parseRawBraceText())}</mtext>`;
    }

    if (name === 'mathrm' || name === 'mathbf') {
      const variant = name === 'mathbf' ? 'bold' : 'normal';
      return `<mi mathvariant="${variant}">${escapeXml(this.parseRawBraceText())}</mi>`;
    }

    if (name === 'left' || name === 'right') {
      this.skipSpaces();
      const delim = this.src[this.pos] ?? '';
      if (delim === '\\') {
        this.pos += 1;
        const nextSym = this.src[this.pos++] ?? '';
        return `<mo>${escapeXml(nextSym)}</mo>`;
      }
      if (delim) {
        this.pos += 1;
        return delim === '.' ? '' : `<mo>${escapeXml(delim)}</mo>`;
      }
      return '';
    }

    if (name === 'begin') {
      const env = this.parseRawBraceText();
      const endTag = `\\end{${env}}`;
      const endIdx = this.src.indexOf(endTag, this.pos);
      const innerRaw =
        endIdx === -1 ? this.src.slice(this.pos) : this.src.slice(this.pos, endIdx);
      this.pos = endIdx === -1 ? this.src.length : endIdx + endTag.length;

      const rows = innerRaw
        .split('\\\\')
        .map((r) => r.trim())
        .filter(Boolean)
        .map((row) => {
          const cells = row
            .split('&')
            .map((cell) => `<mtd>${new LatexParser(cell).parseAll()}</mtd>`)
            .join('');
          return `<mtr>${cells}</mtr>`;
        })
        .join('');

      const table = `<mtable>${rows}</mtable>`;
      if (env === 'pmatrix') return `<mrow><mo>(</mo>${table}<mo>)</mo></mrow>`;
      if (env === 'bmatrix') return `<mrow><mo>[</mo>${table}<mo>]</mo></mrow>`;
      if (env === 'vmatrix') return `<mrow><mo>|</mo>${table}<mo>|</mo></mrow>`;
      return table;
    }

    if (LARGE_OPERATORS.has(name)) {
      const sym = GREEK_AND_SYMBOLS[name];
      return `<mo largeop="true">${sym}</mo>`;
    }

    if (FUNCTION_NAMES.has(name)) {
      return `<mi mathvariant="normal">${escapeXml(name)}</mi>`;
    }

    if (name in GREEK_AND_SYMBOLS) {
      const ch = GREEK_AND_SYMBOLS[name];
      const isLetter = /[α-ωΑ-Ω]/.test(ch);
      return isLetter ? `<mi>${ch}</mi>` : `<mo>${escapeXml(ch)}</mo>`;
    }

    return `<mi>${escapeXml(name)}</mi>`;
  }

  private parseAtom(): string {
    this.skipSpaces();
    if (this.pos >= this.src.length) return '';

    const ch = this.src[this.pos];
    if (ch === '{') {
      return this.parseGroup();
    }
    if (ch === '\\') {
      return this.parseCommand();
    }
    if (/[0-9]/.test(ch)) {
      let num = '';
      while (this.pos < this.src.length && /[0-9.]/.test(this.src[this.pos])) {
        num += this.src[this.pos++];
      }
      return `<mn>${escapeXml(num)}</mn>`;
    }
    if (/[A-Za-z]/.test(ch)) {
      this.pos += 1;
      return `<mi>${escapeXml(ch)}</mi>`;
    }
    this.pos += 1;
    return `<mo>${escapeXml(ch)}</mo>`;
  }

  private parseFactor(): string {
    const base = this.parseAtom();
    if (!base) return '';

    let sub: string | null = null;
    let sup: string | null = null;

    while (true) {
      const next = this.peek();
      if (next === '_' && sub === null) {
        this.pos += 1;
        sub = this.parseGroup();
      } else if (next === '^' && sup === null) {
        this.pos += 1;
        sup = this.parseGroup();
      } else {
        break;
      }
    }

    if (sub !== null && sup !== null) {
      const tag = base.includes('largeop="true"') ? 'munderover' : 'msubsup';
      return `<${tag}>${base}${sub}${sup}</${tag}>`;
    }
    if (sub !== null) {
      return `<msub>${base}${sub}</msub>`;
    }
    if (sup !== null) {
      return `<msup>${base}${sup}</msup>`;
    }
    return base;
  }

  private parseSequence(stopChar?: string): string {
    const parts: string[] = [];
    while (this.pos < this.src.length) {
      this.skipSpaces();
      if (this.pos >= this.src.length) break;
      if (stopChar && this.src[this.pos] === stopChar) break;
      const before = this.pos;
      const factor = this.parseFactor();
      if (factor) parts.push(factor);
      if (this.pos === before) {
        this.pos += 1;
      }
    }
    return parts.join('');
  }

  parseAll(): string {
    return this.parseSequence();
  }
}

/**
 * Render LaTeX math into KaTeX-compatible MathML inside a `.katex-rendered` wrapper.
 */
export function renderLatexToMathML(latex: string, displayMode: boolean): string {
  const trimmed = latex.trim();
  if (!trimmed) return '';
  const body = new LatexParser(trimmed).parseAll();
  const displayAttr = displayMode ? 'block' : 'inline';
  return `<math xmlns="http://www.w3.org/1998/Math/MathML" display="${displayAttr}"><mrow>${body}</mrow></math>`;
}
