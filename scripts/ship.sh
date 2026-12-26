#!/usr/bin/env bash
# 渡物（Duwu）一键交付脚本
# 串联：本地验证 -> 递增版本号 -> commit & push main -> 打 tag 触发远程签名构建 -> 等待 CI & 核验 GitHub Release

set -euo pipefail

usage() {
  cat <<'EOF'
用法:
  ./scripts/ship.sh -m "<中文提交说明>" [选项]

选项:
  -m, --message <msg>          Commit 提交说明（工作区有未提交改动时必填）
  --bump <mode>                版本递增策略: auto (默认) | patch | minor | major | none
                               auto: 仅当 app/ 有改动时自动 patch+1 并发布 Release；否则仅推送 main 并等 CI
  --version <X.Y.Z>            显式指定发布版本号（例如 0.9.0，构建号 +N 仍自动递增）
  --skip-local-tests           跳过本地 go/flutter 测试（默认开启本地验证）
  --dry-run                    仅预览执行计划，不修改文件、不提交、不推送
  -h, --help                   显示帮助

示例:
  ./scripts/ship.sh -m "feat: 优化首页卡片动效"
  ./scripts/ship.sh -m "feat: 推出年度统计页面" --bump minor
  ./scripts/ship.sh -m "docs: 更新交付规范与脚本" --bump none
EOF
}

COMMIT_MSG=""
BUMP_MODE="auto"
EXPLICIT_VERSION=""
SKIP_LOCAL_TESTS=false
DRY_RUN=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    -m|--message)
      COMMIT_MSG="${2:-}"
      shift 2
      ;;
    --bump)
      BUMP_MODE="${2:-}"
      shift 2
      ;;
    --version)
      EXPLICIT_VERSION="${2:-}"
      shift 2
      ;;
    --skip-local-tests)
      SKIP_LOCAL_TESTS=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "$BUMP_MODE" in
  auto|patch|minor|major|none) ;;
  *)
    echo "无效的 --bump 值: $BUMP_MODE（支持 auto|patch|minor|major|none）" >&2
    exit 1
    ;;
esac

if [[ -n "$EXPLICIT_VERSION" ]] && ! [[ "$EXPLICIT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "无效的 --version 格式: $EXPLICIT_VERSION（应为 X.Y.Z）" >&2
  exit 1
fi

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$BRANCH" != "main" ]]; then
  echo "错误：当前位于分支 '$BRANCH'，请先合入 main 分支后再执行发布脚本。" >&2
  exit 1
fi

# 检查与 origin/main 的同步情况
git fetch origin main --tags --quiet || true
BEHIND_COUNT="$(git rev-list --count HEAD..origin/main 2>/dev/null || echo 0)"
if [[ "$BEHIND_COUNT" -gt 0 ]]; then
  echo "错误：本地 main 落后 origin/main ${BEHIND_COUNT} 个提交，请先 git pull --rebase origin main。" >&2
  exit 1
fi

DIRTY_FILES="$(git status --porcelain)"
AHEAD_COUNT="$(git rev-list --count origin/main..HEAD 2>/dev/null || echo 0)"
LAST_TAG="$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)"

# 收集未提交改动 + 未推送改动 + 上一个 tag 以来的改动路径
collect_changed_paths() {
  {
    git diff --name-only
    git diff --cached --name-only
    git ls-files --others --exclude-standard
    if [[ "$AHEAD_COUNT" -gt 0 ]]; then
      git diff --name-only origin/main..HEAD
    fi
  } | awk 'NF' | sort -u
}

collect_app_since_tag() {
  {
    git diff --name-only -- app/
    git diff --cached --name-only -- app/
    git ls-files --others --exclude-standard -- app/
    if [[ -n "$LAST_TAG" ]]; then
      git diff --name-only "${LAST_TAG}..HEAD" -- app/
    else
      git diff --name-only origin/main..HEAD -- app/ 2>/dev/null || true
    fi
  } | awk 'NF' | sort -u
}

CHANGED_PATHS="$(collect_changed_paths)"
APP_SINCE_TAG="$(collect_app_since_tag)"

APP_CHANGED=false
SERVER_CHANGED=false
if [[ -n "$APP_SINCE_TAG" ]]; then
  APP_CHANGED=true
fi
if echo "$CHANGED_PATHS" | grep -q '^server/'; then
  SERVER_CHANGED=true
fi

# 决定是否发布新版客户端 Release
DO_RELEASE=false
if [[ -n "$EXPLICIT_VERSION" ]]; then
  DO_RELEASE=true
elif [[ "$BUMP_MODE" == "patch" || "$BUMP_MODE" == "minor" || "$BUMP_MODE" == "major" ]]; then
  DO_RELEASE=true
elif [[ "$BUMP_MODE" == "auto" && "$APP_CHANGED" == "true" ]]; then
  DO_RELEASE=true
fi

if [[ -z "$DIRTY_FILES" && "$AHEAD_COUNT" -eq 0 && "$DO_RELEASE" == "false" ]]; then
  echo "工作区干净、无待推送提交且无需发版，当前已是最新状态。"
  exit 0
fi

if [[ -n "$DIRTY_FILES" && -z "$COMMIT_MSG" ]]; then
  echo "错误：工作区有未提交改动，请通过 -m \"<提交说明>\" 指定中文 commit message。" >&2
  exit 1
fi

# 计算新版本号
PUBSPEC="$REPO_ROOT/app/pubspec.yaml"
UPDATE_SERVICE="$REPO_ROOT/app/lib/data/services/update_service.dart"
NEW_VERSION=""
NEW_BUILD=""

if [[ "$DO_RELEASE" == "true" ]]; then
  CURRENT_FULL="$(/usr/bin/python3 -c '
import re, pathlib
text = pathlib.Path("app/pubspec.yaml").read_text(encoding="utf-8")
m = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$", text, re.M)
if not m:
    raise SystemExit("无法解析 app/pubspec.yaml 中的 version 字段")
print(f"{m.group(1)} {m.group(2)}")
')"
  CUR_VER="${CURRENT_FULL%% *}"
  CUR_BUILD="${CURRENT_FULL##* }"
  NEW_BUILD=$((CUR_BUILD + 1))

  if [[ -n "$EXPLICIT_VERSION" ]]; then
    NEW_VERSION="$EXPLICIT_VERSION"
  else
    IFS='.' read -r MAJ MIN PAT <<< "$CUR_VER"
    EFFECTIVE_BUMP="$BUMP_MODE"
    [[ "$EFFECTIVE_BUMP" == "auto" ]] && EFFECTIVE_BUMP="patch"
    case "$EFFECTIVE_BUMP" in
      patch) NEW_VERSION="${MAJ}.${MIN}.$((PAT + 1))" ;;
      minor) NEW_VERSION="${MAJ}.$((MIN + 1)).0" ;;
      major) NEW_VERSION="$((MAJ + 1)).0.0" ;;
    esac
  fi

  if git rev-parse -q --verify "refs/tags/v${NEW_VERSION}" >/dev/null 2>&1; then
    echo "错误：tag v${NEW_VERSION} 已存在，请使用 --version 指定新的版本号。" >&2
    exit 1
  fi
