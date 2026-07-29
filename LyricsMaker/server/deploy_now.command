#!/bin/bash
# 部署歌词系统到云端服务器
# 文件从 _deploy_queue/data/lyricmaker/ 读取（避免 TCC 权限问题）
DATA_DIR="$HOME/.openclaw/workspace/_deploy_queue/data/lyricmaker"
echo "========================================="
echo "  歌词系统部署脚本"
echo "========================================="
echo ""
if [ ! -f "$DATA_DIR/app.py" ]; then
    echo "❌ 找不到 $DATA_DIR/app.py"
    echo "请先将 app.py, index.html, .library_token 复制到 data/lyricmaker/ 目录"
    exit 1
fi
echo "[1/3] 上传文件到服务器..."
scp "$DATA_DIR/app.py" "$DATA_DIR/index.html" "$DATA_DIR/.library_token" root@120.25.174.142:/opt/lyricmaker/
if [ $? -ne 0 ]; then
    echo "❌ 上传失败！"
    exit 1
fi
echo "✅ 文件上传成功"
echo ""
echo "[2/3] 重启服务..."
ssh root@120.25.174.142 "systemctl restart lyricmaker"
if [ $? -ne 0 ]; then
    echo "❌ 重启失败！"
    exit 1
fi
echo "✅ 服务已重启"
echo ""
echo "[3/3] 验证旧版只读兼容与管理鉴权..."
sleep 2
echo "--- 不带 token 访问（9090 旧版设备应可只读）---"
curl -s "http://120.25.174.142:9090/api/library" | python3 -c "import sys,json; d=json.load(sys.stdin); print(f'  items: {len(d.get(\"items\",[]))} 首, auth: {d.get(\"auth\",\"N/A\")}')" 2>/dev/null || echo "  请求失败"
echo ""
echo "--- 带 token 访问（从本机私密文件读取）---"
TOKEN="$(tr -d '\r\n' < "$DATA_DIR/.library_token")"
curl -s -H "X-Library-Token: $TOKEN" "http://120.25.174.142:9090/api/library" | python3 -c "import sys,json; d=json.load(sys.stdin); print(f'  items: {len(d.get(\"items\",[]))} 首, auth: {d.get(\"auth\",\"N/A\")}')" 2>/dev/null || echo "  请求失败"
echo ""
echo "========================================="
echo "  部署完成！"
echo "========================================="
