// LyricsSearchService.swift
// 民谣棠开放麦 - 在线歌词搜索（移植自 LyricsSinger）
// 支持 QQ音乐 / 网易云 / 民谣棠歌词库，API 配置支持远程热更新

import Foundation
import Security

private enum APIConfigValidator {
    private static let allowedURLs: [String: [String: String]] = [
        "qqMusic": [
            "search": "https://u.y.qq.com/cgi-bin/musicu.fcg",
            "lyrics": "https://u.y.qq.com/cgi-bin/musicu.fcg",
            "searchLegacy": "https://c.y.qq.com/soso/fcgi-bin/client_search_cp",
            "lyricsLegacy": "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg"
        ],
        "netease": [
            "search": "https://music.163.com/api/search/get/web",
            "lyrics": "https://music.163.com/api/song/lyric"
        ],
        "kugou": [
            "search": "https://mobilecdn.kugou.com/api/v3/search/song",
            "lyricsSearch": "https://krcs.kugou.com/search",
            "lyricsDownload": "https://lyrics.kugou.com/download"
        ]
    ]
    private static let allowedHeaderNames = Set(["content-type", "referer", "accept"])

    static func parse(_ data: Data) -> [String: Any]? {
        guard data.count <= 128 * 1024,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["version"] as? Int, (1...1_000_000).contains(version),
              let apis = json["apis"] as? [String: Any], !apis.isEmpty else { return nil }

        for (source, rawSourceConfig) in apis {
            guard let allowedEndpoints = allowedURLs[source],
                  let sourceConfig = rawSourceConfig as? [String: Any],
                  !sourceConfig.isEmpty else { return nil }
            for (endpoint, rawEndpointConfig) in sourceConfig {
                guard let expectedURL = allowedEndpoints[endpoint],
                      let endpointConfig = rawEndpointConfig as? [String: Any],
                      endpointConfig["url"] as? String == expectedURL else { return nil }
                if let method = endpointConfig["method"] as? String,
                   method.uppercased() != "GET" && method.uppercased() != "POST" { return nil }
                if let headers = endpointConfig["headers"] as? [String: Any] {
                    for (name, value) in headers {
                        guard allowedHeaderNames.contains(name.lowercased()),
                              let stringValue = value as? String,
                              stringValue.count <= 512 else { return nil }
                    }
                }
                if let params = endpointConfig["params"] as? [String: Any] {
                    guard params.count <= 20 else { return nil }
                    for (name, value) in params {
                        guard name.count <= 64,
                              let stringValue = value as? String,
                              stringValue.count <= 256 else { return nil }
                    }
                }
            }
        }
        return json
    }
}

enum LibraryCredentialStore {
    private static let service = "cn.taihaowang.openmic.lyrics-library"
    private static let account = "library-token"

    static func readToken() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else { return "" }
        return token
    }

    static func saveToken(_ rawToken: String) {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        guard !token.isEmpty, let data = token.data(using: .utf8) else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

// MARK: - API 远程配置（精简版）

final class APIConfigManager: ObservableObject {
    static let shared = APIConfigManager()

    private let remoteURLs = [
        "https://cdn.jsdelivr.net/gh/andrea23shannon-ship-it/manjoy@main/api_config.json",
        "https://raw.githubusercontent.com/andrea23shannon-ship-it/manjoy/main/api_config.json",
        "https://fastly.jsdelivr.net/gh/andrea23shannon-ship-it/manjoy@main/api_config.json"
    ]
    private let cacheKey = "api_config_cache"

    private(set) var config: [String: Any] = [:]
    private var configVersion: Int = 0

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    private init() {
        if let cached = UserDefaults.standard.string(forKey: cacheKey),
           let data = cached.data(using: .utf8),
           let json = APIConfigValidator.parse(data) {
            config = json
            configVersion = json["version"] as? Int ?? 0
        }
    }

    func fetchRemoteConfig() async {
        for urlStr in remoteURLs {
            guard let url = URL(string: urlStr) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                if let json = APIConfigValidator.parse(data) {
                    let remoteVersion = json["version"] as? Int ?? 0
                    if remoteVersion >= configVersion {
                        config = json
                        configVersion = remoteVersion
                        if let jsonStr = String(data: data, encoding: .utf8) {
                            UserDefaults.standard.set(jsonStr, forKey: cacheKey)
                        }
                    }
                    return
                }
            } catch { continue }
        }
    }

    func getAPIConfig(source: String, endpoint: String) -> [String: Any]? {
        guard let apis = config["apis"] as? [String: Any],
              let sourceConfig = apis[source] as? [String: Any],
              let endpointConfig = sourceConfig[endpoint] as? [String: Any] else { return nil }
        return endpointConfig
    }

    func getUserAgent() -> String {
        return (config["userAgent"] as? String)
            ?? "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
    }
}