fi

echo "=== 渡物交付计划 ==="
echo "分支:       $BRANCH"
echo "本地改动:   $( [[ -n "$DIRTY_FILES" ]] && echo "有" || echo "无" ) (待推送 commit: ${AHEAD_COUNT})"
echo "server 变动: $SERVER_CHANGED"
echo "app 变动:    $APP_CHANGED"
if [[ "$DO_RELEASE" == "true" ]]; then
  echo "发布版本:   v${NEW_VERSION}+${NEW_BUILD} (触发 GitHub Release 签名 APK)"
else
  echo "发布版本:   不发新版本（仅推送 main 并等待 CI）"
fi
echo "===================="

if [[ "$DRY_RUN" == "true" ]]; then
  echo "[dry-run] 预览结束，未做任何更改。"
  exit 0
fi

# 1. 本地验证
if [[ "$SKIP_LOCAL_TESTS" == "false" ]]; then
  if [[ "$SERVER_CHANGED" == "true" ]]; then
    echo ">>> [1/5] 验证后端（go test & Linux amd64 交叉编译）..."
    (
      cd "$REPO_ROOT/server"
      go test ./...
      CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o /tmp/duwud-ship-check ./cmd/duwud
      rm -f /tmp/duwud-ship-check
    )
  fi
  if [[ "$APP_CHANGED" == "true" || "$DO_RELEASE" == "true" ]]; then
    echo ">>> [1/5] 验证客户端（dart analyze & flutter test）..."
    (
      cd "$REPO_ROOT/app"
      dart analyze
      flutter test
    )
  fi
  if [[ "$SERVER_CHANGED" == "false" && "$APP_CHANGED" == "false" && "$DO_RELEASE" == "false" ]]; then
    echo ">>> [1/5] 仅修改文档/脚本，跳过本地 Go/Flutter 全量构建（远程 CI 仍会校验）。"
  fi
else
  echo ">>> [1/5] 已按参数跳过本地测试。"
fi

# 2. 递增版本号（如需发版）
if [[ "$DO_RELEASE" == "true" ]]; then
  echo ">>> [2/5] 更新版本号为 ${NEW_VERSION}+${NEW_BUILD}..."
  /usr/bin/python3 - "$PUBSPEC" "$UPDATE_SERVICE" "$NEW_VERSION" "$NEW_BUILD" <<'PY'
import pathlib, re, sys

pubspec_path = pathlib.Path(sys.argv[1])
update_path = pathlib.Path(sys.argv[2])
new_ver = sys.argv[3]
new_build = sys.argv[4]

