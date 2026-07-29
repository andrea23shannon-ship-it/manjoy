#!/bin/bash
# 清空 9091 审核版歌词库
ssh root@120.25.174.142 "rm -f /opt/lyricmaker-review/library/*.json && echo '✅ 已清空 9091 歌词库'"
ssh root@120.25.174.142 "curl -s http://localhost:9091/api/library | python3 -c \"import sys,json; d=json.load(sys.stdin); print(f'当前歌词数: {len(d.get(\\\"items\\\",[]))} 首')\""
