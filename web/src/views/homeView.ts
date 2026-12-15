import { icon, repo } from '../site.ts';

const scenes = [
  ['ridge', '山间晨光', '徒步者眺望日出时的群山和湖面'],
  ['coast', '海岸灯塔', '夕阳下的灯塔与海岸'],
  ['night', '星空露营', '夜空下亮着灯的帐篷'],
];
const guides = [
  ['folder', '本地视频', '添加本地视频', '选择一个文件，或设置扫描目录，按文件夹浏览电脑里的影片。'],
  ['layers', '视频源', '连接个人媒体库', '添加 WebDAV、Emby、Jellyfin 或 Plex，直接浏览自己的收藏。'],
  ['cast', '局域网控制台', '用手机选集', '电脑运行 KINOX，手机连上同一网络，在浏览器里搜索、选集和播放。'],
] as const;

export function renderHomeView(): HTMLElement {
  const root = document.createElement('div');
  root.innerHTML = `
    <section class="hero">
      <div class="intro">
        <div class="eyebrow">KINOX <span>开源个人黑曜影院</span></div>
        <h1>你的片库，<br><em>随心播放。</em></h1>
        <p>从本地文件到家庭媒体库，在电脑上沉浸观影，也能用手机浏览器选集播放。</p>
        <div class="actions"><a class="btn btn-primary" href="#download">${icon('download')}下载 KINOX</a>
          <a class="btn" href="#docs">${icon('book')}使用指南</a></div>
        <small>Windows　·　Android　·　iOS / iPadOS　·　macOS</small>
      </div>
      <figure class="showcase" aria-label="播放器插画演示">
        <img width="1600" height="900" fetchpriority="high">
        <figcaption>播放器示意</figcaption>
        <div class="controls">
          <div class="scene-bars">${scenes.map(([,title]) => `<button aria-label="切换到${title}"></button>`).join('')}</div>
          <button class="prev" aria-label="上一张">${icon('left')}</button>
          <button class="next" aria-label="下一张">${icon('right')}</button>
          <strong aria-live="polite"></strong><span></span>
          <button class="zoom" aria-label="放大插画">${icon('expand')}</button>
        </div>
      </figure>
      <dialog class="large-scene" aria-label="插画大图"><img><button aria-label="关闭大图">${icon('close')}</button></dialog>
    </section>
    <section class="quick-start"><h2>从这里开始</h2>
      <div class="grid-3">${guides.map(([symbol,slug,title,description]) => `
        <a class="card guide-link" href="#docs/guide/${slug}"><div>${icon(symbol)}${icon('arrow')}</div>
          <h3>${title}</h3><p>${description}</p></a>`).join('')}
      </div>
    </section>
    <div class="tools-row"><h2>开发工具</h2>
      <a href="#studio">打开源工坊 ${icon('arrow')}</a><a href="#preview">预览布局 ${icon('arrow')}</a>
    </div>`;
  const image = root.querySelector('figure img') as HTMLImageElement;
  const bars = root.querySelectorAll<HTMLButtonElement>('.scene-bars button');
  const dialog = root.querySelector('dialog')!;
  let current = 0;
  function show(index: number) {
    current = (index + scenes.length) % scenes.length;
    const [name,title,alt] = scenes[current];
    image.src = `./scenes/${name}.webp`;
    image.alt = alt;
    root.querySelector('.controls strong')!.textContent = title;
    root.querySelector('.controls span')!.textContent = `0${current + 1} / 0${scenes.length}`;
    bars.forEach((button,i) => button.setAttribute('aria-pressed', String(i === current)));
  }
  bars.forEach((button,i) => button.onclick = () => show(i));
  root.querySelector<HTMLButtonElement>('.prev')!.onclick = () => show(current - 1);
  root.querySelector<HTMLButtonElement>('.next')!.onclick = () => show(current + 1);
  root.querySelector<HTMLButtonElement>('.zoom')!.onclick = () => {
    dialog.querySelector('img')!.replaceWith(image.cloneNode());
    dialog.showModal();
  };
  dialog.onclick = () => dialog.close();
  show(0);
  return root;
}

const platforms = [
  ['desktop', 'Windows x64', 'kinox-windows-x64.zip', 'kinox-windows-x64-release', '解压后从完整目录启动 kinox.exe，保留 DLL 和 data 文件夹。从 Actions 下载时，还需解压内层 ZIP。'],
  ['phone', 'Android', 'kinox-android-*.apk（按架构选择）', 'kinox-android-apks', '多数新手机选择 arm64-v8a。覆盖安装需要新旧安装包的签名一致，卸载前请先导出备份。'],
  ['phone', 'iPhone / iPad', 'kinox-ios-unsigned.ipa', 'kinox-ios-unsigned-release', 'IPA 未签名，需要自行签名后安装。同一局域网内，也可直接用 Safari 访问电脑上的控制台。'],
  ['desktop', 'macOS', 'kinox-macos.zip', 'kinox-macos-bundle', '解压 ZIP 取得 KINOX.app。从 Actions 下载时，继续解压内层 ZIP。分发前需自行处理签名和公证。'],
] as const;

export function renderDownloads(): HTMLElement {
  const root = document.createElement('section');
  root.className = 'downloads';
  root.innerHTML = `<h1>下载 KINOX（影曜）</h1><p>先在 GitHub Releases 查看发布附件。若没有对应版本，可登录 GitHub 获取近期构建。</p>
    <div class="actions"><a class="btn btn-primary" href="${repo}/releases">${icon('download')}查看 Releases</a>
      <a class="btn" href="${repo}/actions/workflows/ci.yml">${icon('github')}查看 Actions 构建</a></div>
    <div class="grid-2">${platforms.map(([symbol,title,file,artifact,note]) => `
      <section class="card"><h2>${icon(symbol)}${title}</h2><p>${note}</p>
      <dl><dt>发布附件</dt><dd><code>${file}</code></dd><dt>Actions 产物</dt><dd><code>${artifact}</code></dd></dl></section>`).join('')}
    </div>
    <h2>如何找到安装包？</h2>
    <p>打开发行版的 Assets，按上表选择文件，可用 SHA256SUMS.txt 校验。使用 Actions 时，打开包含目标平台的成功运行，在底部 Artifacts 下载并解压。构建产物保留 14 天。</p>
    <p>常规客户端推送默认构建 Windows 和 iOS。Android 和 macOS 请查看手动构建或发版记录。</p>
    <div class="actions"><a href="#docs">首次使用指南 →</a><a href="#docs/build">自行构建 →</a></div>`;
  return root;
}
