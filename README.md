# 渡物 · Duwu (Self-Hosted)

> **Self-hosted, zero-subscription, 100% data-private personal inventory & daily-cost tracker.**  
> `Go 1.24+` · `Pure-Go SQLite (WAL)` · `Flutter (Offline-First MVVM)` · `Docker`

极简、零会员费、100% 数据私有化的个人资产与物品志。

- **全按天零维护**：录入购入价与日期后自动按持有天数摊薄日均成本，拒绝繁琐手动打卡。
- **自托管后端（`server/`）**：Go + Pure-Go SQLite（WAL 模式），单容器镜像约 20MB，拷贝 `data/` 目录即完整备份。
- **安卓客户端（`app/`）**：Flutter MVVM 分层架构，离线优先、无网秒开，支持浅色暖纸 / 深色 OLED 双外观、空间收纳定位、日均折旧曲线与冷静期心愿单。

---

## 架构概览 (Architecture)

```mermaid
flowchart LR
    subgraph Client["Flutter Android Client (app/)"]
        UI["UI Layer (Warm Paper / OLED)"] --> VM["MVVM Domain & Daily Amortization"]
        VM --> Repo["Offline-First Repository"]
        Repo --> LocalCache["Local Cache (Instant Boot)"]
    end

    Repo <-->|"REST API + Bearer Token"| API["Go API Server (server/cmd/duwud)"]

    subgraph SelfHosted["Self-Hosted Docker (~20MB)"]
        API --> DB["Pure-Go SQLite WAL (data/duwu.db)"]
        API --> Uploads["Item Photos (data/uploads/)"]
    end
```

---

## 目录结构

```text
duwu/
├── docker-compose.yml     # 个人服务器一键部署
├── server/                # Go 1.24+ + SQLite 自托管后端
│   ├── Dockerfile
│   ├── cmd/duwud/        # 服务入口
│   └── internal/          # config / db / model / repository / api
└── app/                   # Flutter 客户端（Android-first）
    ├── assets/samples/    # 默认棚拍示例图
    └── lib/
        ├── domain/        # 不可变领域模型与纯按天折旧计算
        ├── data/          # 本地缓存 + REST API 客户端 + 离线优先仓库
        └── ui/            # 暖纸/OLED 主题与四大核心页面
```

---

## 一、个人服务器一键部署（Docker）

```bash
git clone https://github.com/Jax-Rene/duwu.git
cd duwu

# 1. 首次部署时生成强随机 API Token。已有 .env 请保留原配置
umask 077
export DUWU_API_TOKEN=$(openssl rand -hex 24)
echo "DUWU_API_TOKEN=$DUWU_API_TOKEN" > .env

# 2. 启动自托管服务
docker compose up -d --build

# 3. 验证健康状态
curl http://127.0.0.1:8080/healthz
```

> 所有 SQLite 数据（`data/duwu.db`）与上传的物品照片（`data/uploads/`）均持久化在宿主机的 `./data` 目录中。建议前置 Nginx / Caddy 配置 HTTPS 后供手机外网访问。

---

### 升级与数据保护

1. 升级前导出 ZIP 备份并妥善保存。保留原来的 `.env` 和 `data/` 目录。服务端拒绝空密钥、含空白符的密钥和旧示例密钥。若仍使用示例值，请更换随机密钥，同步更新手机和浏览器。
2. 先更新 Android 客户端，再在服务器项目目录运行 `git pull --ff-only && docker compose up -d --build`，检查 `/healthz`。应用内使用 HTTPS 连接，只有在明确允许的可信局域网内才使用 HTTP。
3. 上传图片默认需要请求头 `Authorization: Bearer <DUWU_API_TOKEN>`。旧版客户端和公开图片直链可能无法显示私有图片。若确实需要公开全部上传图片，可显式设置 `DUWU_PUBLIC_UPLOADS=true` 后重启。这会让持有链接的任何人访问图片。
4. 首次绑定前检查本地与服务端的条目数量和冲突提示。合并时若遇到同编号冲突，请先备份两端数据再处理。切换到不同服务器前请先同步待上传的本地修改。

## 二、本地开发与编译安卓 APK

### 1. 启动本地 Go 后端

```bash
cd server
export DUWU_API_TOKEN=$(openssl rand -hex 24)
DUWU_ADDR=127.0.0.1:8080 go run ./cmd/duwud
```

### 2. 运行或打包 Flutter 安卓客户端

```bash
cd app
flutter pub get

# 连接安卓真机或模拟器运行
flutter run

# 打包 Release APK（输出至 build/app/outputs/flutter-apk/app-release.apk）
flutter build apk --release
```

安装到手机后，点首页右上角「排序与设置」→「自托管服务器与备份」，填入你的服务器地址和 `DUWU_API_TOKEN` 即可开启私有同步。
