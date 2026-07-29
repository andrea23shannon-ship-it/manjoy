// APIConfigManager.swift
// iOS端 - API配置远程管理
// 从GitHub拉取最新API配置，本地缓存，支持Mac推送更新

import Foundation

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
    private static let allowedMethods = Set(["GET", "POST"])

    static func parse(_ data: Data) -> [String: Any]? {
        guard data.count <= 128 * 1024,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              isValid(json) else { return nil }
        return json
    }

    static func isValid(_ json: [String: Any]) -> Bool {
        guard let version = json["version"] as? Int, (1...1_000_000).contains(version),
              let apis = json["apis"] as? [String: Any], !apis.isEmpty else { return false }

        for (source, rawSourceConfig) in apis {
            guard let allowedEndpoints = allowedURLs[source],
                  let sourceConfig = rawSourceConfig as? [String: Any],
                  !sourceConfig.isEmpty else { return false }
            for (endpoint, rawEndpointConfig) in sourceConfig {
                guard let expectedURL = allowedEndpoints[endpoint],
                      let endpointConfig = rawEndpointConfig as? [String: Any],
                      endpointConfig["url"] as? String == expectedURL else { return false }

                if let method = endpointConfig["method"] as? String,
                   !allowedMethods.contains(method.uppercased()) { return false }
                if let headers = endpointConfig["headers"] as? [String: Any] {
                    for (name, value) in headers {
                        guard allowedHeaderNames.contains(name.lowercased()),
                              let stringValue = value as? String,
                              stringValue.count <= 512 else { return false }
                    }
                }
                if let params = endpointConfig["params"] as? [String: Any] {
                    guard params.count <= 20 else { return false }
                    for (name, value) in params {
                        guard name.count <= 64,
                              let stringValue = value as? String,
                              stringValue.count <= 256 else { return false }
                    }
                }
            }
        }

        if let userAgent = json["userAgent"] as? String, userAgent.count > 512 { return false }
        return true
    }
}

class APIConfigManager: ObservableObject {
    static let shared = APIConfigManager()

    // 配置文件远程URL（多个备选，国内优先用 jsDelivr CDN）
    private let remoteURLs = [
        "https://cdn.jsdelivr.net/gh/andrea23shannon-ship-it/manjoy@main/api_config.json",
        "https://raw.githubusercontent.com/andrea23shannon-ship-it/manjoy/main/api_config.json",
        "https://fastly.jsdelivr.net/gh/andrea23shannon-ship-it/manjoy@main/api_config.json"
    ]
    private let cacheKey = "api_config_cache"
    private let versionKey = "api_config_version"

    @Published var configVersion: Int = 0
    @Published var lastUpdated: String = ""
    @Published var isLoading = false

    // 当前生效的配置
    private(set) var config: [String: Any] = [:]

    // 配置变更回调（通知搜索服务刷新）
    var onConfigUpdated: (() -> Void)?

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c)
    }()

    init() {
        loadCachedConfig()
    }

    // MARK: - 从缓存加载
    private func loadCachedConfig() {
        if let cached = UserDefaults.standard.string(forKey: cacheKey),
           let data = cached.data(using: .utf8),
           let json = APIConfigValidator.parse(data) {
            self.config = json
            self.configVersion = json["version"] as? Int ?? 0
            self.lastUpdated = json["lastUpdated"] as? String ?? ""
            print("[APIConfig] 从缓存加载配置 v\(configVersion)")
        }
    }

    // MARK: - 从远程拉取最新配置（多URL回退）
    func fetchRemoteConfig() async {
        await MainActor.run { isLoading = true }
        defer { Task { @MainActor in isLoading = false } }

        for urlStr in remoteURLs {
            guard let url = URL(string: urlStr) else { continue }
            print("[APIConfig] 尝试拉取: \(urlStr)")

            do {
                let (data, response) = try await session.data(from: url)
                let httpCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                print("[APIConfig] HTTP \(httpCode), \(data.count) bytes")

                guard httpCode == 200 else {
                    print("[APIConfig] HTTP \(httpCode)，尝试下一个URL...")
                    continue
                }

                if let json = APIConfigValidator.parse(data) {
                    let remoteVersion = json["version"] as? Int ?? 0
                    if remoteVersion >= self.configVersion {
                        applyConfig(json: json, source: "远程")
                        if let jsonStr = String(data: data, encoding: .utf8) {
                            UserDefaults.standard.set(jsonStr, forKey: cacheKey)
                        }
                    } else {
                        print("[APIConfig] 远程版本(\(remoteVersion))不高于本地(\(configVersion))，跳过")
                    }
                    return  // 成功
                }
            } catch {
                print("[APIConfig] \(urlStr) 失败: \(error.localizedDescription)，尝试下一个...")
                continue
            }
        }
        print("[APIConfig] 所有远程URL均失败，使用本地缓存")
    }

    // MARK: - 接收 Mac 推送的配置
    func applyPushedConfig(payload: APIConfigPayload) {
        guard let data = payload.configJSON.data(using: .utf8),
              let json = APIConfigValidator.parse(data),
              json["version"] as? Int == payload.version else {
            print("[APIConfig] Mac推送的配置JSON解析失败")
            return
        }

        applyConfig(json: json, source: "Mac推送")
        // 缓存到本地
        UserDefaults.standard.set(payload.configJSON, forKey: cacheKey)
    }

    // MARK: - 应用配置
    private func applyConfig(json: [String: Any], source: String) {
        guard APIConfigValidator.isValid(json) else {
            print("[APIConfig] 拒绝不符合白名单的\(source)配置")
            return
        }
        self.config = json
        let version = json["version"] as? Int ?? 0
        let updated = json["lastUpdated"] as? String ?? ""

        DispatchQueue.main.async {
            self.configVersion = version
            self.lastUpdated = updated
        }
        print("[APIConfig] 已应用\(source)配置 v\(version) (\(updated))")

        // 通知依赖方配置已更新
        onConfigUpdated?()
    }

    /// 获取配置中的额外查询参数
    func getAPIParams(source: String, endpoint: String) -> [String: String]? {
        guard let config = getAPIConfig(source: source, endpoint: endpoint),
              let params = config["params"] as? [String: String] else {
            return nil
        }
        return params
    }

    // MARK: - 获取特定API的配置
    func getAPIConfig(source: String, endpoint: String) -> [String: Any]? {
        guard let apis = config["apis"] as? [String: Any],
              let sourceConfig = apis[source] as? [String: Any],
              let endpointConfig = sourceConfig[endpoint] as? [String: Any] else {
            return nil
        }
        return endpointConfig
    }

    /// 获取通用 User-Agent
    func getUserAgent() -> String {
        return (config["userAgent"] as? String)
            ?? "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
    }

    /// 获取完整配置的JSON字符串（用于显示或传输）
    func getConfigJSON() -> String? {
        guard !config.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: config, options: .prettyPrinted) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
