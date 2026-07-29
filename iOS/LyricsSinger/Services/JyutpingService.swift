// JyutpingService.swift
// iOS端 - 本地粤语拼音(Jyutping)服务
// 使用 rime-cantonese 字典，在本地将中文歌词转为粤语拼音

import Foundation

class JyutpingService {
    static let shared = JyutpingService()

    /// 字 → Jyutping 映射
    private var charDict: [String: String] = [:]
    private var isLoaded = false

    /// 简体→繁体 常用歌词字映射（用于简体字查不到时回退繁体）
    private let simpToTrad: [Character: Character] = [
        "难": "難", "终": "終", "这": "這", "么": "麼", "会": "會",
        "让": "讓", "说": "說", "对": "對", "时": "時", "从": "從",
        "过": "過", "来": "來", "还": "還", "个": "個", "们": "們",
        "请": "請", "问": "問", "间": "間", "关": "關", "开": "開",
        "长": "長", "东": "東", "风": "風", "飞": "飛", "爱": "愛",
        "见": "見", "头": "頭", "点": "點", "样": "樣", "里": "裡",
        "后": "後", "进": "進", "动": "動", "发": "發", "机": "機",
        "没": "沒", "书": "書", "学": "學", "门": "門", "为": "為",
        "写": "寫", "话": "話", "语": "語", "认": "認", "识": "識",
        "远": "遠", "离": "離", "梦": "夢", "岁": "歲", "听": "聽",
        "觉": "覺", "断": "斷", "经": "經", "乐": "樂", "亲": "親",
        "红": "紅", "绿": "綠", "蓝": "藍", "鱼": "魚", "鸟": "鳥",
        "马": "馬", "车": "車", "龙": "龍", "华": "華", "国": "國",
        "电": "電", "云": "雲", "树": "樹", "桥": "橋", "泪": "淚",
        "伤": "傷", "怀": "懷", "忆": "憶", "叹": "嘆", "声": "聲",
        "给": "給", "着": "著", "吗": "嗎", "够": "夠", "却": "卻",
        "将": "將", "与": "與", "无": "無", "虽": "雖", "当": "當",
        "该": "該", "应": "應", "须": "須", "谁": "誰", "旧": "舊",
        "坏": "壞", "热": "熱", "温": "溫", "轻": "輕", "浅": "淺",
        "边": "邊", "雾": "霧", "飘": "飄", "涌": "湧", "涛": "濤",
        "鸿": "鴻", "猫": "貓", "猪": "豬", "鸡": "雞", "铁": "鐵",
        "银": "銀", "铜": "銅", "钢": "鋼", "宝": "寶", "贵": "貴",
        "穷": "窮", "贫": "貧", "记": "記", "错": "錯", "负": "負",
        "胜": "勝", "败": "敗", "输": "輸", "赢": "贏", "战": "戰",
        "异": "異", "别": "別", "独": "獨", "单": "單", "双": "雙",
        "两": "兩", "万": "萬", "亿": "億", "尽": "盡", "层": "層",
        "级": "級", "条": "條", "张": "張", "词": "詞", "诗": "詩",
        "画": "畫", "图": "圖", "状": "狀", "态": "態", "势": "勢",
        "气": "氣", "愿": "願", "赖": "賴", "恋": "戀", "侣": "侶",
        "敌": "敵", "祸": "禍", "灾": "災", "药": "藥", "医": "醫",
        "帮": "幫", "护": "護", "险": "險", "强": "強", "弱": "弱",
        "刚": "剛", "软": "軟", "紧": "緊", "松": "鬆", "结": "結",
        "连": "連", "续": "續", "继": "繼", "传": "傳", "选": "選",
        "择": "擇", "决": "決", "变": "變", "换": "換", "转": "轉",
        "减": "減", "积": "積", "余": "餘", "较": "較", "称": "稱",
        "赞": "讚", "谢": "謝", "拥": "擁", "压": "壓", "举": "舉",
        "丢": "丟", "击": "擊", "脱": "脫", "烟": "煙", "楼": "樓",
        "灵": "靈", "恶": "惡", "咸": "鹹", "浊": "濁", "干": "乾",
        "湿": "濕", "满": "滿", "实": "實", "虚": "虛", "阴": "陰",
        "阳": "陽", "寻": "尋", "脚": "腳",
    ]

