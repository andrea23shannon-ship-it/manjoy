#!/bin/bash
# 复制日志文件到歌词系统目录
LOG_DIR="$HOME/.openclaw/workspace/_deploy_queue/_logs"
DEST="$HOME/Desktop/歌词系统/LyricsMaker/server/_build_logs"
mkdir -p "$DEST"

# 复制 launchd 输出
cp "$LOG_DIR/launchd.stdout.log" "$DEST/" 2>/dev/null
cp "$LOG_DIR/launchd.stderr.log" "$DEST/" 2>/dev/null

# 复制最新的 xcode archive 日志
ls -t "$LOG_DIR"/xcode_archive_upload.*.log 2>/dev/null | head -3 | while read f; do
    cp "$f" "$DEST/"
done

# 检查 deploy queue 状态
echo "=== Deploy Queue Status ===" > "$DEST/status.txt"
ls -la "$HOME/.openclaw/workspace/_deploy_queue/" >> "$DEST/status.txt" 2>&1
echo "" >> "$DEST/status.txt"
echo "=== lockdir exists: $([ -d "$HOME/.openclaw/workspace/_deploy_queue/lockdir" ] && echo YES || echo NO) ===" >> "$DEST/status.txt"
echo "" >> "$DEST/status.txt"
echo "=== Latest xcode archive log (tail 50) ===" >> "$DEST/status.txt"
ls -t "$LOG_DIR"/xcode_archive_upload.*.log 2>/dev/null | head -1 | xargs tail -50 >> "$DEST/status.txt" 2>&1
echo "" >> "$DEST/status.txt"
echo "=== launchd.stdout.log (tail 80) ===" >> "$DEST/status.txt"
tail -80 "$LOG_DIR/launchd.stdout.log" >> "$DEST/status.txt" 2>&1
echo "" >> "$DEST/status.txt"
echo "=== launchd.stderr.log (tail 50) ===" >> "$DEST/status.txt"
tail -50 "$LOG_DIR/launchd.stderr.log" >> "$DEST/status.txt" 2>&1
echo "Done: $(date)" >> "$DEST/status.txt"
