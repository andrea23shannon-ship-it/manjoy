#!/bin/bash
# 一键部署审核专用实例到云端
echo "========================================="
echo "  远程部署审核专用实例"
echo "========================================="
echo ""

# 将部署脚本上传到服务器并执行
SERVER="root@120.25.174.142"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "[1/2] 上传部署脚本..."
scp "$SCRIPT_DIR/deploy_review_instance.sh" ${SERVER}:/tmp/deploy_review_instance.sh
if [ $? -ne 0 ]; then
    echo "❌ 上传失败！"
    exit 1
fi

echo "[2/2] 远程执行部署..."
ssh ${SERVER} "bash /tmp/deploy_review_instance.sh"

echo ""
echo "按任意键关闭..."
read -n 1
