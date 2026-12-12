import { ENGINE_META, type SourceEngineType } from '../types.ts';

/**
 * 渲染开源主页视图：项目亮点、YSP-v2 架构图解、引擎对比、多端下载指引与开源免责声明
 */
export function renderHomeView(onNavigate: (tab: string) => void): HTMLElement {
  const container = document.createElement('div');

  const engineKeys: SourceEngineType[] = ['catalog', 'cms', 'rule', 'js', 'legacyJsV1'];
  const engineCardsHtml = engineKeys
    .map((key) => {
      const meta = ENGINE_META[key];
      return `
        <article class="card">
          <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:8px;">
            <strong style="font-size:15px;">${meta.label}</strong>
            <span class="badge badge-primary">${meta.badge}</span>
          </div>
          <p class="source-desc" style="margin-bottom:10px;">${meta.summary}</p>
          <div style="font-size:12px;color:var(--text-muted);">编写门槛：<strong>${meta.difficulty}</strong></div>
        </article>
      `;
    })
    .join('');

  container.innerHTML = `
    <section class="hero">
      <div class="hero-eyebrow">YSP-v2 开放源协议 · 零私服 · 五端原生支持</div>
      <h1>猿视频（YuanSP）— 开源全平台模块化视频聚合框架</h1>
      <p>
        一套基于 Flutter + libmpv 构建的纯粹本地播放器与开放插件生态。软件主体与视频源彻底分离，支持 Catalog 片单、MacCMS v10、声明式规则、异步 JS 沙盒与旧版安卓兼容垫片，通过 GitHub 仓库与 SHA-256 校验实现安全、透明、跨端一致的视听体验。
      </p>
      <div class="hero-actions">
        <button class="btn hero-btn-light" data-go="store">浏览开源源商店</button>
        <button class="btn hero-btn-ghost" data-go="studio">打开 YSP-v2 源工坊</button>
        <button class="btn hero-btn-ghost" data-go="preview">体验 7 种响应式排版</button>
      </div>
    </section>

    <section class="section">
      <div class="section-header">
        <div>
          <h2 class="section-title">核心架构优势</h2>
          <p class="section-desc">彻底告别封闭私服与碎片化硬编码，回归开源、安全与极速响应。</p>
        </div>
      </div>
      <div class="grid-4">
        <div class="card">
          <span class="badge badge-primary" style="margin-bottom:8px;">五端统一内核</span>
          <h3 style="margin:0 0 6px;font-size:16px;">Android / Apple / 桌面</h3>
          <p class="source-desc">一套 Flutter + media_kit（libmpv）代码原生适配手机、平板、macOS 与 Windows，支持硬解与手势控制。</p>
        </div>
        <div class="card">
          <span class="badge badge-success" style="margin-bottom:8px;">零私服零埋点</span>
          <h3 style="margin:0 0 6px;font-size:16px;">GitHub 分发与校验</h3>
          <p class="source-desc">源仓库订阅、单源更新与 Releases 版本检查均直连 GitHub，内建 SHA-256 完整性防篡改与镜像容灾。</p>
        </div>
        <div class="card">
          <span class="badge badge-primary" style="margin-bottom:8px;">双形态全能播</span>
          <h3 style="margin:0 0 6px;font-size:16px;">影院详情 + 短视频流</h3>
          <p class="source-desc">既可展示多线路选集影院、弹幕、外挂字幕，也能一键进入抖音式上下滑沉浸流与创作者主页。</p>
        </div>
        <div class="card">
          <span class="badge badge-warning" style="margin-bottom:8px;">高性能本地网关</span>
          <h3 style="margin:0 0 6px;font-size:16px;">Range 206 + Isolate 解密</h3>
          <p class="source-desc">纯 Dart 本地代理支持断点拖拽、HLS Key 托管与后台 Isolate 并发 AES/XOR 解密，拖拽秒开零卡顿。</p>
        </div>
      </div>
    </section>

    <section class="section">
      <div class="section-header">
        <div>
          <h2 class="section-title">YSP-v2 系统架构拓扑</h2>
          <p class="section-desc">全仓 Monorepo 分层解耦，从开放仓库到多端渲染数据流清晰可追溯。</p>
        </div>
      </div>
      <div class="arch-diagram">
        <div class="arch-node">
          <span class="arch-step">01 · 开放源生态</span>
          <div class="arch-name">GitHub / Web 源工坊</div>
          <div class="arch-detail">托管 index.json、*.ysp.json 与可选 Cloudflare 加速代理，生成 yuansp:// 深链与二维码。</div>
        </div>
        <div class="arch-node">
          <span class="arch-step">02 · 协议规范层</span>
          <div class="arch-name">ysp_protocol</div>
          <div class="arch-detail">定义 SourceManifest、MediaItem、VideoDetail、LayoutHint、SemVer 与 SHA-256 校验器。</div>
        </div>
        <div class="arch-node">
          <span class="arch-step">03 · 执行引擎层</span>
          <div class="arch-name">ysp_engine</div>
          <div class="arch-detail">统一调度 Catalog / MacCMS / Rule / 异步 JS 沙盒 / Legacy v1 垫片与并发聚合搜索。</div>
        </div>
        <div class="arch-node">
          <span class="arch-step">04 · 本地媒体网关</span>
          <div class="arch-name">ysp_proxy</div>
          <div class="arch-detail">127.0.0.1 回环 HTTP Range 206 代理、M3U8 重写、HLS 离线缓存与原生字节解密。</div>
        </div>
        <div class="arch-node">
          <span class="arch-step">05 · 全平台前端</span>
          <div class="arch-name">Flutter App</div>
          <div class="arch-detail">Riverpod + Drift 本地 SQLite + media_kit 播放器 + 纯 Dart DLNA 局域网大屏投屏。</div>
        </div>
      </div>
    </section>

    <section class="section">
      <div class="section-header">
        <div>
          <h2 class="section-title">五轨执行引擎矩阵</h2>
          <p class="section-desc">从零代码片单到高自由度异步脚本，满足不同技术背景的开源贡献者。</p>
        </div>
        <button class="btn btn-sm" data-go="studio">去源工坊试试</button>
      </div>
      <div class="grid-3">
        ${engineCardsHtml}
      </div>
    </section>

    <section class="section">
      <div class="section-header">
        <div>
          <h2 class="section-title">多端获取与编译发布</h2>
          <p class="section-desc">所有发行包均由 GitHub Actions 从公开源码自动编译产出，不经任何第三方闭源打包。</p>
        </div>
      </div>
      <div class="grid-4">
        <div class="card">
          <h3 style="margin:0 0 6px;font-size:15px;">Android 手机 / 平板</h3>
          <p class="source-desc" style="margin-bottom:10px;">提供 arm64-v8a / armeabi-v7a / x86_64 分架构 Release APK，支持 yuansp:// 深链唤起。</p>
          <span class="badge">flutter build apk --split-per-abi</span>
        </div>
        <div class="card">
          <h3 style="margin:0 0 6px;font-size:15px;">iOS / iPadOS</h3>
          <p class="source-desc" style="margin-bottom:10px;">全面兼容 iPhone 与 iPad 分屏/多方向旋转，支持本地网络 DLNA 投屏。</p>
          <span class="badge">flutter build ios --release</span>
        </div>
        <div class="card">
          <h3 style="margin:0 0 6px;font-size:15px;">macOS 桌面端</h3>
          <p class="source-desc" style="margin-bottom:10px;">Apple Silicon 与 Intel 通用沙盒应用包，导航栏自动切换为侧边 Rail。</p>
          <span class="badge">flutter build macos --release</span>
        </div>
        <div class="card">
          <h3 style="margin:0 0 6px;font-size:15px;">Windows x64</h3>
          <p class="source-desc" style="margin-bottom:10px;">原生 Win32 + libmpv 硬件加速渲染，支持快捷键调节倍速与音量。</p>
          <span class="badge">flutter build windows --release</span>
        </div>
      </div>
      <div class="card" style="margin-top:16px;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:12px;">
        <div>
          <strong>通过 GitHub Releases 获取预编译安装包或自行触发构建</strong>
          <div class="source-desc">在 GitHub Actions 的 <code>CI &amp; Build</code> 中可按需构建 Android APK、macOS ZIP、Windows ZIP 和 iOS 未签名 IPA。</div>
        </div>
        <a class="btn btn-primary" href="https://github.com/firmianaQ/yuansp/releases" target="_blank" rel="noopener noreferrer">查看 GitHub Releases</a>
      </div>
    </section>

    <section class="section">
      <div class="card" style="border-left:4px solid var(--primary);">
        <h3 style="margin:0 0 8px;font-size:16px;">开源合规与免责声明</h3>
        <p class="source-desc" style="line-height:1.75;">
          猿视频（YuanSP）是一款纯本地运行的开源通用媒体聚合播放器软件框架，项目本身不托管、不存储、不分发任何受版权保护的影视媒体内容，也不包含任何商业广告、用户统计埋点或私有服务端。本网站展示的演示源仅引用 Blender Foundation 开源电影、W3C、Apple 及 Mux 公开测试流等合法开放授权资源。用户通过外部仓库导入或编写任何第三方源时，须自行确保数据源符合所在地法律法规与版权协议。
        </p>
      </div>
    </section>
  `;

  container.querySelectorAll<HTMLElement>('[data-go]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const target = btn.getAttribute('data-go');
      if (target) onNavigate(target);
    });
  });

  return container;
}
