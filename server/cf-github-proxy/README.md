# 可选的 GitHub 资源代理

[文档目录](../../docs/README.md) · [视频源分发](../../docs/GITHUB_DISTRIBUTION.md) · [Worker 源码](src/worker.js)

这个 Cloudflare Worker 用于转发公开的 GitHub 文件和 API 请求。客户端可以直接使用可访问的仓库地址，局域网控制台由客户端提供，两者都无需部署 Worker。

## 本地测试

准备 Node.js 和 npm，在仓库根目录执行以下命令。

```sh
cd server/cf-github-proxy
npx wrangler dev
```

使用 Wrangler 输出的本地地址。访问根路径 `/` 可查看 `status` 和 `allowedHosts`。下面两种路径都指向本项目公开的说明文件，查询参数形式适合携带复杂地址。

```text
/https://raw.githubusercontent.com/firmianaQ/yuansp/main/README.md
/?url=https%3A%2F%2Fraw.githubusercontent.com%2FfirmianaQ%2Fyuansp%2Fmain%2FREADME.md
```

## 请求范围

- 只转发 `GET`、`HEAD`，在本地处理 `OPTIONS` 预检。其他方法返回 `405`。
- 目标必须使用 HTTPS，主机限于 `raw.githubusercontent.com`、`github.com`、`api.github.com` 和 `objects.githubusercontent.com`。重定向也要符合白名单，部分 Release 下载可能因此返回 `403`。
- 仅从请求中转发 `Accept`、`Range` 和 `If-None-Match`。不会转发 Cookie 或 Authorization。响应允许跨域读取并设置公共缓存头。请勿用于私有仓库或在 URL 里放令牌。
- 响应的 `max-age` 对 GitHub API 为 60 秒，对 `objects.githubusercontent.com` 为 86400 秒，其他允许的主机为 300 秒。更新文件后可能短暂读到旧内容。

## 部署到自己的账号

先核对 [wrangler.toml](wrangler.toml) 中的服务名称和账号环境。模板没有访问者身份验证，公开部署前请评估流量、费用与限额。确认要发布时，在本目录执行以下命令。

```sh
npx wrangler login
npx wrangler deploy
```

部署后用返回的域名重复上述测试。对外提供订阅前，应同时验证索引和其中的清单地址。代理不会改写索引内的相对路径或校正 SHA-256。
