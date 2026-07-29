// LyricsSearchService.swift
// iOS端 - 在线歌词搜索服务
// 支持网易云、QQ音乐、民谣棠歌词库三大源
// 所有API的URL/headers/参数均从远程配置动态读取，支持热更新

import Foundation
import Security

enum LibraryCredentialStore {
    private static let service = "cn.taihaowang.lyrics-library"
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

class LyricsSearchService: ObservableObject {
    @Published var searchResults: [SearchResult] = []
    @Published var isSearching = false
    @Published var error: String?
    @Published var selectedSource: LyricsSource = .qqMusic  // 默认QQ音乐（歌手要用，版权覆盖多）；QQ 搜不到时自动用网易云兜底

    // API配置管理器（远程配置）
    var configManager: APIConfigManager = .shared

    // 自定义 URLSession，使用系统 TLS 信任链校验。
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    /// 歌词库请求辅助方法。Token 为空时仍可访问显式开启了旧客户端兼容的 9090 实例。
    private func libraryData(for request: URLRequest) async throws -> (Data, URLResponse) {
        var authenticatedRequest = request
        let token = LibraryCredentialStore.readToken()
        if !token.isEmpty {
            authenticatedRequest.setValue(token, forHTTPHeaderField: "X-Library-Token")
        }
        return try await session.data(for: authenticatedRequest)
    }

    // MARK: - 配置读取辅助方法

    /// 从配置获取API的URL，如果配置不存在则使用默认值
    private func apiURL(source: String, endpoint: String, fallback: String) -> String {
        return (configManager.getAPIConfig(source: source, endpoint: endpoint)?["url"] as? String) ?? fallback
    }

    /// 从配置获取headers（自动包含UserAgent）
    private func apiHeaders(source: String, endpoint: String) -> [String: String] {
        var headers: [String: String] = ["User-Agent": configManager.getUserAgent()]
        if let configHeaders = configManager.getAPIConfig(source: source, endpoint: endpoint)?["headers"] as? [String: String] {
            headers.merge(configHeaders) { _, new in new }
        }
        return headers
    }

    /// 从配置获取额外的固定查询参数
    private func apiParams(source: String, endpoint: String) -> [String: String] {
        return (configManager.getAPIConfig(source: source, endpoint: endpoint)?["params"] as? [String: String]) ?? [:]
    }

    /// QQ 音乐 comm 参数：固定用服务器端实测可用的 {ct:6, cv:80600}。
    /// 不再从远程/本地缓存配置读取——否则旧缓存里的 {ct:19, cv:1859} 会让 QQ 搜索返回空结果，
    /// 重新打包后即便手机上残留旧配置缓存也能立即恢复搜索。
    private func qqComm(endpoint: String) -> [String: Any] {
        return ["ct": 6, "cv": 80600]
    }

    /// 构建带查询参数的URL（使用URLComponents保证中文编码正确）
    private func buildURL(base: String, queryItems: [URLQueryItem]) -> URL? {
        var components = URLComponents(string: base)
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        return components?.url
    }

    /// 最近一次搜索关键词（捐献缓存时带给服务器，便于按歌名建立搜索缓存）
    private var lastSearchKeyword = ""

    // MARK: - 搜索歌曲（按选中的源搜索）
    func search(keyword: String) async {
        lastSearchKeyword = keyword.trimmingCharacters(in: .whitespaces)
        // 民谣棠歌词库允许空关键词（列出全部）
        if keyword.trimmingCharacters(in: .whitespaces).isEmpty && selectedSource != .library { return }
        DispatchQueue.main.async {
            self.isSearching = true
            self.error = nil
            self.searchResults = []
        }

        let source = await MainActor.run { selectedSource }
        var results: [SearchResult] = []
        var searchError: String?

        do {
            switch source {
            case .qqMusic:
                // QQ tab 只出 QQ + 9090 缓存兜底，不混网易云（网易云是单独 tab，用户自己切）。
                // 直连优先；直连空再走 9090（服务器先查 QQ live，被限流则返回缓存）。
                let direct = await searchQQMusic(keyword: keyword)
                results = direct.isEmpty ? await searchViaServer(keyword: keyword).filter { $0.source == .qqMusic } : direct
            case .netease:
                let direct = await searchNetease(keyword: keyword)
                results = direct.isEmpty ? await searchViaServer(keyword: keyword).filter { $0.source == .netease } : direct
            case .library:
                results = await searchLibrary(keyword: keyword)
            }
        }

        DispatchQueue.main.async {
            self.searchResults = results
            self.isSearching = false
            if results.isEmpty {
                if let err = searchError {
                    self.error = err
                } else {
                    self.error = "未找到相关歌曲，试试切换其他音乐源"
                }
            }
        }
    }

