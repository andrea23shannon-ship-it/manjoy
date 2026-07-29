#!/usr/bin/env python3
"""
下载粤语拼音(Jyutping)字典，生成 iOS 可用的 JSON 文件
数据来源: PyJyutping + rime-cantonese + 简繁对照
"""
import json, urllib.request, os

char_dict = {}

# ============================================================
# 简体→繁体 对照表（常见歌词用字）
# ============================================================
SIMP_TO_TRAD = {
    '难': '難', '终': '終', '这': '這', '么': '麼', '会': '會',
    '让': '讓', '说': '說', '对': '對', '时': '時', '从': '從',
    '过': '過', '来': '來', '还': '還', '个': '個', '们': '們',
    '请': '請', '问': '問', '间': '間', '关': '關', '开': '開',
    '长': '長', '东': '東', '风': '風', '飞': '飛', '爱': '愛',
    '见': '見', '头': '頭', '点': '點', '样': '樣', '里': '裡',
    '后': '後', '进': '進', '动': '動', '发': '發', '机': '機',
    '没': '沒', '书': '書', '学': '學', '门': '門', '为': '為',
    '写': '寫', '话': '話', '语': '語', '认': '認', '识': '識',
    '远': '遠', '离': '離', '梦': '夢', '岁': '歲', '听': '聽',
    '觉': '覺', '断': '斷', '经': '經', '乐': '樂', '亲': '親',
    '红': '紅', '绿': '綠', '蓝': '藍', '黄': '黃', '鱼': '魚',
    '鸟': '鳥', '马': '馬', '车': '車', '龙': '龍', '凤': '鳳',
    '华': '華', '国': '國', '电': '電', '云': '雲', '雪': '雪',
    '花': '花', '草': '草', '树': '樹', '桥': '橋', '城': '城',
    '山': '山', '水': '水', '海': '海', '河': '河', '泪': '淚',
    '泪': '淚', '伤': '傷', '情': '情', '恨': '恨', '怀': '懷',
    '忆': '憶', '念': '念', '想': '想', '思': '思', '愁': '愁',
    '叹': '嘆', '笑': '笑', '哭': '哭', '声': '聲', '歌': '歌',
    '唱': '唱', '给': '給', '着': '著', '吗': '嗎', '呢': '呢',
    '吧': '吧', '啊': '啊', '哦': '哦', '嗯': '嗯', '能': '能',
    '够': '夠', '得': '得', '很': '很', '太': '太', '最': '最',
    '才': '才', '就': '就', '只': '只', '却': '卻', '已': '已',
    '曾': '曾', '将': '將', '把': '把', '被': '被', '与': '與',
    '和': '和', '在': '在', '是': '是', '有': '有', '无': '無',
    '不': '不', '也': '也', '都': '都', '要': '要', '可': '可',
    '以': '以', '如': '如', '果': '果', '若': '若', '虽': '雖',
    '然': '然', '但': '但', '因': '因', '所': '所', '当': '當',
    '该': '該', '应': '應', '须': '須', '必': '必', '我': '我',
    '你': '你', '他': '他', '她': '她', '它': '它', '谁': '誰',
    '什': '什', '哪': '哪', '那': '那', '每': '每', '全': '全',
    '半': '半', '多': '多', '少': '少', '大': '大', '小': '小',
    '新': '新', '旧': '舊', '好': '好', '坏': '壞', '真': '真',
    '假': '假', '快': '快', '慢': '慢', '早': '早', '晚': '晚',
    '明': '明', '暗': '暗', '热': '熱', '冷': '冷', '温': '溫',
    '轻': '輕', '重': '重', '深': '深', '浅': '淺', '高': '高',
    '低': '低', '上': '上', '下': '下', '左': '左', '右': '右',
    '前': '前', '内': '內', '外': '外', '中': '中', '旁': '旁',
    '边': '邊', '角': '角', '面': '面', '方': '方', '向': '向',
    '天': '天', '地': '地', '日': '日', '月': '月', '星': '星',
    '年': '年', '回': '回', '走': '走', '跑': '跑', '站': '站',
    '坐': '坐', '睡': '睡', '醒': '醒', '活': '活', '死': '死',
    '生': '生', '看': '看', '望': '望', '寻': '尋', '找': '找',
    '手': '手', '脚': '腳', '眼': '眼', '口': '口', '耳': '耳',
    '心': '心', '身': '身', '命': '命', '灵': '靈', '魂': '魂',
    '白': '白', '黑': '黑', '光': '光', '影': '影', '色': '色',
    '音': '音', '香': '香', '苦': '苦', '甜': '甜', '酸': '酸',
    '辣': '辣', '咸': '鹹', '淡': '淡', '清': '清', '浊': '濁',
    '干': '乾', '湿': '濕', '空': '空', '满': '滿', '实': '實',
    '虚': '虛', '阴': '陰', '阳': '陽', '春': '春', '夏': '夏',
    '秋': '秋', '冬': '冬', '今': '今', '古': '古', '世': '世',
    '人': '人', '家': '家', '路': '路', '道': '道', '街': '街',
    '楼': '樓', '窗': '窗', '夜': '夜', '梦': '夢', '醉': '醉',
    '酒': '酒', '茶': '茶', '烟': '煙', '雨': '雨', '霜': '霜',
    '露': '露', '雾': '霧', '彩': '彩', '虹': '虹', '飘': '飄',
    '落': '落', '浮': '浮', '沉': '沉', '流': '流', '涌': '湧',
    '波': '波', '浪': '浪', '潮': '潮', '涛': '濤', '岸': '岸',
    '船': '船', '帆': '帆', '鸿': '鴻', '雁': '雁', '蝶': '蝶',
    '蜂': '蜂', '猫': '貓', '狗': '狗', '虎': '虎', '狼': '狼',
    '牛': '牛', '羊': '羊', '猪': '豬', '鸡': '雞', '兔': '兔',
    '蛇': '蛇', '鼠': '鼠', '石': '石', '铁': '鐵', '金': '金',
    '银': '銀', '铜': '銅', '钢': '鋼', '玉': '玉', '珠': '珠',
    '宝': '寶', '贵': '貴', '富': '富', '穷': '窮', '贫': '貧',
    '忘': '忘', '记': '記', '知': '知', '懂': '懂', '明': '明',
    '白': '白', '错': '錯', '正': '正', '负': '負', '胜': '勝',
    '败': '敗', '输': '輸', '赢': '贏', '战': '戰', '和': '和',
    '相': '相', '互': '互', '共': '共', '同': '同', '异': '異',
    '别': '別', '各': '各', '独': '獨', '单': '單', '双': '雙',
    '两': '兩', '三': '三', '四': '四', '五': '五', '六': '六',
    '七': '七', '八': '八', '九': '九', '十': '十', '百': '百',
    '千': '千', '万': '萬', '亿': '億', '零': '零', '第': '第',
    '初': '初', '始': '始', '末': '末', '尽': '盡', '完': '完',
    '整': '整', '碎': '碎', '片': '片', '段': '段', '层': '層',
    '级': '級', '步': '步', '程': '程', '度': '度', '量': '量',
    '份': '份', '条': '條', '根': '根', '支': '支', '张': '張',
    '件': '件', '篇': '篇', '首': '首', '句': '句', '字': '字',
    '词': '詞', '诗': '詩', '画': '畫', '图': '圖', '像': '像',
    '形': '形', '状': '狀', '态': '態', '势': '勢', '力': '力',
    '气': '氣', '精': '精', '神': '神', '志': '志', '意': '意',
    '愿': '願', '望': '望', '希': '希', '期': '期', '待': '待',
    '信': '信', '任': '任', '靠': '靠', '赖': '賴', '依': '依',
    '恋': '戀', '婚': '婚', '嫁': '嫁', '娶': '娶', '伴': '伴',
    '侣': '侶', '友': '友', '敌': '敵', '仇': '仇', '恩': '恩',
    '德': '德', '善': '善', '恶': '惡', '罪': '罪', '福': '福',
    '祸': '禍', '灾': '災', '难': '難', '苦': '苦', '痛': '痛',
    '伤': '傷', '病': '病', '药': '藥', '医': '醫', '治': '治',
    '救': '救', '帮': '幫', '助': '助', '护': '護', '守': '守',
    '保': '保', '安': '安', '危': '危', '险': '險', '怕': '怕',
    '勇': '勇', '敢': '敢', '强': '強', '弱': '弱', '刚': '剛',
    '柔': '柔', '硬': '硬', '软': '軟', '紧': '緊', '松': '鬆',
    '结': '結', '系': '繫', '连': '連', '接': '接', '断': '斷',
    '续': '續', '继': '繼', '传': '傳', '送': '送', '收': '收',
    '取': '取', '选': '選', '择': '擇', '决': '決', '定': '定',
    '变': '變', '换': '換', '转': '轉', '移': '移', '升': '升',
    '降': '降', '增': '增', '减': '減', '加': '加', '除': '除',
    '乘': '乘', '积': '積', '余': '餘', '差': '差', '等': '等',
    '比': '比', '较': '較', '称': '稱', '赞': '讚', '谢': '謝',
    '抱': '抱', '拥': '擁', '吻': '吻', '拉': '拉', '推': '推',
    '按': '按', '压': '壓', '举': '舉', '放': '放', '丢': '丟',
    '捡': '撿', '抓': '抓', '扔': '扔', '打': '打', '击': '擊',
    '切': '切', '割': '割', '刺': '刺', '穿': '穿', '戴': '戴',
    '脱': '脫', '穿': '穿', '换': '換', '洗': '洗', '擦': '擦',
}

