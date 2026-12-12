import {
  CAPABILITY_META,
  type LayoutHint,
  type SourceCapability,
  type SourceEngineType,
  type SourceManifest,
} from '../types.ts';
import { computeSha256Hex, escapeHtml, validateSourceManifest } from '../utils/validator.ts';

interface StudioCallbacks {
  onToast: (msg: string) => void;
}

// 模板仅使用保留的示例域名。
const ENGINE_PRESETS: Record<SourceEngineType, SourceManifest> = {
  catalog: {
    id: 'custom.catalog.demo',
    name: '我的片单',
    version: '1.0.0',
    protocolVersion: '2.0',
    author: 'community',
    description: '请添加自己的影片，或填写远程片单地址。',
    tags: ['片单'],
    nsfw: false,
    engineType: 'catalog',
    capabilities: ['home', 'detail', 'play'],
    config: {
      sections: [
        {
          id: 'default_sec',
          title: '我的影片',
          layoutHint: 'posterGrid',
          items: [],
        },
      ],
    },
  },
  cms: {
    id: 'custom.maccms.source',
    name: '自定义 MacCMS v10 源',
    version: '1.0.0',
    protocolVersion: '2.0',
    author: 'community',
    description: '标准苹果 CMS v10 采集接口源模板，使用前请替换 config.apiBase 为合法站点地址。',
    tags: ['MacCMS', '长视频'],
    nsfw: false,
    engineType: 'cms',
    capabilities: ['home', 'search', 'filter', 'detail', 'play'],
    config: {
      apiBase: 'https://example.org/api.php/provide/vod/',
      defaultParams: { ac: 'detail' },
      searchSupport: true,
      userAgent: 'YuanSP/2.0',
      routeFilter: {
        preferHls: true,
        exclude: [],
      },
    },
  },
  rule: {
    id: 'custom.rule.source',
    name: '自定义声明式抓取源',
    version: '1.0.0',
    protocolVersion: '2.0',
    author: 'community',
    description: '声明式 CSS / JSONPath / Regex 抓站模板，请替换为实际目标站点规则。',
    tags: ['声明式规则', '免代码'],
    nsfw: false,
    engineType: 'rule',
    capabilities: ['home', 'search', 'detail', 'play'],
    config: {
      baseUrl: 'https://example.org',
      home: {
        request: { url: 'https://example.org/list.json', method: 'GET' },
        layoutHint: 'posterGrid',
        list: { mode: 'jsonpath', selector: '$.data[*]' },
        fields: {
          id: { mode: 'jsonpath', selector: '$.id' },
          title: { mode: 'jsonpath', selector: '$.title' },
          cover: { mode: 'jsonpath', selector: '$.cover' },
        },
      },
      search: {
        request: { url: 'https://example.org/search?wd={{keyword}}', method: 'GET' },
        layoutHint: 'compactList',
        list: { mode: 'css', selector: '.result-item' },
        fields: {
          id: { mode: 'css', selector: 'a', attr: 'href' },
          title: { mode: 'css', selector: '.title' },
        },
      },
    },
  },
  js: {
    name: '我的 JavaScript 片单',
    protocolVersion: '2.0',
    description: '请将 example.org 替换为自己有权使用的媒体地址。',
    id: 'custom.js.source',
    version: '1.0.0',
    author: 'community',
    engineType: 'js',
    capabilities: ['home', 'search', 'detail', 'play'],
    config: {},
    scriptCode: `const film = {
  id: 'sample', title: '我的影片',
  cover: { url: 'https://example.org/cover.jpg' },
  detailTarget: { type: 'detail', id: 'sample' }
};
const episode = {
  id: 'episode-1', title: '正片',
  stream: { url: 'https://example.org/video.mp4', format: 'mp4' }
};
function getHomeTabs() {
  return [{ id: 'films', title: '我的片单', target: { type: 'category', id: 'films' } }];
}
function filmPage(page, matches) {
  const items = page === 1 && matches ? [film] : [];
  return { sections: [{ id: 'films', layoutHint: 'landscapeGrid', items }], hasMore: false };
}
function getSectionPage(targetJson, page, pageSize, filtersJson) {
  return filmPage(page, JSON.parse(targetJson).id === 'films' && pageSize > 0);
}
function search(keyword, page, filtersJson) {
  return filmPage(page, film.title.includes(keyword.trim()));
}
function getVideoDetail(targetJson) {
  if (JSON.parse(targetJson).id !== film.id) throw new Error('影片不存在');
  return { ...film, routes: [{ id: 'direct', name: 'MP4', episodes: [episode] }] };
}
function resolvePlayStream(episodeId, existingJson) {
  if (episodeId !== episode.id) throw new Error('剧集不存在');
  const existing = existingJson ? JSON.parse(existingJson) : null;
  return existing && existing.url ? existing : episode.stream;
}`,

  },
  legacyJsV1: {
    id: 'custom.legacy.v1',
    name: '旧版安卓 v1 兼容脚本源',
    version: '1.0.0',
    protocolVersion: '1.0',
    author: 'community',
    description: '仅演示旧版脚本的配置和列表入口，需自行补充内容。',
    tags: ['旧版兼容'],
    nsfw: false,
    engineType: 'legacyJsV1',
    capabilities: ['home'],
    config: {},
    scriptCode: `// 旧版安卓 lib-model 兼容脚本示例
function getModuleConfig() {
  return JSON.stringify({ mid: 'custom.legacy.v1', moduleName: '旧版兼容示例', version: '1.0.0' });
}
function getCommonList(params, page, pageSize) {
  return JSON.stringify([]);
}`,
  },
};

