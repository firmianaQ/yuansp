# 猿视频文档

[返回项目首页](../README.md) · [下载构建产物](../README.md#下载与安装) · [报告问题](https://github.com/firmianaQ/yuansp/issues)

## 使用播放器

| 我想做什么 | 从这里开始 |
| --- | --- |
| 添加文件、指定扫描目录、排查漏扫 | [本地视频](USER_GUIDE.md#本地视频) |
| 添加媒体库、导入文件、恢复隐藏的视频源 | [视频源](USER_GUIDE.md#视频源) |
| 用手机访问电脑上的猿视频 | [局域网控制台](USER_GUIDE.md#局域网控制台) |
| 选集、续播、收藏或缓存 | [播放与记录](USER_GUIDE.md#播放与记录) |
| 用键盘控制桌面播放器 | [桌面快捷键](USER_GUIDE.md#桌面快捷键) |
| 换机、备份或排查问题 | [备份与排错](USER_GUIDE.md#备份与排错) |

## 编写与分发视频源

1. 在[源开发教程](SOURCE_AUTHORING.md)里选择合适的引擎，了解清单结构。需要 AI 辅助时，参考[写源工具说明](../skills/yuansp-source-authoring/README.md)。
2. 对照 [YSP-v2 协议](PROTOCOL_V2.md)核对字段、返回值和旧版迁移方式。编辑器可以使用[源清单 Schema](../sources/schema/source.schema.json)和[仓库索引 Schema](../sources/schema/repository.schema.json)。
3. 按[分发指南](GITHUB_DISTRIBUTION.md)了解如何在独立站点托管自有清单。项目官网不提供源列表或订阅服务。若要使用自有 GitHub 代理，参阅[可选 Worker](../server/cf-github-proxy/README.md)。

## 开发与发布客户端

| 文档 | 适用场景 |
| --- | --- |
| [客户端开发](../app/README.md) | 运行 Flutter、定位页面、执行测试、更新 Drift 代码 |
| [系统架构](ARCHITECTURE.md) | 理解包依赖、播放链路、局域网控制台和数据存储 |
| [多平台构建与发布](MULTIPLATFORM_BUILD.md) | 安装工具链、本地打包、配置签名、手动构建及发版 |

**两个网页入口的区别**　局域网控制台由正在运行的客户端提供，可访问这台设备上的视频源。GitHub Pages 托管的是独立的静态网站和源工坊，部署网站不会共享电脑上的媒体库。
