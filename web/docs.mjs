import fs from 'node:fs';
import path from 'node:path';
import MarkdownIt from 'markdown-it';

const pages = [
  ['guide', '使用指南', 'docs/USER_GUIDE.md'],
  ['index', '文档目录', 'docs/README.md'],
  ['app', '客户端开发', 'app/README.md'],
  ['build', '构建与发布', 'docs/MULTIPLATFORM_BUILD.md'],
  ['architecture', '系统架构', 'docs/ARCHITECTURE.md'],
];

function resolveLink(file, href) {
  if (/^(?:[a-z]+:|\/\/)/i.test(href)) return href;
  const [relative, fragment] = decodeURIComponent(href).split('#');
  const target = relative ? path.posix.join(path.posix.dirname(file), relative) : file;
  if (target === 'README.md' && !fragment) return '#home';
  if (target === 'README.md' && fragment === '下载与安装') return '#download';
  const match = pages.find(([, , name]) => name === target);
  if (match) return `#docs/${match[0]}${fragment ? '/' + fragment : ''}`;
  const kind = target.endsWith('/') ? 'tree' : 'blob';
  return `https://github.com/firmianaQ/yuansp/${kind}/main/${target}${fragment ? '#' + fragment : ''}`;
}

export function docsPlugin(root) {
  const id = 'virtual:yuansp-docs';
  const md = new MarkdownIt({ html: false });
  return {
    name: 'yuansp-docs',
    resolveId(name) { if (name === id) return '\0' + id; },
    load(name) {
      if (name !== '\0' + id) return;
      const links = new Set();
      const anchors = new Set();
      const articles = pages.map(([slug, title, file]) => {
        const filename = path.join(root, file);
        this.addWatchFile(filename);
        const source = fs.readFileSync(filename, 'utf8').replace(/^> \[!WARNING\]/gm, '> **注意**　')
          .replace(/^> \[!IMPORTANT\]/gm, '> **重要**　');
        const tokens = md.parse(source, {});
        const headings = [];
        for (const [i, token] of tokens.entries()) {
          if (token.type === 'heading_open') {
            const text = tokens[i + 1].children.map(t => t.content).join('');
            const key = text.toLowerCase().replace(/[^\p{L}\p{N}_\s-]/gu, '').replace(/\s/g, '-');
            const route = `#docs/${slug}/${key}`;
            if (anchors.has(route)) throw new Error(`文档标题重复 ${route}`);
            anchors.add(route);
            token.attrSet('id', key);
            if (token.tag === 'h2') headings.push({ text: md.utils.escapeHtml(text), key });
          }
          for (const link of token.children || []) {
            if (link.type !== 'link_open') continue;
            const to = resolveLink(file, link.attrGet('href'));
            if (/^#docs\/[^/]+\//.test(to)) links.add(to);
            link.attrSet('href', to);
          }
        }
        return { slug, title, file, headings, html: md.renderer.render(tokens, md.options, {}) };
      });
      for (const link of links) if (!anchors.has(link)) throw new Error(`无效文档章节 ${link}`);
      return `export default ${JSON.stringify(articles)}`;
    },
  };
}
