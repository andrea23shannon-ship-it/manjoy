#!/usr/bin/env python3
"""测试 QQ 音乐 API 返回的歌曲信息中是否有语言/流派字段"""
import json, urllib.request

def search_qq(keyword):
    """搜索QQ音乐，打印完整的歌曲字段"""
    url = "https://u.y.qq.com/cgi-bin/musicu.fcg"
    body = json.dumps({
        "req_0": {
            "module": "music.search.SearchCgiService",
            "method": "DoSearchForQQMusicDesktop",
            "param": {
                "query": keyword,
                "page_num": 1,
                "num_per_page": 3,
                "search_type": 0,
            }
        },
        "comm": {"ct": 6, "cv": 80600}
    }).encode()

    req = urllib.request.Request(url, data=body, headers={
        "Content-Type": "application/json",
        "User-Agent": "Mozilla/5.0",
        "Referer": "https://y.qq.com"
    })

    with urllib.request.urlopen(req, timeout=15) as resp:
        data = json.loads(resp.read().decode())

    songs = []
    req0 = data.get("req_0", {}).get("data", {})
    body_data = req0.get("body", {}).get("song", {}).get("list", [])
    if not body_data:
        body_data = req0.get("song", {}).get("list", [])

    for song in body_data[:2]:
        print(f"\n{'='*60}")
        print(f"歌名: {song.get('name', song.get('songname', '?'))}")
        singers = song.get("singer", [])
        if singers:
            print(f"歌手: {'/'.join(s.get('name','') for s in singers)}")

        # 打印所有顶层 key
        print(f"\n所有字段 keys: {sorted(song.keys())}")

        # 重点查找语言/流派相关字段
        lang_keys = ['language', 'lang', 'genre', 'genre_id', 'type',
                     'songtype', 'language_id', 'lan', 'tag', 'category',
                     'desc', 'info', 'label', 'style', 'grp']
        print(f"\n语言/流派相关字段:")
        for k in lang_keys:
            if k in song:
                print(f"  {k} = {song[k]}")

        # 检查所有整数/字符串字段值
        print(f"\n所有非嵌套字段:")
        for k, v in sorted(song.items()):
            if isinstance(v, (str, int, float, bool)):
                print(f"  {k} = {v}")

    return songs

print("=== 测试粤语歌: 心淡 ===")
search_qq("容祖儿 心淡")

print("\n\n=== 测试普通话歌: 晴天 ===")
search_qq("周杰伦 晴天")

print("\n\n=== 测试日语歌: YOASOBI ===")
search_qq("YOASOBI アイドル")
