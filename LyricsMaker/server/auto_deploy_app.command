#!/bin/bash
# 自动部署 app.py 到云端并验证 QQ 搜索（Claude 自动运行，无需手动）
SRC="/Users/apple/Desktop/歌词系统/LyricsMaker/server"
Q="$HOME/.openclaw/workspace/_deploy_queue/data/lyricmaker"
echo "========================================="
echo "  歌词系统 - 自动部署 app.py"
echo "========================================="
mkdir -p "$Q"
if cp "$SRC/app.py" "$Q/app.py"; then
    echo "✅ 已把最新 app.py 拷入部署队列"
else
    echo "❌ 拷贝 app.py 失败（可能 Terminal 缺少 Desktop 访问权限/TCC）"
    exit 1
fi
echo "[1/2] 上传 app.py 到服务器..."
scp "$Q/app.py" root@120.25.174.142:/opt/lyricmaker/ || { echo "❌ scp 上传失败"; exit 1; }
# 若本地有 QQ Cookie，一并上传（敏感文件，不入 git）
if [ -f "$SRC/qq_cookie.txt" ]; then
    cp "$SRC/qq_cookie.txt" "$Q/qq_cookie.txt"
    scp "$Q/qq_cookie.txt" root@120.25.174.142:/opt/lyricmaker/ && echo "✅ 已上传 QQ Cookie"
fi
echo "[2/2] 重启 lyricmaker 服务..."
ssh root@120.25.174.142 "systemctl restart lyricmaker" || { echo "❌ 重启失败"; exit 1; }
echo "✅ 部署完成"
sleep 2
echo ""
echo "=== 验证 QQ 搜索（关键字：周杰伦）==="
curl -s "http://120.25.174.142:9090/api/lyrics/search" -X POST -H "Content-Type: application/json" -d '{"keyword":"周杰伦"}' \
 | python3 -c "import sys,json; d=json.load(sys.stdin); r=d.get('results',[]); qq=[x for x in r if x.get('source')=='qq']; ne=[x for x in r if x.get('source')=='netease']; print('  QQ 结果:', len(qq), ' 网易云结果:', len(ne)); print('  QQ 样例:', (qq[0]['title']+' - '+qq[0]['artist']) if qq else '(空，QQ 仍未通)')"
echo ""
echo "部署+验证完成，可关闭本窗口。"