    /// 友好的网络错误提示
    private func friendlyErrorMessage(for error: Error, source: String) -> String {
        let nsError = error as NSError
        switch nsError.code {
        case NSURLErrorNotConnectedToInternet:
            return "网络未连接，请检查WiFi设置"
        case NSURLErrorTimedOut:
            return "\(source)接口响应超时，请稍后重试"
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost:
            return "\(source)服务暂时不可用，请尝试其他音乐源"
        case NSURLErrorNetworkConnectionLost:
            return "网络连接中断，请重试"
        default:
            return "\(source)搜索出错，请尝试其他音乐源"
        }
    }

    // MARK: - 获取歌词
    func fetchLyrics(result: SearchResult) async -> [LyricLine]? {
        print("[LyricsSearch] 开始获取歌词: \(result.title) - \(result.artist), source=\(result.source.rawValue), id=\(result.sourceId)")
        var lines: [LyricLine]?
        switch result.source {
        case .netease:
            // 直连优先，取词失败再回退服务器代理（同搜索：避免所有手机挤服务器一个 IP）
            lines = await fetchNeteaseLyrics(id: result.sourceId)
            if lines == nil { lines = await fetchLyricsViaServer(result: result) }
        case .qqMusic:
            lines = await fetchQQLyrics(id: result.sourceId)
            if let got = lines {
                // 直连拿到 → 捐给服务器缓存（零额外 QQ 负载；店里手机各自用住宅 IP 喂共享缓存）
                await contributeToServer(result: result, lines: got)
            } else {
                lines = await fetchLyricsViaServer(result: result)
            }
        case .library:
            lines = await fetchLibraryLyrics(id: result.sourceId)
        }

        if let lines = lines {
            print("[LyricsSearch] 歌词获取成功，共 \(lines.count) 行")
        } else {
            print("[LyricsSearch] 歌词获取失败")
        }
        return lines
    }

    // MARK: - 服务器代理（QQ / 网易云 经民谣棠服务器中转）
    //
    // 让 QQ、网易云的搜索与取词改走民谣棠服务器（app.py 的 /api/lyrics/search 与
    // /api/lyrics/fetch）。这样 QQ 反爬参数日后再变，只需在服务器上更新 app.py 重启，
    // 无需重新打包/分发 App。服务器不可达或无结果时，自动回退到原来的直连实现。

    /// 音乐代理服务器地址。
    /// 默认跟随「歌词库」用的同一台服务器/端口——手机既然能连上歌词库（9091），
    /// 就一定能连上同地址的搜索/取词接口（9090 端口手机侧可能不通，故不再写死 9090）。
    /// 仍可用 UserDefaults 键 MusicProxyServerURL 单独覆盖。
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

        // 首个请求常因冷连接/瞬时网络抖动失败 → 表现为“第一次搜不到、要搜多次”。
        // 这里对网络层错误最多自动重试 3 次（服务器实测稳定，正常一次即成功），
        // 用户无需手动多搜。注意：只对“抛错”重试；服务器返回 200 但空（确无匹配）不重试。
        for attempt in 1...2 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 10
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["keyword": trimmed])

