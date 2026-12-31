#!/bin/bash
# 生成 KipDeck.xcodeproj（XcodeGen），并按环境选择 KipControllerTester 包来源。
set -euo pipefail

cd "$(dirname "$0")/.."

# 内置手柄测试工具默认是远程 Swift Package（GitHub main）。
# 本地开发时如果同级存在 KipControllerTester 仓库，则改用 file:// 引用本地仓库，方便两边一起改。
TESTER_REPO_URL="https://github.com/kipbase/KipControllerTester.git"
TESTER_LOCAL_DIR="$(dirname "$(pwd)")/KipControllerTester"
USING_LOCAL_TESTER=0
if [ -f "$TESTER_LOCAL_DIR/Package.swift" ] && git -C "$TESTER_LOCAL_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  export KIP_CONTROLLER_TESTER_URL="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().as_uri())' "$TESTER_LOCAL_DIR")"
  echo "==> 手柄测试工具：使用本地仓库 ${TESTER_LOCAL_DIR}"
  USING_LOCAL_TESTER=1
else
  export KIP_CONTROLLER_TESTER_URL="${TESTER_REPO_URL}"
  echo "==> 手柄测试工具：使用远程包 ${TESTER_REPO_URL}"
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 xcodegen，请先执行: brew install xcodegen" >&2
  exit 1
fi

echo "==> 生成 Xcode 工程"
xcodegen generate

# 本地仓库用了分支依赖，Xcode 会沿用 Package.resolved / 包缓存里的旧提交。
# 本地 main 前进后，清掉 KipControllerTester 的旧 pin 与缓存，让 xcodebuild 重新解析到最新提交。
if [ "$USING_LOCAL_TESTER" = "1" ]; then
  LOCAL_REV="$(git -C "$TESTER_LOCAL_DIR" rev-parse main)"
  python3 - "$LOCAL_REV" <<'PY'
import json, pathlib, shutil, sys

local_rev = sys.argv[1]
root = pathlib.Path.cwd()

def read(path):
    try:
        return json.loads(path.read_text())
    except Exception:
        return None

def write(path, data):
    path.write_text(json.dumps(data, indent=2))

stale = False

resolved = root / "KipDeck.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
d = read(resolved) if resolved.exists() else None
if d is not None:
    pins = d.get("pins", [])
    pin = next((p for p in pins if p.get("identity") == "kipcontrollertester"), None)
    if pin is not None and pin.get("state", {}).get("revision") != local_rev:
        d["pins"] = [p for p in pins if p is not pin]
        write(resolved, d)
        stale = True

ws = root / "build/SourcePackages/workspace-state.json"
d = read(ws) if ws.exists() else None
if d is not None:
    deps = d.get("object", {}).get("dependencies", [])
    dep = next((x for x in deps if x.get("packageRef", {}).get("identity") == "kipcontrollertester"), None)
    if dep is not None and dep.get("state", {}).get("checkoutState", {}).get("revision") != local_rev:
        d["object"]["dependencies"] = [x for x in deps if x is not dep]
        write(ws, d)
        stale = True
        if resolved.exists() and read(resolved) is not None:
            d2 = read(resolved)
            d2["pins"] = [p for p in d2.get("pins", []) if p.get("identity") != "kipcontrollertester"]
            write(resolved, d2)

if stale:
    for pattern in ("checkouts/KipControllerTester*", "repositories/KipControllerTester-*"):
        for path in (root / "build/SourcePackages").glob(pattern):
            shutil.rmtree(path, ignore_errors=True)
    print("==> 本地 KipControllerTester 已更新，刷新包缓存")
PY
fi
