# 视频源仓库与静态网站分发

[文档目录](README.md) · [编写视频源](SOURCE_AUTHORING.md) · [索引字段](PROTOCOL_V2.md#仓库索引) · [客户端构建](MULTIPLATFORM_BUILD.md)

分享单个源时可以直接提供 `.ysp.json` 文件，用户按[本地配置导入步骤](USER_GUIDE.md#视频源)添加。希望用户从一个地址选择、安装或更新多个源时，可以发布仓库索引。仅发布你有权分发的内容，提交前移除账号、令牌和私有媒体地址。

## 生成与校验索引

以下命令从仓库根目录运行，建议使用 Node.js 24。自建仓库时可保留 [sources](../sources/) 下的 `demos/`、`registry/`、`schema/` 和 `tools/` 目录结构，并在[生成器](../sources/tools/build_registry.mjs)中调整仓库标识、名称、主页和镜像列表。

1. 把清单放在 [sources/demos](../sources/demos/) 第一层，文件名以 `.ysp.json` 结尾。每个源使用唯一且稳定的 `id`，更新内容时递增 `version`。独立的 `.js` 文件不会成为索引条目。
2. 新增、修改或移除清单后执行生成命令，检查 [registry/index.json](../sources/registry/index.json) 的差异。只想复现 CI 检查时，仅运行第二条命令。

```sh
node sources/tools/build_registry.mjs
node sources/tools/build_registry.mjs --check
```

3. 同时提交清单和生成的索引。`--check` 验证字段、部分嵌套 URL、枚举、时间戳有效性，以及除 `updatedAt` 外的索引内容和文件摘要。它不会请求媒体地址或执行清单中的脚本。

**Windows 换行**　生成器按文件原始字节计算 SHA-256。[Git 属性](../.gitattributes)将 `sources/demos/*.ysp.json` 固定为 LF。旧工作区可用 `git ls-files --eol -- "sources/demos/*.ysp.json"` 检查。若显示 `w/crlf`，请用编辑器将对应清单保存为 UTF-8、LF，再校验索引。

## 发布可订阅的地址

项目官网不提供视频源目录、清单下载或订阅地址。以下步骤仅适用于独立托管自己有权分发的内容。

[客户端](../packages/ysp_engine/lib/src/services/github_repo_service_impl.dart)以索引所在目录解析相对 URL。生成器写入的地址为 `demos/文件名.ysp.json`。在独立站点将生成的索引另存为 `index.json`，并在同一级目录下放置 `demos/` 和需要分发的清单。直接使用仓库中 `registry/index.json` 的原始地址会让客户端去请求不存在的 `registry/demos/`。

### 验证订阅

1. 确认索引 URL 返回 JSON，条目 URL 返回对应的清单原文。不要使用 GitHub 的 HTML 文件预览页作为静态文件地址。
2. 在「视频源」→「高级扩展」→「订阅源仓库」填写实际发布地址，例如 `https://example.org/sources/index.json`，点「订阅」。选择一个源完成安装，再测试分类、搜索、详情和播放。
3. 若列表可见而安装返回 `404`，先按上面的规则检查路径。若出现 `checksumMismatch`，比较线上文件与索引的 SHA-256，检查换行、编码和缓存。摘要可验证文件与索引一致，仍需确认发布者可信。

## 静态网站与 GitHub Pages

本地预览时从仓库根目录运行以下命令。在 `web/` 中使用 `npm run build` 生成 `web/dist/`，可独立执行，无需先启动开发服务器。

```sh
cd web
npm ci
npm run dev
```

[Vite 配置](../web/vite.config.ts)只构建官网。`sources/` 下的索引和清单不随网站发布。旧版开发环境若仍有自动生成的 `web/public/sources/`，请将它移出网站静态目录。

| 工作流 | 触发与职责 |
| --- | --- |
| [CI & Build](../.github/workflows/ci.yml) | 向 `main` 提交 PR 或推送时检查已提交的索引并构建网站，也可手动运行检查 |
| [Deploy Pages](../.github/workflows/pages.yml) | `main` 上的 `web/`、`docs/`、`app/README.md` 或该工作流变化时触发，也可手动运行。构建并部署 `web/dist/` |

自建 GitHub Pages 时，在仓库 **Settings → Pages** 里将来源设为 **GitHub Actions**，部署地址以工作流输出为准。Pages 提供下载入口、在线文档和源工坊。手机访问正在运行的电脑客户端请用[局域网控制台](USER_GUIDE.md#局域网控制台)。公开 GitHub 文件的转发选项见 [Worker 说明](../server/cf-github-proxy/README.md)。