            do {
                let (data, response) = try await libraryData(for: request)
                let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                print("[LyricsSearch] 服务器代理搜索 第\(attempt)次 HTTP \(httpCode), 数据大小: \(data.count)")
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
                    let artist = item["artist"] as? String ?? "未知"
                    let album = item["album"] as? String
                    let prefix = source == .qqMusic ? "qq" : "netease"
                    return SearchResult(
                        id: "\(prefix)_\(sid)",
                        title: title,
                        artist: artist,
                        album: album,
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

    /// 经服务器取词（QQ / 网易云）。服务器不返回 roma，粤拼由本地 JyutpingService 兜底生成。
    private func fetchLyricsViaServer(result: SearchResult) async -> [LyricLine]? {
        let src: String
        switch result.source {
        case .qqMusic: src = "qq"
        case .netease: src = "netease"
        case .library: return nil
        }
        guard let url = URL(string: "\(getMusicProxyServerURL())/api/lyrics/fetch") else { return nil }

        // 同样对网络层错误重试 3 次，避免首个请求抖动导致取词失败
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
                let (data, response) = try await libraryData(for: request)
                let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                print("[LyricsSearch] 服务器代理取词 第\(attempt)次 HTTP \(httpCode), 数据大小: \(data.count)")
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let arr = json["lyrics"] as? [[String: Any]], !arr.isEmpty else { return nil }
                let lines: [LyricLine] = arr.compactMap { item in
                    guard let text = item["text"] as? String else { return nil }
                    let time = item["time"] as? Double ?? 0
                    let translation = item["translation"] as? String
                    let roma = (item["roma"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    return LyricLine(id: UUID(), time: time, text: text, translation: translation, roma: roma)
                }
                return lines.isEmpty ? nil : lines
            } catch {
                print("[LyricsSearch] 服务器代理取词 第\(attempt)次失败: \(error)")
                if attempt < 2 { try? await Task.sleep(nanoseconds: 400_000_000) }
            }
        }
        return nil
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

    // MARK: - 辅助：从可能的JSONP响应中提取JSON
    private func extractJSON(from data: Data) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return json
        }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let startIdx = trimmed.firstIndex(of: "("),
               let endIdx = trimmed.lastIndex(of: ")") {
                let jsonStart = trimmed.index(after: startIdx)
                let jsonStr = String(trimmed[jsonStart..<endIdx])
                if let jsonData = jsonStr.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                    return json
                }
            }
        }
        return nil
    }

    // MARK: - 网易云搜索（从远程配置读取URL和参数）
    private func searchNetease(keyword: String) async -> [SearchResult] {
        let baseURL = apiURL(source: "netease", endpoint: "search", fallback: "https://music.163.com/api/search/get/web")
        let extraParams = apiParams(source: "netease", endpoint: "search")

        // 构建查询参数：s=keyword + 配置中的固定参数（type, limit等）
        var queryItems = [URLQueryItem(name: "s", value: keyword)]
        for (key, value) in extraParams {
            queryItems.append(URLQueryItem(name: key, value: value))
        }
        // 确保有默认参数
        if extraParams["type"] == nil { queryItems.append(URLQueryItem(name: "type", value: "1")) }
        queryItems.append(URLQueryItem(name: "limit", value: "20"))

        guard let url = buildURL(base: baseURL, queryItems: queryItems) else {
            print("[LyricsSearch] 网易云搜索URL构建失败")
            return []
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let headers = apiHeaders(source: "netease", endpoint: "search")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] 网易云搜索 HTTP \(httpCode), 数据大小: \(data.count)")

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let result = json["result"] as? [String: Any],
               let songs = result["songs"] as? [[String: Any]] {
                return songs.compactMap { song in
                    guard let id = song["id"] as? Int,
                          let name = song["name"] as? String,
                          let artists = song["artists"] as? [[String: Any]],
                          let artistName = artists.first?["name"] as? String else { return nil }
                    let album = (song["album"] as? [String: Any])?["name"] as? String
                    return SearchResult(
                        id: "netease_\(id)",
                        title: name,
                        artist: artistName,
                        album: album,
                        source: .netease,
                        sourceId: "\(id)"
                    )
                }
            } else {
                if let text = String(data: data, encoding: .utf8) {
                    print("[LyricsSearch] 网易云搜索响应: \(String(text.prefix(500)))")
                }
            }
        } catch {
            print("[LyricsSearch] 网易云搜索失败: \(error)")
            DispatchQueue.main.async {
                self.error = self.friendlyErrorMessage(for: error, source: "网易云")
            }
        }
        return []
    }

    /// QQ 专用桌面 User-Agent（匹配 txt.mac.search 桌面端身份；iPhone UA 更易被 QQ 限流）
    private let qqDesktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Safari/537.36"

    // MARK: - QQ音乐搜索（新版 musicu.fcg 接口，支持远程配置）
    private func searchQQMusic(keyword: String) async -> [SearchResult] {
        let searchConfig = configManager.getAPIConfig(source: "qqMusic", endpoint: "search")
        let searchURL = searchConfig?["url"] as? String ?? "https://u.y.qq.com/cgi-bin/musicu.fcg"
        let module = searchConfig?["module"] as? String ?? "music.search.SearchCgiService"
        let apiMethod = searchConfig?["apiMethod"] as? String ?? "DoSearchForQQMusicDesktop"
        guard let url = URL(string: searchURL) else { return [] }

        // 新格式：模块名作顶层 key、不带 comm（旧 req_0+comm 已被 QQ 拒绝，返回 ~929 字节空响应）
        let requestBody: [String: Any] = [
            module: [
                "method": apiMethod,
                "module": module,
                "param": [
                    "num_per_page": 20,
                    "page_num": 1,
                    "query": keyword,
                    "search_type": 0
                ] as [String: Any]
            ] as [String: Any]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: requestBody) else {
            print("[LyricsSearch] QQ音乐搜索请求序列化失败")
            return []
        }

        // 请求头：用桌面 UA 覆盖默认 iPhone UA（匹配 txt.mac.search 桌面端身份，反爬更稳）
        var headers = apiHeaders(source: "qqMusic", endpoint: "search")
        headers["User-Agent"] = qqDesktopUA

        // 新格式直连稳定；仍对偶发空响应重试 2 次兜底
        for attempt in 1...2 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = bodyData
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

            do {
                let (data, response) = try await session.data(for: request)
                let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                print("[LyricsSearch] QQ音乐搜索(新版) 第\(attempt)次 HTTP \(httpCode), 数据大小: \(data.count)")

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
                // 空响应：退避后重试
            } catch {
                print("[LyricsSearch] QQ音乐搜索(新版) 第\(attempt)次失败: \(error)")
            }
            if attempt < 2 { try? await Task.sleep(nanoseconds: 350_000_000) }
        }

        // 新版多次仍为空 → 旧版接口兜底
        print("[LyricsSearch] QQ新版多次为空，尝试旧版搜索接口…")
        return await searchQQMusicLegacy(keyword: keyword)
    }

    /// 解析 QQ 音乐歌曲列表（新旧格式兼容）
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
            let album = (song["album"] as? [String: Any])?["name"] as? String
                ?? (song["albumname"] as? String)
            let language = song["language"] as? Int
            return SearchResult(
                id: "qq_\(mid)",
                title: name,
                artist: singerName,
                album: album,
                source: .qqMusic,
                sourceId: mid,
                language: language
            )
        }
    }

    // MARK: - QQ音乐搜索（旧版回退）
    private func searchQQMusicLegacy(keyword: String) async -> [SearchResult] {
        let legacyURL = apiURL(source: "qqMusic", endpoint: "searchLegacy", fallback: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp")
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return [] }

        let urlStr = "\(legacyURL)?w=\(encoded)&format=json&n=20&cr=1&new_json=1"
        guard let url = URL(string: urlStr) else { return [] }

        var request = URLRequest(url: url)
        let headers = apiHeaders(source: "qqMusic", endpoint: "searchLegacy")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] QQ音乐搜索(旧版) HTTP \(httpCode), 数据大小: \(data.count)")

            if let json = extractJSON(from: data),
               let dataObj = json["data"] as? [String: Any],
               let songData = dataObj["song"] as? [String: Any],
               let songs = songData["list"] as? [[String: Any]] {
                return parseQQSongList(songs)
            }
        } catch {
            print("[LyricsSearch] QQ音乐搜索(旧版)失败: \(error)")
            DispatchQueue.main.async {
                self.error = self.friendlyErrorMessage(for: error, source: "QQ音乐")
            }
        }
        return []
    }

    // MARK: - 民谣棠歌词库搜索（通过 LyricsMaker HTTP API + 本地缓存）

    /// 获取歌词库服务器地址（从 UserDefaults 读取）
    /// 默认使用云端服务器，可在设置中修改为局域网地址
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

    /// 构建歌词库 URL
    private func libraryURL(path: String) -> URL? {
        let serverURL = getLibraryServerURL()
        return URL(string: "\(serverURL)\(path)")
    }

    // ── 本地缓存 ──
    private static let libraryCacheKey = "CachedLibraryItems"
    private static let libraryCacheTimeKey = "CachedLibraryTime"
    private static let lyricsCachePrefix = "CachedLyrics_"
    private static let lyricsCacheIndexKey = "CachedLyricsIndex"
    private static let maxLyricsCacheEntries = 500
    private static let cacheExpiry: TimeInterval = 2592000  // 30天过期（缓存优先，确保离线/云端清空时门店手机仍可用）

    /// 保存歌词库列表缓存
    private func cacheLibraryItems(_ items: [[String: Any]]) {
        if let data = try? JSONSerialization.data(withJSONObject: items) {
            UserDefaults.standard.set(data, forKey: Self.libraryCacheKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.libraryCacheTimeKey)
        }
    }

    /// 读取歌词库列表缓存
    private func loadCachedLibraryItems() -> [[String: Any]]? {
        let cachedTime = UserDefaults.standard.double(forKey: Self.libraryCacheTimeKey)
        // 检查缓存是否过期
        if Date().timeIntervalSince1970 - cachedTime > Self.cacheExpiry {
            return nil
        }
        guard let data = UserDefaults.standard.data(forKey: Self.libraryCacheKey),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        return items
    }

    /// 缓存歌词内容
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

    /// 读取歌词缓存
    private func loadCachedLyrics(fileName: String) -> Data? {
        return UserDefaults.standard.data(forKey: Self.lyricsCachePrefix + fileName)
    }

    /// 删除单首歌词缓存（从本地缓存列表和歌词内容中移除）
    func deleteCachedLyrics(sourceId: String) {
        // 1. 删除歌词内容缓存
        UserDefaults.standard.removeObject(forKey: Self.lyricsCachePrefix + sourceId)
        var index = UserDefaults.standard.stringArray(forKey: Self.lyricsCacheIndexKey) ?? []
        index.removeAll { $0 == sourceId }
        UserDefaults.standard.set(index, forKey: Self.lyricsCacheIndexKey)
        print("[LyricsSearch] 已删除歌词缓存: \(sourceId)")

        // 2. 从歌词库列表缓存中移除该条目
        if let data = UserDefaults.standard.data(forKey: Self.libraryCacheKey),
           var items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            items.removeAll { ($0["fileName"] as? String) == sourceId }
            if let newData = try? JSONSerialization.data(withJSONObject: items) {
                UserDefaults.standard.set(newData, forKey: Self.libraryCacheKey)
            }
        }

        // 3. 从当前搜索结果中移除
        DispatchQueue.main.async {
            self.searchResults.removeAll { $0.sourceId == sourceId }
        }
    }

    /// 把 items 转为 SearchResult 数组，按关键词过滤
    private func parseLibraryItems(_ items: [[String: Any]], keyword: String) -> [SearchResult] {
        let kw = keyword.lowercased()
        let filtered = items.filter { item in
            let title = (item["title"] as? String ?? "").lowercased()
            let artist = (item["artist"] as? String ?? "").lowercased()
            return kw.isEmpty || title.contains(kw) || artist.contains(kw)
        }
        return filtered.compactMap { item in
            guard let fileName = item["fileName"] as? String else { return nil }
            let title = item["title"] as? String ?? "未知"
            let artist = item["artist"] as? String ?? "未知"
            let lyricsCount = item["lyricsCount"] as? Int ?? 0
            return SearchResult(
                id: "lib_\(fileName)",
                title: title,
                artist: artist,
                album: "\(lyricsCount)行歌词",
                source: .library,
                sourceId: fileName
            )
        }
    }

    private func searchLibrary(keyword: String) async -> [SearchResult] {
        // 策略：缓存优先，秒加载列表；后台刷新
        // 1. 优先从缓存加载列表（零延迟）
        if let cached = loadCachedLibraryItems() {
            print("[LyricsSearch] 命中歌词库列表缓存（\(cached.count) 首）")
            let results = parseLibraryItems(cached, keyword: keyword)
            // 后台静默刷新列表缓存
            Task.detached { [weak self] in
                await self?.refreshLibraryListCache()
            }
            return results
        }

        // 2. 无缓存时从网络加载
        print("[LyricsSearch] 无列表缓存，从网络加载歌词库")
        return await fetchLibraryListFromNetwork(keyword: keyword)
    }

    /// 从网络获取歌词库列表（同时缓存）
    private func fetchLibraryListFromNetwork(keyword: String) async -> [SearchResult] {
        guard let url = libraryURL(path: "/api/library") else {
            print("[LyricsSearch] 歌词库URL构建失败")
            return []
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        do {
            let (data, response) = try await libraryData(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] 歌词库列表 HTTP \(httpCode), 数据大小: \(data.count)")

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = json["items"] as? [[String: Any]] {
                // 保护：服务器返回空但有过期缓存时，用过期缓存而不是空列表
                if items.isEmpty {
                    if let expiredCache = loadExpiredCacheIfExists() {
                        print("[LyricsSearch] 服务器空列表，使用过期缓存（\(expiredCache.count) 首）")
                        return parseLibraryItems(expiredCache, keyword: keyword)
                    }
                }
                cacheLibraryItems(items)
                print("[LyricsSearch] 歌词库已缓存 \(items.count) 首")
                return parseLibraryItems(items, keyword: keyword)
            }
        } catch {
            print("[LyricsSearch] 歌词库请求失败: \(error)")
            // 网络失败时尝试过期缓存
            if let expiredCache = loadExpiredCacheIfExists() {
                print("[LyricsSearch] 网络失败，使用过期缓存（\(expiredCache.count) 首）")
                return parseLibraryItems(expiredCache, keyword: keyword)
            }
            DispatchQueue.main.async {
                self.error = "无法连接歌词库服务器，请检查 LyricsMaker 是否运行中\n设置中可配置服务器地址"
            }
        }
        return []
    }

    /// 读取缓存（忽略过期时间，用于兜底）
    private func loadExpiredCacheIfExists() -> [[String: Any]]? {
        guard let data = UserDefaults.standard.data(forKey: Self.libraryCacheKey),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !items.isEmpty else {
            return nil
        }
        return items
    }

    /// 后台静默刷新歌词库列表缓存
    private func refreshLibraryListCache() async {
        guard let url = libraryURL(path: "/api/library") else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8

        do {
            let (data, _) = try await libraryData(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = json["items"] as? [[String: Any]] {
                // 保护：如果服务器返回空列表但本地缓存有数据，不覆盖（防止云端清空导致门店手机丢失歌词）
                let cachedItems = loadCachedLibraryItems()
                if items.isEmpty && (cachedItems?.count ?? 0) > 0 {
                    print("[LyricsSearch] 服务器返回空列表，保留本地缓存（\(cachedItems!.count) 首）")
                    return
                }

                cacheLibraryItems(items)
                // 用服务器最新顺序更新列表
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.selectedSource == .library else { return }
                    let updated = self.parseLibraryItems(items, keyword: "")
                    let currentOrder = self.searchResults.map { $0.sourceId }
                    let newOrder = updated.map { $0.sourceId }
                    if currentOrder != newOrder {
                        self.searchResults = updated
                        print("[LyricsSearch] 后台刷新列表顺序已更新（\(updated.count) 首）")
                    }
                }
            }
        } catch {
            // 静默失败
        }
    }

    // MARK: - 获取网易云歌词（从远程配置读取URL和参数）
    private func fetchNeteaseLyrics(id: String) async -> [LyricLine]? {
        let baseURL = apiURL(source: "netease", endpoint: "lyrics", fallback: "https://music.163.com/api/song/lyric")
        let extraParams = apiParams(source: "netease", endpoint: "lyrics")

        var queryItems = [URLQueryItem(name: "id", value: id)]
        for (key, value) in extraParams {
            queryItems.append(URLQueryItem(name: key, value: value))
        }
        // 确保有默认参数
        if extraParams["lv"] == nil { queryItems.append(URLQueryItem(name: "lv", value: "1")) }
        if extraParams["tv"] == nil { queryItems.append(URLQueryItem(name: "tv", value: "1")) }
        if extraParams["rv"] == nil { queryItems.append(URLQueryItem(name: "rv", value: "1")) }  // 罗马音/音标

        guard let url = buildURL(base: baseURL, queryItems: queryItems) else {
            print("[LyricsSearch] 网易云歌词URL构建失败")
            return nil
        }

        var request = URLRequest(url: url)
        let headers = apiHeaders(source: "netease", endpoint: "lyrics")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] 网易云歌词 HTTP \(httpCode), 数据大小: \(data.count)")

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let lrc = json["lrc"] as? [String: Any],
                   let lyricText = lrc["lyric"] as? String,
                   !lyricText.isEmpty {
                    var lines = LRCParser.parse(lyricText)

                    if lines.isEmpty {
                        print("[LyricsSearch] 网易云LRC解析结果为空，原文: \(String(lyricText.prefix(200)))")
                        return nil
                    }

                    // 尝试获取翻译
                    if let tlyric = json["tlyric"] as? [String: Any],
                       let transText = tlyric["lyric"] as? String, !transText.isEmpty {
                        let transLines = LRCParser.parse(transText)
                        for transLine in transLines {
                            if let idx = lines.firstIndex(where: { abs($0.time - transLine.time) < 0.5 }) {
                                lines[idx].translation = transLine.text
                            }
                        }
                    }

                    // 尝试获取罗马音/音标
                    if let romalrc = json["romalrc"] as? [String: Any],
                       let romaText = romalrc["lyric"] as? String, !romaText.isEmpty {
                        let romaLines = LRCParser.parse(romaText)
                        print("[LyricsSearch] 网易云 roma音标: \(romaLines.count) 行")
                        for romaLine in romaLines {
                            if let idx = lines.firstIndex(where: { abs($0.time - romaLine.time) < 0.5 }) {
                                lines[idx].roma = romaLine.text
                            }
                        }
                    }

                    return lines
                } else {
                    print("[LyricsSearch] 网易云无歌词数据: \(String(data: data, encoding: .utf8)?.prefix(300) ?? "nil")")
                }
            }
        } catch {
            print("[LyricsSearch] 网易云歌词获取失败: \(error)")
        }
        return nil
    }

    // MARK: - 获取QQ音乐歌词（新版 musicu.fcg 接口，支持远程配置）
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
                "param": [
                    "songMID": id,
                    "songID": 0
                ] as [String: Any]
            ] as [String: Any]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        var headers = apiHeaders(source: "qqMusic", endpoint: "lyrics")
        headers["User-Agent"] = qqDesktopUA   // 同搜索：桌面 UA 反爬更稳
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        } catch {
            print("[LyricsSearch] QQ歌词请求序列化失败: \(error)")
            return nil
        }

        // QQ 反爬同样会间歇性返回空，取词对空响应重试最多 3 次
        for attempt in 1...3 {
        do {
            let (data, response) = try await session.data(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] QQ歌词(新版) 第\(attempt)次 HTTP \(httpCode), 数据大小: \(data.count)")

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let svc = (json[module] as? [String: Any]) ?? (json["req_0"] as? [String: Any]),
               let dataObj = svc["data"] as? [String: Any] {
                var lyricText: String?

                if let lrc = dataObj["lyric"] as? String, !lrc.isEmpty {
                    if lrc.contains("[") {
                        lyricText = lrc
                    } else if let decoded = Data(base64Encoded: lrc),
                              let decodedStr = String(data: decoded, encoding: .utf8) {
                        lyricText = decodedStr
                    } else {
                        lyricText = lrc
                    }
                }

                if let lyricText = lyricText, !lyricText.isEmpty {
                    var lines = LRCParser.parse(lyricText)

                    if lines.isEmpty {
                        print("[LyricsSearch] QQ音乐(新版)LRC解析为空，原文: \(String(lyricText.prefix(200)))")
                    } else {
                        // 尝试翻译
                        if let transRaw = dataObj["trans"] as? String, !transRaw.isEmpty {
                            let transText: String
                            if transRaw.contains("[") {
                                transText = transRaw
                            } else if let decoded = Data(base64Encoded: transRaw),
                                      let decodedStr = String(data: decoded, encoding: .utf8) {
                                transText = decodedStr
                            } else {
                                transText = transRaw
                            }
                            let transLines = LRCParser.parse(transText)
                            for transLine in transLines {
                                if let idx = lines.firstIndex(where: { abs($0.time - transLine.time) < 0.5 }) {
                                    lines[idx].translation = transLine.text
                                }
                            }
                        }

                        // 尝试罗马音/音标（粤语拼音等）
                        if let romaRaw = dataObj["roma"] as? String, !romaRaw.isEmpty {
                            let romaText: String
                            if romaRaw.contains("[") {
                                romaText = romaRaw
                            } else if let decoded = Data(base64Encoded: romaRaw),
                                      let decodedStr = String(data: decoded, encoding: .utf8) {
                                romaText = decodedStr
                            } else {
                                romaText = romaRaw
                            }
                            let romaLines = LRCParser.parse(romaText)
                            print("[LyricsSearch] QQ音乐 roma音标: \(romaLines.count) 行")
                            for romaLine in romaLines {
                                if let idx = lines.firstIndex(where: { abs($0.time - romaLine.time) < 0.5 }) {
                                    lines[idx].roma = romaLine.text
                                }
                            }
                        }

                        return lines
                    }
                } else {
                    print("[LyricsSearch] QQ音乐(新版)无歌词字段, keys: \(dataObj.keys.sorted())")
                }
            } else {
                if let text = String(data: data, encoding: .utf8) {
                    print("[LyricsSearch] QQ歌词(新版)响应: \(String(text.prefix(500)))")
                }
            }
        } catch {
            print("[LyricsSearch] QQ歌词(新版) 第\(attempt)次失败: \(error)")
        }
            if attempt < 3 { try? await Task.sleep(nanoseconds: 350_000_000) }
        }

        // 新版多次仍无 → 旧版接口兜底
        print("[LyricsSearch] QQ新版歌词多次为空，尝试旧版歌词接口…")
        return await fetchQQLyricsLegacy(id: id)
    }

    // MARK: - QQ音乐歌词（旧版回退，URL也从配置读取）
    private func fetchQQLyricsLegacy(id: String) async -> [LyricLine]? {
        let legacyURL = apiURL(source: "qqMusic", endpoint: "lyricsLegacy", fallback: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg")
        let urlStr = "\(legacyURL)?songmid=\(id)&format=json&nobase64=1"
        guard let url = URL(string: urlStr) else { return nil }

        var request = URLRequest(url: url)
        let headers = apiHeaders(source: "qqMusic", endpoint: "lyricsLegacy")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] QQ歌词(旧版) HTTP \(httpCode), 数据大小: \(data.count)")

            if let json = extractJSON(from: data) {
                var lyricText: String?

                if let lrc = json["lyric"] as? String, !lrc.isEmpty {
                    if lrc.contains("[") {
                        lyricText = lrc
                    } else if let decoded = Data(base64Encoded: lrc),
                              let decodedStr = String(data: decoded, encoding: .utf8) {
                        lyricText = decodedStr
                    } else {
                        lyricText = lrc
                    }
                }

                if let lyricText = lyricText, !lyricText.isEmpty {
                    var lines = LRCParser.parse(lyricText)

                    if lines.isEmpty {
                        print("[LyricsSearch] QQ音乐(旧版)LRC解析为空")
                        return nil
                    }

                    // 尝试翻译
                    if let transRaw = json["trans"] as? String, !transRaw.isEmpty {
                        let transText: String
                        if transRaw.contains("[") {
                            transText = transRaw
                        } else if let decoded = Data(base64Encoded: transRaw),
                                  let decodedStr = String(data: decoded, encoding: .utf8) {
                            transText = decodedStr
                        } else {
                            transText = transRaw
                        }
                        let transLines = LRCParser.parse(transText)
                        for transLine in transLines {
                            if let idx = lines.firstIndex(where: { abs($0.time - transLine.time) < 0.5 }) {
                                lines[idx].translation = transLine.text
                            }
                        }
                    }

                    // 尝试罗马音/音标
                    if let romaRaw = json["roma"] as? String, !romaRaw.isEmpty {
                        let romaText: String
                        if romaRaw.contains("[") {
                            romaText = romaRaw
                        } else if let decoded = Data(base64Encoded: romaRaw),
                                  let decodedStr = String(data: decoded, encoding: .utf8) {
                            romaText = decodedStr
                        } else {
                            romaText = romaRaw
                        }
                        let romaLines = LRCParser.parse(romaText)
                        print("[LyricsSearch] QQ音乐(旧版) roma音标: \(romaLines.count) 行")
                        for romaLine in romaLines {
                            if let idx = lines.firstIndex(where: { abs($0.time - romaLine.time) < 0.5 }) {
                                lines[idx].roma = romaLine.text
                            }
                        }
                    }

                    return lines
                }
            }
        } catch {
            print("[LyricsSearch] QQ歌词(旧版)失败: \(error)")
        }
        return nil
    }

    // MARK: - 获取民谣棠歌词库歌词（通过 LyricsMaker HTTP API + 本地缓存）

    /// 将 JSON data 解析为 LyricLine 数组
    private func parseLyricsData(_ data: Data) -> [LyricLine]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lyrics = json["lyrics"] as? [[String: Any]] else { return nil }
        let lines: [LyricLine] = lyrics.compactMap { item -> LyricLine? in
            guard let text = item["text"] as? String else { return nil }
            let time = item["time"] as? Double ?? 0
            let translation = item["translation"] as? String
            return LyricLine(
                id: UUID(),
                time: time,
                text: text,
                translation: translation
            )
        }
        return lines.isEmpty ? nil : lines
    }

    private func fetchLibraryLyrics(id: String) async -> [LyricLine]? {
        // 策略：缓存优先，秒加载；后台静默刷新缓存
        // 1. 优先从缓存加载（零延迟）
        if let cached = loadCachedLyrics(fileName: id),
           let cachedLines = parseLyricsData(cached) {
            print("[LyricsSearch] 命中歌词缓存: \(id), \(cachedLines.count) 行")
            // 后台静默刷新缓存（不阻塞返回）
            Task.detached { [weak self] in
                await self?.refreshLyricsCache(id: id)
            }
            return cachedLines
        }

        // 2. 无缓存时从网络加载
        print("[LyricsSearch] 无歌词缓存，从网络加载: \(id)")
        return await fetchLibraryLyricsFromNetwork(id: id)
    }

    /// 从网络获取歌词（同时缓存）
    private func fetchLibraryLyricsFromNetwork(id: String) async -> [LyricLine]? {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let url = libraryURL(path: "/api/library/view/\(encodedId)") else {
            print("[LyricsSearch] 歌词库歌词URL构建失败")
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        do {
            let (data, response) = try await libraryData(for: request)
            let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            print("[LyricsSearch] 歌词库歌词 HTTP \(httpCode), 数据大小: \(data.count)")

            if let lines = parseLyricsData(data) {
                cacheLyrics(data, fileName: id)
                print("[LyricsSearch] 歌词库歌词获取并缓存: \(lines.count) 行")
                return lines
            }
        } catch {
            print("[LyricsSearch] 歌词库歌词请求失败: \(error)")
        }
        return nil
    }

    /// 后台静默刷新歌词缓存
    private func refreshLyricsCache(id: String) async {
        let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let url = libraryURL(path: "/api/library/view/\(encodedId)") else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8

        do {
            let (data, _) = try await libraryData(for: request)
            if parseLyricsData(data) != nil {
                cacheLyrics(data, fileName: id)
                print("[LyricsSearch] 后台刷新歌词缓存: \(id)")
            }
        } catch {
            // 静默失败，不影响用户
        }
    }
}
