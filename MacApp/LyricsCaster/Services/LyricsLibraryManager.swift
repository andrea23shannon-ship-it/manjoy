// LyricsLibraryManager.swift
// Mac端 - 歌词库管理
// 管理本地歌词文件（JSON格式），支持导入、搜索、加载、删除
// 支持从云端服务器同步歌词库
// 与 LyricsMaker 共享 ~/Library/Application Support/LyricsCaster/LyricsLibrary/

import Foundation
import SwiftUI

// MARK: - 歌词库条目
struct LyricsLibraryItem: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var artist: String
    var album: String?
    var duration: Double?
    var lyricsCount: Int          // 歌词行数
    var createdAt: String         // ISO 日期
    var generator: String?        // 生成工具
    var fileName: String          // 文件名（不含路径）

    var durationString: String {
        guard let d = duration, d > 0 else { return "--:--" }
        let m = Int(d) / 60
        let s = Int(d) % 60
        return String(format: "%d:%02d", m, s)
    }
}

class LyricsLibraryManager: ObservableObject {
    static let shared = LyricsLibraryManager()
    private static let defaultCloudServerURL = "https://lyrics.taihaowang.cn"
    private static let allowedCloudHosts = Set(["lyrics.taihaowang.cn", "lyrics-review.taihaowang.cn"])

    @Published var items: [LyricsLibraryItem] = []
    @Published var isLoading = false
    @Published var cloudSyncStatus: String = ""

    /// 云端服务器地址
    var cloudServerURL: String {
        get {
            let stored = UserDefaults.standard.string(forKey: "LyricsMakerServerURL")
            let normalized = Self.normalizedCloudServerURL(stored)
            if stored != normalized {
                UserDefaults.standard.set(normalized, forKey: "LyricsMakerServerURL")
            }
            return normalized
        }
        set { UserDefaults.standard.set(Self.normalizedCloudServerURL(newValue), forKey: "LyricsMakerServerURL") }
    }

    private lazy var cloudSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    /// 歌词库目录
    var libraryDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("LyricsCaster/LyricsLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        reloadLibrary()
    }

    // MARK: - 云端请求

