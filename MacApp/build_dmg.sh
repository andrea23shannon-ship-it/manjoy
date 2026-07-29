#!/bin/bash
# ============================================
# LyricsCaster Mac端 - 构建 & 打包 DMG 脚本
# 用法: bash build_dmg.sh
# ============================================

set -e

APP_NAME="LyricsCaster"
SCHEME="LyricsCaster"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
DMG_DIR="$BUILD_DIR/dmg"
APP_PATH="$BUILD_DIR/Release/${APP_NAME}.app"
DMG_NAME="${APP_NAME}.dmg"
DMG_PATH="$BUILD_DIR/${DMG_NAME}"

echo ""
echo "╔══════════════════════════════════════════╗"
echo "║   LyricsCaster DMG 打包工具              ║"
echo "╚══════════════════════════════════════════╝"
echo ""

# ── 第1步：清理旧构建 ──
echo "[1/4] 清理旧构建..."
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

# ── 第2步：Xcode 构建 Release 版本 ──
echo "[2/4] 构建 Release 版本..."
xcodebuild -project "$PROJECT_DIR/${APP_NAME}.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    CONFIGURATION_BUILD_DIR="$BUILD_DIR/Release" \
    CODE_SIGN_IDENTITY="Apple Development" \
    CODE_SIGN_STYLE=Automatic \
    clean build 2>&1 | tail -5

if [ ! -d "$APP_PATH" ]; then
    echo "✗ 构建失败：找不到 ${APP_NAME}.app"
    echo "  请先在 Xcode 中打开项目确认能正常编译"
    exit 1
fi

echo "✓ 构建成功: $APP_PATH"

# 显示 app 信息
APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_PATH/Contents/Info.plist" 2>/dev/null || echo "unknown")
APP_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_PATH/Contents/Info.plist" 2>/dev/null || echo "unknown")
echo "  版本: $APP_VERSION (build $APP_BUILD)"
echo "  大小: $(du -sh "$APP_PATH" | cut -f1)"

# ── 第3步：创建 DMG 临时目录 ──
echo "[3/4] 准备 DMG 内容..."
rm -rf "$DMG_DIR"
mkdir -p "$DMG_DIR"

# 复制 .app 到 DMG 目录
cp -R "$APP_PATH" "$DMG_DIR/"

# 创建 Applications 快捷方式（方便用户拖拽安装）
ln -s /Applications "$DMG_DIR/Applications"

# ── 第4步：打包 DMG ──
echo "[4/4] 打包 DMG 文件..."
rm -f "$DMG_PATH"

# 使用 hdiutil 创建 DMG
hdiutil create -volname "$APP_NAME" \
    -srcfolder "$DMG_DIR" \
    -ov -format UDZO \
    "$DMG_PATH" 2>/dev/null

# 清理临时目录
rm -rf "$DMG_DIR"
rm -rf "$BUILD_DIR/DerivedData"
rm -rf "$BUILD_DIR/Release"

if [ -f "$DMG_PATH" ]; then
    DMG_SIZE=$(du -sh "$DMG_PATH" | cut -f1)
    echo ""
    echo "╔══════════════════════════════════════════╗"
    echo "║  ✓ DMG 打包完成!                         ║"
    echo "╚══════════════════════════════════════════╝"
    echo ""
    echo "  文件: $DMG_PATH"
    echo "  大小: $DMG_SIZE"
    echo "  版本: $APP_VERSION (build $APP_BUILD)"
    echo ""
    echo "  安装方法: 双击 DMG → 拖拽 ${APP_NAME} 到 Applications"
    echo ""

    # 在 Finder 中显示
    open -R "$DMG_PATH"
else
    echo "✗ DMG 打包失败"
    exit 1
fi
