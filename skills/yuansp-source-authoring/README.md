# 猿视频 AI 写源工具

[技能指令](SKILL.md) · [验证脚本](scripts/validate_source.mjs) · [源开发教程](../../docs/SOURCE_AUTHORING.md) · [文档目录](../../docs/README.md)

`yuansp-source-authoring` 帮助支持 Skill 的编程助手为自有或已获授权的媒体服务编写 YSP-v2 清单。简单片单可直接使用 `catalog`。需要编写 JavaScript 时，可以使用随附的 Node.js 工具检查主要调用步骤。

## 使用方式

从[项目仓库](https://github.com/firmianaQ/yuansp)获取源码，完整复制 `skills/yuansp-source-authoring/` 到所用工具支持的技能目录，保留 `SKILL.md` 与 `scripts/` 的相对位置。也可在项目会话里直接引用[技能指令](SKILL.md)。当前客户端发版工作流不单独打包 Skill。

给助手提供接口说明、脱敏的响应样例和预期的分类、搜索、选集行为。例如可以这样描述需求。

> 请参考 yuansp-source-authoring，为我的媒体库生成一个使用内联脚本的 my-library.ysp.json。分类和剧集 ID 要保持稳定。按附带的接口样例检查分页、搜索和播放，分别列出已验证的步骤和还需要真机确认的部分。

## 验证内联脚本

准备带有 `fetch` 的 Node.js，建议使用与项目 CI 一致的 Node.js 24。工具只使用 Node 内置模块。在仓库根目录执行以下命令，将清单路径和关键词换成自己的数据。

```sh
node skills/yuansp-source-authoring/scripts/validate_source.mjs ./my-library.ysp.json "旅行"
```

若已单独复制 Skill，在其目录里执行 `node scripts/validate_source.mjs ./my-library.ysp.json`。省略关键词时默认搜索「短剧」。

> [!WARNING]
> 工具会在本机执行清单中的 JavaScript，并实际请求接口、封面与播放地址。流检查会读取响应正文，大文件可能消耗较多内存和流量。请只运行审阅过的可信脚本，并在分享日志前移除私有地址和凭据。

清单要有 `id` 和 `name`，`engineType` 必须是 `js`，`scriptCode` 不能为空。仅含 `scriptUrl` 的清单、独立 `.js`、静态片单和旧版脚本不适用。工具依次检查以下内容。

| 阶段 | 实际检查 |
| --- | --- |
| 分类 | `getHomeTabs()` 返回非空数组 |
| 分页 | `getSectionPage()` 首屏有条目。仅在 `hasMore` 为真时请求第二页并打印数量 |
| 封面 | 请求首条 `cover.url`，按配置处理字节后识别图片文件头 |
| 搜索与详情 | 打印 `search()` 结果数，用首屏第一条请求 `getVideoDetail()`，检查第一条线路有剧集 |
| 播放地址 | 调用 `resolvePlayStream()` 并请求首集地址。对 URL 含 `.m3u8` 的响应检查开头是否有 `#EXTM3U` |

## 在客户端复核

通过脚本检查后，在「视频源」→「高级扩展」里选「JSON 解析」→「从本地选择文件」，选中 `.ysp.json`，检查预览并试运行。确认添加后，在设备上验证搜索命中、换集、拖动进度、长时间播放和续播。Node 环境与客户端的 QuickJS-NG、媒体解码器存在差异。

要分发多个源，按[仓库分发指南](../../docs/GITHUB_DISTRIBUTION.md)生成索引并测试订阅安装。
