#!/usr/bin/env node
// 猿视频 YSP-v2 源仓库索引构建与一致性校验脚本（零外部依赖，仅使用 Node 内置模块）
// 用法：
//   node tools/build_registry.mjs          -> 校验 demos/*.ysp.json 并生成或更新 registry/index.json
//   node tools/build_registry.mjs --check  -> 仅校验源文件合法性与现有 registry/index.json 的 SHA-256 一致性（供 CI 使用）

import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

// 解析当前脚本所在目录与 sources 根目录
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const SOURCES_ROOT = path.resolve(__dirname, '..');
const DEMOS_DIR = path.join(SOURCES_ROOT, 'demos');
const REGISTRY_DIR = path.join(SOURCES_ROOT, 'registry');
const REGISTRY_PATH = path.join(REGISTRY_DIR, 'index.json');

// 与 packages/ysp_protocol 严格对齐的校验常量
const ID_PATTERN = /^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$/;
const SEMVER_PATTERN = /^v?\d+(?:\.\d+)?(?:\.\d+)?(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$/;
const SHA256_PATTERN = /^[a-fA-F0-9]{64}$/;
const VALID_ENGINES = new Set(['catalog', 'cms', 'rule', 'js', 'legacyJsV1']);
const VALID_CAPABILITIES = new Set([
  'home',
  'search',
  'filter',
  'detail',
  'play',
  'shortFeed',
  'danmaku',
  'creator',
  'download',
  'sniff',
]);
const VALID_LAYOUT_HINTS = new Set([
  'posterGrid',
  'landscapeGrid',
  'waterfall',
  'bannerCarousel',
  'horizontalRail',
  'shortFeed',
  'compactList',
]);

// 合规红线关键字巡检（禁止出现私服/涉黄赌毒等不合规内容）
const FORBIDDEN_PATTERNS = [
  /tiwei\.top/i,
  /第一滴血|击杀|连杀|嗜血|爆头/i,
];

// 默认推荐公开镜像前缀（与客户端默认配置保持一致）
const DEFAULT_MIRRORS = [
  'https://mirror.ghproxy.com/',
  'https://ghfast.top/',
];

/**
 * 判断字符串是否为合法 HTTP/HTTPS URL
 * @param {string} value 待校验地址
 * @returns {boolean} 是否合法
 */
function isValidHttpUrl(value) {
  if (typeof value !== 'string' || !value.trim()) {
    return false;
  }
  try {
    const parsed = new URL(value.trim());
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

/**
 * 递归检查清单内部出现的 HTTP URL 与布局提示枚举，确保结构洁净合规
 * @param {unknown} node 当前遍历节点
 * @param {string} fileLabel 文件标识
 * @param {string[]} errors 错误收集数组
 */
function inspectNestedFields(node, fileLabel, errors) {
  if (Array.isArray(node)) {
    for (const item of node) {
      inspectNestedFields(item, fileLabel, errors);
    }
    return;
  }
  if (!node || typeof node !== 'object') {
    if (typeof node === 'string') {
      for (const pattern of FORBIDDEN_PATTERNS) {
        if (pattern.test(node)) {
          errors.push(`${fileLabel}: 检测到不合规关键字 (${pattern})`);
        }
      }
    }
    return;
  }

  for (const [key, val] of Object.entries(node)) {
    if (key === 'layoutHint' && typeof val === 'string') {
      if (!VALID_LAYOUT_HINTS.has(val)) {
        errors.push(`${fileLabel}: layoutHint 值 "${val}" 不在协议枚举范围内`);
      }
    }
    if (
      (key === 'url' ||
        key === 'icon' ||
        key === 'homepage' ||
        key === 'scriptUrl' ||
        key === 'updateUrl' ||
        key === 'apiBase' ||
        key === 'catalogUrl' ||
        key === 'm3uUrl' ||
        key === 'originUrl' ||
        key === 'pageUrl') &&
      typeof val === 'string' &&
      val.trim() !== ''
    ) {
      // 允许模板中的占位变量（如 {{id}}），但域名与协议头必须合法
      const sanitized = val.replace(/\{\{[^}]+\}\}/g, 'placeholder');
      if (!isValidHttpUrl(sanitized)) {
        errors.push(`${fileLabel}: 字段 ${key} 包含非法 URL "${val}"`);
      }
    }
    inspectNestedFields(val, fileLabel, errors);
  }
}

/**
 * 校验单个 YSP-v2 源清单文件
 * @param {Record<string, unknown>} manifest 解析后的 JSON 对象
 * @param {string} rawText 原始文本
 * @param {string} fileName 文件名
 * @returns {{ errors: string[], warnings: string[] }} 校验结果
 */
function validateSourceManifest(manifest, rawText, fileName) {
  const errors = [];
  const warnings = [];

  if (!manifest || typeof manifest !== 'object' || Array.isArray(manifest)) {
    errors.push(`${fileName}: 根节点必须是 JSON 对象`);
    return { errors, warnings };
  }

  const id = typeof manifest.id === 'string' ? manifest.id.trim() : '';
  if (!id) {
    errors.push(`${fileName}: 缺少必填字段 id`);
  } else if (!ID_PATTERN.test(id)) {
    errors.push(`${fileName}: id "${id}" 格式无效（仅允许 2-64 位字母、数字、点、下划线和横线）`);
  }

  const name = typeof manifest.name === 'string' ? manifest.name.trim() : '';
  if (!name) {
    errors.push(`${fileName}: 缺少必填字段 name`);
  }

  const version = typeof manifest.version === 'string' ? manifest.version.trim() : '';
  if (!version || !SEMVER_PATTERN.test(version)) {
    errors.push(`${fileName}: version "${version}" 不符合 SemVer 规范`);
  }

  const engineType = typeof manifest.engineType === 'string' ? manifest.engineType.trim() : '';
  if (!VALID_ENGINES.has(engineType)) {
    errors.push(`${fileName}: 不支持的 engineType "${engineType}"`);
  }

  if (manifest.sha256 != null) {
    if (typeof manifest.sha256 !== 'string' || !SHA256_PATTERN.test(manifest.sha256)) {
      errors.push(`${fileName}: sha256 必须是 64 位十六进制字符串`);
    }
  }

  if (manifest.capabilities != null) {
    if (!Array.isArray(manifest.capabilities)) {
      errors.push(`${fileName}: capabilities 必须是数组`);
    } else {
      for (const cap of manifest.capabilities) {
        if (typeof cap !== 'string' || !VALID_CAPABILITIES.has(cap)) {
          errors.push(`${fileName}: 未知的能力标签 "${String(cap)}"`);
        }
      }
    }
  } else {
    warnings.push(`${fileName}: 未声明 capabilities，客户端将采用默认能力集`);
  }

  const config = manifest.config && typeof manifest.config === 'object' ? manifest.config : {};
  switch (engineType) {
    case 'catalog': {
      const hasInline =
        Array.isArray(config.tabs) ||
        Array.isArray(config.sections) ||
        Array.isArray(config.items);
      const hasRemote =
        (typeof config.catalogUrl === 'string' && config.catalogUrl.trim() !== '') ||
        (typeof config.m3uUrl === 'string' && config.m3uUrl.trim() !== '');
      if (!hasInline && !hasRemote) {
        errors.push(`${fileName}: catalog 引擎必须在 config 中提供 tabs/sections/items 或 catalogUrl/m3uUrl`);
      }
      break;
    }
    case 'cms': {
      if (typeof config.apiBase !== 'string' || !config.apiBase.trim()) {
        errors.push(`${fileName}: cms 引擎必须在 config.apiBase 中填写采集接口地址`);
      }
      break;
    }
    case 'rule': {
      const hasHome = config.home && typeof config.home === 'object';
      const hasSearch = config.search && typeof config.search === 'object';
      if (!hasHome && !hasSearch) {
        errors.push(`${fileName}: rule 引擎必须在 config 中至少定义 home 或 search 规则`);
      }
      break;
    }
    case 'js':
    case 'legacyJsV1': {
      const hasCode = typeof manifest.scriptCode === 'string' && manifest.scriptCode.trim() !== '';
      const hasUrl = typeof manifest.scriptUrl === 'string' && manifest.scriptUrl.trim() !== '';
      if (!hasCode && !hasUrl) {
        errors.push(`${fileName}: ${engineType} 引擎必须提供 scriptCode 或 scriptUrl`);
      }
      break;
    }
  }

  // 检查全部嵌套字段 URL 与合规性
  inspectNestedFields(manifest, fileName, errors);

  for (const pattern of FORBIDDEN_PATTERNS) {
    if (pattern.test(rawText)) {
      errors.push(`${fileName}: 原文包含禁止关键字 (${pattern})`);
    }
  }

  return { errors, warnings };
}

/**
 * 计算 Buffer 的小写 SHA-256 摘要
 * @param {Buffer} buffer 文件原始字节
 * @returns {string} 64 位小写十六进制哈希
 */
function computeSha256(buffer) {
  return crypto.createHash('sha256').update(buffer).digest('hex');
}

/**
 * 读取 demos 目录下全部 *.ysp.json 文件并生成标准源条目列表
 */
function collectDemoEntries() {
  if (!fs.existsSync(DEMOS_DIR)) {
    throw new Error(`找不到示例源目录: ${DEMOS_DIR}`);
  }

  const files = fs
    .readdirSync(DEMOS_DIR)
    .filter((name) => name.endsWith('.ysp.json'))
    .sort((a, b) => a.localeCompare(b, 'en'));

  if (files.length === 0) {
    throw new Error(`目录 ${DEMOS_DIR} 中未找到任何 *.ysp.json 文件`);
  }

  const allErrors = [];
  const allWarnings = [];
  const seenIds = new Set();
  const entries = [];

  for (const fileName of files) {
    const filePath = path.join(DEMOS_DIR, fileName);
    const buffer = fs.readFileSync(filePath);
    const rawText = buffer.toString('utf8');

    let parsed;
    try {
      parsed = JSON.parse(rawText);
    } catch (err) {
      allErrors.push(`${fileName}: JSON 解析失败 (${err.message})`);
      continue;
    }

    const { errors, warnings } = validateSourceManifest(parsed, rawText, fileName);
    allErrors.push(...errors);
    allWarnings.push(...warnings);

    if (typeof parsed.id === 'string') {
      if (seenIds.has(parsed.id)) {
        allErrors.push(`${fileName}: 存在重复源 ID "${parsed.id}"`);
      }
      seenIds.add(parsed.id);
    }

    const digest = computeSha256(buffer);
    const entry = {
      id: parsed.id,
      name: parsed.name,
      version: parsed.version,
      engineType: parsed.engineType,
      url: `demos/${fileName}`,
      sha256: digest,
      ...(parsed.icon ? { icon: parsed.icon } : {}),
      description: typeof parsed.description === 'string' ? parsed.description : '',
      tags: Array.isArray(parsed.tags) ? parsed.tags : [],
      nsfw: Boolean(parsed.nsfw),
      capabilities: Array.isArray(parsed.capabilities) ? parsed.capabilities : [],
      ...(parsed.minAppVersion ? { minAppVersion: parsed.minAppVersion } : {}),
    };
    entries.push(entry);
  }

  // 顺便检查 demos/*.js 参考脚本的合规性，确保无违规域名或关键字
  const jsFiles = fs
    .readdirSync(DEMOS_DIR)
    .filter((name) => name.endsWith('.js'))
    .sort((a, b) => a.localeCompare(b, 'en'));
  for (const jsFile of jsFiles) {
    const jsText = fs.readFileSync(path.join(DEMOS_DIR, jsFile), 'utf8');
    for (const pattern of FORBIDDEN_PATTERNS) {
      if (pattern.test(jsText)) {
        allErrors.push(`${jsFile}: 脚本包含禁止关键字 (${pattern})`);
      }
    }
  }

  return { entries, allErrors, allWarnings };
}

/**
 * 构造确定性 RepositoryManifest 内容（用于生成与 --check 比对）
 * @param {Array<Record<string, unknown>>} entries 源索引条目列表
 * @param {string} updatedAt 时间戳
 */
function buildManifestObject(entries, updatedAt) {
  return {
    id: 'yuansp.official.demos',
    name: '猿视频示例与模板',
    description:
      '包含开放电影、短视频和公开 HLS / DASH 测试流，以及 MacCMS、声明式规则和 JavaScript 模板。',
    author: 'yuansp',
    homepage: 'https://github.com/firmianaQ/yuansp',
    updatedAt,
    mirrors: DEFAULT_MIRRORS,
    sources: entries,
  };
}

/**
 * 提取除 updatedAt 以外的稳定结构用于一致性比对
 */
function stripUpdatedAt(manifest) {
  const { updatedAt: _ignored, ...rest } = manifest;
  return rest;
}

function main() {
  const isCheckMode = process.argv.includes('--check');
  const { entries, allErrors, allWarnings } = collectDemoEntries();

  for (const warn of allWarnings) {
    console.warn(`[警告] ${warn}`);
  }

  if (allErrors.length > 0) {
    console.error('[失败] 源清单校验未通过，共发现以下错误：');
    for (const err of allErrors) {
      console.error(`  - ${err}`);
    }
    process.exit(1);
  }

  if (isCheckMode) {
    if (!fs.existsSync(REGISTRY_PATH)) {
      console.error(`[失败] 缺少索引文件: ${REGISTRY_PATH}，请先运行 node tools/build_registry.mjs`);
      process.exit(1);
    }

    let current;
    try {
      current = JSON.parse(fs.readFileSync(REGISTRY_PATH, 'utf8'));
    } catch (err) {
      console.error(`[失败] registry/index.json JSON 解析失败: ${err.message}`);
      process.exit(1);
    }

    if (!current.updatedAt || Number.isNaN(Date.parse(current.updatedAt))) {
      console.error('[失败] registry/index.json 缺少有效的 ISO 8601 updatedAt 时间戳');
      process.exit(1);
    }

    const expected = buildManifestObject(entries, current.updatedAt);
    const actualCanonical = JSON.stringify(stripUpdatedAt(current), null, 2);
    const expectedCanonical = JSON.stringify(stripUpdatedAt(expected), null, 2);

    if (actualCanonical !== expectedCanonical) {
      console.error('[失败] registry/index.json 与当前 demos/*.ysp.json 内容或 SHA-256 不一致！');
      console.error('请执行 `cd sources && node tools/build_registry.mjs` 重新生成索引后提交。');
      process.exit(1);
    }

    console.log(`[通过] 已核验 ${entries.length} 个源清单，registry/index.json 结构与 SHA-256 摘要完全一致。`);
    return;
  }

  fs.mkdirSync(REGISTRY_DIR, { recursive: true });

  // 若内容未发生变化则沿用原 updatedAt，保持重复执行幂等性
  let nextUpdatedAt = new Date().toISOString();
  if (fs.existsSync(REGISTRY_PATH)) {
    try {
      const existing = JSON.parse(fs.readFileSync(REGISTRY_PATH, 'utf8'));
      const existingStable = JSON.stringify(stripUpdatedAt(existing), null, 2);
      const candidateStable = JSON.stringify(stripUpdatedAt(buildManifestObject(entries, '')), null, 2);
      if (existingStable === candidateStable && typeof existing.updatedAt === 'string') {
        nextUpdatedAt = existing.updatedAt;
      }
    } catch {
      // 旧文件损坏时直接覆盖生成新时间戳
    }
  }

  const output = buildManifestObject(entries, nextUpdatedAt);
  fs.writeFileSync(REGISTRY_PATH, JSON.stringify(output, null, 2) + '\n', 'utf8');
  console.log(`[成功] 已生成 ${REGISTRY_PATH}（共收录 ${entries.length} 个源）：`);
  for (const item of entries) {
    console.log(`  - ${item.id} (${item.engineType} v${item.version}) SHA-256=${item.sha256.slice(0, 12)}...`);
  }
}

main();
