import './style.css';
import './site.css';
import { renderHomeView, renderDownloads } from './views/homeView.ts';
import { icon, repo } from './site.ts';

const pages = { home: '首页', download: '下载', docs: '文档', studio: '源工坊', preview: '布局预览' };
type Page = keyof typeof pages;
const app = document.querySelector<HTMLElement>('#app')!;
app.innerHTML = `
  <header class="topbar"><div class="topbar-inner">
    <a class="brand" href="#home"><img src="./icons/icon-192.png" width="34" height="34" alt="">猿视频 <span>YuanSP</span></a>
    <nav id="nav" aria-label="主导航">${Object.entries(pages).map(([id,name]) => `<a href="#${id}">${name}</a>`).join('')}</nav>
    <div class="topbar-actions">
      <a class="github" href="${repo}" target="_blank" rel="noopener" aria-label="GitHub 仓库">${icon('github')}<span>GitHub</span></a>
      <button class="icon-btn" id="theme"></button>
      <button class="icon-btn" id="menu" aria-controls="nav" aria-expanded="false" aria-label="导航菜单">${icon('menu')}</button>
    </div>
  </div></header>
  <main class="main-container" id="view-outlet" tabindex="-1"></main>
  <footer><div class="footer-inner"><span>猿视频 YuanSP · <a href="${repo}/blob/main/LICENSE">MIT License</a></span>
    <a href="#docs">使用指南</a><a href="${repo}/issues">问题反馈</a><a href="${repo}">GitHub ↗</a>
  </div></footer>`;
const outlet = document.querySelector<HTMLElement>('main')!;
const menu = document.querySelector<HTMLButtonElement>('#menu')!;
const theme = document.querySelector<HTMLButtonElement>('#theme')!;
const key = 'yuansp_web_theme';
function setTheme(dark: boolean) {
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  theme.innerHTML = icon(dark ? 'sun' : 'moon');
  theme.title = dark ? '切换浅色模式' : '切换深色模式';
  theme.setAttribute('aria-label',theme.title);
  document.querySelector('meta[name="theme-color"]')?.setAttribute('content',dark ? '#0c1718' : '#f8faf8');
}
let dark = matchMedia('(prefers-color-scheme: dark)').matches;
try { dark = localStorage.getItem(key) ? localStorage.getItem(key) === 'dark' : dark; } catch { /* storage unavailable */ }
setTheme(dark);
theme.onclick = () => {
  setTheme(dark = !dark);
  try { localStorage.setItem(key, dark ? 'dark' : 'light'); } catch { /* session only */ }
};
function setMenu(open: boolean) {
  menu.setAttribute('aria-expanded', String(open));
  menu.innerHTML = icon(open ? 'close' : 'menu');
  document.querySelector('#nav')!.classList.toggle('open',open);
}
menu.onclick = event => {
  event.stopPropagation();
  setMenu(menu.getAttribute('aria-expanded') !== 'true');
};
document.addEventListener('click', e => {
  if (menu.getAttribute('aria-expanded') === 'true' && !menu.contains(e.target as Node)) setMenu(false);
});
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {setMenu(false);menu.focus();}
});
function onToast(message: string) {
  document.querySelector('.toast')?.remove();
  const toast = document.createElement('div');
  toast.className = 'toast';
  toast.role = 'status';
  toast.textContent = message;
  document.body.append(toast);
  setTimeout(() => toast.remove(), 2500);
}

let studio: HTMLElement | undefined;
let generation = 0;
async function navigate() {
  const token = ++generation;
  const [id, doc, section] = location.hash.slice(1).split('/');
  const page: Page = Object.hasOwn(pages,id) ? id as Page : 'home';
  if (id && !Object.hasOwn(pages, id)) history.replaceState(null, '', '#home');
  document.title = `${page === 'home' ? '开源个人视频播放器' : pages[page]} · 猿视频 YuanSP`;
  document.querySelectorAll('#nav a').forEach(link => {
    if (link.getAttribute('href') === `#${page}`) link.setAttribute('aria-current','page');
    else link.removeAttribute('aria-current');
  });
  document.querySelector<HTMLDialogElement>('#ysp-preview-player-modal')?.close();
  outlet.setAttribute('aria-busy','true');
  let view: HTMLElement;
  try {
    switch (page) {
      case 'studio': {
        const {renderStudioView} = await import('./views/studioView.ts');
        studio ??= renderStudioView({onToast});
        view = studio;
        break;
      }
      case 'preview': view = (await import('./views/layoutPreviewView.ts')).renderLayoutPreviewView(); break;
      case 'docs': view = (await import('./views/docsView.ts')).renderDocs(doc,section); break;
      case 'download': view = renderDownloads(); break;
      default: view = renderHomeView();
    }
  } catch (err) {
    console.error(err);
    view = document.createElement('div');
    view.innerHTML = '<p>页面加载失败，请检查网络或刷新后重试。</p><button class="btn">重新加载</button>';
    view.querySelector('button')!.onclick = () => location.reload();
  }
  if (token !== generation) return;
  outlet.removeAttribute('aria-busy');
  outlet.replaceChildren(view);
  if (token > 1) outlet.focus({preventScroll:true});
  window.scrollTo(0,0);
  view.querySelector('.docs-article .target')?.scrollIntoView();
}
window.addEventListener('hashchange',navigate);
void navigate();
