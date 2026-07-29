#!/bin/bash
# 民谣棠投屏助手 Mac App 打包 DMG 脚本
# 使用方法：在 MacApp 目录下运行 ./create_dmg.sh

APP_NAME="LyricsCaster"
DISPLAY_NAME="民谣棠投屏助手"
DMG_NAME="民谣棠投屏助手_Installer"
VERSION="1.0"
BUILD_DIR="build"
DMG_DIR="$BUILD_DIR/dmg"
DMG_PATH="$BUILD_DIR/${DMG_NAME}_v${VERSION}.dmg"

echo "🎵 ${DISPLAY_NAME} DMG 打包工具"
echo "=============================="

# 第一步：编译 Release 版本
echo ""
echo "🔨 正在编译 Release 版本..."
xcodebuild -project LyricsCaster.xcodeproj \
    -scheme LyricsCaster \
    -configuration Release \
    -derivedDataPath ./DerivedData \
    build 2>&1 | tail -5

if [ $? -ne 0 ]; then
    echo "❌ 编译失败，请检查 Xcode 项目"
    exit 1
fi

echo "✅ 编译成功"

# 查找编译好的 app
APP_PATH=""

# 查找 DerivedData 中的 Release 版本
if [ -d "./DerivedData" ]; then
    FOUND=$(find "./DerivedData" -name "${APP_NAME}.app" -path "*/Build/Products/Release/*" -maxdepth 6 2>/dev/null | head -1)
    if [ -n "$FOUND" ]; then
        APP_PATH="$FOUND"
    fi
fi

# 也查找系统 DerivedData
if [ -z "$APP_PATH" ] && [ -d "$HOME/Library/Developer/Xcode/DerivedData" ]; then
    FOUND=$(find "$HOME/Library/Developer/Xcode/DerivedData" -name "${APP_NAME}.app" -path "*/Build/Products/Release/*" -maxdepth 6 2>/dev/null | head -1)
    if [ -n "$FOUND" ]; then
        APP_PATH="$FOUND"
    fi
fi

if [ -z "$APP_PATH" ]; then
    echo "❌ 未找到编译好的 ${APP_NAME}.app"
    exit 1
fi

echo "✅ 找到 App: $APP_PATH"

# 清理旧文件
rm -rf "$DMG_DIR" "$DMG_PATH"
mkdir -p "$DMG_DIR"

# 复制 app 到 DMG 目录
echo "📦 复制 App..."
cp -R "$APP_PATH" "$DMG_DIR/"

# 创建 Applications 文件夹的快捷方式
ln -s /Applications "$DMG_DIR/Applications"

# 创建 DMG
echo "💿 创建 DMG..."
hdiutil create -volname "$DISPLAY_NAME" \
    -srcfolder "$DMG_DIR" \
    -ov -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

if [ $? -eq 0 ]; then
    # 清理临时文件
    rm -rf "$DMG_DIR"

    DMG_SIZE=$(du -h "$DMG_PATH" | cut -f1)
    echo ""
    echo "=============================="
    echo "✅ DMG 打包成功！"
    echo "📁 文件: $DMG_PATH"
    echo "📊 大小: $DMG_SIZE"
    echo ""
    echo "安装方式："
    echo "  1. 将 DMG 文件拷贝到另一台 MacBook Pro"
    echo "  2. 双击 DMG 文件打开"
    echo "  3. 将 ${APP_NAME} 拖到 Applications 文件夹"
    echo "  4. 弹出 DMG"
    echo "  5. 从启动台打开 ${DISPLAY_NAME}"
    echo ""
    echo "⚠️  首次打开会提示"无法验证开发者"："
    echo "  → 系统设置 → 隐私与安全性 → 仍要打开"
else
    echo "❌ DMG 创建失败"
    exit 1
fi
