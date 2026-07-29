#!/bin/bash
# 一键部署审核专用实例（端口 9091）到云端
set -e
SERVER="root@120.25.174.142"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "========================================="
echo "  部署 App Store 审核专用实例"
echo "========================================="

echo "[1/3] 上传当前审核代码并创建隔离目录..."
scp "$SCRIPT_DIR/app.py" "$SCRIPT_DIR/index.html" ${SERVER}:/tmp/
ssh ${SERVER} "
set -e
mkdir -p /opt/lyricmaker-review/library /opt/lyricmaker-review/uploads /opt/lyricmaker-review/output
cp /tmp/app.py /opt/lyricmaker-review/app.py
cp /tmp/index.html /opt/lyricmaker-review/index.html
id -u lyricmaker >/dev/null 2>&1 || useradd --system --home-dir /opt/lyricmaker --shell /usr/sbin/nologin lyricmaker
umask 077
[ -s /opt/lyricmaker-review/.library_token ] || python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > /opt/lyricmaker-review/.library_token
chmod 600 /opt/lyricmaker-review/.library_token
chown -R lyricmaker:lyricmaker /opt/lyricmaker-review
echo '✅ 当前代码已复制完成（歌词库数据保持为空）'
"
if [ $? -ne 0 ]; then
    echo "❌ 步骤 1 失败"
    exit 1
fi

echo "[2/3] 创建 systemd 服务并启动..."
ssh ${SERVER} "
cat > /etc/systemd/system/lyricmaker-review.service << 'SVCEOF'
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
SVCEOF

systemctl daemon-reload
systemctl enable lyricmaker-review
systemctl restart lyricmaker-review
sleep 2
if systemctl is-active --quiet lyricmaker-review; then
    echo '✅ 审核实例已启动 (端口 9091)'
else
    echo '❌ 启动失败'
    systemctl status lyricmaker-review --no-pager
    exit 1
fi
"
if [ $? -ne 0 ]; then
    echo "❌ 步骤 2 失败"
    exit 1
fi

echo "[3/3] 验证两个实例..."
echo ""
echo "--- 审核实例 (9091, 应为空) ---"
ssh ${SERVER} "curl -s http://localhost:9091/api/library | python3 -c \"import sys,json; d=json.load(sys.stdin); print(f'  歌词数: {len(d.get(\\\"items\\\",[]))} 首, auth字段: {d.get(\\\"auth\\\",\\\"无\\\")}')\"" 2>/dev/null || echo "  请求失败"
echo ""
echo "--- 门店实例 (9090, 应有歌词) ---"
ssh ${SERVER} "TOKEN=\$(cat /opt/lyricmaker/.library_token); curl -s -H \"X-Library-Token: \$TOKEN\" 'http://localhost:9090/api/library' | python3 -c \"import sys,json; d=json.load(sys.stdin); print(f'  歌词数: {len(d.get(\\\"items\\\",[]))} 首')\"" 2>/dev/null || echo "  请求失败"

echo ""
echo "========================================="
echo "  部署完成！"
echo "  审核版: http://120.25.174.142:9091"
echo "  门店版: http://120.25.174.142:9090 (不受影响)"
echo "========================================="
