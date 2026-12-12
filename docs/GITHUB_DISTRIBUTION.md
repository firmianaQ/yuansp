# GitHub 源仓库分发、自动校验与加速部署指南

猿视频完全不设任何中心化私有服务端。任何开发者或社区都可以用自己的 GitHub 账号免费维护源仓库，借助仓库自带的校验脚本、GitHub Actions、GitHub Pages 与深链协议实现全自动分发。

---

## 1. Fork 或自建 GitHub 源仓库

您既可以直接 Fork 本仓库，也可以新建一个结构极简的公开 GitHub 仓库来托管自己的开源源集合：

```text
my-yuansp-sources/
├── demos/                        # 存放所有 *.ysp.json 源清单与可选远程脚本
│   ├── my-cinema.ysp.json
│   └── my-shorts.ysp.json
├── registry/
│   └── index.json                # 由构建脚本自动生成的仓库总索引
├── schema/                       # 协议 JSON Schema（用于校验与编辑器补全）
└── tools/
    └── build_registry.mjs        # 零依赖 Node 校验与哈希计算脚本
```

---

## 2. 使用 `build_registry.mjs` 自动算 SHA-256 与校验

每当您在 `demos/` 中新增、更新或删除了 `.ysp.json` 文件后，执行以下命令即可完成结构校验并自动重算每个源文件的 64 位 SHA-256 摘要：

```bash
cd sources

# 1. 校验全部源并重新生成 registry/index.json
node tools/build_registry.mjs

# 2. 模拟 CI 环境执行一致性核验（若哈希或结构不一致则以退出码 1 报错）
node tools/build_registry.mjs --check
```

### 为什么必须计算 SHA-256？

猿视频客户端的 `GitHubRepoService.fetchSourceContent()` 在 `verifySha256 = true`（默认开启）时，会拿下载到的 `.ysp.json` 原文重新计算 SHA-256 并与 `index.json` 中记录的摘要对比。一旦发现被中间人劫持、CDN 缓存错乱或非授权篡改，客户端将立即拦截加载并抛出 `YspErrorCode.checksumMismatch`。

---

## 3. 搭配 GitHub Actions & GitHub Pages 自动化发布

主仓已内置两条自动化工作流，Fork 后开启 GitHub Pages（Source 选择 **GitHub Actions**）即可零成本上线自己的静态源商店官网：

1. **`.github/workflows/ci.yml`（向 `main` 推送或提交 PR 时校验，支持[多端构建和发版](MULTIPLATFORM_BUILD.md)）**：
   - 自动执行 `cd sources && node tools/build_registry.mjs --check`，防止提交语法错误或忘记更新哈希的 PR 合入主干。
   - 自动构建 `web/` 静态前端，确保页面无 TypeScript 编译错误。
2. **`.github/workflows/pages.yml`（`main` 上的 `web/`、`sources/` 或此工作流变化时上线，也可手动运行）**：
   - 自动执行 `node tools/build_registry.mjs` 生成最新索引。
   - 执行 `npm run build` 打包 `web/`（构建插件会自动同步 `sources/registry`、`sources/demos`、`sources/schema` 至 `public/sources/`，工作流也会同步复制到 `dist/sources/`）。
   - 自动发布到 `https://<你的用户名>.github.io/<仓库名>/`。

> 上线后，您的**源商店网页**与**仓库订阅 JSON 地址**（`https://<你的用户名>.github.io/<仓库名>/sources/registry/index.json`）立即可用，且天然享受 GitHub Pages 全球 CDN。

---

## 4. 通过 `yuansp://` 深链与二维码一键分享

猿视频在 Android（`AndroidManifest.xml`）与 iOS/iPadOS（`Info.plist`）均已注册自定义协议头 `yuansp://`，支持从外部浏览器或 Web 源商店直接拉起 App 导入：

- **导入单个源清单**：
  ```text
  yuansp://import?url=https%3A%2F%2Fraw.githubusercontent.com%2F<owner>%2F<repo>%2Fmain%2Fsources%2Fdemos%2Fblender-open-movies.ysp.json
  ```
- **订阅完整源仓库**：
  ```text
  yuansp://import?repo=https%3A%2F%2Fraw.githubusercontent.com%2F<owner>%2F<repo>%2Fmain%2Fsources%2Fregistry%2Findex.json
  ```

在 Web 源商店中，点击任意源卡片的 **「深链 & 二维码」** 或顶部 **「订阅整仓二维码」**，页面内建的纯前端 SVG 二维码生成器会即时输出标准矩阵图（无需把链接发往任何第三方二维码接口），使用手机扫码即可直达导入。

---

## 5. 配置多镜像容灾与可选自建 Cloudflare 加速

部分地区网络直连 `raw.githubusercontent.com` 或 `github.com` 可能较慢，推荐采用“仓库默认镜像 + 客户端测速 + 可选私有加速”三级容灾：

1. **在 `index.json` 声明 `mirrors` 列表**：
   `build_registry.mjs` 默认在索引中写入常用社区前缀（如 `https://mirror.ghproxy.com/`、`https://ghfast.top/`），客户端会自动对镜像发起延迟探测（`probeMirrorLatency`）并按可用性轮询。
2. **在客户端设置中添加个人加速节点**：
   打开 **猿视频 App -> 设置 -> GitHub 镜像与加速设置**，支持输入自定义加速前缀。
3. **1 分钟部署专属 Cloudflare Worker（完全可选）**：
   如果您担心社区公共镜像被限流，可按 [server/cf-github-proxy/README.md](../server/cf-github-proxy/README.md) 使用 `npx wrangler deploy` 一键部署白名单代理，再将 Worker 域名填入 App 镜像前缀即可。**注意：不部署该 Worker 时，客户端照样可 100% 正常工作。**
