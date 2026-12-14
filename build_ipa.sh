#!/bin/bash
# 阿离ADB · macOS 一键构建未签名 IPA
# 用法：./build_ipa.sh
set -e

cd "$(dirname "$0")"

APP_NAME="AliADB"
SCHEME="AliADB"
BUILD_DIR="build"

echo "==> 检查 xcodegen"
if ! command -v xcodegen >/dev/null 2>&1; then
    echo "未找到 xcodegen，请先执行：brew install xcodegen"
    exit 1
fi

echo "==> 生成工程"
xcodegen generate

echo "==> 清理旧产物"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "==> 归档（未签名）"
xcodebuild \
    -project "$APP_NAME.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration Release \
    -sdk iphoneos \
    -archivePath "$BUILD_DIR/$APP_NAME.xcarchive" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGN_ENTITLEMENTS="" \
    clean archive

echo "==> 打包 IPA"
APP_PATH="$BUILD_DIR/$APP_NAME.xcarchive/Products/Applications/$APP_NAME.app"
if [ ! -d "$APP_PATH" ]; then
    echo "未找到 .app：$APP_PATH"
    exit 1
fi
rm -rf "$BUILD_DIR/Payload"
mkdir -p "$BUILD_DIR/Payload"
cp -R "$APP_PATH" "$BUILD_DIR/Payload/"
cd "$BUILD_DIR"
zip -qry "$APP_NAME.ipa" Payload
cd ..

rm -rf "$BUILD_DIR/Payload"
echo "==> 完成：$(pwd)/$BUILD_DIR/$APP_NAME.ipa"
echo "用 Sideloadly / ESign / AltStore 自签名安装即可。"