const JS_SNIPPETS = {
  httpGet: `async function readJson(url) {
  const response = await ysp.httpGet(url, { Accept: 'application/json' });
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw new Error(response.error || 'HTTP ' + response.statusCode);
  }
  return JSON.parse(response.body);
}`,
  httpRace: `async function readMirrorJson(urls) {
  const headers = { Accept: 'application/json' };
  // httpRace 只选择地址。全部探测失败时仍可能返回第一个地址。
  const url = await ysp.httpRace(urls, headers);
  if (!url) throw new Error('请提供候选地址');
  const response = await ysp.httpGet(url, headers);
  if (response.statusCode !== 200) throw new Error(response.error || 'HTTP ' + response.statusCode);
  return JSON.parse(response.body);
}`,
  base64: `async function encodeText(text) {
  return await ysp.crypto.base64Encode(text);
}`,
  kv: `async function saveLastCategory(id) {
  await ysp.kvSet('lastCategory', id);
  return await ysp.kvGet('lastCategory');
}`,
};

// 表单只接收能安全映射到输入框和复选框的值，错误原文保留在 JSON 编辑器。
function parseForForm(raw: string): SourceManifest {
  const value = JSON.parse(raw);
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('清单根节点必须是 JSON 对象');
  for (const key of ['id', 'name', 'version', 'author', 'engineType', 'description', 'scriptUrl', 'scriptCode', 'updateUrl']) {
    if (value[key] != null && typeof value[key] !== 'string') throw new Error(`${key} 必须是字符串`);
  }
  for (const key of ['tags', 'capabilities']) {
    const list = value[key];
    if (list != null && (!Array.isArray(list) || list.some((item: unknown) => typeof item !== 'string'))) {
      throw new Error(`${key} 必须是字符串数组`);
    }
  }
  if (value.config != null && (typeof value.config !== 'object' || Array.isArray(value.config))) {
    throw new Error('config 必须是 JSON 对象');
  }
  return value;
}

/**
 * 渲染 YSP-v2 源可视化生成器与实时校验工坊
 */
