# 渡物（Duwu）个人项目交付规范

本仓库（`Jax-Rene/duwu`）为个人项目，默认主分支为 `main`（远程 `origin/main`）。

## 每次修改后的必做交付方式（一键到底）

不要停留在「本地改完」，完成修改后优先直接运行仓库内一键交付脚本：

```bash
./scripts/ship.sh -m "<清晰中文提交说明>"
```

脚本会自动串行执行全部交付步骤并阻塞等待远程验收完成：
1. **本地验证**：
   - `server/` 有改动时：`cd server && go test ./... && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build ./cmd/duwud`
   - `app/` 有改动或发版时：`cd app && dart analyze && flutter test`
2. **智能版本号递增与合入主分支**：
   - 若改动涉及 `app/`（默认 `--bump auto`）：自动递增 `app/pubspec.yaml` 的 `version: X.Y.Z+N` 与 `app/lib/data/services/update_service.dart` 的 `kFallbackAppVersion`，提交并推送 `origin/main`。
   - 若仅改动文档/工具脚本且未改动 `app/`：默认不发新版客户端 Release，仅提交、推送 `origin/main` 并等待 CI 变绿（如需显式发版可传 `--bump patch|minor|major` 或 `--version X.Y.Z`）。
   - 若当前在功能分支开发，先合入 `main` 再运行脚本。
3. **触发远程客户端构建与 Release 发布**：
   - 发版时自动创建并推送 annotated tag `vX.Y.Z`，触发 `.github/workflows/ci.yml` 使用 `ANDROID_KEYSTORE_BASE64` 构建正式签名 `duwu-vX.Y.Z-arm64-v8a.apk` 与 `duwu-vX.Y.Z-android.apk` 并发布 GitHub Release。
4. **验收最终产物**：
   - 自动 `gh run watch --exit-status` 等待 GitHub Actions（`CI & Android APK`）运行成功，并通过 `gh release view vX.Y.Z` 确认 APK 资产已发布后再向用户汇报完成。
   - **交付标准**：用户可直接验收最终结果（正式签名 Release APK / OTA 更新可用，或 CI 全绿）。
5. **服务端提示**：
   - 若本次改动涉及 `server/`，脚本会在汇总里提醒，汇报时同步提醒用户在自托管服务器执行 `git pull && docker compose up -d --build` 更新 `duwud` 容器（若已配置部署权限则一并执行并验证 `/healthz`）。
