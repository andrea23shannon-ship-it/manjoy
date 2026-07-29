#!/bin/bash
# =========================================================
#  同步 9090(门店) → 9091(审核实例)
#  ⚠️ 仅在 App 已通过苹果审核之后运行！
#     审核期间 9091 必须保持空（无缓存、空歌词库）。
# =========================================================
SERVER="root@120.25.174.142"
echo "========================================="
echo "  同步 9090(门店) → 9091(审核实例)"
echo "========================================="
echo "⚠️ 此操作会把真实歌词库 + QQ 缓存复制到 9091。"
echo "   只应在 App 审核通过后运行。"
read -p "确认 App 已审核通过、现在同步？输入 yes 继续: " ok
[ "$ok" = "yes" ] || { echo "已取消。"; exit 1; }

ssh ${SERVER} '
set -e
S=/opt/lyricmaker; D=/opt/lyricmaker-review
mkdir -p "$D/library"
cp -f "$S/app.py" "$D/app.py"
for fjson in qq_search_cache.json qq_lyric_cache.json qq_confirmed_songs.json qq_cookie.txt .library_token; do
  cp -f "$S/$fjson" "$D/$fjson" 2>/dev/null || true
done
cp -rf "$S/library/." "$D/library/" 2>/dev/null || true
systemctl restart lyricmaker-review
sleep 2
echo "--- 9091 缓存统计 ---"
curl -s http://localhost:9091/api/cache/list | python3 -c "import sys,json;d=json.load(sys.stdin);s=d[\"stats\"];print(\"  歌曲\",s[\"songs\"],\"· 搜索缓存\",s[\"search_cache\"],\"· 歌词缓存\",s[\"lyric_cache\"])"
echo "--- 9091 歌词库 ---"
TOKEN=$(tr -d "\r\n" < "$D/.library_token")
curl -s -H "X-Library-Token: $TOKEN" "http://localhost:9091/api/library" | python3 -c "import sys,json;d=json.load(sys.stdin);print(\"  歌词库\",len(d.get(\"items\",[])),\"首\")"
'
echo ""
echo "✅ 同步完成。可关闭本窗口。"