export function renderStudioView(
  callbacks: StudioCallbacks
): HTMLElement {
  const root = document.createElement('div');

  let manifest: SourceManifest = structuredClone(ENGINE_PRESETS.catalog);
  let jsonParseError = '';
  let revision = 0;

  const updateValidationUi = async () => {
    const current = ++revision;
    const rawJson = editorEl.value;
    const statusBox = root.querySelector<HTMLElement>('#studio-validation-box')!;
    const shaEl = root.querySelector<HTMLElement>('#studio-sha256')!;
    shaEl.textContent = '';
    formHost.inert = !!jsonParseError;
    formHost.style.opacity = jsonParseError ? '0.55' : '';
    formatBtn.disabled = !!jsonParseError;
    downloadBtn.disabled = true;
    editorEl.setAttribute('aria-invalid', String(!!jsonParseError));
    if (jsonParseError) {
      statusBox.innerHTML = `
        <div class="badge badge-danger" style="margin-bottom:6px;">请修正 JSON 后再编辑表单</div>
        <div style="font-size:12px;color:var(--danger);">${escapeHtml(jsonParseError)}</div>
      `;
      return;
    }

    const res = validateSourceManifest(manifest);
    downloadBtn.disabled = !res.valid;
    editorEl.setAttribute('aria-invalid', String(!res.valid));
    if (manifest.scriptCode?.trim() && manifest.scriptUrl?.trim()) {
      res.warnings.push('客户端会优先使用内联脚本。要加载远程脚本，请先清空 scriptCode。');
    }
    const errList = res.errors.map((e) => `<li>${escapeHtml(e)}</li>`).join('');
    const warnList = res.warnings.map((w) => `<li>${escapeHtml(w)}</li>`).join('');

    statusBox.innerHTML = `
      <div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin-bottom:${res.errors.length || res.warnings.length ? '8px' : '0'};">
        <span class="badge ${res.valid ? 'badge-success' : 'badge-danger'}">
          ${res.valid ? '基础字段检查通过' : `校验未通过（${res.errors.length} 项阻断错误）`}
        </span>
        ${
          res.warnings.length > 0
            ? `<span class="badge badge-warning">${res.warnings.length} 条提示</span>`
            : ''
        }
      </div>
      ${res.errors.length ? `<ul style="margin:4px 0 0 18px;padding:0;font-size:12px;color:var(--danger);">${errList}</ul>` : ''}
      ${res.warnings.length ? `<ul style="margin:4px 0 0 18px;padding:0;font-size:12px;color:var(--warning);">${warnList}</ul>` : ''}
    `;

    if (!res.valid) return;
    shaEl.textContent = '正在计算 SHA-256…';
    try {
      const digest = await computeSha256Hex(rawJson);
      if (revision === current) shaEl.textContent = `下载文件 SHA-256  ${digest}`;
    } catch {
      if (revision === current) shaEl.textContent = '当前浏览器无法计算 SHA-256，请使用 HTTPS。仍可下载清单。';
    }
  };

  const syncEditorFromManifest = () => {
    jsonParseError = '';
    editorEl.value = JSON.stringify(manifest, null, 2);
    void updateValidationUi();
  };

  const renderEngineConfigForm = (): string => {
    const cfg = (manifest.config ?? {}) as Record<string, unknown>;
    if (manifest.engineType === 'cms') {
      const routeFilter = (cfg.routeFilter ?? {}) as Record<string, unknown>;
      return `
        <div class="form-group">
          <label class="form-label">MacCMS v10 接口地址（config.apiBase）*</label>
          <input class="form-control" id="cfg-cms-api" value="${escapeHtml(String(cfg.apiBase ?? ''))}" placeholder="https://example.org/api.php/provide/vod/" />
        </div>
        <div class="grid-2">
          <div class="form-group">
            <label class="form-label">自定义 User-Agent</label>
            <input class="form-control" id="cfg-cms-ua" value="${escapeHtml(String(cfg.userAgent ?? ''))}" placeholder="YuanSP/2.0" />
          </div>
          <div class="form-group">
            <label class="form-label">选项</label>
            <label class="checkbox-item">
              <input type="checkbox" id="cfg-cms-prefer-hls" ${routeFilter.preferHls !== false ? 'checked' : ''} />
              优先选择 HLS (.m3u8) 线路
            </label>
          </div>
        </div>
      `;
    }

    if (manifest.engineType === 'rule') {
      const home = (cfg.home ?? {}) as Record<string, unknown>;
      const homeReq = (home.request ?? {}) as Record<string, unknown>;
      const homeList = (home.list ?? {}) as Record<string, unknown>;
      const search = (cfg.search ?? {}) as Record<string, unknown>;
      const searchReq = (search.request ?? {}) as Record<string, unknown>;
      return `
        <div class="form-group">
          <label class="form-label">站点根域名（config.baseUrl）</label>
          <input class="form-control" id="cfg-rule-base" value="${escapeHtml(String(cfg.baseUrl ?? ''))}" placeholder="https://example.org" />
        </div>
        <div class="grid-2">
          <div class="form-group">
            <label class="form-label">首页抓取 URL（config.home.request.url）*</label>
            <input class="form-control" id="cfg-rule-home-url" value="${escapeHtml(String(homeReq.url ?? ''))}" />
          </div>
          <div class="form-group">
            <label class="form-label">首页列表选择器（list.selector）</label>
            <input class="form-control" id="cfg-rule-home-sel" value="${escapeHtml(String(homeList.selector ?? ''))}" />
          </div>
        </div>
        <div class="form-group">
          <label class="form-label">搜索抓取 URL（config.search.request.url）</label>
          <input class="form-control" id="cfg-rule-search-url" value="${escapeHtml(String(searchReq.url ?? ''))}" />
        </div>
      `;
    }

    if (manifest.engineType === 'js' || manifest.engineType === 'legacyJsV1') {
      return `
        <div class="form-group">
          <label class="form-label">远程脚本地址（scriptUrl，仅在内联脚本为空时使用）</label>
          <input class="form-control" id="cfg-js-url" value="${escapeHtml(manifest.scriptUrl ?? '')}" placeholder="https://example.org/..." />
        </div>
        <div class="form-group">
          <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:6px;flex-wrap:wrap;">
            <label class="form-label" style="margin:0;" for="cfg-js-code">内联脚本代码（scriptCode）</label>
            ${manifest.engineType === 'js' ? `
              <div style="display:flex;gap:4px;flex-wrap:wrap;">
                ${Object.keys(JS_SNIPPETS).map((key) =>
                  `<button type="button" class="btn btn-sm" data-snippet="${key}">+ ${key}</button>`
                ).join('')}
              </div>` : ''}
          </div>
          <textarea class="form-textarea" id="cfg-js-code" rows="14" spellcheck="false" style="font-family:var(--font-mono);font-size:12px;">${escapeHtml(manifest.scriptCode ?? '')}</textarea>
        </div>
      `;
    }

    // Catalog 表单：支持填写远程 URL 或添加自己的影片
    const sections = Array.isArray(cfg.sections) ? (cfg.sections as Array<Record<string, unknown>>) : [];
    const firstSec = sections[0] ?? {};
    const layoutVal = String(firstSec.layoutHint ?? 'posterGrid') as LayoutHint;
    return `
      <div class="grid-2">
        <div class="form-group">
          <label class="form-label">远程片单 JSON 地址（可选 catalogUrl）</label>
          <input class="form-control" id="cfg-cat-url" value="${escapeHtml(String(cfg.catalogUrl ?? ''))}" placeholder="留空则使用内联 sections/items" />
        </div>
        <div class="form-group">
          <label class="form-label">默认排版布局提示（layoutHint）</label>
          <select class="form-select" id="cfg-cat-layout">
            ${(['posterGrid', 'landscapeGrid', 'waterfall', 'bannerCarousel', 'horizontalRail', 'shortFeed', 'compactList'] as LayoutHint[])
              .map((h) => `<option value="${h}" ${layoutVal === h ? 'selected' : ''}>${h}</option>`)
              .join('')}
          </select>
        </div>
      </div>
      <div class="card" style="padding:12px;background:var(--bg);">
        <div style="font-size:12px;font-weight:700;margin-bottom:8px;">向首个分区添加影片</div>
        <div class="grid-2">
          <input class="form-control" id="quick-item-title" placeholder="影片标题" />
          <input class="form-control" id="quick-item-stream" placeholder="播放流 URL（.mp4 / .m3u8）" />
        </div>
        <div style="display:flex;gap:8px;margin-top:8px;align-items:center;">
          <input class="form-control" id="quick-item-cover" placeholder="封面图片 URL（可选）" />
          <button type="button" class="btn btn-sm btn-primary" id="quick-item-add" style="white-space:nowrap;">添加条目</button>
        </div>
      </div>
    `;
  };

  const renderFormColumn = () => {
    const selectedCaps = new Set(manifest.capabilities ?? []);

    formHost.innerHTML = `
      <div class="grid-2">
        <div class="form-group">
          <label class="form-label">源唯一 ID *</label>
          <input class="form-control" id="f-id" value="${escapeHtml(manifest.id ?? '')}" placeholder="demo.my.source" />
        </div>
        <div class="form-group">
          <label class="form-label">源名称 *</label>
          <input class="form-control" id="f-name" value="${escapeHtml(manifest.name ?? '')}" placeholder="我的媒体库" />
        </div>
      </div>
      <div class="grid-3">
        <div class="form-group">
          <label class="form-label">SemVer 版本号 *</label>
          <input class="form-control" id="f-version" value="${escapeHtml(manifest.version ?? '1.0.0')}" />
        </div>
        <div class="form-group">
          <label class="form-label">执行引擎（engineType）*</label>
          <select class="form-select" id="f-engine">
            ${(['catalog', 'cms', 'rule', 'js', 'legacyJsV1'] as SourceEngineType[])
              .map((t) => `<option value="${t}" ${manifest.engineType === t ? 'selected' : ''}>${t}</option>`)
              .join('')}
          </select>
        </div>
        <div class="form-group">
          <label class="form-label">作者</label>
          <input class="form-control" id="f-author" value="${escapeHtml(manifest.author ?? '')}" />
        </div>
      </div>
      <div class="form-group">
        <label class="form-label">简介说明</label>
        <input class="form-control" id="f-desc" value="${escapeHtml(manifest.description ?? '')}" />
      </div>
      <div class="grid-2">
        <div class="form-group">
          <label class="form-label">标签（逗号分隔）</label>
          <input class="form-control" id="f-tags" value="${escapeHtml((manifest.tags ?? []).join(', '))}" />
        </div>
        <div class="form-group">
          <label class="form-label">更新地址 updateUrl（可选）</label>
          <input class="form-control" id="f-update-url" value="${escapeHtml(manifest.updateUrl ?? '')}" placeholder="https://example.org/..." />
        </div>
      </div>

      <div class="form-group">
        <label class="form-label">功能能力声明（capabilities）</label>
        <div class="checkbox-grid">
          ${(Object.keys(CAPABILITY_META) as SourceCapability[])
            .map(
              (cap) => `
              <label class="checkbox-item">
                <input type="checkbox" class="f-cap" value="${cap}" ${selectedCaps.has(cap) ? 'checked' : ''} />
                <span>${escapeHtml(CAPABILITY_META[cap])} (<code>${cap}</code>)</span>
              </label>
            `
            )
            .join('')}
        </div>
      </div>

      <div style="border-top:1px solid var(--border);padding-top:14px;margin-top:8px;">
        <div style="font-size:13px;font-weight:700;margin-bottom:10px;">引擎专属配置（config / script）</div>
        <div id="studio-engine-config">${renderEngineConfigForm()}</div>
      </div>
    `;

    formHost.querySelectorAll('label.form-label').forEach((label) => {
      const field = label.nextElementSibling;
      if (field?.id) label.setAttribute('for', field.id);
    });

    // 绑定基础字段监听
    const bindInput = (id: string, onChange: (val: string) => void) => {
      formHost.querySelector<HTMLInputElement | HTMLTextAreaElement>(id)?.addEventListener('input', (e) => {
        onChange((e.target as HTMLInputElement).value);
        syncEditorFromManifest();
      });
    };

    bindInput('#f-id', (v) => {
      manifest.id = v.trim();
    });
    bindInput('#f-name', (v) => {
      manifest.name = v;
    });
    bindInput('#f-version', (v) => {
      manifest.version = v.trim();
    });
    bindInput('#f-author', (v) => {
      manifest.author = v;
    });
    bindInput('#f-desc', (v) => {
      manifest.description = v;
    });
    bindInput('#f-tags', (v) => {
      manifest.tags = v
        .split(/[,，]/)
        .map((s) => s.trim())
        .filter(Boolean);
    });
    bindInput('#f-update-url', (v) => {
      if (v.trim()) manifest.updateUrl = v.trim();
      else delete manifest.updateUrl;
    });

    formHost.querySelector<HTMLSelectElement>('#f-engine')?.addEventListener('change', (e) => {
      const nextEngine = (e.target as HTMLSelectElement).value as SourceEngineType;
      const preset = ENGINE_PRESETS[nextEngine];
      manifest = {
        ...manifest,
        engineType: nextEngine,
        protocolVersion: nextEngine === 'legacyJsV1' ? '1.0' : '2.0',
        config: structuredClone(preset.config ?? {}),
        capabilities: structuredClone(preset.capabilities ?? []),
        ...(preset.scriptCode ? { scriptCode: preset.scriptCode } : {}),
      };
      if (!preset.scriptCode) delete manifest.scriptCode;
      delete manifest.scriptUrl;
      delete manifest.sha256;
      renderFormColumn();
      syncEditorFromManifest();
    });

    formHost.querySelectorAll<HTMLInputElement>('.f-cap').forEach((chk) => {
      chk.addEventListener('change', () => {
        const checked: SourceCapability[] = [];
        formHost.querySelectorAll<HTMLInputElement>('.f-cap:checked').forEach((el) => {
          checked.push(el.value as SourceCapability);
        });
        manifest.capabilities = checked;
        syncEditorFromManifest();
      });
    });

    bindEngineConfigListeners(formHost);
  };

  const bindEngineConfigListeners = (formHost: Element) => {
    const ensureConfig = (): Record<string, unknown> => {
      if (!manifest.config || typeof manifest.config !== 'object') {
        manifest.config = {};
      }
      return manifest.config;
    };

    // MacCMS 字段
    formHost.querySelector<HTMLInputElement>('#cfg-cms-api')?.addEventListener('input', (e) => {
      ensureConfig().apiBase = (e.target as HTMLInputElement).value;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLInputElement>('#cfg-cms-ua')?.addEventListener('input', (e) => {
      ensureConfig().userAgent = (e.target as HTMLInputElement).value;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLInputElement>('#cfg-cms-prefer-hls')?.addEventListener('change', (e) => {
      const cfg = ensureConfig();
      const rf = (cfg.routeFilter ?? {}) as Record<string, unknown>;
      rf.preferHls = (e.target as HTMLInputElement).checked;
      cfg.routeFilter = rf;
      syncEditorFromManifest();
    });

    // Rule 字段
    formHost.querySelector<HTMLInputElement>('#cfg-rule-base')?.addEventListener('input', (e) => {
      ensureConfig().baseUrl = (e.target as HTMLInputElement).value;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLInputElement>('#cfg-rule-home-url')?.addEventListener('input', (e) => {
      const cfg = ensureConfig();
      const home = (cfg.home ?? {}) as Record<string, unknown>;
      const req = (home.request ?? {}) as Record<string, unknown>;
      req.url = (e.target as HTMLInputElement).value;
      home.request = req;
      cfg.home = home;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLInputElement>('#cfg-rule-home-sel')?.addEventListener('input', (e) => {
      const cfg = ensureConfig();
      const home = (cfg.home ?? {}) as Record<string, unknown>;
      const list = (home.list ?? {}) as Record<string, unknown>;
      list.selector = (e.target as HTMLInputElement).value;
      home.list = list;
      cfg.home = home;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLInputElement>('#cfg-rule-search-url')?.addEventListener('input', (e) => {
      const cfg = ensureConfig();
      const search = (cfg.search ?? {}) as Record<string, unknown>;
      const req = (search.request ?? {}) as Record<string, unknown>;
      req.url = (e.target as HTMLInputElement).value;
      search.request = req;
      cfg.search = search;
      syncEditorFromManifest();
    });

    // JS / Legacy 字段
    formHost.querySelector<HTMLInputElement>('#cfg-js-url')?.addEventListener('input', (e) => {
      const v = (e.target as HTMLInputElement).value.trim();
      if (v) manifest.scriptUrl = v;
      else delete manifest.scriptUrl;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLTextAreaElement>('#cfg-js-code')?.addEventListener('input', (e) => {
      manifest.scriptCode = (e.target as HTMLTextAreaElement).value;
      syncEditorFromManifest();
    });
    formHost.querySelectorAll<HTMLButtonElement>('[data-snippet]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const key = btn.dataset.snippet as keyof typeof JS_SNIPPETS;
        const snippet = JS_SNIPPETS[key];
        const area = formHost.querySelector<HTMLTextAreaElement>('#cfg-js-code');
        if (area) {
          if (!area.value.includes(snippet)) area.value += `\n\n${snippet}\n`;
          const start = area.value.indexOf(snippet);
          area.focus();
          area.setSelectionRange(start, start + snippet.length);
          manifest.scriptCode = area.value;
          syncEditorFromManifest();
          callbacks.onToast(`已选中 ${key} 辅助函数，请在脚本入口中按需调用`);
        }
      });
    });

    // Catalog 字段
    formHost.querySelector<HTMLInputElement>('#cfg-cat-url')?.addEventListener('input', (e) => {
      const v = (e.target as HTMLInputElement).value.trim();
      const cfg = ensureConfig();
      if (v) cfg.catalogUrl = v;
      else delete cfg.catalogUrl;
      syncEditorFromManifest();
    });
    formHost.querySelector<HTMLSelectElement>('#cfg-cat-layout')?.addEventListener('change', (e) => {
      const cfg = ensureConfig();
      const secs = Array.isArray(cfg.sections) ? (cfg.sections as Array<Record<string, unknown>>) : [];
      if (secs.length > 0) {
        secs[0].layoutHint = (e.target as HTMLSelectElement).value;
        syncEditorFromManifest();
      }
    });
    formHost.querySelector<HTMLButtonElement>('#quick-item-add')?.addEventListener('click', () => {
      const title = formHost.querySelector<HTMLInputElement>('#quick-item-title')!.value.trim();
      const streamUrl = formHost.querySelector<HTMLInputElement>('#quick-item-stream')!.value.trim();
      const coverUrl = formHost.querySelector<HTMLInputElement>('#quick-item-cover')!.value.trim();
      if (!title || !streamUrl) {
        callbacks.onToast('请填写影片标题和播放地址');
        return;
      }
      const cfg = ensureConfig();
      if (!Array.isArray(cfg.sections) || cfg.sections.length === 0) {
        cfg.sections = [{ id: 'default_sec', title: '片单列表', layoutHint: 'posterGrid', items: [] }];
      }
      const first = (cfg.sections as Array<Record<string, unknown>>)[0];
      const items = Array.isArray(first.items) ? (first.items as Array<Record<string, unknown>>) : [];
      items.push({
        id: `item_${Date.now().toString(36)}`,
        sourceId: manifest.id,
        title,
        ...(coverUrl ? { cover: { url: coverUrl } } : {}),
        playStream: {
          url: streamUrl,
          format: streamUrl.includes('.m3u8') ? 'hls' : 'mp4',
        },
      });
      first.items = items;
      syncEditorFromManifest();
      callbacks.onToast(`已添加影片「${title}」`);
    });
  };

  root.innerHTML = `
    <div class="section-header">
      <div>
        <h1 class="section-title">源工坊</h1>
        <p class="section-desc">在浏览器内编辑清单，网页不执行脚本。模板地址仅作占位，请填写自己有权使用的媒体地址。</p>
      </div>
      <div style="display:flex;flex-wrap:wrap;gap:8px;">
        <button class="btn btn-sm" data-preset="catalog">新建空白片单</button>
        <button class="btn btn-sm" data-preset="cms">导入 MacCMS 模板</button>
        <button class="btn btn-sm" data-preset="rule">导入 Rule 模板</button>
        <button class="btn btn-sm" data-preset="js">导入 JS 模板</button>
      </div>
    </div>

    <div class="studio-split">
      <div class="card" id="studio-form-host"></div>

      <div class="card">
        <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:10px;flex-wrap:wrap;">
          <strong style="font-size:15px;">源清单 JSON</strong>
          <div style="display:flex;gap:6px;flex-wrap:wrap;">
            <button class="btn btn-sm" id="studio-format-btn">格式化</button>
            <button class="btn btn-sm" id="studio-copy-btn">复制 JSON</button>
            <button class="btn btn-sm btn-primary" id="studio-download-btn">下载 .ysp.json</button>
          </div>
        </div>

        <div id="studio-validation-box" role="status" style="margin-bottom:10px;padding:10px 12px;border-radius:10px;background:var(--bg);border:1px solid var(--border);"></div>
        <textarea class="code-editor" id="studio-json-editor" aria-label="源清单 JSON" aria-describedby="studio-validation-box" spellcheck="false"></textarea>
        <div id="studio-sha256" style="margin-top:8px;font-family:var(--font-mono);font-size:11px;color:var(--text-muted);word-break:break-all;"></div>
      </div>
    </div>
  `;

  const editorEl = root.querySelector<HTMLTextAreaElement>('#studio-json-editor')!;
  const formHost = root.querySelector<HTMLElement>('#studio-form-host')!;
  const formatBtn = root.querySelector<HTMLButtonElement>('#studio-format-btn')!;
  const downloadBtn = root.querySelector<HTMLButtonElement>('#studio-download-btn')!;

  // 预设导入按钮
  root.querySelectorAll<HTMLButtonElement>('[data-preset]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const key = btn.getAttribute('data-preset') as SourceEngineType;
      manifest = structuredClone(ENGINE_PRESETS[key]);
      renderFormColumn();
      syncEditorFromManifest();
      callbacks.onToast(`已载入 ${key} 模板预设`);
    });
  });

  const syncFormFromEditor = () => {
    try {
      manifest = parseForForm(editorEl.value);
      jsonParseError = '';
      renderFormColumn();
    } catch (err) {
      jsonParseError = String(err);
    }
    void updateValidationUi();
  };
  editorEl.addEventListener('input', syncFormFromEditor);
  formatBtn.addEventListener('click', () => {
    syncEditorFromManifest();
    callbacks.onToast('JSON 已重新格式化');
  });

  root.querySelector('#studio-copy-btn')?.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(editorEl.value);
      callbacks.onToast('已复制源 JSON 到剪贴板');
    } catch {
      editorEl.focus();
      editorEl.select();
      callbacks.onToast('浏览器未允许自动复制。已选中全文，请手动复制。');
    }
  });

  downloadBtn.addEventListener('click', () => {
    // Blob 和摘要均直接使用编辑器中的 UTF-8 文本，保留用户输入的末尾换行。
    const blob = new Blob([editorEl.value], { type: 'application/json;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `${manifest.id.trim()}.ysp.json`;
    a.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 30_000);
    callbacks.onToast(`已请求下载 ${a.download}`);
  });

  editorEl.value = JSON.stringify(manifest, null, 2);
  syncFormFromEditor();
  return root;
}
