# DERP-docker

自动把 [Tailscale](https://github.com/tailscale/tailscale) 的 DERP 中继服务器 `cmd/derper`
从上游源码编译成多架构 Docker 镜像并发布到 GHCR。GitHub Actions 定时检查上游，**Tailscale、Go 发布新版本或 Alpine 3.24 基础镜像摘要变化时，自动构建、扫描并推送镜像**。

- 镜像：`ghcr.io/<owner>/derper`
- 架构：`linux/amd64`、`linux/arm64`、`linux/arm/v7`
- 运行时：Alpine，自带 CA 证书，可 `docker exec` 进入排查

## 镜像标签

默认分支发布的稳定构建提供以下标签。手动选择历史 Tailscale 或 Go 版本时，仅更新该版本组合的标签。

| 标签 | 含义 |
|---|---|
| `v1.104.5-go1.27.3` | 精确到 Tailscale 与 Go 版本，基础镜像更新或强制重建后可指向新镜像 |
| `v1.104.5` | 该 Tailscale 版本的最新构建（Go 更新后会被覆盖） |
| `v1.104` | 该次要版本线的最新构建 |
| `latest` | 最新 Tailscale 稳定版 + 最新 Go |

需要固定部署或回滚时，使用 `ghcr.io/<owner>/derper@sha256:<digest>`。可通过 `docker buildx imagetools inspect` 查询摘要。

镜像带有 OCI 标签：`io.tailscale.derper.version`、`io.tailscale.derper.commit`、`io.tailscale.derper.go-version`。

## 工作流原理

GitHub Actions 每六小时从 Tailscale 的 `releases/latest`、该 tag 的 `go.mod` 和 Go 官方稳定版清单解析构建版本，再查询 Alpine 3.24 的多架构摘要。官方 Go 镜像尚未上架时，下次定时运行会重试。

版本组合标签缺失、其记录的 Alpine 摘要落后，或 `latest` 与当前稳定组合摘要不同，都会触发构建。修改 `main` 的 Dockerfile、入口脚本、版本脚本或工作流也会触发重建。可以在默认分支手动指定 Tailscale 和 Go 版本，或用 `force` 重建。

CI 核对上游提交，按解析的 Alpine 摘要交叉编译。当前构建要求 `golang.org/x/net` 至少为 `v0.62.0`，并从 Alpine 软件仓库安装至少 `3.5.9-r2` 的 `libcrypto3` 和 `libssl3`。候选镜像先按摘要上传到 GHCR。Trivy 扫描三个平台的实际镜像，每个平台还会运行 `derper --version`。任一检查失败都会保留原有发布标签。全部通过后才更新标签，并将稳定发布的版本及摘要写入 `versions.json`。

## 启用

1. 把本仓库推到 GitHub，默认分支为 `main`（定时任务只在默认分支运行）。
2. 在 Actions 页面手动运行一次 **Build derper image**，或等待定时触发。
3. 首次推送后 GHCR 包默认是 **私有** 的：到仓库的 Packages → `derper` → Package settings 把可见性改为 Public。

工作流使用内置 `GITHUB_TOKEN`。版本查询及镜像验证只读；候选构建与标签发布分别取得包写权限；仅记录 `versions.json` 的作业取得仓库内容写权限。若分支保护拦截机器人提交，镜像仍已发布，可直接向 GHCR 查询摘要。

> 注意：GitHub 会在公开仓库 60 天没有任何提交后自动停用定时工作流。本工作流每发布一个新版本就会
> 提交一次 `versions.json`，Tailscale / Go 的更新频率足以保持仓库活跃；若仍被停用，到 Actions 页面
> 点一下 Enable workflow 即可。

## 使用

前提：一个指向这台机器的公网域名（A/AAAA 记录），并放行 TCP 80、TCP 443、UDP 3478。

### Docker Compose

默认配置只允许通过本机 `tailscaled` 校验的客户端连接。先在宿主机安装 `tailscaled` 并登录目标 tailnet，确认 `/var/run/tailscale/tailscaled.sock` 存在，再把 `docker-compose.yml` 中的 `derp.example.com` 改为自己的域名。

```bash
docker compose up -d --pull always derper
```

**部署机定时更新**。若要让已运行的中继跟随 GHCR `latest` 更新，可在有 Docker 权限的用户的 `crontab -e` 中加入以下一行，将 `/opt/DERP-docker` 替换为现有部署目录，并沿用原部署的 Compose 项目名和环境文件。该命令拉取镜像，有更新时重建容器，沿用原来的私钥和证书卷。重建期间现有中继连接会短暂中断。

```cron
37 */6 * * * cd /opt/DERP-docker && /usr/bin/docker compose up -d --pull always derper
```

**自备证书**（不走 Let's Encrypt，例如 443 前面已有反代或内网环境）：把 `derp.example.com.crt` 和
`derp.example.com.key` 放到挂载目录，并改为：

```yaml
    environment:
      DERP_HOSTNAME: derp.example.com
      DERP_CERT_MODE: manual
    volumes:
      - derper-data:/var/lib/derper
      - ./certs:/app/certs:ro
```

**远程客户端校验**。若使用自己的准入服务，请从 Compose 中移除 `DERP_VERIFY_CLIENTS: "true"` 和 `tailscaled.sock` 挂载，设置 `DERP_VERIFY_CLIENT_URL` 为该服务的 HTTPS 地址。入口脚本在这种模式下只使用远程校验，校验服务不可达时拒绝新连接。显式设置 `DERP_VERIFY_CLIENTS=true` 可同时要求本地校验。

已有部署升级时，请检查原 Compose 文件。旧示例显式设置过 `DERP_VERIFY_CLIENTS=false`，该值会保留公开中继模式。要改为私有中继，请采用仓库中的 socket 挂载并设为 `true`，或配置远程校验。

### docker run

```bash
docker run -d --name derper --restart unless-stopped \
  -p 80:80 -p 443:443 -p 3478:3478/udp \
  -v derper-data:/var/lib/derper \
  -v derper-certs:/app/certs \
  --mount type=bind,src=/var/run/tailscale/tailscaled.sock,dst=/var/run/tailscale/tailscaled.sock,readonly \
  -e DERP_HOSTNAME=derp.example.com \
  ghcr.io/<owner>/derper:latest
```

启动后在 Tailscale 管理后台的 ACL 里把它加进 `derpMap` 即可使用。

### 环境变量

| 变量 | 默认值 | 对应 derper 参数 |
|---|---|---|
| `DERP_HOSTNAME`（别名 `DERP_DOMAIN`） | （无，必填） | `--hostname` |
| `DERP_ADDR` | `:443` | `-a` |
| `DERP_HTTP_PORT` | `80` | `--http-port`（`-1` 关闭） |
| `DERP_STUN` | `true` | `--stun` |
| `DERP_STUN_PORT` | `3478` | `--stun-port` |
| `DERP_CERT_MODE` | `letsencrypt` | `--certmode`（`letsencrypt` / `manual`） |
| `DERP_CERT_DIR` | `/app/certs` | `--certdir` |
| `DERP_CONFIG` | `/var/lib/derper/derper.key` | `-c` |
| `DERP_VERIFY_CLIENTS` | `true`（仅设置远程 URL 时为 `false`） | `--verify-clients` |
| `DERP_VERIFY_CLIENT_URL` | （无） | `--verify-client-url` |
| `DERP_MESH_WITH` | （无） | `--mesh-with` |
| `DERP_MESH_PSK_FILE` | （无） | `--mesh-psk-file` |
| `DERP_ACME_EMAIL` | （无） | `--acme-email` |
| `DERP_HOME` | （无） | `--home` |
| `DERP_EXTRA_ARGS` | （无） | 按空白拆分并追加 |

任何 derper 参数都可以直接作为容器命令传入，会追加在环境变量生成的参数之后（命令行参数覆盖环境变量，`DERP_EXTRA_ARGS` 最后追加）：

```bash
docker run --rm ghcr.io/<owner>/derper:latest --version
docker run ... ghcr.io/<owner>/derper:latest --hostname derp.example.com --certmode manual
```

- 容器以 root 运行（derper 默认把私钥放在 `/var/lib/derper/derper.key`，并需要绑定 80/443）。

## 本地构建

```bash
docker build --build-arg TS_VERSION=v1.104.7 --build-arg GO_VERSION=1.27.4 -t derper:local .
```

`scripts/resolve-versions.sh` 可以在本地直接运行查看当前会解析出什么版本；`scripts/test-resolve-versions.sh`
是它的离线测试。`scripts/test-decide-build.sh` 用本地清单样例测试重建判断。

```bash
./scripts/resolve-versions.sh
./scripts/test-resolve-versions.sh
bash scripts/test-decide-build.sh
```

## 文件

| 文件 | 作用 |
|---|---|
| `.github/workflows/build.yml` | 定时检查、构建、推送、验证、记录 |
| `scripts/resolve-versions.sh` | 解析 Tailscale / Go 版本（可离线测试） |
| `scripts/test-resolve-versions.sh` | 上述脚本的测试 |
| `Dockerfile` | 两阶段构建：Debian golang 镜像交叉编译 → Alpine 运行时 |
| `docker-entrypoint.sh` | 把 `DERP_*` 环境变量翻译成 derper 参数 |
| `docker-compose.yml` | Docker Compose 部署示例 |
| `versions.json` | 工作流自动维护的最近一次发布记录 |
