#!/bin/bash
# ============================================
# LyricsMaker 阿里云部署脚本
# 用法: bash deploy.sh [app|html|all|setup]
#   app   - 只部署 app.py
#   html  - 只部署 index.html
#   all   - 部署所有文件（默认）
#   setup - 配置 SSH 免密登录（首次使用先运行这个）
# ============================================

SERVER_IP="120.25.174.142"
SERVER="root@${SERVER_IP}"
REMOTE_DIR="/opt/lyricmaker"
LOCAL_DIR="$(cd "$(dirname "$0")" && pwd)"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

MODE="${1:-all}"

# ── setup: 配置 SSH 免密登录 ──
if [ "$MODE" == "setup" ]; then
    echo -e "${YELLOW}配置 SSH 免密登录到 ${SERVER_IP}...${NC}"
    if [ ! -f ~/.ssh/id_rsa.pub ] && [ ! -f ~/.ssh/id_ed25519.pub ]; then
        echo "  → 生成 SSH 密钥..."
        ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519 -N "" -q
        echo -e "${GREEN}  ✓ 密钥已生成${NC}"
    else
        echo -e "${GREEN}  ✓ 已有 SSH 密钥${NC}"
    fi
    echo "  → 上传公钥到服务器（需要输入一次密码）..."
    ssh-copy-id -o StrictHostKeyChecking=no "$SERVER"
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}  ✓ 免密登录配置成功！以后部署不再需要密码${NC}"
    else
        echo -e "${RED}  ✗ 配置失败，请检查密码是否正确${NC}"
        exit 1
    fi
    exit 0
fi

echo -e "${YELLOW}╔══════════════════════════════════════════════╗${NC}"
echo -e "${YELLOW}║     LyricsMaker 阿里云部署脚本               ║${NC}"
echo -e "${YELLOW}║     服务器: ${SERVER_IP}:9090               ║${NC}"
echo -e "${YELLOW}╚══════════════════════════════════════════════╝${NC}"
echo ""

# 检查 SSH 连通性
echo -e "${YELLOW}[0/3] 检查 SSH 连接...${NC}"
ssh -o BatchMode=yes -o ConnectTimeout=5 "$SERVER" "echo ok" >/dev/null 2>&1
if [ $? -ne 0 ]; then
    echo -e "${RED}  ✗ SSH 免密连接失败！请先运行: bash deploy.sh setup${NC}"
    exit 1
fi
echo -e "${GREEN}  ✓ SSH 连接正常${NC}"

# 检查文件
if [[ "$MODE" == "app" || "$MODE" == "all" ]]; then
    [ ! -f "$LOCAL_DIR/app.py" ] && echo -e "${RED}错误: 找不到 app.py${NC}" && exit 1
fi
if [[ "$MODE" == "html" || "$MODE" == "all" ]]; then
    [ ! -f "$LOCAL_DIR/index.html" ] && echo -e "${RED}错误: 找不到 index.html${NC}" && exit 1
fi

# 上传文件
echo -e "${YELLOW}[1/3] 上传文件到服务器...${NC}"
if [[ "$MODE" == "app" || "$MODE" == "all" ]]; then
    echo "  → 上传 app.py ..."
    scp -q "$LOCAL_DIR/app.py" "$SERVER:$REMOTE_DIR/app.py" && echo -e "${GREEN}  ✓ app.py${NC}" || { echo -e "${RED}  ✗ app.py 失败${NC}"; exit 1; }
fi
if [[ "$MODE" == "html" || "$MODE" == "all" ]]; then
    echo "  → 上传 index.html ..."
    scp -q "$LOCAL_DIR/index.html" "$SERVER:$REMOTE_DIR/index.html" && echo -e "${GREEN}  ✓ index.html${NC}" || { echo -e "${RED}  ✗ index.html 失败${NC}"; exit 1; }
fi

# 重启服务
echo -e "${YELLOW}[2/3] 重启服务...${NC}"
ssh "$SERVER" bash -c "'
pkill -f \"python3.*app.py.*9090\" 2>/dev/null
sleep 1
cd ${REMOTE_DIR}
nohup python3 app.py 9090 > /tmp/lyricmaker.log 2>&1 &
sleep 2
if curl -s -o /dev/null -w \"%{http_code}\" http://localhost:9090/ | grep -q 200; then
    echo OK
else
    echo FAIL
fi
'"
echo -e "${GREEN}  ✓ 服务已重启${NC}"

# 验证
echo -e "${YELLOW}[3/3] 验证外网访问...${NC}"
sleep 1
HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 "http://${SERVER_IP}:9090/" 2>/dev/null)
if [ "$HTTP_CODE" == "200" ]; then
    echo -e "${GREEN}  ✓ 外网访问正常 (HTTP 200)${NC}"
else
    echo -e "${YELLOW}  ⚠ 外网返回 HTTP ${HTTP_CODE}（可能需要等几秒）${NC}"
fi

echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║  ✓ 部署完成！                                ║${NC}"
echo -e "${GREEN}║  访问: http://${SERVER_IP}:9090              ║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════╝${NC}"