pub = pubspec_path.read_text(encoding="utf-8")
pub_new, n1 = re.subn(
    r"^version:\s*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+\s*$",
    f"version: {new_ver}+{new_build}",
    pub,
    count=1,
    flags=re.M,
)
if n1 != 1:
    raise SystemExit("更新 app/pubspec.yaml 版本号失败")
pubspec_path.write_text(pub_new, encoding="utf-8")

upd = update_path.read_text(encoding="utf-8")
upd_new, n2 = re.subn(
    r"const\s+kFallbackAppVersion\s*=\s*'[^']+';",
    f"const kFallbackAppVersion = '{new_ver}';",
    upd,
    count=1,
)
if n2 != 1:
    raise SystemExit("更新 update_service.dart kFallbackAppVersion 失败")
update_path.write_text(upd_new, encoding="utf-8")
PY
  (cd "$REPO_ROOT/app" && dart analyze >/dev/null)
fi

# 3. 提交并推送 main
if [[ -n "$(git status --porcelain)" ]]; then
  FINAL_MSG="$COMMIT_MSG"
  if [[ -z "$FINAL_MSG" ]]; then
    FINAL_MSG="chore: 发布渡物 v${NEW_VERSION}"
  elif [[ "$DO_RELEASE" == "true" && "$FINAL_MSG" != *"v${NEW_VERSION}"* ]]; then
    FINAL_MSG="${FINAL_MSG} (v${NEW_VERSION})"
  fi
  echo ">>> [3/5] 提交改动并推送 origin/main..."
  git add -A
  git commit -m "$FINAL_MSG"
else
  echo ">>> [3/5] 推送本地提交至 origin/main..."
fi
git push origin main

HEAD_SHA="$(git rev-parse HEAD)"

# 4. 打 tag 并推送（如需发版）
TARGET_BRANCH="main"
if [[ "$DO_RELEASE" == "true" ]]; then
  TARGET_BRANCH="v${NEW_VERSION}"
  echo ">>> [4/5] 创建并推送 tag ${TARGET_BRANCH}..."
  git tag -a "$TARGET_BRANCH" -m "渡物 ${TARGET_BRANCH}"
  git push origin "$TARGET_BRANCH"
else
  echo ">>> [4/5] 本次不发新版 tag，直接追踪 main 分支 CI。"
fi

# 5. 等待远程 GitHub Actions 并核验产物
echo ">>> [5/5] 等待 GitHub Actions（${TARGET_BRANCH} @ ${HEAD_SHA:0:7}）启动并完成..."
RUN_ID=""
for _ in $(seq 1 15); do
  RUN_ID="$(gh run list --commit "$HEAD_SHA" --json databaseId,headBranch,createdAt --limit 10 \
    --jq ".[] | select(.headBranch == \"${TARGET_BRANCH}\") | .databaseId" 2>/dev/null | head -n 1 || true)"
  if [[ -n "$RUN_ID" ]]; then
    break
  fi
  sleep 3
done

if [[ -z "$RUN_ID" ]]; then
  echo "警告：45 秒内未查询到 ${TARGET_BRANCH} 对应的 GitHub Actions run，请手动运行 gh run list 检查。" >&2
  exit 1
fi

echo "正在跟踪 Workflow Run #${RUN_ID}..."
gh run watch "$RUN_ID" --exit-status

RUN_URL="$(gh run view "$RUN_ID" --json url --jq .url 2>/dev/null || true)"

echo ""
echo "================ 交付验收汇总 ================"
echo "Commit:   ${HEAD_SHA:0:7} ($(git log -1 --pretty=%s))"
echo "CI 构建:  已通过 ${RUN_URL}"

if [[ "$DO_RELEASE" == "true" ]]; then
  echo "核验 Release ${TARGET_BRANCH} 产物..."
  gh release view "$TARGET_BRANCH" --json url,assets | /usr/bin/python3 -c '
import json, sys

tag = sys.argv[1]
release = json.load(sys.stdin)
assets = release.get("assets") or []
lines = []
for variant in ("arm64-v8a", "android"):
    name = "duwu-{}-{}.apk".format(tag, variant)
    sizes = [a.get("size") for a in assets if a.get("name") == name]
    if len(sizes) != 1 or type(sizes[0]) is not int or sizes[0] <= 0:
        raise SystemExit("错误：请核对 {} 是否唯一且非空。".format(name))
    lines.append("  - {} ({:.1f} MiB)".format(name, sizes[0] / 1024 / 1024))
print("Release: ", release["url"])
print("APK 资产:", *lines, sep="\n")
' "$TARGET_BRANCH"
fi

if [[ "$SERVER_CHANGED" == "true" ]]; then
  echo ""
  echo "⚠️  本次包含 server/ 改动，请在自托管服务器更新容器："
  echo "    git pull && docker compose up -d --build"
fi
echo "=============================================="
