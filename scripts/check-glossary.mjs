/**
 * Mechanical check for GLOSSARY.md `_Avoid_` terminology violations across
 * frontend (TypeScript/JavaScript), backend (Rust), and E2E test sources.
 */

import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const SOURCE_ROOTS = ['frontend/src', 'src-tauri/src', 'src-tauri/tests'];
const SOURCE_EXTENSIONS = new Set(['.ts', '.tsx', '.js', '.jsx', '.mjs', '.cjs', '.rs']);

/**
 * Matching policy per `_Avoid_` token:
 * - `skip`: generic English/platform word handled by reviewer judgement (CODING_STANDARDS.md).
 * - `exact-word`: exact-case standalone word only (avoids DOM `document`, `../types/ipc`, `toBeInTheDocument`, etc.).
 * - `exact-subtoken`: exact-case standalone word or CamelCase/UPPER_SNAKE segment (e.g. `IPC`, `TauriIPC`, `IPC_CHANNEL`).
 * - `ci-word`: case-insensitive standalone word (avoids `useMemo`, `repo_root`, `localStorage`).
 * - `ci-subtoken`: case-insensitive standalone word or CamelCase/snake_case sub-token.
 */
const TOKEN_POLICIES = new Map([
  // Judgement-call exclusions (documented in CODING_STANDARDS.md)
  ['entry', 'skip'],
  ['layout', 'skip'],
  ['card', 'skip'],
  ['block', 'skip'],
  ['panel', 'skip'],
  ['component', 'skip'],
  ['Commands', 'skip'],
  // Exact-case standalone words
  ['Document', 'exact-word'],
  ['I18n', 'exact-word'],
  ['Position', 'exact-word'],
  // Exact-case sub-token matching
  ['IPC', 'exact-subtoken'],
  // Case-insensitive sub-token matching for unambiguous single-word synonyms
  ['Dashboard', 'ci-subtoken'],
  ['Tile', 'ci-subtoken'],
  ['Shaper', 'ci-subtoken'],
]);