// MARK: - 歌词搜索服务

final class LyricsSearchService: ObservableObject {
    @Published var searchResults: [SearchResult] = []
    @Published var isSearching = false
    @Published var error: String?
    @Published var selectedSource: LyricsSource = .qqMusic  // 默认QQ音乐（歌手要用，版权覆盖多）；QQ 搜不到时自动用网易云兜底

    private let configManager: APIConfigManager = .shared

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private func libraryData(for request: URLRequest) async throws -> (Data, URLResponse) {
        var authenticatedRequest = request
        let token = LibraryCredentialStore.readToken()
        if !token.isEmpty {
            authenticatedRequest.setValue(token, forHTTPHeaderField: "X-Library-Token")
        }
        return try await session.data(for: authenticatedRequest)
    }

    // MARK: 配置辅助

    private func apiURL(source: String, endpoint: String, fallback: String) -> String {
        return (configManager.getAPIConfig(source: source, endpoint: endpoint)?["url"] as? String) ?? fallback
    }

    private func apiHeaders(source: String, endpoint: String) -> [String: String] {
        var headers: [String: String] = ["User-Agent": configManager.getUserAgent()]
        if let configHeaders = configManager.getAPIConfig(source: source, endpoint: endpoint)?["headers"] as? [String: String] {
            headers.merge(configHeaders) { _, new in new }
        }
        return headers
    }

    private func apiParams(source: String, endpoint: String) -> [String: String] {
        return (configManager.getAPIConfig(source: source, endpoint: endpoint)?["params"] as? [String: String]) ?? [:]
    }

    /// QQ comm 参数：固定用服务器端实测可用的 {ct:6, cv:80600}，不再读配置缓存，
    /// 避免旧缓存里的 {ct:19, cv:1859} 导致 QQ 直连返回空。
    private func qqComm(endpoint: String) -> [String: Any] {
        return ["ct": 6, "cv": 80600]
    }

    private func buildURL(base: String, queryItems: [URLQueryItem]) -> URL? {
        var components = URLComponents(string: base)
        if !queryItems.isEmpty { components?.queryItems = queryItems }
        return components?.url
    }