    private init() {
        loadDictionary()
    }

    /// 加载 Jyutping 字典
    private func loadDictionary() {
        guard let url = Bundle.main.url(forResource: "jyutping_dict", withExtension: "json") else {
            print("[JyutpingService] 找不到 jyutping_dict.json")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            if let dict = try JSONSerialization.jsonObject(with: data) as? [String: String] {
                charDict = dict
                isLoaded = true
                print("[JyutpingService] 字典加载成功: \(dict.count) 个字")
            }
        } catch {
            print("[JyutpingService] 字典加载失败: \(error)")
        }
    }

    /// 字典是否可用
    var isAvailable: Bool {
        return isLoaded && !charDict.isEmpty
    }

    /// 查询单个字的 Jyutping
    func jyutping(for char: Character) -> String? {
        let key = String(char)
        // 先直接查找
        if let result = charDict[key] {
            return result
        }
        // 查不到时，尝试简体→繁体转换
        if let tradChar = simpToTrad[char] {
            return charDict[String(tradChar)]
        }
        return nil
    }

    /// 去掉 Jyutping 音节末尾的声调数字
    /// 例: "daat3" → "daat", "ngo5" → "ngo"
    private func stripTone(_ jyutping: String) -> String {
        if let last = jyutping.last, last.isNumber {
            return String(jyutping.dropLast())
        }
        return jyutping
    }

    /// 将整行歌词转为 Jyutping 标注字符串（不带声调数字，类似QQ音乐风格）
    /// 格式: "sam daam naan ..."（空格分隔，非中文字符保留原样）
    func convert(_ text: String) -> String {
        guard isAvailable else { return "" }

        var result: [String] = []
        for char in text {
            if let jp = jyutping(for: char) {
                // 去掉声调数字，更简洁易读
                result.append(stripTone(jp))
            } else if char.isWhitespace || char.isPunctuation || char.isASCII {
                // 标点和空格保留（但不重复添加空格）
                if char == " " || char == "　" {
                    result.append(" ")
                }
                // 标点符号跳过（不显示在音标行）
            } else {
                // 未知中文字，用占位
                result.append("?")
            }
        }
        return result.joined(separator: " ")
    }

    /// 检测文本是否包含中文字符
    static func containsChinese(_ text: String) -> Bool {
        for char in text {
            let scalar = char.unicodeScalars.first?.value ?? 0
            // CJK Unified Ideographs 范围
            if (0x4E00...0x9FFF).contains(scalar) ||
               (0x3400...0x4DBF).contains(scalar) ||  // CJK Extension A
               (0x20000...0x2A6DF).contains(scalar) ||  // CJK Extension B
               (0xF900...0xFAFF).contains(scalar) {     // CJK Compatibility
                return true
            }
        }
        return false
    }

    /// 为歌词数组批量生成 Jyutping（填充 roma 字段）
    func generateRomaForLyrics(_ lyrics: inout [LyricLine]) {
        guard isAvailable else {
            print("[JyutpingService] 字典不可用，跳过生成")
            return
        }
        var count = 0
        for i in 0..<lyrics.count {
            // 只为没有 roma 数据、且包含中文的行生成
            if (lyrics[i].roma == nil || lyrics[i].roma?.isEmpty == true),
               JyutpingService.containsChinese(lyrics[i].text) {
                let jp = convert(lyrics[i].text)
                if !jp.trimmingCharacters(in: .whitespaces).isEmpty {
                    lyrics[i].roma = jp
                    count += 1
                }
            }
        }
        if count > 0 {
            print("[JyutpingService] 已为 \(count) 行歌词生成粤语拼音")
        }
    }
}
