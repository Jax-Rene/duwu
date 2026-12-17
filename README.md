# 归物 · Guiwu (Self-Hosted)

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

    Repo <-->|"REST API + Bearer Token"| API["Go API Server (server/cmd/guiwud)"]

    subgraph SelfHosted["Self-Hosted Docker (~20MB)"]
        API --> DB["Pure-Go SQLite WAL (data/guiwu.db)"]
        API --> Uploads["Item Photos (data/uploads/)"]
    end
```

---

## 目录结构

```text
guiwu/
├── docker-compose.yml     # 个人服务器一键部署
├── server/                # Go 1.24+ + SQLite 自托管后端
│   ├── Dockerfile
│   ├── cmd/guiwud/        # 服务入口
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
git clone https://github.com/Jax-Rene/guiwu.git
cd guiwu

# 1. 生成强随机 API Token
export GUIWU_API_TOKEN=$(openssl rand -hex 24)
echo "GUIWU_API_TOKEN=$GUIWU_API_TOKEN" > .env

# 2. 启动自托管服务
docker compose up -d --build

# 3. 验证健康状态
curl http://127.0.0.1:8080/healthz
```

> 所有 SQLite 数据（`data/guiwu.db`）与上传的物品照片（`data/uploads/`）均持久化在宿主机的 `./data` 目录中。建议前置 Nginx / Caddy 配置 HTTPS 后供手机外网访问。

---

## 二、本地开发与编译安卓 APK

### 1. 启动本地 Go 后端

```bash
cd server
GUIWU_API_TOKEN=dev-token go run ./cmd/guiwud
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

安装到手机后，点首页右上角「排序与设置」→「自托管服务器与备份」，填入你的服务器地址和 `GUIWU_API_TOKEN` 即可开启私有同步。