# ============================================================
# 方案1: rime-cantonese chars dict（最可靠的来源）
# ============================================================
CHARS_URL = "https://raw.githubusercontent.com/rime/rime-cantonese/main/jyut6ping3.chars.dict.yaml"
print("从 rime-cantonese chars 下载...")
try:
    req = urllib.request.Request(CHARS_URL, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        yaml_text = resp.read().decode("utf-8")

    in_body = False
    count = 0
    for line in yaml_text.split("\n"):
        if line.strip() == "...":
            in_body = True
            continue
        if not in_body:
            continue
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) >= 2:
            word = parts[0]
            jyutping = parts[1].strip()
            if len(word) == 1 and word not in char_dict and jyutping:
                char_dict[word] = jyutping
                count += 1
    print(f"  获取 {count} 个单字")
except Exception as e:
    print(f"  失败: {e}")

# ============================================================
# 方案2: rime-cantonese main dict（补充词条中的单字）
# ============================================================
RIME_URL = "https://raw.githubusercontent.com/rime/rime-cantonese/main/jyut6ping3.dict.yaml"
print("\n从 rime-cantonese main dict 下载...")
try:
    req = urllib.request.Request(RIME_URL, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        yaml_text = resp.read().decode("utf-8")

    in_body = False
    count = 0
    for line in yaml_text.split("\n"):
        if line.strip() == "...":
            in_body = True
            continue
        if not in_body:
            continue
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) >= 2:
            word = parts[0]
            jyutping = parts[1].strip()
            if len(word) == 1 and word not in char_dict and jyutping:
                char_dict[word] = jyutping
                count += 1
    print(f"  新增 {count} 个单字，总计 {len(char_dict)} 个")
