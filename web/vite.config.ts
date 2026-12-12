import { existsSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';
import { docsPlugin } from './docs.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));

export default defineConfig({
  base: './',
  // Navigation uses hashes. Missing files should return 404, including old subscription URLs.
  appType: 'mpa',
  plugins: [
    docsPlugin(root),
    {
      name: 'exclude-source-manifests',
      configResolved({ publicDir }) {
        // Previous builds generated ignored files here. Vite would publish them again.
        if (!publicDir || !existsSync(publicDir)) return;
        const files = readdirSync(publicDir, { recursive: true, encoding: 'utf8' });
        if (files.some(file => file === 'sources' || file.endsWith('.ysp.json'))) {
          throw new Error('请将旧版生成的 public/sources 目录和视频源清单移出官网静态目录。');
        }
      },
    },
  ],
});
