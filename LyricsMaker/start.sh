#!/bin/bash
# 歌词制作器 v2 - 一键启动脚本
# 用法: ./start.sh [端口号]

PORT=${1:-9090}
DIR="$(cd "$(dirname "$0")" && pwd)"

echo ""
echo "  歌词制作器 LyricsMaker v3"
echo "  ─────────────────────────"
echo "  阿里云百炼 fun-asr 歌唱识别 + DeepSeek Reasoner"
echo ""

# 检查依赖
echo "  检查依赖..."
MISSING=0

python3 -c "import flask" 2>/dev/null || MISSING=1
python3 -c "import dashscope" 2>/dev/null || MISSING=1

if [ $MISSING -eq 1 ]; then
    echo "  [!] 安装依赖中..."
    pip3 install flask dashscope requests --break-system-packages -q 2>&1 | tail -3
    echo "  [✓] 依赖安装完成"
fi

echo "  [i] 默认使用阿里云百炼 fun-asr 歌唱识别（云端，需配置 API Key）"
echo "  [i] 获取 API Key: https://bailian.console.aliyun.com/"

echo ""
echo "  启动服务: http://localhost:$PORT"
echo "  按 Ctrl+C 停止"
echo ""

# 启动服务
cd "$DIR"
python3 app.py $PORT &
SERVER_PID=$!

sleep 3

# 自动打开浏览器
if command -v open &>/dev/null; then
    open "http://localhost:$PORT"
elif command -v xdg-open &>/dev/null; then
    xdg-open "http://localhost:$PORT"
fi

wait $SERVER_PID
