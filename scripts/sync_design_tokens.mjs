#!/usr/bin/env node
/**
 * 从单一事实来源 design/tokens.json 同步生成：
 *   1. app/lib/app/theme/design_tokens.g.dart (Flutter App & LAN Web 控制台共享令牌)
 *   2. web/src/tokens.css (官网 Web CSS Custom Properties)
 *
 * 用法：
 *   node scripts/sync_design_tokens.mjs          # 重新生成目标文件
 *   node scripts/sync_design_tokens.mjs --check  # 仅校验产物是否与 tokens.json 一致
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');
const tokensPath = path.join(rootDir, 'design', 'tokens.json');
const dartOutPath = path.join(rootDir, 'app', 'lib', 'app', 'theme', 'design_tokens.g.dart');
const cssOutPath = path.join(rootDir, 'web', 'src', 'tokens.css');

const tokens = JSON.parse(fs.readFileSync(tokensPath, 'utf8'));
const checkOnly = process.argv.includes('--check');

function camelToKebab(str) {
  return str.replace(/([a-z0-9])([A-Z])/g, '$1-$2').toLowerCase();
}

function toDartColor(value) {
  if (typeof value !== 'string') {
    throw new Error(`Unsupported color token value: ${value}`);
  }
  const hexMatch = value.match(/^#([0-9a-fA-F]{6})$/);
  if (hexMatch) {
    return `Color(0xFF${hexMatch[1].toUpperCase()})`;
  }
  const rgbaMatch = value.match(
    /^rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*([0-9.]+)\s*\)$/,
  );
  if (rgbaMatch) {
    const [, r, g, b, a] = rgbaMatch;
    const alphaByte = Math.round(parseFloat(a) * 255)
      .toString(16)
      .padLeft?.(2, '0') ?? Math.round(parseFloat(a) * 255).toString(16).padStart(2, '0');
    const rr = Number(r).toString(16).padStart(2, '0');
    const gg = Number(g).toString(16).padStart(2, '0');
    const bb = Number(b).toString(16).padStart(2, '0');
    return `Color(0x${alphaByte.toUpperCase()}${rr.toUpperCase()}${gg.toUpperCase()}${bb.toUpperCase()})`;
  }
  throw new Error(`Unrecognized color format: ${value}`);
}

function buildCssContent() {
  const lines = [
    '/* GENERATED FROM design/tokens.json - DO NOT EDIT DIRECTLY. */',
    '/* Run: node scripts/sync_design_tokens.mjs */',
    '',
    ':root {',
    '  color-scheme: dark;',
  ];

  const emitGroup = (prefix, obj, unit = '') => {
    for (const [k, v] of Object.entries(obj)) {
      const name = `--ysp-${prefix}-${camelToKebab(k)}`;
      lines.push(`  ${name}: ${v}${unit};`);
    }
  };

  emitGroup('brand', tokens.brand);
  emitGroup('dark', tokens.dark);
  emitGroup('radius', tokens.radius, 'px');
  emitGroup('layout', tokens.layout, 'px');
  emitGroup('shadow', tokens.shadow);

  lines.push('');
  lines.push('  /* Semantic aliases (Netflix Obsidian Cinema) */');
  lines.push('  --bg: var(--ysp-dark-canvas);');
  lines.push('  --bg-elevated: var(--ysp-dark-surface);');
  lines.push('  --bg-subtle: var(--ysp-dark-surface-muted);');
  lines.push('  --bg-hover: var(--ysp-dark-surface-hover);');
  lines.push('  --bg-input: var(--ysp-dark-surface-input);');
  lines.push('  --bg-code: var(--ysp-dark-surface-code);');
  lines.push('  --text: var(--ysp-dark-text-primary);');
  lines.push('  --text-pure: var(--ysp-dark-text-pure);');
  lines.push('  --text-secondary: var(--ysp-dark-text-secondary);');
  lines.push('  --text-muted: var(--ysp-dark-text-muted);');
  lines.push('  --text-on-light: var(--ysp-dark-text-on-light);');
  lines.push('  --border: var(--ysp-dark-border);');
  lines.push('  --border-subtle: var(--ysp-dark-border-subtle);');
  lines.push('  --border-strong: var(--ysp-dark-border-strong);');
  lines.push('  --border-hover: var(--ysp-dark-border-hover);');
  lines.push('  --border-glass: var(--ysp-dark-border-glass);');
  lines.push('  --scrim-glass: var(--ysp-dark-scrim-glass);');
  lines.push('  --scrim-badge: var(--ysp-dark-scrim-badge);');
  lines.push('  --scrim-backdrop: var(--ysp-dark-scrim-backdrop);');
  lines.push('  --primary: var(--ysp-brand-accent);');
  lines.push('  --primary-hover: var(--ysp-brand-accent-hover);');
  lines.push('  --primary-soft: var(--ysp-brand-accent-soft);');
  lines.push('  --primary-glow: var(--ysp-brand-accent-glow);');
  lines.push('  --accent: var(--ysp-brand-accent);');
  lines.push('  --success: var(--ysp-dark-success);');
  lines.push('  --success-soft: var(--ysp-dark-success-soft);');
  lines.push('  --warning: var(--ysp-dark-warning);');
  lines.push('  --warning-soft: var(--ysp-dark-warning-soft);');
  lines.push('  --danger: var(--ysp-dark-danger);');
  lines.push('  --danger-soft: var(--ysp-dark-danger-soft);');
  lines.push('  --shadow-sm: var(--ysp-shadow-sm);');
  lines.push('  --shadow-md: var(--ysp-shadow-md);');
  lines.push('  --shadow-cinema: var(--ysp-shadow-cinema);');
  lines.push('  --radius-xs: var(--ysp-radius-xs);');
  lines.push('  --radius-sm: var(--ysp-radius-sm);');
  lines.push('  --radius-md: var(--ysp-radius-md);');
  lines.push('  --radius-lg: var(--ysp-radius-lg);');
  lines.push('  --layout-page-max: var(--ysp-layout-page-max-width);');
  lines.push('}');
  lines.push('');

  return lines.join('\n');
}

