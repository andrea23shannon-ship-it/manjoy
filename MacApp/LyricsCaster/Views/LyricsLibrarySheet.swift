// LyricsLibrarySheet.swift
// Mac端 - 歌词库管理界面
// 浏览、搜索、加载、删除、导入歌词文件

import SwiftUI

struct LyricsLibrarySheet: View {
    @Environment(\.presentationMode) private var presentationMode
    @EnvironmentObject var appState: AppState
    @ObservedObject private var library = LyricsLibraryManager.shared
    @State private var searchText = ""
    @State private var selectedItemId: UUID? = nil
    @State private var showDeleteConfirm = false
    @State private var itemToDelete: LyricsLibraryItem? = nil

    private var filteredItems: [LyricsLibraryItem] {
        library.searchItems(query: searchText)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部标题栏
            HStack {
                Button(action: { presentationMode.wrappedValue.dismiss() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("返回")
                    }
                }
                .buttonStyle(.borderless)

                Spacer()

                Text("歌词库管理")
                    .font(.headline)

                Spacer()

                HStack(spacing: 8) {
                    Button(action: { library.importFiles() }) {
                        Label("导入", systemImage: "square.and.arrow.down")
                            .font(.caption)
                    }
                    .compatibleBorderedStyle()

                    Button(action: { library.reloadLibrary() }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("刷新歌词库")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.05))

            Divider()

            // 搜索栏
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("搜索歌曲名或歌手...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            // 统计栏
            HStack {
                Text("共 \(library.items.count) 首歌词")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()

                Button(action: { library.openInFinder() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "folder")
                        Text("在 Finder 中打开")
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            Divider()

            // 歌词列表
            if library.isLoading {
                Spacer()
                ProgressView("加载中...")
                Spacer()
            } else if filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.4))
                    if searchText.isEmpty {
                        Text("歌词库为空")
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Text("使用歌词制作器生成歌词，或点击「导入」添加文件")
                            .font(.caption)
                            .foregroundColor(.secondary.opacity(0.6))
                            .multilineTextAlignment(.center)
                    } else {
                        Text("未找到匹配的歌词")
                            .font(.callout)
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(filteredItems) { item in
                            lyricsRow(item: item)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 520, idealWidth: 580, minHeight: 500, idealHeight: 700)
        .alert(isPresented: $showDeleteConfirm) {
            Alert(
                title: Text("删除歌词"),
                message: Text("确定要删除「\(itemToDelete?.title ?? "")」的歌词吗？此操作不可撤销。"),
                primaryButton: .destructive(Text("删除")) {
                    if let item = itemToDelete {
                        library.deleteItem(item)
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    // MARK: - 歌词行
    @ViewBuilder
    private func lyricsRow(item: LyricsLibraryItem) -> some View {
        HStack(spacing: 12) {
            // 音乐图标
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: "music.note")
                    .foregroundColor(.accentColor)
                    .font(.callout)
            }

            // 歌曲信息
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(item.artist)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("\(item.lyricsCount)行")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundColor(.secondary.opacity(0.5))
                    Text(item.durationString)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // 操作按钮
            HStack(spacing: 6) {
                // 加载到投影
                Button(action: { loadToProjection(item) }) {
                    Text("投影")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
                .help("加载歌词到投影")

                // 删除
                Button(action: {
                    itemToDelete = item
                    showDeleteConfirm = true
                }) {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundColor(.red.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("删除歌词")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(selectedItemId == item.id ? Color.accentColor.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedItemId = item.id
        }
    }

    // MARK: - 加载歌词到投影
    private func loadToProjection(_ item: LyricsLibraryItem) {
        guard let (song, lyrics) = library.loadLyrics(item: item) else { return }
        appState.currentSong = song
        appState.lyrics = lyrics
        appState.currentLineIndex = -1
        appState.currentTime = 0
        appState.isPlaying = false
        appState.addLog("从歌词库加载: \(song.title) - \(song.artist), 共\(lyrics.count)行")
    }
}
