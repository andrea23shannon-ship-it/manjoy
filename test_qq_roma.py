#!/usr/bin/env python3
"""测试 QQ 音乐 API 是否返回 roma（罗马音/音标）字段 - 多种参数组合"""
import json, urllib.request, base64

def search_song(query):
    body = json.dumps({
        "req_0": {
            "module": "music.search.SearchCgiService",
            "method": "DoSearchForQQMusicDesktop",
            "param": {"search_type": 0, "query": query, "page_num": 1, "num_per_page": 3}
        },
        "comm": {"uin": 0, "format": "json", "ct": 6, "cv": 80600}
    }).encode("utf-8")
    req = urllib.request.Request("https://u.y.qq.com/cgi-bin/musicu.fcg", data=body,
        headers={"Content-Type": "application/json", "Referer": "https://y.qq.com",
                 "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    songs = data.get("req_0",{}).get("data",{}).get("body",{}).get("song",{}).get("list",[])
    if not songs:
        songs = data.get("req_0",{}).get("data",{}).get("song",{}).get("list",[])
    s = songs[0]
    mid = s.get("mid","")
    sid = s.get("id", 0)
    name = s.get("name","")
    singer = ",".join(x.get("name","") for x in s.get("singer",[]))
    print(f"  => {name} - {singer} (mid={mid}, id={sid})")
    return mid, sid

def fetch_lyrics(song_mid, song_id, comm, extra_param=None, label=""):
    param = {"songMID": song_mid, "songID": song_id}
    if extra_param:
        param.update(extra_param)
    body = json.dumps({
        "req_0": {
            "module": "music.musichallSong.PlayLyricInfo",
            "method": "GetPlayLyricInfo",
            "param": param
        },
        "comm": comm
    }).encode("utf-8")
    req = urllib.request.Request("https://u.y.qq.com/cgi-bin/musicu.fcg", data=body,
        headers={"Content-Type": "application/json", "Referer": "https://y.qq.com",
                 "User-Agent": "QQMusic/73222 CFNetwork/1568.100.1"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    rd = data.get("req_0",{}).get("data",{})
    fields = ["lyric", "trans", "roma", "qrc", "qrc_t", "roma_t", "lrc_t", "lt_lyric", "lt_lyric_t"]
    sizes = {f: len(str(rd.get(f, ""))) for f in fields}
    non_zero = {k:v for k,v in sizes.items() if v > 0}
    print(f"  [{label}] 有数据的字段: {non_zero}")
    # 解码有数据的字段
    for f in ["roma", "roma_t", "qrc", "qrc_t"]:
        val = rd.get(f, "")
        if val and len(val) > 10:
            try:
                decoded = base64.b64decode(val).decode("utf-8")
                print(f"    {f} decoded前300: {decoded[:300]}")
            except:
                print(f"    {f} raw前200: {val[:200]}")
    return rd

print("=" * 60)
print("容祖儿 - 心淡")
print("=" * 60)
mid, sid = search_song("容祖儿 心淡")

# 只用一组参数，看所有字段
print("\n--- 心淡 ---")
fetch_lyrics(mid, sid, {"uin": 0, "format": "json", "ct": 6, "cv": 80600}, label="心淡")

# crypt=1 可能返回不同格式
print("\n--- 心淡 crypt=1 ---")
fetch_lyrics(mid, sid, {"uin": 0, "format": "json", "ct": 6, "cv": 80600}, extra_param={"crypt": 1}, label="心淡 crypt=1")

# 另一首粤语歌
print("\n" + "=" * 60)
print("陈奕迅 - 富士山下")
print("=" * 60)
mid2, sid2 = search_song("陈奕迅 富士山下")
fetch_lyrics(mid2, sid2, {"uin": 0, "format": "json", "ct": 6, "cv": 80600}, label="富士山下")

# 日语歌测试（通常有罗马音）
print("\n" + "=" * 60)
print("YOASOBI - 夜に駆ける")
print("=" * 60)
mid3, sid3 = search_song("YOASOBI 夜に駆ける")
fetch_lyrics(mid3, sid3, {"uin": 0, "format": "json", "ct": 6, "cv": 80600}, label="夜に駆ける")

print("\n完成!")
