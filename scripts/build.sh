#!/bin/bash
# 一键构建 KipDeck（Release）并签名到 dist/
set -euo pipefail

cd "$(dirname "$0")/.."

# 内置手柄测试工具是同级的本地 Swift Package（project.yml 引用 ../KipControllerTester）。
# 只拉了 KipDeck、本地还没有 tester 时，自动从 GitHub 获取，保证直接打包可用。
TESTER_DIR="$(dirname "$(pwd)")/KipControllerTester"
if [ ! -f "$TESTER_DIR/Package.swift" ]; then
  if [ -d "$TESTER_DIR" ] && [ -n "$(ls -A "$TESTER_DIR" 2>/dev/null)" ]; then
    echo "错误：$TESTER_DIR 已存在但不是有效的 KipControllerTester 仓库，请手动处理后再构建" >&2
    exit 1
  fi
  echo "==> 未找到同级 KipControllerTester，正在从 GitHub 获取"
  if [ -d "$TESTER_DIR" ]; then
    rmdir "$TESTER_DIR"
  fi
  git clone --depth 1 https://github.com/kipbase/KipControllerTester.git "$TESTER_DIR"
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 xcodegen，请先执行: brew install xcodegen" >&2
  exit 1
fi

echo "==> 生成 Xcode 工程"
xcodegen generate

PROJECT_VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*\(.*\)$/\1/p' project.yml | head -1 | tr -d '"')"
PROJECT_BUILD_NUMBER="$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*\(.*\)$/\1/p' project.yml | head -1 | tr -d '"')"
VERSION="${KIPDECK_VERSION:-${PROJECT_VERSION:-0.1.0}}"
VERSION="${VERSION#v}"
BUILD_NUMBER="${KIPDECK_BUILD_NUMBER:-${PROJECT_BUILD_NUMBER:-1}}"

echo "==> 构建 Release（版本 ${VERSION}，构建号 ${BUILD_NUMBER}）"
xcodebuild \
  -project KipDeck.xcodeproj \
  -scheme KipDeck \
  -configuration Release \
  -derivedDataPath build/DerivedData \
  -clonedSourcePackagesDirPath build/SourcePackages \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  build

echo "==> 拷贝到 dist/"
mkdir -p dist
rm -rf dist/KipDeck.app dist/KipDeck-*.zip
cp -R build/DerivedData/Build/Products/Release/KipDeck.app dist/

echo "==> 签名"
IDENTITY="${KIPDECK_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n '1s/^[^"]*"\([^"]*\)".*$/\1/p' || true)"
fi
if [ -n "$IDENTITY" ]; then
  codesign --force --deep --sign "$IDENTITY" --timestamp=none dist/KipDeck.app
else
  echo "未找到签名证书，使用 ad-hoc 签名"
  codesign --force --deep --sign - dist/KipDeck.app
fi
codesign --verify --deep --strict dist/KipDeck.app
echo "==> 签名通过: $(codesign -dv dist/KipDeck.app 2>&1 | grep '^Authority=' | head -1)"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' dist/KipDeck.app/Contents/Info.plist)"

echo "完成: dist/KipDeck.app（版本 ${VERSION}，不再压缩 zip）"