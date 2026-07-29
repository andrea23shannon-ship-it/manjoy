#!/bin/bash
# ============================================
# 歌词制作器 v2 Cloud - 部署脚本
# 目标：阿里云 ECS Ubuntu 24.04
# 用法：在服务器上运行 bash deploy.sh
# ============================================

set -e

echo "╔══════════════════════════════════════════╗"
echo "║  歌词制作器 v2 Cloud - 自动部署脚本      ║"
echo "╚══════════════════════════════════════════╝"

# ── 变量 ──
APP_DIR="/opt/lyricmaker"
SERVICE_NAME="lyricmaker"
PORT=9090

# ── 1. 系统更新和基础依赖 ──
echo ""
echo "[1/6] 安装系统依赖..."
apt-get update -qq
apt-get install -y python3 python3-pip python3-venv ffmpeg

# ── 2. 创建应用目录 ──
echo ""
echo "[2/6] 创建应用目录..."
mkdir -p ${APP_DIR}
mkdir -p ${APP_DIR}/uploads
mkdir -p ${APP_DIR}/output
mkdir -p ${APP_DIR}/library
if ! id -u lyricmaker >/dev/null 2>&1; then
    useradd --system --home-dir ${APP_DIR} --shell /usr/sbin/nologin lyricmaker
fi

# ── 3. 复制文件（假设当前目录有 app.py 和 index.html）──
echo ""
echo "[3/6] 复制应用文件..."
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cp "${SCRIPT_DIR}/app.py" ${APP_DIR}/app.py
cp "${SCRIPT_DIR}/index.html" ${APP_DIR}/index.html
cp "${SCRIPT_DIR}/requirements.txt" ${APP_DIR}/requirements.txt

umask 077
if [ ! -s "${APP_DIR}/.library_token" ]; then
    python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "${APP_DIR}/.library_token"
fi
chmod 600 "${APP_DIR}/.library_token"

# ── 4. 安装 Python 依赖 ──
echo ""
echo "[4/6] 安装 Python 依赖..."
python3 -m venv --system-site-packages "${APP_DIR}/venv"
"${APP_DIR}/venv/bin/pip" install --upgrade pip
"${APP_DIR}/venv/bin/pip" install -r "${APP_DIR}/requirements.txt"
chown -R lyricmaker:lyricmaker "${APP_DIR}"

# 可选：安装 FunASR（语音识别，需要较大内存）
# 如果服务器内存 >= 4GB 且需要语音识别功能，取消下面的注释：
# pip3 install funasr torch torchaudio modelscope --break-system-packages

echo "  注意：FunASR/Whisper 语音识别模型未安装（需要较大内存）"
echo "  如需安装，运行: pip3 install funasr torch torchaudio modelscope --break-system-packages"

# ── 5. 创建 systemd 服务 ──
echo ""
echo "[5/6] 配置 systemd 服务..."
cat > /etc/systemd/system/${SERVICE_NAME}.service << 'EOF'
[Unit]
Description=LyricsMaker v2 Cloud Server
After=network.target

[Service]
Type=simple
User=lyricmaker
Group=lyricmaker
WorkingDirectory=/opt/lyricmaker
ExecStart=/opt/lyricmaker/venv/bin/gunicorn --workers 1 --threads 8 --timeout 900 --bind 0.0.0.0:9090 app:app
Restart=always
RestartSec=5
Environment=PYTHONUNBUFFERED=1
Environment=LYRICS_CLOUD_SYNC_URL=https://lyrics.taihaowang.cn
Environment=LYRICS_ALLOW_LEGACY_PUBLIC_READS=1
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/opt/lyricmaker
RestrictSUIDSGID=true
LockPersonality=true

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable ${SERVICE_NAME}
systemctl restart ${SERVICE_NAME}

# ── 6. 检查状态 ──
echo ""
echo "[6/6] 检查服务状态..."
sleep 2

if systemctl is-active --quiet ${SERVICE_NAME}; then
    echo ""
    echo "╔══════════════════════════════════════════════════╗"
    echo "║  ✅ 部署成功！                                  ║"
    echo "║                                                  ║"
    echo "║  服务地址: http://$(hostname -I | awk '{print $1}'):${PORT}  "
    echo "║  歌词库目录: ${APP_DIR}/library                  ║"
    echo "║                                                  ║"
    echo "║  管理命令:                                       ║"
    echo "║    查看状态: systemctl status ${SERVICE_NAME}    ║"
    echo "║    重启服务: systemctl restart ${SERVICE_NAME}   ║"
    echo "║    查看日志: journalctl -u ${SERVICE_NAME} -f    ║"
    echo "╚══════════════════════════════════════════════════╝"
else
    echo ""
    echo "⚠️  服务启动失败，查看日志:"
    journalctl -u ${SERVICE_NAME} --no-pager -n 20
fi

echo ""
echo "🔒 提醒：请确保阿里云安全组已放开 TCP ${PORT} 端口！"
echo "   操作路径: 阿里云控制台 → ECS → 安全组 → 配置规则 → 入方向添加 ${PORT}/TCP"
