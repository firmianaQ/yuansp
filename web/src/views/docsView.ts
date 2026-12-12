import pages from 'virtual:yuansp-docs';
import { repo } from '../site.ts';

export function renderDocs(slug?: string, section = ''): HTMLElement {
  const page = pages.find(p => p.slug === slug) ?? pages[0];
  try { section = decodeURIComponent(section); } catch { section = ''; }
  const root = document.createElement('div');
  root.className = 'docs';
  root.innerHTML = `<nav class="docs-menu" aria-label="文档列表">
      ${pages.map(p => `<a href="#docs/${p.slug}" ${p === page ? 'aria-current="page"' : ''}>${p.title}</a>`).join('')}
    </nav>
    <aside class="docs-toc"><strong>本页目录</strong>
      ${page.headings.map(({text,key}) => `<a href="#docs/${page.slug}/${key}" ${key === section ? 'aria-current="location"' : ''}>${text}</a>`).join('')}
    </aside>
    <article class="docs-article">${page.html}
      <a href="${repo}/blob/main/${page.file}">在 GitHub 查看原文 ↗</a>
    </article>`;
  const target = [...root.querySelectorAll('.docs-article [id]')].find(h => h.id === section);
  target?.classList.add('target');
  return root;
}
