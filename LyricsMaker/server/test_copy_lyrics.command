#!/bin/bash
# 从 9090 歌词库复制一首歌到 9091 用于测试
SERVER="root@120.25.174.142"
echo "复制一首歌词到 9091 测试..."
ssh ${SERVER} "
# 复制第一首歌词文件
FIRST_FILE=\$(ls /opt/lyricmaker/library/*.json 2>/dev/null | head -1)
if [ -n \"\$FIRST_FILE\" ]; then
    cp \"\$FIRST_FILE\" /opt/lyricmaker-review/library/
    BASENAME=\$(basename \"\$FIRST_FILE\")
    echo \"✅ 已复制: \$BASENAME\"
else
    echo '❌ 没有找到歌词文件'
fi
echo ''
echo '--- 验证 9091 歌词库 ---'
TOKEN=\$(tr -d '\\r\\n' < /opt/lyricmaker-review/.library_token)
curl -s -H \"X-Library-Token: \$TOKEN\" http://localhost:9091/api/library | python3 -c \"import sys,json; d=json.load(sys.stdin); print(f'歌词数: {len(d.get(\\\"items\\\",[]))} 首'); [print(f'  - {i.get(\\\"title\\\",\\\"?\\\")  }') for i in d.get('items',[])]\"
"
echo ""
echo "测试完成"