function buildDartContent() {
  const lines = [
    '// GENERATED FROM design/tokens.json - DO NOT EDIT DIRECTLY.',
    '// Run: node scripts/sync_design_tokens.mjs',
    '',
    "import 'dart:ui' show Color;",
    '',
    '/// 全平台统一 Design Tokens（与 web/src/tokens.css 源自同一份 design/tokens.json）。',
    'abstract final class YspTokens {',
    '  // --- Brand ---',
  ];

  for (const [k, v] of Object.entries(tokens.brand)) {
    const cap = k[0].toUpperCase() + k.slice(1);
    lines.push(`  static const Color brand${cap} = ${toDartColor(v)};`);
  }

  lines.push('');
  lines.push('  // --- Dark (Obsidian Cinema) ---');
  for (const [k, v] of Object.entries(tokens.dark)) {
    const cap = k[0].toUpperCase() + k.slice(1);
    lines.push(`  static const Color dark${cap} = ${toDartColor(v)};`);
  }

  lines.push('');
  lines.push('  // --- Light (Mobile Studio Light) ---');
  for (const [k, v] of Object.entries(tokens.light)) {
    const cap = k[0].toUpperCase() + k.slice(1);
    lines.push(`  static const Color light${cap} = ${toDartColor(v)};`);
  }

  lines.push('');
  lines.push('  // --- Radius ---');
  for (const [k, v] of Object.entries(tokens.radius)) {
    const cap = k[0].toUpperCase() + k.slice(1);
    lines.push(`  static const double radius${cap} = ${Number(v).toFixed(1)};`);
  }

  lines.push('');
  lines.push('  // --- Layout ---');
  for (const [k, v] of Object.entries(tokens.layout)) {
    const cap = k[0].toUpperCase() + k.slice(1);
    lines.push(`  static const double layout${cap} = ${Number(v).toFixed(1)};`);
  }

  lines.push('');
  lines.push('  // --- Raw CSS hex / rgba strings for embedded LAN Web Console ---');
  lines.push(`  static const String hexDarkCanvas = '${tokens.dark.canvas}';`);
  lines.push(`  static const String hexBrandAccent = '${tokens.brand.accent}';`);
  lines.push("  static const String lanCssRootVars = '''");
  lines.push('    :root {');
  lines.push('      color-scheme: dark;');
  lines.push(`      --bg: ${tokens.dark.canvas};`);
  lines.push(`      --surface: ${tokens.dark.surface};`);
  lines.push(`      --surface-2: ${tokens.dark.surfaceMuted};`);
  lines.push(`      --surface-input: ${tokens.dark.surfaceInput};`);
  lines.push(`      --surface-hover: ${tokens.dark.surfaceHover};`);
  lines.push(`      --border: ${tokens.dark.border};`);
  lines.push(`      --border-glass: ${tokens.dark.borderGlass};`);
  lines.push(`      --border-hover: ${tokens.dark.borderHover};`);
  lines.push(`      --text: ${tokens.dark.textPrimary};`);
  lines.push(`      --text-pure: ${tokens.dark.textPure};`);
  lines.push(`      --text-on-light: ${tokens.dark.textOnLight};`);
  lines.push(`      --muted: ${tokens.dark.textMuted};`);
  lines.push(`      --accent: ${tokens.brand.accent};`);
  lines.push(`      --accent-hover: ${tokens.brand.accentHover};`);
  lines.push(`      --accent-soft: ${tokens.brand.accentSoft};`);
  lines.push(`      --scrim-glass: ${tokens.dark.scrimGlass};`);
  lines.push(`      --scrim-badge: ${tokens.dark.scrimBadge};`);
  lines.push(`      --ok: ${tokens.dark.success};`);
  lines.push(`      --warn: ${tokens.dark.warning};`);
  lines.push(`      --radius-xs: ${tokens.radius.xs}px;`);
  lines.push(`      --radius: ${tokens.radius.sm}px;`);
  lines.push(`      --radius-md: ${tokens.radius.md}px;`);
  lines.push("    }''';");
  lines.push('}');
  lines.push('');

  return lines.join('\n');
}

const targets = [
  { path: dartOutPath, content: buildDartContent() },
  { path: cssOutPath, content: buildCssContent() },
];

let outOfSync = false;
for (const t of targets) {
  const rel = path.relative(rootDir, t.path);
  const existing = fs.existsSync(t.path) ? fs.readFileSync(t.path, 'utf8') : null;
  if (checkOnly) {
    if (existing !== t.content) {
      console.error(`[OUT OF SYNC] ${rel} does not match design/tokens.json`);
      outOfSync = true;
    } else {
      console.log(`[OK] ${rel}`);
    }
  } else {
    fs.mkdirSync(path.dirname(t.path), { recursive: true });
    fs.writeFileSync(t.path, t.content, 'utf8');
    console.log(`[GENERATED] ${rel}`);
  }
}

if (checkOnly && outOfSync) {
  process.exit(1);
}
