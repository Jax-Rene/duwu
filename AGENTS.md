# 渡物（Duwu）个人项目交付规范

本仓库（`Jax-Rene/duwu`）为个人项目，默认主分支为 `main`（远程 `origin/main`）。

## 每次代码修改后的必做交付清单

不要停留在「本地改完」，每次完成代码修改后请按顺序执行到底：

1. **本地验证**：
   - 后端：`cd server && go test ./... && go build ./cmd/duwud`（或交叉编译 Linux amd64 校验）
   - 客户端：`cd app && dart analyze && flutter test`
2. **递增版本号并合入主分支**：
   - 更新 `app/pubspec.yaml` 中的 `version: X.Y.Z+N`（`+N` 递增）
   - 更新 `app/lib/data/services/update_service.dart` 中的 `kFallbackAppVersion = 'X.Y.Z'`
   - 若在功能分支开发，先合入 `main`；提交清晰中文 commit message 并推送 `origin/main`
3. **触发远程客户端构建与 Release 发布**：
   - 创建并推送 annotated tag：`git tag -a vX.Y.Z -m "渡物 vX.Y.Z" && git push origin vX.Y.Z`
   - `.github/workflows/ci.yml` 会自动使用 `ANDROID_KEYSTORE_BASE64` 签名密钥构建 `duwu-vX.Y.Z-arm64-v8a.apk` 与 `duwu-vX.Y.Z-android.apk`，并发布 GitHub Release（供 App 内 OTA 自动更新与直接安装）。
4. **验收最终产物**：
   - 等待 `vX.Y.Z` 对应的 GitHub Actions（`CI & Android APK`）运行成功，并通过 `gh release view vX.Y.Z` 确认 APK 资产已发布后再向用户汇报完成。
   - **交付标准**：用户可以验收最终 App 结果（可安装/OTA 更新的正式签名 Release APK）。
5. **服务端提示**：
   - 若本次改动涉及 `server/`，明确提醒用户在自托管服务器执行 `git pull && docker compose up -d --build` 更新 `duwud` 容器（若已配置部署权限则一并执行并验证 `/healthz`）。