const STANDALONE_IGNORE_RE = /^\s*(?:\/\/|#|\/\*)\s*glossary-ignore:\s*\S+/;
const INLINE_IGNORE_RE = /(?:\/\/|#|\/\*)\s*glossary-ignore:\s*\S+/;

function splitIdentifierParts(identifier) {
  const parts = [];
  for (const underscoreSeg of identifier.split('_')) {
    if (!underscoreSeg) continue;
    const camelSplit = underscoreSeg
      .replace(/([a-z0-9])([A-Z])/g, '$1 $2')
      .replace(/([A-Z]+)([A-Z][a-z])/g, '$1 $2')
      .split(' ');
    for (const part of camelSplit) {
      if (part) parts.push(part);
    }
  }
  return parts;
}

function tokenizeWord(word) {
  const parts = splitIdentifierParts(word);
  return {
    raw: word,
    lower: word.toLowerCase(),
    parts,
    partsLower: parts.map((p) => p.toLowerCase()),
  };
}

function resolvePolicy(token) {
  const explicit = TOKEN_POLICIES.get(token);
  if (explicit) return explicit;
  // Compound PascalCase tokens (2+ uppercase starts, e.g. ParsedMarkdown, BackendAPI, FontStack)
  return /[A-Z].*[A-Z]/.test(token) ? 'ci-subtoken' : 'ci-word';
}

function compileAvoidChecks(rules) {
  const checks = [];
  for (const rule of rules) {
    for (const token of rule.avoid) {
      const policy = resolvePolicy(token);
      if (policy === 'skip') continue;
      checks.push({
        canonical: rule.term,
        token,
        tokenLower: token.toLowerCase(),
        tokenParts: splitIdentifierParts(token).map((p) => p.toLowerCase()),
        policy,
      });
    }
  }
  return checks;
}

function wordMatchesCheck(wordToken, check) {
  switch (check.policy) {
    case 'exact-word':
      return wordToken.raw === check.token;
    case 'exact-subtoken':
      return wordToken.raw === check.token || wordToken.parts.includes(check.token);
    case 'ci-word':
      return wordToken.lower === check.tokenLower;
    case 'ci-subtoken': {
      if (wordToken.lower === check.tokenLower) return true;
      const needle = check.tokenParts;
      const haystack = wordToken.partsLower;
      if (needle.length === 1) return haystack.includes(needle[0]);
      for (let i = 0; i <= haystack.length - needle.length; i += 1) {
        if (needle.every((part, idx) => haystack[i + idx] === part)) return true;
      }
      return false;
    }
    default:
      return false;
  }
}

/**
 * Parse canonical terms and their `_Avoid_` token lists from `GLOSSARY.md`.
 *
 * @param {string} markdown
 * @returns {Array<{ term: string, avoid: string[] }>}
 */
export function parseGlossaryAvoidRules(markdown) {
  const rules = [];
  let currentTerm = null;

  for (const rawLine of markdown.split(/\r?\n/)) {
    const line = rawLine.trim();
    const termMatch = line.match(/^\*\*(.+?)\*\*\s*:$/);
    if (termMatch) {
      currentTerm = termMatch[1].trim();
      continue;
    }

    const avoidMatch = line.match(/^_Avoid_\s*:\s*(.+)$/);
    if (avoidMatch && currentTerm) {
      const avoid = avoidMatch[1]
        .split(',')
        .map((token) => token.trim())
        .filter(Boolean);
      rules.push({ term: currentTerm, avoid });
    }
  }

  return rules;
}

/**
 * Scan source text for `_Avoid_` token violations.
 *
 * @param {string} content
 * @param {string} filePath
 * @param {Array<{ term: string, avoid: string[] }>} rules
 * @returns {Array<{ file: string, line: number, column: number, token: string, match: string, canonical: string }>}
 */
export function checkSourceContent(content, filePath, rules) {
  const checks = compileAvoidChecks(rules);
  const lines = content.split(/\r?\n/);
  const violations = [];
  const wordRegex = /[A-Za-z0-9_]+/g;

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    const prevLine = i > 0 ? lines[i - 1] : '';
    if (INLINE_IGNORE_RE.test(line) || STANDALONE_IGNORE_RE.test(prevLine)) {
      continue;
    }

    wordRegex.lastIndex = 0;
    let match;
    while ((match = wordRegex.exec(line)) !== null) {
      const wordToken = tokenizeWord(match[0]);

      for (const check of checks) {
        if (wordMatchesCheck(wordToken, check)) {
          violations.push({
            file: filePath,
            line: i + 1,
            column: match.index + 1,
            token: check.token,
            match: wordToken.raw,
            canonical: check.canonical,
          });
        }
      }
    }
  }

  return violations;
}

function isCheckableSourceFile(relPath) {
  const normalized = relPath.split(path.sep).join('/');
  const inRoot = SOURCE_ROOTS.some((root) => normalized.startsWith(`${root}/`));
  if (!inRoot) return false;
  return SOURCE_EXTENSIONS.has(path.extname(normalized));
}

export function collectSourceFiles(repoRoot, explicitPaths = []) {
  if (explicitPaths.length > 0) {
    return explicitPaths
      .map((p) => path.relative(repoRoot, path.resolve(repoRoot, p)).split(path.sep).join('/'))
      .filter((rel) => isCheckableSourceFile(rel) && fs.existsSync(path.join(repoRoot, rel)));
  }

  const collected = [];
  function walk(absDir) {
    if (!fs.existsSync(absDir)) return;
    for (const entry of fs.readdirSync(absDir, { withFileTypes: true })) {
      const absPath = path.join(absDir, entry.name);
      if (entry.isDirectory()) {
        walk(absPath);
      } else {
        const rel = path.relative(repoRoot, absPath).split(path.sep).join('/');
        if (isCheckableSourceFile(rel)) {
          collected.push(rel);
        }
      }
    }
  }

  for (const root of SOURCE_ROOTS) {
    walk(path.join(repoRoot, root));
  }
  return collected.sort();
}

function main() {
  const repoRoot = process.cwd();
  const glossaryPath = path.join(repoRoot, 'GLOSSARY.md');
  if (!fs.existsSync(glossaryPath)) {
    console.error('GLOSSARY.md not found at repo root.');
    process.exit(1);
  }

  const rules = parseGlossaryAvoidRules(fs.readFileSync(glossaryPath, 'utf8'));
  const files = collectSourceFiles(repoRoot, process.argv.slice(2));
  const allViolations = [];

  for (const relPath of files) {
    const content = fs.readFileSync(path.join(repoRoot, relPath), 'utf8');
    allViolations.push(...checkSourceContent(content, relPath, rules));
  }

  if (allViolations.length > 0) {
    for (const v of allViolations) {
      console.error(
        `${v.file}:${v.line}:${v.column}  avoid "${v.match}" (use "${v.canonical}" per GLOSSARY.md)`,
      );
    }
    console.error(
      `\nGlossary check failed: ${allViolations.length} violation(s) across ${files.length} file(s).`,
    );
    process.exit(1);
  }

  console.log(`Glossary check passed (${files.length} files scanned).`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