except Exception as e:
    print(f"  失败: {e}")

# ============================================================
# 方案3: PyJyutping（hex codepoint keys → 转换为 Unicode 字符）
# ============================================================
DICT_URL = "https://raw.githubusercontent.com/MacroYau/PyJyutping/master/pyjyutping/data/jyutping_dictionary.json"
print("\n从 PyJyutping 下载...")
try:
    req = urllib.request.Request(DICT_URL, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        raw = resp.read().decode("utf-8")
        full_dict = json.loads(raw)
    print(f"  下载成功: {len(full_dict)} 条")

    count = 0
    for key, value in full_dict.items():
        # PyJyutping 用 hex codepoint 做 key，如 '3400' 代表 U+3400
        try:
            char = chr(int(key, 16))
        except (ValueError, OverflowError):
            continue

        if char in char_dict:
            continue  # rime 数据优先

        if isinstance(value, list):
            val = value[0] if value else ""
        elif isinstance(value, str):
            val = value.split(",")[0].split()[0] if value else ""
        elif isinstance(value, dict):
            val = value.get("jyutping", value.get("pronunciation", ""))
        else:
            val = str(value)

        if val:
            char_dict[char] = val
            count += 1

    print(f"  新增 {count} 个单字，总计 {len(char_dict)} 个")
except Exception as e:
    print(f"  失败: {e}")

# ============================================================
# 方案4: 简体→繁体映射（解决简体字查不到的问题）
# ============================================================
print(f"\n添加简体中文映射...")
simp_count = 0
for simp, trad in SIMP_TO_TRAD.items():
    if simp not in char_dict and trad in char_dict:
        char_dict[simp] = char_dict[trad]
        simp_count += 1
print(f"  通过繁体映射新增 {simp_count} 个简体字，总计 {len(char_dict)} 个")

# 额外：对于字典中已有的繁体字，自动生成简体映射
# 使用 Python unicodedata 的简繁对照
try:
    import unicodedata
    # 建立一个更完整的简繁映射
    extra_simp = 0
    # 尝试从已有繁体字反向推断（通过 Unicode 名称匹配）
    # 这里我们主要依赖上面手动定义的映射表
except:
    pass

print(f"\n最终字典: {len(char_dict)} 个汉字")

# 测试
test_chars = "心淡难道终此一生都要这么容祖儿爱情让说对时"
print(f"\n测试: {test_chars}")
for c in test_chars:
    jp = char_dict.get(c, "?")
    print(f"  {c} → {jp}")

# 保存到项目目录
ios_dir = os.path.expanduser("~/Desktop/歌词系统/iOS/LyricsSinger/Resources")
os.makedirs(ios_dir, exist_ok=True)
output_path = os.path.join(ios_dir, "jyutping_dict.json")

with open(output_path, "w", encoding="utf-8") as f:
    json.dump(char_dict, f, ensure_ascii=False, separators=(',', ':'))

file_size = os.path.getsize(output_path)
print(f"\n已保存: {output_path}")
print(f"文件大小: {file_size / 1024:.1f} KB")

# 也保存一份到工作目录
local_path = os.path.join(os.path.dirname(__file__), "iOS/LyricsSinger/Resources/jyutping_dict.json")
os.makedirs(os.path.dirname(local_path), exist_ok=True)
with open(local_path, "w", encoding="utf-8") as f:
    json.dump(char_dict, f, ensure_ascii=False, separators=(',', ':'))
print(f"同时保存: {local_path}")

print(f"\n请在 Xcode 中将 jyutping_dict.json 添加到项目（拖入 LyricsSinger 目标）")