    private static func normalizedCloudServerURL(_ value: String?) -> String {
        let candidate = (value ?? defaultCloudServerURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch candidate {
        case "http://120.25.174.142:9090", "https://120.25.174.142:9090":
            return "https://lyrics.taihaowang.cn"
        case "http://120.25.174.142:9091", "https://120.25.174.142:9091":
            return "https://lyrics-review.taihaowang.cn"
        default:
            guard let url = URL(string: candidate),
                  url.scheme == "https",
                  let host = url.host?.lowercased(),
                  allowedCloudHosts.contains(host),
                  url.user == nil,
                  url.password == nil else {
                return defaultCloudServerURL
            }
            return candidate
        }
    }

    private static func safeCloudFileName(_ value: String) -> String? {
        guard !value.isEmpty,
              value.count <= 240,
              value.hasSuffix(".json"),
              !value.contains("/"),
              !value.contains("\\"),
              !value.contains("\0"),
              URL(fileURLWithPath: value).lastPathComponent == value else { return nil }
        return value
    }

    private func secureGet(urlString: String) throws -> Data {
        guard let url = URL(string: urlString),
              url.scheme == "https",
              let host = url.host?.lowercased(),
              Self.allowedCloudHosts.contains(host) else {
            throw NSError(
                domain: "LyricsLibraryNetwork",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "云端地址不安全"]
            )
        }

        let semaphore = DispatchSemaphore(value: 0)
        var responseResult: Result<Data, Error>?
        let task = cloudSession.dataTask(with: url) { data, response, error in
            defer { semaphore.signal() }
            if let error = error {
                responseResult = .failure(error)
                return
            }
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let data = data,
                  data.count <= 8 * 1024 * 1024 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                responseResult = .failure(NSError(
                    domain: "LyricsLibraryNetwork",
                    code: status,
                    userInfo: [NSLocalizedDescriptionKey: "服务器返回 HTTP \(status)"]
                ))
                return
            }
            responseResult = .success(data)
        }
        task.resume()
        guard semaphore.wait(timeout: .now() + 21) == .success else {
            task.cancel()
            throw NSError(
                domain: "LyricsLibraryNetwork",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "网络请求超时"]
            )
        }
        return try responseResult?.get() ?? { throw URLError(.unknown) }()
    }

    // MARK: - 扫描歌词库（本地 + 云端合并）

    func reloadLibrary() {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let dir = self.libraryDirectory
            var loaded: [LyricsLibraryItem] = []

            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey]) {
                for file in files where file.pathExtension == "json" {
                    if let item = self.parseLibraryFile(at: file) {
                        loaded.append(item)
                    }
                }
            }

            // 按创建时间排序（最新在前）
            loaded.sort { $0.createdAt > $1.createdAt }

            DispatchQueue.main.async {
                self.items = loaded
                self.isLoading = false
            }
        }
    }

    // MARK: - 从云端同步歌词库到本地

    func syncFromCloud() {
        DispatchQueue.main.async {
            self.cloudSyncStatus = "正在从云端同步..."
            self.isLoading = true
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            do {
                let apiURL = "\(self.cloudServerURL)/api/library"
                print("[CloudSync] 正在请求: \(apiURL)")
                let data = try self.secureGet(urlString: apiURL)

                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let items = json["items"] as? [[String: Any]] else {
                    DispatchQueue.main.async {
                        self.cloudSyncStatus = "服务器响应异常"
                        self.isLoading = false
                    }
                    return
                }

                print("[CloudSync] 云端共 \(items.count) 首歌词")
                var downloadedCount = 0
                let localFiles = Set((try? FileManager.default.contentsOfDirectory(atPath: self.libraryDirectory.path)) ?? [])

                for item in items {
                    guard let rawFileName = item["fileName"] as? String,
                          let fileName = Self.safeCloudFileName(rawFileName) else { continue }
                    // 跳过本地已有的文件
                    if localFiles.contains(fileName) {
                        print("[CloudSync] 跳过已有: \(fileName)")
                        continue
                    }

                    // 从云端下载歌词
                    let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
                    let viewURL = "\(self.cloudServerURL)/api/library/view/\(encoded)"

                    do {
                        let lyricsData = try self.secureGet(urlString: viewURL)
                        guard lyricsData.count <= 2 * 1024 * 1024,
                              (try? JSONSerialization.jsonObject(with: lyricsData)) is [String: Any] else {
                            throw NSError(
                                domain: "LyricsLibraryNetwork",
                                code: 3,
                                userInfo: [NSLocalizedDescriptionKey: "歌词文件格式不正确"]
                            )
                        }
                        let destPath = self.libraryDirectory.appendingPathComponent(fileName)
                        try lyricsData.write(to: destPath, options: .atomic)
                        downloadedCount += 1
                        print("[CloudSync] 已下载: \(fileName)")
                    } catch {
                        print("[CloudSync] 下载 \(fileName) 失败: \(error)")
                    }
                }

                DispatchQueue.main.async {
                    self.cloudSyncStatus = downloadedCount > 0
                        ? "同步完成，新增 \(downloadedCount) 首歌词"
                        : "云端无新歌词，本地已是最新"
                    self.reloadLibrary()
                }
            } catch {
                print("[CloudSync] 同步失败: \(error)")
                DispatchQueue.main.async {
                    self.cloudSyncStatus = "同步失败: \(error.localizedDescription)"
                    self.isLoading = false
                }
            }
        }
    }

    // MARK: - 解析单个歌词文件

    private func parseLibraryFile(at url: URL) -> LyricsLibraryItem? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let song = json["song"] as? [String: Any] ?? [:]
        let lyrics = json["lyrics"] as? [[String: Any]] ?? []
        let meta = json["meta"] as? [String: Any] ?? [:]

        let title = song["title"] as? String ?? url.deletingPathExtension().lastPathComponent
        let artist = song["artist"] as? String ?? "未知"
        let album = song["album"] as? String
        let duration = song["duration"] as? Double

        return LyricsLibraryItem(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            lyricsCount: lyrics.count,
            createdAt: meta["created"] as? String ?? "",
            generator: meta["generator"] as? String,
            fileName: url.lastPathComponent
        )
    }

    // MARK: - 加载歌词到投影

    func loadLyrics(item: LyricsLibraryItem) -> (SongInfo, [LyricLine])? {
        let filePath = libraryDirectory.appendingPathComponent(item.fileName)
        guard let data = try? Data(contentsOf: filePath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let songDict = json["song"] as? [String: Any] ?? [:]
        let lyricsArray = json["lyrics"] as? [[String: Any]] ?? []

        let song = SongInfo(
            title: songDict["title"] as? String ?? item.title,
            artist: songDict["artist"] as? String ?? item.artist,
            album: songDict["album"] as? String,
            duration: songDict["duration"] as? Double
        )

        var lines: [LyricLine] = []
        for dict in lyricsArray {
            let time = dict["time"] as? Double ?? 0
            let text = dict["text"] as? String ?? ""
            let translation = dict["translation"] as? String
            if !text.isEmpty {
                lines.append(LyricLine(time: time, text: text, translation: translation))
            }
        }

        return (song, lines)
    }

    // MARK: - 删除

    func deleteItem(_ item: LyricsLibraryItem) {
        let filePath = libraryDirectory.appendingPathComponent(item.fileName)
        try? FileManager.default.removeItem(at: filePath)

        // 同时删除对应的 .lrc 文件（如果有）
        let lrcName = item.fileName.replacingOccurrences(of: ".json", with: ".lrc")
        let lrcPath = libraryDirectory.appendingPathComponent(lrcName)
        try? FileManager.default.removeItem(at: lrcPath)

        items.removeAll { $0.id == item.id }
    }

    // MARK: - 导入 .json 或 .lrc 文件

    func importFiles() {
        let panel = NSOpenPanel()
        panel.title = "导入歌词文件"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        // macOS 11 兼容：使用 allowedFileTypes
        panel.allowedFileTypes = ["json", "lrc"]

        if panel.runModal() == .OK {
            for url in panel.urls {
                let destURL = libraryDirectory.appendingPathComponent(url.lastPathComponent)
                if !FileManager.default.fileExists(atPath: destURL.path) {
                    try? FileManager.default.copyItem(at: url, to: destURL)
                }
            }
            reloadLibrary()
        }
    }

    // MARK: - 搜索

    func searchItems(query: String) -> [LyricsLibraryItem] {
        if query.isEmpty { return items }
        let q = query.lowercased()
        return items.filter {
            $0.title.lowercased().contains(q) ||
            $0.artist.lowercased().contains(q)
        }
    }

    // MARK: - 在 Finder 中打开歌词库

    func openInFinder() {
        NSWorkspace.shared.open(libraryDirectory)
    }
}
