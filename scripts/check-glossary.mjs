/**
 * Mechanical check for GLOSSARY.md `_Avoid_` terminology violations across
 * Rust (`crates/kenarnevis-core`), Swift (`macos`) source/test files, and
 * Rust package manifests (`Cargo.toml`).
 */

import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const SOURCE_ROOTS = [
  'crates/kenarnevis-core/src',
  'crates/kenarnevis-core/tests',
  'macos/Sources',
  'macos/Tests',
];
const EXCLUDED_PREFIXES = [
  'macos/Sources/KenarNevisCoreFFI/',
  'macos/Sources/KenarNevisCoreBindings/',
  'macos/Sources/Generated/',
];
const SOURCE_EXTENSIONS = new Set(['.rs', '.swift']);

const TOKEN_POLICIES = new Map([
  ['IPC', 'exact-subtoken'],
  ['Canvas', 'exact-word'],
  ['Dashboard', 'ci-subtoken'],
  ['Widget', 'ci-subtoken'],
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

function isCargoManifest(normalized) {
  if (normalized === 'Cargo.toml') return true;
  if (!normalized.startsWith('crates/') || path.posix.basename(normalized) !== 'Cargo.toml') {
    return false;
  }
  return !normalized.split('/').includes('target');
}

function isCheckableSourceFile(relPath) {
  const normalized = relPath.split(path.sep).join('/');
  if (EXCLUDED_PREFIXES.some((prefix) => normalized.startsWith(prefix))) {
    return false;
  }
  if (isCargoManifest(normalized)) {
    return true;
  }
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

  const collected = new Set();
  function walk(absDir, { skipTarget = false, matcher = isCheckableSourceFile } = {}) {
    if (!fs.existsSync(absDir)) return;
    for (const entry of fs.readdirSync(absDir, { withFileTypes: true })) {
      if (entry.isDirectory() && skipTarget && entry.name === 'target') {
        continue;
      }
      const absPath = path.join(absDir, entry.name);
      if (entry.isDirectory()) {
        walk(absPath, { skipTarget, matcher });
      } else {
        const rel = path.relative(repoRoot, absPath).split(path.sep).join('/');
        if (matcher(rel)) {
          collected.add(rel);
        }
      }
    }
  }

  for (const root of SOURCE_ROOTS) {
    walk(path.join(repoRoot, root));
  }

  if (fs.existsSync(path.join(repoRoot, 'Cargo.toml'))) {
    collected.add('Cargo.toml');
  }
  walk(path.join(repoRoot, 'crates'), { skipTarget: true, matcher: isCargoManifest });

  return [...collected].sort();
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
