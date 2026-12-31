#!/bin/bash
# 生成 KipDeck.xcodeproj（XcodeGen），并按环境选择 KipControllerTester 包来源。
set -euo pipefail

cd "$(dirname "$0")/.."

# 内置手柄测试工具默认是远程 Swift Package（GitHub main）。
# 本地开发时如果同级存在 KipControllerTester 仓库，则改用 file:// 引用本地仓库，方便两边一起改。
TESTER_REPO_URL="https://github.com/kipbase/KipControllerTester.git"
TESTER_LOCAL_DIR="$(dirname "$(pwd)")/KipControllerTester"
if [ -f "$TESTER_LOCAL_DIR/Package.swift" ] && git -C "$TESTER_LOCAL_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  export KIP_CONTROLLER_TESTER_URL="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().as_uri())' "$TESTER_LOCAL_DIR")"
  echo "==> 手柄测试工具：使用本地仓库 ${TESTER_LOCAL_DIR}"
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
