#!/bin/bash
# =========================================
#  部署 App Store 审核专用实例（端口 9091）
#  在云端服务器上运行此脚本
# =========================================

set -e

REVIEW_DIR="/opt/lyricmaker-review"
REVIEW_PORT=9091
SERVICE_NAME="lyricmaker-review"

echo "========================================="
echo "  部署审核专用实例 (端口 $REVIEW_PORT)"
echo "========================================="

# 1. 创建目录
echo "[1/5] 创建目录结构..."
mkdir -p "$REVIEW_DIR/library"
mkdir -p "$REVIEW_DIR/uploads"
mkdir -p "$REVIEW_DIR/output"
if ! id -u lyricmaker >/dev/null 2>&1; then
    useradd --system --home-dir /opt/lyricmaker --shell /usr/sbin/nologin lyricmaker
fi

# 2. 复制应用文件（从现有实例）
echo "[2/5] 复制应用文件..."
cp /opt/lyricmaker/app.py "$REVIEW_DIR/app.py"
cp /opt/lyricmaker/index.html "$REVIEW_DIR/index.html"
# 注意：不复制 library/ 目录内容（审核版歌词库为空）
umask 077
if [ ! -s "$REVIEW_DIR/.library_token" ]; then
    python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "$REVIEW_DIR/.library_token"
fi
chmod 600 "$REVIEW_DIR/.library_token"
chown -R lyricmaker:lyricmaker "$REVIEW_DIR"

# 3. 创建 systemd 服务
echo "[3/5] 创建 systemd 服务..."
cat > /etc/systemd/system/${SERVICE_NAME}.service << 'EOF'
[Unit]
Description=LyricsMaker Review Instance (App Store)
After=network.target

[Service]
Type=simple
User=lyricmaker
Group=lyricmaker
WorkingDirectory=/opt/lyricmaker-review
ExecStart=/opt/lyricmaker/venv/bin/gunicorn --workers 1 --threads 8 --timeout 900 --bind 0.0.0.0:9091 --chdir /opt/lyricmaker-review app:app
Restart=always
RestartSec=3
Environment=PYTHONUNBUFFERED=1
Environment=LYRICS_CLOUD_SYNC_URL=https://lyrics-review.taihaowang.cn
Environment=LYRICS_ALLOW_LEGACY_PUBLIC_READS=0
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/opt/lyricmaker-review
RestrictSUIDSGID=true
LockPersonality=true

[Install]
WantedBy=multi-user.target
EOF

# 4. 启动服务
echo "[4/5] 启动服务..."
systemctl daemon-reload
systemctl enable ${SERVICE_NAME}
systemctl restart ${SERVICE_NAME}

# 5. 验证
echo "[5/5] 验证服务状态..."
sleep 2
if systemctl is-active --quiet ${SERVICE_NAME}; then
    echo "✅ 服务已启动"
else
    echo "❌ 服务启动失败"
    systemctl status ${SERVICE_NAME} --no-pager
    exit 1
fi

# 验证 API
echo ""
echo "--- 验证审核实例 (端口 $REVIEW_PORT) ---"
RESULT=$(curl -s "http://localhost:$REVIEW_PORT/api/library" 2>/dev/null)
ITEMS=$(echo "$RESULT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('items',[])))" 2>/dev/null)
echo "  歌词库数量: ${ITEMS:-获取失败} 首（应为 0）"

echo ""
echo "--- 验证原实例 (端口 9090) 不受影响 ---"
MAIN_TOKEN=$(cat /opt/lyricmaker/.library_token)
RESULT2=$(curl -s -H "X-Library-Token: $MAIN_TOKEN" "http://localhost:9090/api/library" 2>/dev/null)
ITEMS2=$(echo "$RESULT2" | python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('items',[])))" 2>/dev/null)
echo "  歌词库数量: ${ITEMS2:-获取失败} 首（应为 7）"

echo ""
echo "========================================="
echo "  部署完成！"
echo "  审核版: http://120.25.174.142:$REVIEW_PORT"
echo "  门店版: http://120.25.174.142:9090"
echo "========================================="
