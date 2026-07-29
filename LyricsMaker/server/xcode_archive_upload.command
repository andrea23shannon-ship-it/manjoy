#!/bin/bash
# Xcode Archive + Upload to App Store Connect
# 自动编译、归档、上传

set -e

# 使用环境变量指定 Xcode（无需 sudo）
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

PROJECT_DIR="$HOME/Desktop/歌词系统/iOS"
SCHEME="LyricsSinger"
ARCHIVE_PATH="/tmp/LyricsSinger.xcarchive"
EXPORT_PATH="/tmp/LyricsSinger_export"
EXPORT_OPTIONS="/tmp/ExportOptions.plist"

echo "========================================="
echo "  LyricsSinger Archive + Upload"
echo "========================================="
echo ""
echo "DEVELOPER_DIR=$DEVELOPER_DIR"
echo ""

# 清理旧的 archive
rm -rf "$ARCHIVE_PATH" "$EXPORT_PATH"

# 创建 ExportOptions.plist
cat > "$EXPORT_OPTIONS" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>destination</key>
    <string>upload</string>
    <key>teamID</key>
    <string>JWH2T5V8TZ</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>uploadSymbols</key>
    <true/>
</dict>
</plist>
PLIST

echo "📦 Step 1: Archiving..."
cd "$PROJECT_DIR"

xcodebuild archive \
    -project LyricsSinger.xcodeproj \
    -scheme "$SCHEME" \
    -archivePath "$ARCHIVE_PATH" \
    -destination "generic/platform=iOS" \
    -allowProvisioningUpdates \
    CODE_SIGN_STYLE=Automatic \
    DEVELOPMENT_TEAM=JWH2T5V8TZ \
    2>&1 | tail -30

if [ ! -d "$ARCHIVE_PATH" ]; then
    echo "❌ Archive 失败！"
    exit 1
fi
echo "✅ Archive 完成: $ARCHIVE_PATH"
echo ""

echo "🚀 Step 2: Uploading to App Store Connect..."
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -exportPath "$EXPORT_PATH" \
    -allowProvisioningUpdates \
    2>&1 | tail -30

echo ""
echo "✅ 上传完成！"

# 清理
rm -f "$EXPORT_OPTIONS"

echo "========================================="
echo "  完成！Build 7 已上传到 App Store Connect"
echo "========================================="
