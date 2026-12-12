/// 局域网 Web 控制台（零外部 CDN 依赖、适配 iOS Safari PWA / 手机 / 平板 / 电视 / 电脑浏览器）。
const String lanWebConsoleManifestJson = '''
{
  "name": "猿视频 · 局域网控制台",
  "short_name": "猿视频",
  "start_url": "/",
  "display": "standalone",
  "background_color": "#0d0f14",
  "theme_color": "#0d0f14",
  "icons": [
    {
      "src": "/icon.svg",
      "sizes": "any",
      "type": "image/svg+xml"
    }
  ]
}
''';

const String lanWebConsoleIconSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 192 192">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0%" stop-color="#ff5a5f"/>
      <stop offset="100%" stop-color="#ff8a3d"/>
    </linearGradient>
  </defs>
  <rect width="192" height="192" rx="44" fill="#13161f"/>
  <rect x="20" y="20" width="152" height="152" rx="34" fill="url(#g)"/>
  <polygon points="78,62 78,130 134,96" fill="#ffffff"/>
</svg>
''';

const String lanWebConsoleHtml = r'''<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, viewport-fit=cover" />
  <meta name="apple-mobile-web-app-capable" content="yes" />
  <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent" />
  <meta name="apple-mobile-web-app-title" content="猿视频" />
  <meta name="theme-color" content="#0d0f14" />
  <link rel="manifest" href="/manifest.webmanifest" />
  <link rel="icon" type="image/svg+xml" href="/icon.svg" />
  <link rel="apple-touch-icon" href="/icon.svg" />
  <title>猿视频 · 局域网控制台</title>
  <style>
    :root {
      --bg: #0d0f14;
      --surface: #151923;
      --surface-2: #1d2331;
      --border: rgba(255, 255, 255, 0.08);
      --text: #f3f5f8;
      --muted: #98a2b3;
      --accent: #ff5a5f;
      --accent-soft: rgba(255, 90, 95, 0.16);
      --ok: #22c55e;
      --radius: 14px;
    }
    * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
    html, body {
      margin: 0; padding: 0;
      background: var(--bg); color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "PingFang SC", "Microsoft YaHei", sans-serif;
      min-height: 100vh;
    }
    a { color: inherit; text-decoration: none; }
    button, input, select { font: inherit; color: inherit; }

    .topbar {
      position: sticky; top: 0; z-index: 30;
      background: rgba(13, 15, 20, 0.92);
      backdrop-filter: blur(14px);
      -webkit-backdrop-filter: blur(14px);
      border-bottom: 1px solid var(--border);
      padding: calc(env(safe-area-inset-top, 0px) + 10px) 14px 10px;
    }
    .topbar-row {
      max-width: 1240px; margin: 0 auto;
      display: flex; align-items: center; gap: 10px; flex-wrap: wrap;
    }
    .brand {
      display: flex; align-items: center; gap: 8px;
      font-weight: 800; font-size: 16px; letter-spacing: 0.2px;
      cursor: pointer; flex-shrink: 0;
    }
    .brand-dot {
      width: 26px; height: 26px; border-radius: 8px;
      background: linear-gradient(135deg, #ff5a5f, #ff8a3d);
      display: grid; place-items: center; font-size: 13px; color: #fff;
    }
    .search-box {
      flex: 1; min-width: 170px;
      display: flex; align-items: center; gap: 6px;
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 999px; padding: 4px 6px 4px 14px;
    }
    .search-box input {
      flex: 1; min-width: 0; background: transparent; border: none; outline: none;
      font-size: 14px; padding: 5px 0;
    }
    .search-box button {
      background: var(--accent); border: none; color: #fff;
      border-radius: 999px; padding: 6px 14px; font-size: 13px; font-weight: 700;
      cursor: pointer; flex-shrink: 0;
    }
    .top-actions { display: flex; gap: 6px; flex-shrink: 0; }
    .pill-btn {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 999px; padding: 7px 12px; font-size: 13px; font-weight: 600;
      cursor: pointer; white-space: nowrap;
    }
    .pill-btn.active {
      background: var(--accent-soft); border-color: rgba(255, 90, 95, 0.5); color: #ff8e91;
    }

    .subbar {
      max-width: 1240px; margin: 10px auto 0;
      display: flex; flex-direction: column; gap: 8px;
    }
    .chips {
      display: flex; gap: 8px; overflow-x: auto; padding-bottom: 2px;
      scrollbar-width: none;
    }
    .chips::-webkit-scrollbar { display: none; }
    .chip {
      flex-shrink: 0;
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 999px; padding: 6px 13px; font-size: 13px; font-weight: 600;
      color: var(--muted); cursor: pointer;
    }
    .chip.active {
      background: var(--text); color: #0d0f14; border-color: transparent;
    }
    .chip.tab-chip.active {
      background: var(--accent); color: #fff;
    }

    .container {
      max-width: 1240px; margin: 0 auto;
      padding: 14px 14px calc(env(safe-area-inset-bottom, 0px) + 32px);
    }
    .section-title {
      font-size: 15px; font-weight: 800; margin: 16px 0 10px;
      display: flex; align-items: center; justify-content: space-between;
    }
    .section-title small { color: var(--muted); font-weight: 500; font-size: 12px; }

    .grid {
      display: grid;
      grid-template-columns: repeat(auto-fill, minmax(142px, 1fr));
      gap: 12px;
    }
    @media (min-width: 720px) {
      .grid { grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 14px; }
    }
    .card {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: var(--radius); overflow: hidden; cursor: pointer;
      transition: transform 0.15s ease, border-color 0.15s ease;
      display: flex; flex-direction: column;
    }
    .card:hover { transform: translateY(-2px); border-color: rgba(255,255,255,0.2); }
    .poster-wrap {
      position: relative; width: 100%; aspect-ratio: 3 / 4;
      background: var(--surface-2); overflow: hidden;
    }
    .poster-wrap img {
      width: 100%; height: 100%; object-fit: cover; display: block;
    }
    .poster-fallback {
      width: 100%; height: 100%; display: grid; place-items: center;
      color: var(--muted); font-size: 12px; padding: 12px; text-align: center;
    }
    .badge {
      position: absolute; top: 8px; left: 8px;
      background: rgba(0,0,0,0.72); color: #fff;
      font-size: 11px; font-weight: 700; padding: 2px 7px; border-radius: 6px;
      max-width: calc(100% - 16px); overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
    }
    .score {
      position: absolute; bottom: 8px; right: 8px;
      background: rgba(0,0,0,0.76); color: #fbbf24;
      font-size: 11px; font-weight: 800; padding: 2px 7px; border-radius: 6px;
    }
    .card-body { padding: 9px 10px 10px; }
    .card-title {
      font-size: 13.5px; font-weight: 700; line-height: 1.35;
      display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical;
      overflow: hidden;
    }
    .card-sub {
      margin-top: 4px; font-size: 11.5px; color: var(--muted);
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }

    .status-box {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: var(--radius); padding: 28px 16px;
      text-align: center; color: var(--muted); font-size: 14px;
      margin: 18px 0;
    }
    .load-more {
      display: block; margin: 18px auto 6px;
      background: var(--surface-2); border: 1px solid var(--border);
      border-radius: 999px; padding: 10px 26px; font-size: 14px; font-weight: 700;
      cursor: pointer;
    }

    /* 详情与播放抽屉 */
    .player-view { display: none; }
    .player-view.open { display: block; }
    .player-header {
      display: flex; align-items: center; gap: 10px; margin-bottom: 12px;
    }
    .back-btn {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 10px; padding: 7px 12px; font-size: 13px; font-weight: 700;
      cursor: pointer; flex-shrink: 0;
    }
    .player-title {
      flex: 1; min-width: 0;
      font-size: 16px; font-weight: 800;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .player-layout {
      display: grid; grid-template-columns: 1fr; gap: 16px;
    }
    @media (min-width: 960px) {
      .player-layout { grid-template-columns: minmax(0, 1.55fr) minmax(300px, 1fr); align-items: start; }
    }
    .video-shell {
      background: #000; border-radius: var(--radius); overflow: hidden;
      border: 1px solid var(--border); position: relative;
    }
    video {
      width: 100%; max-height: 72vh; background: #000; display: block;
    }
    .video-controls-bar {
      display: flex; align-items: center; gap: 8px; flex-wrap: wrap;
      padding: 10px 12px; background: var(--surface);
      border-top: 1px solid var(--border);
    }
    .ctrl-btn {
      background: var(--surface-2); border: 1px solid var(--border);
      border-radius: 10px; padding: 7px 11px; font-size: 12.5px; font-weight: 700;
      cursor: pointer;
    }
    .ctrl-btn.primary { background: var(--accent); border-color: transparent; color: #fff; }
    .ctrl-btn:disabled { opacity: 0.45; cursor: not-allowed; }
    .ctrl-select {
      background: var(--surface-2); border: 1px solid var(--border);
      border-radius: 10px; padding: 6px 10px; font-size: 12.5px; font-weight: 600;
    }
    .stream-tip {
      font-size: 12px; color: var(--muted); padding: 8px 12px 10px;
      background: var(--surface); border-top: 1px solid var(--border);
      display: flex; flex-wrap: wrap; gap: 8px; align-items: center;
    }
    .ext-links { display: flex; flex-wrap: wrap; gap: 6px; margin-left: auto; }
    .ext-link {
      font-size: 11.5px; font-weight: 700; padding: 4px 9px;
      border-radius: 8px; background: var(--surface-2); border: 1px solid var(--border);
      cursor: pointer;
    }

    .panel {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: var(--radius); padding: 14px;
    }
    .meta-row {
      display: flex; gap: 12px; margin-bottom: 12px;
    }
    .meta-cover {
      width: 72px; height: 96px; border-radius: 10px; object-fit: cover;
      background: var(--surface-2); flex-shrink: 0;
    }
    .meta-info { flex: 1; min-width: 0; }
    .meta-tags { color: var(--muted); font-size: 12px; margin-top: 4px; }
    .meta-summary {
      margin-top: 6px; font-size: 12.5px; color: var(--muted); line-height: 1.45;
      display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden;
    }

    .ep-toolbar {
      display: flex; align-items: center; justify-content: space-between;
      gap: 8px; margin: 10px 0 8px; flex-wrap: wrap;
    }
    .ep-grid {
      display: grid;
      grid-template-columns: repeat(auto-fill, minmax(76px, 1fr));
      gap: 8px; max-height: 46vh; overflow-y: auto; padding-right: 2px;
    }
    .ep-btn {
      background: var(--surface-2); border: 1px solid var(--border);
      border-radius: 10px; padding: 8px 6px; font-size: 12.5px; font-weight: 600;
      cursor: pointer; text-align: center;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .ep-btn.active {
      background: var(--accent); border-color: transparent; color: #fff;
    }
    .toast {
      position: fixed; left: 50%; bottom: calc(env(safe-area-inset-bottom, 0px) + 24px);
      transform: translateX(-50%);
      background: rgba(20, 24, 34, 0.96); color: #fff;
      border: 1px solid rgba(255,255,255,0.16);
      padding: 10px 16px; border-radius: 999px; font-size: 13px; font-weight: 600;
      z-index: 90; display: none; max-width: 90vw; text-align: center;
    }
    .toast.show { display: block; }
  </style>
</head>
<body>
  <header class="topbar">
    <div class="topbar-row">
      <div class="brand" id="brandBtn">
        <div class="brand-dot">▶</div>
        <span>猿视频</span>
      </div>
      <form class="search-box" id="searchForm">
        <input id="searchInput" type="search" placeholder="搜索剧名 / 关键词（默认全源聚合）..." autocomplete="off" />
        <button type="submit">搜索</button>
      </form>
      <div class="top-actions">
        <button class="pill-btn" id="favNavBtn" type="button">收藏</button>
        <button class="pill-btn" id="historyBtn" type="button">观看记录</button>
      </div>
    </div>
    <div class="subbar" id="browseSubbar">
      <div class="chips" id="sourceChips"></div>
      <div class="chips" id="tabChips"></div>
    </div>
  </header>

  <main class="container">
    <section id="browseView">
      <div id="contentArea">
        <div class="status-box">正在连接电脑端 YuanSP...</div>
      </div>
      <button class="load-more" id="loadMoreBtn" type="button" style="display:none;">加载更多</button>
    </section>

    <section id="playerView" class="player-view">
      <div class="player-header">
        <button class="back-btn" id="backBtn" type="button">← 返回</button>
        <div class="player-title" id="detailTitle">加载中...</div>
        <button class="pill-btn" id="favToggleBtn" type="button">♡ 收藏</button>
      </div>
      <div class="player-layout">
        <div>
          <div class="video-shell">
            <video id="videoEl" controls playsinline webkit-playsinline preload="metadata"></video>
            <div class="video-controls-bar">
              <button class="ctrl-btn" id="prevEpBtn" type="button">上一集</button>
              <button class="ctrl-btn primary" id="nextEpBtn" type="button">下一集</button>
              <select class="ctrl-select" id="speedSelect" title="倍速">
                <option value="1">1.0x</option>
                <option value="1.25">1.25x</option>
                <option value="1.5">1.5x</option>
                <option value="2">2.0x</option>
                <option value="3">3.0x</option>
              </select>
              <select class="ctrl-select" id="qualitySelect" style="display:none;" title="清晰度"></select>
              <label style="font-size:12.5px;color:var(--muted);display:flex;align-items:center;gap:4px;margin-left:auto;">
                <input id="autoNextChk" type="checkbox" checked /> 自动连播
              </label>
            </div>
            <div class="stream-tip">
              <span id="playStatusText">请选择剧集开始播放</span>
              <div class="ext-links" id="extLinks" style="display:none;">
                <button class="ext-link" id="copyStreamBtn" type="button">复制直链</button>
                <a class="ext-link" id="vlcLink" href="#">VLC</a>
                <a class="ext-link" id="infuseLink" href="#">Infuse</a>
                <a class="ext-link" id="senLink" href="#">SenPlayer</a>
                <a class="ext-link" id="nplayerLink" href="#">nPlayer</a>
              </div>
            </div>
          </div>
        </div>

        <div class="panel">
          <div class="meta-row" id="metaRow" style="display:none;">
            <img class="meta-cover" id="metaCover" alt="" />
            <div class="meta-info">
              <div style="font-weight:800;font-size:15px;" id="metaTitle"></div>
              <div class="meta-tags" id="metaTags"></div>
              <div class="meta-summary" id="metaSummary"></div>
            </div>
          </div>

          <div class="chips" id="routeChips" style="margin-bottom:8px;"></div>

          <div class="ep-toolbar">
            <div style="font-size:13.5px;font-weight:800;" id="epCountLabel">选集</div>
            <button class="ctrl-btn" id="reverseEpBtn" type="button">正序 / 倒序</button>
          </div>
          <div class="chips" id="epRangeChips" style="margin-bottom:8px;"></div>
          <div class="ep-grid" id="epGrid"></div>
        </div>
      </div>
    </section>
  </main>

  <div class="toast" id="toast"></div>

  <script>
    const state = {
      sources: [],
      activeSourceId: '',
      tabs: [],
      activeTab: null,
      mode: 'home', // home | search | history
      searchQuery: '',
      page: 1,
      hasMore: false,
      detail: null,
      detailSourceId: '',
      detailVideoId: '',
      isFavorite: false,
      routeIndex: 0,
      epIndex: -1,
      epReversed: false,
      epRangeIndex: 0,
      epPageSize: 50,
      currentStreamUrl: '',
      currentAlternatives: [],
      historyTimer: null,
      pendingSeekSec: 0,
    };

    const $ = (id) => document.getElementById(id);
    const videoEl = $('videoEl');

    function showToast(msg) {
      const el = $('toast');
      el.textContent = msg;
      el.classList.add('show');
      clearTimeout(el._t);
      el._t = setTimeout(() => el.classList.remove('show'), 2600);
    }

    async function apiJson(url, options) {
      const resp = await fetch(url, options);
      const data = await resp.json().catch(() => ({}));
      if (!resp.ok || data.error) {
        throw new Error(data.error || ('HTTP ' + resp.status));
      }
      return data;
    }

    function esc(s) {
      return String(s ?? '').replace(/[&<>"']/g, (c) => ({
        '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
      }[c]));
    }

    async function init() {
      try {
        const res = await apiJson('/api/sources');
        state.sources = res.sources || [];
        renderSources();
        if (state.sources.length === 0) {
          $('contentArea').innerHTML = '<div class="status-box">电脑端 YuanSP 尚未添加或启用视频源。</div>';
          return;
        }
        await selectSource(state.sources[0].id);
      } catch (e) {
        $('contentArea').innerHTML = '<div class="status-box">连接失败：' + esc(e.message) + '</div>';
      }
    }

    function renderSources() {
      const box = $('sourceChips');
      box.innerHTML = '';
      for (const s of state.sources) {
        const btn = document.createElement('button');
        btn.className = 'chip' + (s.id === state.activeSourceId && state.mode === 'home' ? ' active' : '');
        btn.textContent = s.name;
        btn.onclick = () => {
          closePlayer();
          selectSource(s.id);
        };
        box.appendChild(btn);
      }
    }

    async function selectSource(sourceId) {
      state.activeSourceId = sourceId;
      state.mode = 'home';
      state.tabs = [];
      state.activeTab = null;
      state.page = 1;
      $('historyBtn').classList.remove('active');
      $('favNavBtn').classList.remove('active');
      renderSources();
      $('tabChips').innerHTML = '';
      $('loadMoreBtn').style.display = 'none';
      $('contentArea').innerHTML = '<div class="status-box">正在加载分类与片单...</div>';

      try {
        const res = await apiJson('/api/tabs?sourceId=' + encodeURIComponent(sourceId));
        state.tabs = res.tabs || [];
        renderTabs();
        if (state.tabs.length > 0) {
          await selectTab(state.tabs[0]);
        } else {
          await loadPage({ type: 'home', id: 'home', title: '首页' }, 1, false);
        }
      } catch (e) {
        $('contentArea').innerHTML = '<div class="status-box">加载源失败：' + esc(e.message) + '</div>';
      }
    }

    function renderTabs() {
      const box = $('tabChips');
      box.innerHTML = '';
      if (state.mode !== 'home') return;
      for (const t of state.tabs) {
        const btn = document.createElement('button');
        btn.className = 'chip tab-chip' + (state.activeTab && state.activeTab.id === t.id ? ' active' : '');
        btn.textContent = t.title;
        btn.onclick = () => selectTab(t);
        box.appendChild(btn);
      }
    }

    async function selectTab(tab) {
      state.activeTab = tab;
      state.page = 1;
      renderTabs();
      await loadPage(tab.target || { type: 'category', id: tab.id, title: tab.title }, 1, false);
    }

    async function loadPage(target, page, append) {
      if (!append) {
        $('contentArea').innerHTML = '<div class="status-box">正在加载内容...</div>';
      }
      $('loadMoreBtn').style.display = 'none';
      try {
        const qs = new URLSearchParams({
          sourceId: state.activeSourceId,
          targetType: target.type || 'category',
          targetId: target.id || '',
          targetTitle: target.title || '',
          page: String(page),
        });
        if (target.extra && Object.keys(target.extra).length > 0) {
          qs.set('targetExtra', JSON.stringify(target.extra));
        }
        const res = await apiJson('/api/page?' + qs.toString());
        state.page = res.nextPage || (page + 1);
        state.hasMore = Boolean(res.hasMore);
        renderSections(res.sections || [], append);
        $('loadMoreBtn').style.display = state.hasMore ? 'block' : 'none';
      } catch (e) {
        if (!append) {
          $('contentArea').innerHTML = '<div class="status-box">加载失败：' + esc(e.message) + '</div>';
        } else {
          showToast('加载更多失败：' + e.message);
        }
      }
    }

    function renderSections(sections, append) {
      const area = $('contentArea');
      if (!append) area.innerHTML = '';
      let totalCount = 0;
      for (const sec of sections) {
        const items = sec.items || [];
        if (items.length === 0) continue;
        totalCount += items.length;
        if (sec.title) {
          const h = document.createElement('div');
          h.className = 'section-title';
          h.innerHTML = '<span>' + esc(sec.title) + '</span>';
          area.appendChild(h);
        }
        const grid = document.createElement('div');
        grid.className = 'grid';
        for (const item of items) {
          grid.appendChild(createMediaCard(item, item.sourceId || state.activeSourceId));
        }
        area.appendChild(grid);
      }
      if (!append && totalCount === 0) {
        area.innerHTML = '<div class="status-box">当前分类暂无内容，可以试试顶部搜索框。</div>';
      }
    }

    function createMediaCard(item, sourceId, sourceLabel) {
      const card = document.createElement('div');
      card.className = 'card';
      const coverUrl = item.coverUrl || '';
      const badge = item.badge || sourceLabel || '';
      card.innerHTML =
        '<div class="poster-wrap">' +
          (coverUrl
            ? '<img loading="lazy" src="' + esc(coverUrl) + '" alt="" onerror="this.remove()" />'
            : '<div class="poster-fallback">' + esc(item.title || '无封面') + '</div>') +
          (badge ? '<div class="badge">' + esc(badge) + '</div>' : '') +
          (item.score ? '<div class="score">' + esc(item.score) + '</div>' : '') +
        '</div>' +
        '<div class="card-body">' +
          '<div class="card-title">' + esc(item.title) + '</div>' +
          (item.subtitle ? '<div class="card-sub">' + esc(item.subtitle) + '</div>' : '') +
        '</div>';
      card.onclick = () => openItem(sourceId, item);
      return card;
    }

    async function runSearch(keyword) {
      const q = keyword.trim();
      if (!q) return;
      closePlayer();
      state.mode = 'search';
      state.searchQuery = q;
      $('historyBtn').classList.remove('active');
      $('favNavBtn').classList.remove('active');
      renderSources();
      $('tabChips').innerHTML = '';
      $('loadMoreBtn').style.display = 'none';
      $('contentArea').innerHTML = '<div class="status-box">正在全源聚合搜索「' + esc(q) + '」...</div>';

      try {
        const res = await apiJson('/api/search?q=' + encodeURIComponent(q));
        const groups = res.groups || [];
        const area = $('contentArea');
        area.innerHTML = '';
        let total = 0;
        for (const g of groups) {
          const items = g.items || [];
          if (items.length === 0) continue;
          total += items.length;
          const h = document.createElement('div');
          h.className = 'section-title';
          h.innerHTML = '<span>' + esc(g.sourceName) + '</span><small>' + items.length + ' 条结果 · ' + g.elapsedMs + 'ms</small>';
          area.appendChild(h);
          const grid = document.createElement('div');
          grid.className = 'grid';
          for (const item of items) {
            grid.appendChild(createMediaCard(item, g.sourceId, g.sourceName));
          }
          area.appendChild(grid);
        }
        if (total === 0) {
          area.innerHTML = '<div class="status-box">未找到与「' + esc(q) + '」相关的视频。</div>';
        }
      } catch (e) {
        $('contentArea').innerHTML = '<div class="status-box">搜索失败：' + esc(e.message) + '</div>';
      }
    }

    async function openHistory() {
      closePlayer();
      state.mode = 'history';
      $('historyBtn').classList.add('active');
      $('favNavBtn').classList.remove('active');
      renderSources();
      $('tabChips').innerHTML = '';
      $('loadMoreBtn').style.display = 'none';
      $('contentArea').innerHTML = '<div class="status-box">正在加载电脑端观看记录...</div>';
      try {
        const res = await apiJson('/api/history');
        const list = res.items || [];
        const area = $('contentArea');
        area.innerHTML = '';
        if (list.length === 0) {
          area.innerHTML = '<div class="status-box">暂无观看记录。</div>';
          return;
        }
        const h = document.createElement('div');
        h.className = 'section-title';
        h.innerHTML = '<span>最近观看（与电脑端实时同步）</span><small>' + list.length + ' 条</small>';
        area.appendChild(h);
        const grid = document.createElement('div');
        grid.className = 'grid';
        for (const item of list) {
          grid.appendChild(createMediaCard({
            id: item.videoId,
            title: item.title,
            subtitle: item.episodeTitle ? ('看到 ' + item.episodeTitle) : '继续观看',
            coverUrl: item.coverUrl || '',
            resumeEpisodeId: item.episodeId || '',
            resumeRouteIndex: item.routeIndex || 0,
            resumePositionMs: item.positionMs || 0,
          }, item.sourceId));
        }
        area.appendChild(grid);
      } catch (e) {
        $('contentArea').innerHTML = '<div class="status-box">加载观看记录失败：' + esc(e.message) + '</div>';
      }
    }

    async function openFavorites() {
      closePlayer();
      state.mode = 'favorites';
      $('favNavBtn').classList.add('active');
      $('historyBtn').classList.remove('active');
      renderSources();
      $('tabChips').innerHTML = '';
      $('loadMoreBtn').style.display = 'none';
      $('contentArea').innerHTML = '<div class="status-box">正在加载电脑端收藏剧集...</div>';
      try {
        const res = await apiJson('/api/favorites');
        const list = res.items || [];
        const area = $('contentArea');
        area.innerHTML = '';
        if (list.length === 0) {
          area.innerHTML = '<div class="status-box">暂无收藏剧集，点进剧集详情右上角即可收藏。</div>';
          return;
        }
        const h = document.createElement('div');
        h.className = 'section-title';
        h.innerHTML = '<span>我的收藏（与电脑端实时同步）</span><small>' + list.length + ' 部</small>';
        area.appendChild(h);
        const grid = document.createElement('div');
        grid.className = 'grid';
        for (const item of list) {
          grid.appendChild(createMediaCard({
            id: item.videoId,
            title: item.title,
            subtitle: item.episodeTitle ? ('看到 ' + item.episodeTitle) : (item.subtitle || '点击观看'),
            badge: item.pinned ? '置顶' : '',
            coverUrl: item.coverUrl || '',
            resumeEpisodeId: item.episodeId || '',
            resumeRouteIndex: item.routeIndex || 0,
            resumePositionMs: item.positionMs || 0,
          }, item.sourceId));
        }
        area.appendChild(grid);
      } catch (e) {
        $('contentArea').innerHTML = '<div class="status-box">加载收藏失败：' + esc(e.message) + '</div>';
      }
    }

    function updateFavBtnUi() {
      const btn = $('favToggleBtn');
      btn.textContent = state.isFavorite ? '♥ 已收藏' : '♡ 收藏';
      btn.classList.toggle('active', Boolean(state.isFavorite));
    }

    async function toggleCurrentFavorite() {
      if (!state.detail) return;
      try {
        const res = await apiJson('/api/favorites', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            sourceId: state.detailSourceId,
            videoId: state.detail.id || state.detailVideoId,
            title: state.detail.title || '',
            coverUrl: state.detail.rawCoverUrl || state.detail.coverUrl || '',
            subtitle: state.detail.remarks || '',
          }),
        });
        state.isFavorite = Boolean(res.isFavorite);
        updateFavBtnUi();
        showToast(state.isFavorite ? '已收藏剧集' : '已取消收藏');
      } catch (e) {
        showToast('收藏操作失败：' + e.message);
      }
    }

    async function openItem(sourceId, item) {
      $('browseView').style.display = 'none';
      $('browseSubbar').style.display = 'none';
      $('playerView').classList.add('open');
      $('detailTitle').textContent = item.title || '加载中...';
      $('epGrid').innerHTML = '<div class="status-box" style="grid-column:1/-1;">正在获取剧集与选集列表...</div>';
      $('routeChips').innerHTML = '';
      $('epRangeChips').innerHTML = '';
      $('metaRow').style.display = 'none';
      $('extLinks').style.display = 'none';
      $('qualitySelect').style.display = 'none';
      $('playStatusText').textContent = '正在加载剧集详情...';
      videoEl.pause();
      videoEl.removeAttribute('src');
      videoEl.load();

      state.detailSourceId = sourceId;
      state.detailVideoId = item.id || '';
      state.epReversed = false;
      state.epRangeIndex = 0;

      // 若本身自带直链且无详情目标，直接包装为单集播放
      if (item.playStream && item.playStream.url && !item.detailTarget) {
        state.detail = {
          id: item.id,
          sourceId,
          title: item.title,
          coverUrl: item.coverUrl || '',
          summary: item.summary || '',
          routes: [{
            id: 'direct',
            name: '默认线路',
            episodes: [{ id: item.id, title: '正片', stream: item.playStream }],
          }],
        };
        renderDetail(item.resumeEpisodeId || '', item.resumeRouteIndex || 0, item.resumePositionMs || 0);
        return;
      }

      try {
        const target = item.detailTarget || { type: 'detail', id: item.id, title: item.title };
        const qs = new URLSearchParams({
          sourceId,
          id: target.id || item.id || '',
          type: target.type || 'detail',
          title: target.title || item.title || '',
        });
        if (target.extra && Object.keys(target.extra).length > 0) {
          qs.set('extra', JSON.stringify(target.extra));
        }
        const res = await apiJson('/api/detail?' + qs.toString());
        state.detail = res.detail;
        state.isFavorite = Boolean(res.isFavorite);
        updateFavBtnUi();
        const hist = res.history || null;
        const resumeEpId = item.resumeEpisodeId || (hist ? hist.episodeId : '');
        const resumeRoute = item.resumeRouteIndex || (hist ? hist.routeIndex : 0);
        const resumePosMs = item.resumePositionMs || (hist ? hist.positionMs : 0);
        renderDetail(resumeEpId, resumeRoute, resumePosMs);
      } catch (e) {
        $('epGrid').innerHTML = '<div class="status-box" style="grid-column:1/-1;">获取详情失败：' + esc(e.message) + '</div>';
        $('playStatusText').textContent = '加载失败';
      }
    }

    function renderDetail(resumeEpId, resumeRouteIndex, resumePositionMs) {
      const d = state.detail;
      if (!d) return;
      $('detailTitle').textContent = d.title || '剧集详情';
      $('metaTitle').textContent = d.title || '';
      const metaParts = [d.year, d.region, d.score ? (d.score + '分') : '', d.remarks].filter(Boolean);
      $('metaTags').textContent = metaParts.join(' · ');
      $('metaSummary').textContent = d.summary || '';
      if (d.coverUrl) {
        $('metaCover').src = d.coverUrl;
        $('metaCover').style.display = 'block';
      } else {
        $('metaCover').style.display = 'none';
      }
      $('metaRow').style.display = 'flex';

      const routes = d.routes || [];
      if (routes.length === 0) {
        $('epGrid').innerHTML = '<div class="status-box" style="grid-column:1/-1;">暂无可播线路或分集</div>';
        return;
      }

      state.routeIndex = Math.min(Math.max(0, resumeRouteIndex || 0), routes.length - 1);
      renderRoutes();

      const eps = routes[state.routeIndex].episodes || [];
      let startIdx = 0;
      if (resumeEpId) {
        const found = eps.findIndex((e) => e.id === resumeEpId);
        if (found >= 0) startIdx = found;
      }
      state.epRangeIndex = Math.floor(startIdx / state.epPageSize);
      renderEpisodes();
      if (eps.length > 0) {
        state.pendingSeekSec = resumePositionMs > 3000 ? Math.floor(resumePositionMs / 1000) : 0;
        playEpisode(startIdx);
      }
    }

    function renderRoutes() {
      const box = $('routeChips');
      box.innerHTML = '';
      const routes = (state.detail && state.detail.routes) || [];
      if (routes.length <= 1) return;
      routes.forEach((r, idx) => {
        const btn = document.createElement('button');
        btn.className = 'chip tab-chip' + (idx === state.routeIndex ? ' active' : '');
        btn.textContent = r.name || ('线路 ' + (idx + 1));
        btn.onclick = () => {
          state.routeIndex = idx;
          state.epRangeIndex = 0;
          renderRoutes();
          renderEpisodes();
          if ((r.episodes || []).length > 0) {
            playEpisode(0);
          }
        };
        box.appendChild(btn);
      });
    }

    function getActiveEpisodes() {
      const routes = (state.detail && state.detail.routes) || [];
      const r = routes[state.routeIndex];
      return (r && r.episodes) ? r.episodes : [];
    }

    function renderEpisodes() {
      const eps = getActiveEpisodes();
      $('epCountLabel').textContent = '选集（共 ' + eps.length + ' 集）';

      const totalPages = Math.ceil(eps.length / state.epPageSize);
      const rangeBox = $('epRangeChips');
      rangeBox.innerHTML = '';
      if (totalPages > 1) {
        for (let p = 0; p < totalPages; p++) {
          const start = p * state.epPageSize + 1;
          const end = Math.min((p + 1) * state.epPageSize, eps.length);
          const btn = document.createElement('button');
          btn.className = 'chip' + (p === state.epRangeIndex ? ' active' : '');
          btn.textContent = start + '-' + end;
          btn.onclick = () => {
            state.epRangeIndex = p;
            renderEpisodes();
          };
          rangeBox.appendChild(btn);
        }
      }

      const grid = $('epGrid');
      grid.innerHTML = '';
      const start = state.epRangeIndex * state.epPageSize;
      const end = Math.min(start + state.epPageSize, eps.length);
      const indices = [];
      for (let i = start; i < end; i++) indices.push(i);
      if (state.epReversed) indices.reverse();

      for (const idx of indices) {
        const ep = eps[idx];
        const btn = document.createElement('button');
        btn.className = 'ep-btn' + (idx === state.epIndex ? ' active' : '');
        btn.textContent = ep.title || ('第' + (idx + 1) + '集');
        btn.onclick = () => {
          state.pendingSeekSec = 0;
          playEpisode(idx);
        };
        grid.appendChild(btn);
      }

      $('prevEpBtn').disabled = state.epIndex <= 0;
      $('nextEpBtn').disabled = state.epIndex < 0 || state.epIndex >= eps.length - 1;
    }

    async function playEpisode(index) {
      const eps = getActiveEpisodes();
      if (index < 0 || index >= eps.length) return;
      state.epIndex = index;
      state.epRangeIndex = Math.floor(index / state.epPageSize);
      renderEpisodes();

      const ep = eps[index];
      $('playStatusText').textContent = '正在解析「' + (ep.title || ('第' + (index + 1) + '集')) + '」...';
      $('extLinks').style.display = 'none';
      $('qualitySelect').style.display = 'none';

      try {
        const res = await apiJson('/api/play', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            sourceId: state.detailSourceId,
            episodeId: ep.id,
            existing: ep.stream || null,
          }),
        });
        const list = [];
        if (res.url) {
          list.push({ url: res.url, quality: res.quality || '默认清晰度', format: res.format || 'auto' });
        }
        for (const alt of (res.alternatives || [])) {
          if (alt.url && !list.some((x) => x.url === alt.url)) {
            list.push({ url: alt.url, quality: alt.quality || '备选', format: alt.format || 'auto' });
          }
        }
        state.currentAlternatives = list;
        renderQualitySelect(list);
        if (list.length === 0) {
          $('playStatusText').textContent = '未解析到可播放地址';
          return;
        }
        applyStreamUrl(list[0].url, ep.title || ('第' + (index + 1) + '集'));
      } catch (e) {
        $('playStatusText').textContent = '解析失败：' + e.message;
        showToast('解析播放流失败：' + e.message);
      }
    }

    function renderQualitySelect(list) {
      const sel = $('qualitySelect');
      sel.innerHTML = '';
      if (list.length <= 1) {
        sel.style.display = 'none';
        return;
      }
      list.forEach((item, i) => {
        const opt = document.createElement('option');
        opt.value = String(i);
        opt.textContent = item.quality;
        sel.appendChild(opt);
      });
      sel.style.display = 'inline-block';
    }

    function applyStreamUrl(url, epLabel) {
      state.currentStreamUrl = url;
      const encoded = encodeURIComponent(url);
      $('vlcLink').href = 'vlc-x-callback://x-callback-url/stream?url=' + encoded;
      $('infuseLink').href = 'infuse://x-callback-url/play?url=' + encoded;
      $('senLink').href = 'senplayer://x-callback-url/play?url=' + encoded;
      $('nplayerLink').href = 'nplayer-' + url;
      $('extLinks').style.display = 'flex';
      $('playStatusText').textContent = '正在播放：' + epLabel;

      videoEl.src = url;
      videoEl.playbackRate = parseFloat($('speedSelect').value) || 1.0;
      const p = videoEl.play();
      if (p && typeof p.catch === 'function') {
        p.catch(() => {
          $('playStatusText').textContent = '已就绪：' + epLabel + '（请点击播放按钮，若无画面可用右侧 VLC / Infuse 打开）';
        });
      }
      syncHistoryNow();
    }

    function syncHistoryNow() {
      if (!state.detail || state.epIndex < 0) return;
      const eps = getActiveEpisodes();
      const ep = eps[state.epIndex];
      if (!ep) return;
      const posMs = Math.floor((videoEl.currentTime || 0) * 1000);
      const durMs = Math.floor((isFinite(videoEl.duration) ? videoEl.duration : 0) * 1000);
      fetch('/api/history', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          sourceId: state.detailSourceId,
          videoId: state.detail.id || state.detailVideoId,
          title: state.detail.title || '',
          coverUrl: state.detail.rawCoverUrl || state.detail.coverUrl || '',
          episodeId: ep.id || '',
          episodeTitle: ep.title || '',
          routeIndex: state.routeIndex,
          positionMs: posMs,
          durationMs: durMs,
        }),
      }).catch(() => {});
    }

    function closePlayer() {
      if (!$('playerView').classList.contains('open')) return;
      syncHistoryNow();
      videoEl.pause();
      videoEl.removeAttribute('src');
      videoEl.load();
      $('playerView').classList.remove('open');
      $('browseView').style.display = 'block';
      $('browseSubbar').style.display = 'flex';
    }

    videoEl.addEventListener('loadedmetadata', () => {
      if (state.pendingSeekSec > 0 && isFinite(videoEl.duration) && state.pendingSeekSec < videoEl.duration - 2) {
        videoEl.currentTime = state.pendingSeekSec;
        state.pendingSeekSec = 0;
      }
      videoEl.playbackRate = parseFloat($('speedSelect').value) || 1.0;
    });
    videoEl.addEventListener('ended', () => {
      syncHistoryNow();
      if ($('autoNextChk').checked) {
        const eps = getActiveEpisodes();
        if (state.epIndex + 1 < eps.length) {
          state.pendingSeekSec = 0;
          playEpisode(state.epIndex + 1);
        }
      }
    });
    videoEl.addEventListener('pause', syncHistoryNow);
    videoEl.addEventListener('error', () => {
      if (state.currentStreamUrl) {
        $('playStatusText').textContent = '浏览器无法直接解码该视频编码（例如 HEVC），请点右侧 VLC / Infuse / SenPlayer 或复制直链播放';
      }
    });

    setInterval(() => {
      if (!videoEl.paused && !videoEl.ended && state.detail) {
        syncHistoryNow();
      }
    }, 15000);

    $('brandBtn').onclick = () => {
      closePlayer();
      if (state.activeSourceId) selectSource(state.activeSourceId);
    };
    $('backBtn').onclick = closePlayer;
    $('historyBtn').onclick = openHistory;
    $('favNavBtn').onclick = openFavorites;
    $('favToggleBtn').onclick = toggleCurrentFavorite;
    $('searchForm').onsubmit = (e) => {
      e.preventDefault();
      runSearch($('searchInput').value);
    };
    $('loadMoreBtn').onclick = () => {
      const t = (state.activeTab && state.activeTab.target) || { type: 'home', id: 'home', title: '首页' };
      loadPage(t, state.page, true);
    };
    $('prevEpBtn').onclick = () => { state.pendingSeekSec = 0; playEpisode(state.epIndex - 1); };
    $('nextEpBtn').onclick = () => { state.pendingSeekSec = 0; playEpisode(state.epIndex + 1); };
    $('reverseEpBtn').onclick = () => { state.epReversed = !state.epReversed; renderEpisodes(); };
    $('speedSelect').onchange = () => { videoEl.playbackRate = parseFloat($('speedSelect').value) || 1.0; };
    $('qualitySelect').onchange = () => {
      const idx = parseInt($('qualitySelect').value, 10);
      const item = state.currentAlternatives[idx];
      if (item && item.url) {
        const cur = videoEl.currentTime || 0;
        state.pendingSeekSec = Math.floor(cur);
        const eps = getActiveEpisodes();
        const ep = eps[state.epIndex];
        applyStreamUrl(item.url, (ep ? ep.title : '') + ' · ' + item.quality);
      }
    };
    $('copyStreamBtn').onclick = async () => {
      if (!state.currentStreamUrl) return;
      try {
        await navigator.clipboard.writeText(state.currentStreamUrl);
        showToast('已复制当前剧集局域网播放地址');
      } catch (_) {
        const ta = document.createElement('textarea');
        ta.value = state.currentStreamUrl;
        document.body.appendChild(ta);
        ta.select();
        document.execCommand('copy');
        ta.remove();
        showToast('已复制当前剧集局域网播放地址');
      }
    };

    init();
  </script>
</body>
</html>
''';