    /// 把直连 QQ 已拿到的歌词+搜索信息捐给服务器缓存（fire-and-forget，失败不影响使用）
    private func contributeToServer(result: SearchResult, lines: [LyricLine]) async {
        // 仅门店实例(9090)捐缓存；送审实例(9091)保持空库，避免审核期写入版权内容
        let serverURL = getMusicProxyServerURL()
        guard result.source == .qqMusic, !lines.isEmpty,
              isStoreLibraryServer(serverURL),
              let url = URL(string: "\(serverURL)/api/cache/contribute") else { return }
        let payload: [String: Any] = [
            "id": result.sourceId,
            "source": "qq",
            "title": result.title,
            "artist": result.artist,
            "album": result.album ?? "",
            "keyword": lastSearchKeyword,
            "lyrics": lines.map { line -> [String: Any] in
                var d: [String: Any] = ["time": line.time, "text": line.text]
                if let t = line.translation, !t.isEmpty { d["translation"] = t }
                return d
            }
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 8
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await libraryData(for: request)
    }

    private func extractJSON(from data: Data) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return json }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let startIdx = trimmed.firstIndex(of: "("), let endIdx = trimmed.lastIndex(of: ")") {
                let jsonStart = trimmed.index(after: startIdx)
                if let jsonData = String(trimmed[jsonStart..<endIdx]).data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                    return json
                }
            }
        }
        return nil
    }

    // MARK: 搜索

    /// 最近一次搜索关键词（捐献缓存时带给服务器）
    private var lastSearchKeyword = ""

    func search(keyword: String) async {
        lastSearchKeyword = keyword.trimmingCharacters(in: .whitespaces)
        if keyword.trimmingCharacters(in: .whitespaces).isEmpty && selectedSource != .library { return }
        await MainActor.run {
            isSearching = true
            error = nil
            searchResults = []
        }

        let source = await MainActor.run { selectedSource }
        var results: [SearchResult] = []
        switch source {
        case .qqMusic:
            // QQ tab 只出 QQ + 9090 缓存兜底，不混网易云（网易云单独 tab，用户自己切）。
            // 直连优先；直连空再走 9090（服务器先查 QQ live，被限流则返回缓存）。
            let direct = await searchQQMusic(keyword: keyword)
            results = direct.isEmpty ? await searchViaServer(keyword: keyword).filter { $0.source == .qqMusic } : direct
        case .netease:
            let direct = await searchNetease(keyword: keyword)
            results = direct.isEmpty ? await searchViaServer(keyword: keyword).filter { $0.source == .netease } : direct
        case .library: results = await searchLibrary(keyword: keyword)
        }

        let final = results
        await MainActor.run {
            searchResults = final
            isSearching = false
            if final.isEmpty && error == nil {
                error = "未找到相关歌曲，试试切换其他音乐源"
            }
        }
    }

    // MARK: 获取歌词

    func fetchLyrics(result: SearchResult) async -> [LyricLine]? {
        switch result.source {
        case .netease:
            // 直连优先，失败再回退服务器代理
            if let lines = await fetchNeteaseLyrics(id: result.sourceId) { return lines }
            return await fetchLyricsViaServer(result: result)
        case .qqMusic:
            if let lines = await fetchQQLyrics(id: result.sourceId) {
                await contributeToServer(result: result, lines: lines)
                return lines
            }
            return await fetchLyricsViaServer(result: result)
        case .library: return await fetchLibraryLyrics(id: result.sourceId)
        }
    }

    // MARK: - 服务器代理（QQ / 网易云 经民谣棠服务器中转）
    //
    // 与歌词库走同一台服务器（手机能连上库即能连上搜索/取词接口）。QQ 反爬日后再变，
    // 只需在服务器更新 app.py 重启，无需重打包 App。服务器不可达/无结果时自动回退直连。

    /// 代理服务器地址：跟随歌词库地址（默认云端 9091），可用 MusicProxyServerURL 覆盖
    private func getMusicProxyServerURL() -> String {
        if let override = UserDefaults.standard.string(forKey: "MusicProxyServerURL"), !override.isEmpty {
            return migrateLegacyServerURL(override)
        }
        return getLibraryServerURL()
    }

    private func isStoreLibraryServer(_ serverURL: String) -> Bool {
        guard let components = URLComponents(string: serverURL) else { return false }
        return components.host == "lyrics.taihaowang.cn" || components.port == 9090
    }

    /// 经服务器搜索（一次返回 QQ + 网易云，调用方按所选源过滤）
    private func searchViaServer(keyword: String) async -> [SearchResult] {
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let url = URL(string: "\(getMusicProxyServerURL())/api/lyrics/search") else { return [] }

        // 首个请求常因冷连接/瞬时网络抖动失败 → “第一次搜不到、要搜多次”。
        // 对网络层错误最多自动重试 3 次（服务器实测稳定）；200 但空（确无匹配）不重试。
        for attempt in 1...2 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 10
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["keyword": trimmed])

            do {
                let (data, _) = try await libraryData(for: request)
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let arr = json["results"] as? [[String: Any]] else { return [] }
                return arr.compactMap { item -> SearchResult? in
                    guard let sid = item["id"] as? String, !sid.isEmpty,
                          let title = item["title"] as? String,
                          let srcStr = item["source"] as? String else { return nil }
                    let source: LyricsSource
                    switch srcStr {
                    case "qq": source = .qqMusic
                    case "netease": source = .netease
                    default: return nil
                    }
                    let prefix = source == .qqMusic ? "qq" : "netease"
                    return SearchResult(
                        id: "\(prefix)_\(sid)",
                        title: title,
                        artist: item["artist"] as? String ?? "未知",
                        album: item["album"] as? String,
                        source: source,
                        sourceId: sid,
                        language: item["language"] as? Int
                    )
                }
            } catch {
                print("[LyricsSearch] 服务器代理搜索 第\(attempt)次失败: \(error)")
                if attempt < 2 { try? await Task.sleep(nanoseconds: 400_000_000) }
            }
        }
        return []
    }

    /// 经服务器取词（QQ / 网易云）
    private func fetchLyricsViaServer(result: SearchResult) async -> [LyricLine]? {
        let src: String
        switch result.source {
        case .qqMusic: src = "qq"
        case .netease: src = "netease"
        case .library: return nil
        }
        guard let url = URL(string: "\(getMusicProxyServerURL())/api/lyrics/fetch") else { return nil }

        for attempt in 1...2 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 10
            request.httpBody = try? JSONSerialization.data(withJSONObject: [
                "id": result.sourceId, "source": src,
                "title": result.title, "artist": result.artist
            ])

            do {
                let (data, _) = try await libraryData(for: request)
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let arr = json["lyrics"] as? [[String: Any]], !arr.isEmpty else { return nil }
                let lines: [LyricLine] = arr.compactMap { item in
                    guard let text = item["text"] as? String else { return nil }
                    return LyricLine(time: item["time"] as? Double ?? 0, text: text,
                                     translation: item["translation"] as? String)
                }
                return lines.isEmpty ? nil : lines
            } catch {
                print("[LyricsSearch] 服务器代理取词 第\(attempt)次失败: \(error)")
                if attempt < 2 { try? await Task.sleep(nanoseconds: 400_000_000) }
            }
        }
        return nil
    }

    // MARK: - 网易云

    private func searchNetease(keyword: String) async -> [SearchResult] {
        let baseURL = apiURL(source: "netease", endpoint: "search", fallback: "https://music.163.com/api/search/get/web")
        let extraParams = apiParams(source: "netease", endpoint: "search")

        var queryItems = [URLQueryItem(name: "s", value: keyword)]
        for (key, value) in extraParams { queryItems.append(URLQueryItem(name: key, value: value)) }
        if extraParams["type"] == nil { queryItems.append(URLQueryItem(name: "type", value: "1")) }
        queryItems.append(URLQueryItem(name: "limit", value: "20"))

        guard let url = buildURL(base: baseURL, queryItems: queryItems) else { return [] }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (key, value) in apiHeaders(source: "netease", endpoint: "search") {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, _) = try await session.data(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let result = json["result"] as? [String: Any],
               let songs = result["songs"] as? [[String: Any]] {
                return songs.compactMap { song in
                    guard let id = song["id"] as? Int,
                          let name = song["name"] as? String,
                          let artists = song["artists"] as? [[String: Any]],
                          let artistName = artists.first?["name"] as? String else { return nil }
                    let album = (song["album"] as? [String: Any])?["name"] as? String
                    return SearchResult(id: "netease_\(id)", title: name, artist: artistName,
                                        album: album, source: .netease, sourceId: "\(id)")
                }
            }
        } catch {
            print("[LyricsSearch] 网易云搜索失败: \(error)")
        }
        return []
    }

    private func fetchNeteaseLyrics(id: String) async -> [LyricLine]? {
        let baseURL = apiURL(source: "netease", endpoint: "lyrics", fallback: "https://music.163.com/api/song/lyric")
        let extraParams = apiParams(source: "netease", endpoint: "lyrics")

        var queryItems = [URLQueryItem(name: "id", value: id)]
        for (key, value) in extraParams { queryItems.append(URLQueryItem(name: key, value: value)) }
        if extraParams["lv"] == nil { queryItems.append(URLQueryItem(name: "lv", value: "1")) }
        if extraParams["tv"] == nil { queryItems.append(URLQueryItem(name: "tv", value: "1")) }

        guard let url = buildURL(base: baseURL, queryItems: queryItems) else { return nil }

        var request = URLRequest(url: url)
        for (key, value) in apiHeaders(source: "netease", endpoint: "lyrics") {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, _) = try await session.data(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let lrc = json["lrc"] as? [String: Any],
               let lyricText = lrc["lyric"] as? String, !lyricText.isEmpty {
                var lines = LRCParser.parse(lyricText)
                guard !lines.isEmpty else { return nil }

                if let tlyric = json["tlyric"] as? [String: Any],
                   let transText = tlyric["lyric"] as? String, !transText.isEmpty {
                    for transLine in LRCParser.parse(transText) {
                        if let idx = lines.firstIndex(where: { abs($0.time - transLine.time) < 0.5 }) {
                            lines[idx].translation = transLine.text
                        }
                    }
                }
                return lines
            }
        } catch {
            print("[LyricsSearch] 网易云歌词失败: \(error)")
        }
        return nil
    }

    // MARK: - QQ音乐

    /// QQ 专用桌面 User-Agent（匹配 txt.mac.search 桌面端身份；iPhone UA 更易被 QQ 限流）
    private let qqDesktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36"

    private func searchQQMusic(keyword: String) async -> [SearchResult] {
        let searchConfig = configManager.getAPIConfig(source: "qqMusic", endpoint: "search")
        let searchURL = searchConfig?["url"] as? String ?? "https://u.y.qq.com/cgi-bin/musicu.fcg"
        let module = searchConfig?["module"] as? String ?? "music.search.SearchCgiService"
        let apiMethod = searchConfig?["apiMethod"] as? String ?? "DoSearchForQQMusicDesktop"

        guard let url = URL(string: searchURL) else { return [] }

        // 新格式：模块名作顶层 key、不带 comm（旧 req_0+comm 已被 QQ 拒绝返回空）
        let requestBody: [String: Any] = [
            module: [
                "method": apiMethod,
                "module": module,
                "param": [
                    "num_per_page": 20, "page_num": 1, "query": keyword, "search_type": 0
                ] as [String: Any]
            ] as [String: Any]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: requestBody) else { return [] }
        var headers = apiHeaders(source: "qqMusic", endpoint: "search")
        headers["User-Agent"] = qqDesktopUA   // 桌面 UA 反爬更稳（匹配 txt.mac.search）

        // QQ 反爬间歇性返回空（200 但无列表），对空响应自动重试最多 5 次（间隔 0.35s）
        for attempt in 1...5 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            do {
                let (data, _) = try await session.data(for: request)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let svc = (json[module] as? [String: Any]) ?? (json["req_0"] as? [String: Any]),
                   let dataObj = svc["data"] as? [String: Any] {
                    if let body = dataObj["body"] as? [String: Any],
                       let songData = body["song"] as? [String: Any],
                       let songs = songData["list"] as? [[String: Any]], !songs.isEmpty {
                        return parseQQSongList(songs)
                    }
                    if let songData = dataObj["song"] as? [String: Any],
                       let songs = songData["list"] as? [[String: Any]], !songs.isEmpty {
                        return parseQQSongList(songs)
                    }
                }
            } catch {
                print("[LyricsSearch] QQ搜索(新版) 第\(attempt)次失败: \(error)")
            }
            if attempt < 5 { try? await Task.sleep(nanoseconds: 350_000_000) }
        }
        return await searchQQMusicLegacy(keyword: keyword)
    }

    private func parseQQSongList(_ songs: [[String: Any]]) -> [SearchResult] {
        return songs.compactMap { song in
            let mid = (song["mid"] as? String) ?? (song["songmid"] as? String) ?? ""
            guard !mid.isEmpty else { return nil }
            let name = (song["name"] as? String) ?? (song["songname"] as? String) ?? "未知"
            let singerName: String
            if let singers = song["singer"] as? [[String: Any]] {
                singerName = singers.compactMap { $0["name"] as? String }.joined(separator: "/")
            } else {
                singerName = "未知"
            }
            let album = (song["album"] as? [String: Any])?["name"] as? String ?? (song["albumname"] as? String)
            return SearchResult(id: "qq_\(mid)", title: name, artist: singerName, album: album,
                                source: .qqMusic, sourceId: mid, language: song["language"] as? Int)
        }
    }

    private func searchQQMusicLegacy(keyword: String) async -> [SearchResult] {
        let legacyURL = apiURL(source: "qqMusic", endpoint: "searchLegacy", fallback: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp")
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(legacyURL)?w=\(encoded)&format=json&n=20&cr=1&new_json=1") else { return [] }

        var request = URLRequest(url: url)
        for (key, value) in apiHeaders(source: "qqMusic", endpoint: "searchLegacy") {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, _) = try await session.data(for: request)
            if let json = extractJSON(from: data),
               let dataObj = json["data"] as? [String: Any],
               let songData = dataObj["song"] as? [String: Any],
               let songs = songData["list"] as? [[String: Any]] {
                return parseQQSongList(songs)
            }
        } catch {
            print("[LyricsSearch] QQ搜索(旧版)失败: \(error)")
            await MainActor.run { self.error = "QQ音乐搜索出错，请尝试其他音乐源" }
        }
        return []
    }

    /// 解码 QQ 歌词字段（可能是 LRC 原文或 base64）
    private func decodeQQField(_ raw: String) -> String {
        if raw.contains("[") { return raw }
        if let decoded = Data(base64Encoded: raw), let str = String(data: decoded, encoding: .utf8) {
            return str
        }
        return raw
    }

    private func fetchQQLyrics(id: String) async -> [LyricLine]? {
        let lyricsConfig = configManager.getAPIConfig(source: "qqMusic", endpoint: "lyrics")
        let lyricsURL = lyricsConfig?["url"] as? String ?? "https://u.y.qq.com/cgi-bin/musicu.fcg"
        let module = lyricsConfig?["module"] as? String ?? "music.musichallSong.PlayLyricInfo"
        let apiMethod = lyricsConfig?["apiMethod"] as? String ?? "GetPlayLyricInfo"

        guard let url = URL(string: lyricsURL) else { return nil }

        // 新格式：模块名作顶层 key、不带 comm
        let requestBody: [String: Any] = [
            module: [
                "method": apiMethod,
                "module": module,
                "param": ["songMID": id, "songID": 0] as [String: Any]
            ] as [String: Any]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: requestBody) else {
            return await fetchQQLyricsLegacy(id: id)
        }
        var headers = apiHeaders(source: "qqMusic", endpoint: "lyrics")
        headers["User-Agent"] = qqDesktopUA   // 桌面 UA 反爬更稳

        // QQ 反爬间歇性返回空，取词对空响应重试最多 3 次
        for attempt in 1...3 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            do {
                let (data, _) = try await session.data(for: request)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let svc = (json[module] as? [String: Any]) ?? (json["req_0"] as? [String: Any]),
                   let dataObj = svc["data"] as? [String: Any],
                   let lrc = dataObj["lyric"] as? String, !lrc.isEmpty {
                    let lyricText = decodeQQField(lrc)
                    var lines = LRCParser.parse(lyricText)
                    if !lines.isEmpty {
                        if let transRaw = dataObj["trans"] as? String, !transRaw.isEmpty {
                            for transLine in LRCParser.parse(decodeQQField(transRaw)) {
                                if let idx = lines.firstIndex(where: { abs($0.time - transLine.time) < 0.5 }) {
                                    lines[idx].translation = transLine.text
                                }
                            }
                        }
                        return lines
                    }
                }
            } catch {
                print("[LyricsSearch] QQ歌词(新版) 第\(attempt)次失败: \(error)")
            }
            if attempt < 3 { try? await Task.sleep(nanoseconds: 350_000_000) }
        }
        return await fetchQQLyricsLegacy(id: id)
    }

    private func fetchQQLyricsLegacy(id: String) async -> [LyricLine]? {
        let legacyURL = apiURL(source: "qqMusic", endpoint: "lyricsLegacy", fallback: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg")
        guard let url = URL(string: "\(legacyURL)?songmid=\(id)&format=json&nobase64=1") else { return nil }

        var request = URLRequest(url: url)
        for (key, value) in apiHeaders(source: "qqMusic", endpoint: "lyricsLegacy") {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, _) = try await session.data(for: request)
            if let json = extractJSON(from: data),
               let lrc = json["lyric"] as? String, !lrc.isEmpty {
                var lines = LRCParser.parse(decodeQQField(lrc))
                guard !lines.isEmpty else { return nil }
                if let transRaw = json["trans"] as? String, !transRaw.isEmpty {
                    for transLine in LRCParser.parse(decodeQQField(transRaw)) {
                        if let idx = lines.firstIndex(where: { abs($0.time - transLine.time) < 0.5 }) {
                            lines[idx].translation = transLine.text
                        }
                    }
                }
                return lines
            }
        } catch {
            print("[LyricsSearch] QQ歌词(旧版)失败: \(error)")
        }
        return nil
    }

    // MARK: - 民谣棠歌词库（缓存优先）

    private func getLibraryServerURL() -> String {
        let stored = UserDefaults.standard.string(forKey: "LyricsMakerServerURL")
            ?? "https://lyrics-review.taihaowang.cn"
        let migrated = migrateLegacyServerURL(stored)
        if migrated != stored {
            UserDefaults.standard.set(migrated, forKey: "LyricsMakerServerURL")
        }
        return migrated
    }

    private func migrateLegacyServerURL(_ rawURL: String) -> String {
        let value = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch value {
        case "http://120.25.174.142:9090", "https://120.25.174.142:9090":
            return "https://lyrics.taihaowang.cn"
        case "http://120.25.174.142:9091", "https://120.25.174.142:9091":
            return "https://lyrics-review.taihaowang.cn"
        default:
            return value
        }
    }

    private func libraryURL(path: String) -> URL? {
        return URL(string: "\(getLibraryServerURL())\(path)")
    }

    private static let libraryCacheKey = "CachedLibraryItems"
    private static let lyricsCachePrefix = "CachedLyrics_"
    private static let lyricsCacheIndexKey = "CachedLyricsIndex"
    private static let maxLyricsCacheEntries = 500

    private func cacheLyrics(_ data: Data, fileName: String) {
        UserDefaults.standard.set(data, forKey: Self.lyricsCachePrefix + fileName)
        var index = UserDefaults.standard.stringArray(forKey: Self.lyricsCacheIndexKey) ?? []
        index.removeAll { $0 == fileName }
        index.append(fileName)
        while index.count > Self.maxLyricsCacheEntries {
            let evicted = index.removeFirst()
            UserDefaults.standard.removeObject(forKey: Self.lyricsCachePrefix + evicted)
        }
        UserDefaults.standard.set(index, forKey: Self.lyricsCacheIndexKey)
    }

    private func parseLibraryItems(_ items: [[String: Any]], keyword: String) -> [SearchResult] {
        let kw = keyword.lowercased()
        return items.filter { item in
            let title = (item["title"] as? String ?? "").lowercased()
            let artist = (item["artist"] as? String ?? "").lowercased()
            return kw.isEmpty || title.contains(kw) || artist.contains(kw)
        }.compactMap { item in
            guard let fileName = item["fileName"] as? String else { return nil }
            return SearchResult(
                id: "lib_\(fileName)",
                title: item["title"] as? String ?? "未知",
                artist: item["artist"] as? String ?? "未知",
                album: "\(item["lyricsCount"] as? Int ?? 0)行歌词",
                source: .library,
                sourceId: fileName
            )
        }
    }

    private func searchLibrary(keyword: String) async -> [SearchResult] {
        // 缓存优先
        if let data = UserDefaults.standard.data(forKey: Self.libraryCacheKey),
           let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
           !items.isEmpty {
            Task.detached { [weak self] in await self?.refreshLibraryListCache() }
            return parseLibraryItems(items, keyword: keyword)
        }
        return await fetchLibraryListFromNetwork(keyword: keyword)
    }

    private func fetchLibraryListFromNetwork(keyword: String) async -> [SearchResult] {
        guard let url = libraryURL(path: "/api/library") else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        do {
            let (data, _) = try await libraryData(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = json["items"] as? [[String: Any]] {
                if let cacheData = try? JSONSerialization.data(withJSONObject: items), !items.isEmpty {
                    UserDefaults.standard.set(cacheData, forKey: Self.libraryCacheKey)
                }
                return parseLibraryItems(items, keyword: keyword)
            }
        } catch {
            print("[LyricsSearch] 歌词库请求失败: \(error)")
            await MainActor.run { self.error = "无法连接歌词库服务器，请尝试其他音乐源" }
        }
        return []
    }

    private func refreshLibraryListCache() async {
        guard let url = libraryURL(path: "/api/library") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        if let (data, _) = try? await libraryData(for: request),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let items = json["items"] as? [[String: Any]], !items.isEmpty,
           let cacheData = try? JSONSerialization.data(withJSONObject: items) {
            UserDefaults.standard.set(cacheData, forKey: Self.libraryCacheKey)
        }
    }

    private func parseLyricsData(_ data: Data) -> [LyricLine]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lyrics = json["lyrics"] as? [[String: Any]] else { return nil }
        let lines: [LyricLine] = lyrics.compactMap { item in
            guard let text = item["text"] as? String else { return nil }
            return LyricLine(time: item["time"] as? Double ?? 0, text: text,
                             translation: item["translation"] as? String)
        }
        return lines.isEmpty ? nil : lines
    }

    private func fetchLibraryLyrics(id: String) async -> [LyricLine]? {
        // 缓存优先
        if let cached = UserDefaults.standard.data(forKey: Self.lyricsCachePrefix + id),
           let cachedLines = parseLyricsData(cached) {
            return cachedLines
        }
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let url = libraryURL(path: "/api/library/view/\(encodedId)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        do {
            let (data, _) = try await libraryData(for: request)
            if let lines = parseLyricsData(data) {
                cacheLyrics(data, fileName: id)
                return lines
            }
        } catch {
            print("[LyricsSearch] 歌词库歌词失败: \(error)")
        }
        return nil
    }
}
