// RootView.swift
// 民谣开放麦 - 根容器（标签页：排麦队列 / 按桌号 / 设置）

import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: OpenMicStore

    var body: some View {
        TabView {
            QueueListView()
                .tabItem {
                    Label("排麦队列", systemImage: "music.mic")
                }

            TableGroupView()
                .tabItem {
                    Label("按桌号", systemImage: "tablecells")
                }

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
        }
        .tint(.orange)
    }
}

// MARK: - 设置页

struct SettingsView: View {
    @EnvironmentObject var settings: OpenMicSettings
    @EnvironmentObject var store: OpenMicStore
    @EnvironmentObject var projector: OpenMicProjector
    @State private var pairCode = ""
    @State private var lyricsServerURL = UserDefaults.standard.string(forKey: "LyricsMakerServerURL")
        ?? "https://lyrics-review.taihaowang.cn"
    @State private var lyricsLibraryToken = LibraryCredentialStore.readToken()
    @State private var lyricsServerStatus = ""

    var body: some View {
        NavigationStack {
            Form {
                pairSection
                lyricsServerSection
                recordsSection
                boardSection
                drawSettingsSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { pairCode = projector.peer.pairCode }
        }
    }

    // MARK: 歌词服务

    private var lyricsServerSection: some View {
        Section {
            TextField("https://lyrics.taihaowang.cn", text: $lyricsServerURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            SecureField("歌词库访问 Token（可选）", text: $lyricsLibraryToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存歌词服务设置") { saveLyricsServerSettings() }
            if !lyricsServerStatus.isEmpty {
                Text(lyricsServerStatus)
                    .font(.caption)
                    .foregroundColor(lyricsServerStatus == "已保存" ? .green : .red)
            }
        } header: {
            Text("歌词服务")
        }
    }

    private func saveLyricsServerSettings() {
        let normalized = normalizeLyricsServerURL(lyricsServerURL)
        guard let url = URL(string: normalized), url.host != nil else {
            lyricsServerStatus = "URL 格式错误"
            return
        }
        lyricsServerURL = normalized
        UserDefaults.standard.set(normalized, forKey: "LyricsMakerServerURL")
        LibraryCredentialStore.saveToken(lyricsLibraryToken)
        lyricsServerStatus = "已保存"
    }

    private func normalizeLyricsServerURL(_ rawURL: String) -> String {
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

    // MARK: 店铺配对（连接投影）

    private var pairSection: some View {
        Section {
            HStack(spacing: 12) {
                iconChip("key.fill", .green)
                TextField("店铺配对码", text: $pairCode)
                    .keyboardType(.numberPad)
                Button("保存") {
                    projector.peer.setPairCode(pairCode)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(pairCode.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("店铺配对（连接投影）")
        } footer: {
            Text("第一次连接时，对着投影 Mac「设置」里显示的配对码输入一次并保存。本机会记住，之后自动重连无需再输。没有配对码的设备无法连接本店投影。")
        }
    }

    // MARK: 记录

    private var recordsSection: some View {
        Section {
            NavigationLink {
                HistoryView()
                    .environmentObject(store)
            } label: {
                HStack(spacing: 12) {
                    iconChip("calendar", .blue)
                    Text("历史记录")
                    Spacer()
                    if store.historyDayCount > 0 {
                        Text("\(store.historyDayCount) 天")
                            .foregroundColor(.secondary)
                            .font(.subheadline)
                    }
                }
            }
        } footer: {
            Text("按天回看每晚录入的歌曲（重置全场后仍保留）。")
        }
    }

    // MARK: 投影看板

    private var boardSection: some View {
        Section {
            HStack(spacing: 12) {
                iconChip("text.quote", .indigo)
                TextField("副标题（如：随机抽歌上场，每桌一人）", text: $settings.boardSubtitle)
            }
        } header: {
            Text("投影看板")
        } footer: {
            Text("显示在看板标题「今晚开放麦」旁边，正在投影时即时生效。")
        }
    }

    // MARK: 抽奖设置

    private var drawSettingsSection: some View {
        Section {
            NavigationLink {
                DrawSettingsView()
            } label: {
                HStack(spacing: 12) {
                    iconChip("wand.and.stars", .orange)
                    Text("抽奖设置")
                    Spacer()
                    if settings.isUnlimited {
                        Text("不限次数")
                            .foregroundColor(.secondary)
                    } else {
                        Text("\(settings.drawCount) / \(settings.maxDraws) 次")
                            .foregroundColor(settings.canDraw ? .secondary : .red)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: 小图标（iOS 设置风格的彩色圆角图标）

    private func iconChip(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(color))
    }
}

// MARK: - 抽奖设置

struct DrawSettingsView: View {
    @EnvironmentObject var settings: OpenMicSettings
    @EnvironmentObject var store: OpenMicStore
    @State private var showResetDrawConfirm = false
    @State private var showRotationSongPicker = false

    var body: some View {
        Form {
            rotationSection
            drawAnimationSection
            drawLimitSection
        }
        .navigationTitle("抽奖设置")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            resetDrawConfirmationTitle,
            isPresented: $showResetDrawConfirm,
            titleVisibility: .visible
        ) {
            Button("重置抽奖次数", role: .destructive) {
                settings.resetDrawCount()
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showRotationSongPicker) {
            NavigationStack {
                RotationSongPickerView()
            }
            .environmentObject(settings)
            .environmentObject(store)
        }
    }

    private var resetDrawConfirmationTitle: String {
        if settings.isRotationReady && settings.rotationNextIndex > 0 {
            return "将「已抽次数」清零，并从轮唱第 1 首重新开始？"
        }
        return "将「已抽次数」清零，重新开始计数？"
    }

    // MARK: 轮唱功能

    private var rotationSection: some View {
        Section {
            Button {
                showRotationSongPicker = true
            } label: {
                HStack(spacing: 12) {
                    iconChip("arrow.triangle.2.circlepath", .blue)
                    Text("轮唱功能")
                        .foregroundColor(.primary)
                    Spacer()
                    Text(rotationStatusText)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary.opacity(0.7))
                }
            }
            .buttonStyle(.plain)
        } footer: {
            Text("选满三首后，接下来的三次抽奖会按第 1、2、3 首依次定格，完成后自动恢复随机抽歌。")
        }
    }

    private var rotationStatusText: String {
        guard settings.isRotationReady else {
            return "\(settings.rotationSongIds.count) / 3"
        }
        if settings.rotationRemainingCount == 0 {
            return "已完成"
        }
        if settings.rotationNextIndex == 0 {
            return "已设置"
        }
        return "剩 \(settings.rotationRemainingCount) 首"
    }

    // MARK: 随机抽歌

    private var drawAnimationSection: some View {
        Section {
            HStack(spacing: 12) {
                iconChip("timer", .purple)
                Stepper(value: $settings.drawCountdown, in: 3...30) {
                    HStack {
                        Text("抽歌倒计时")
                        Spacer()
                        Text("\(settings.drawCountdown) 秒")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            HStack(spacing: 12) {
                iconChip("hare.fill", .orange)
                Text("动画速度")
                Spacer()
                Picker("", selection: $settings.spinSpeed) {
                    ForEach(OpenMicSettings.SpinSpeed.allCases) { speed in
                        Text(speed.label).tag(speed)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 160)
            }

            HStack(spacing: 12) {
                iconChip("paintpalette.fill", .pink)
                Text("圆圈颜色")
                Spacer()
                HStack(spacing: 8) {
                    ForEach(OpenMicSettings.SpinColor.allCases) { color in
                        ZStack {
                            Circle()
                                .fill(color.color)
                                .frame(width: 24, height: 24)
                            if settings.spinColor == color {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .overlay(
                            Circle().stroke(
                                Color.primary.opacity(settings.spinColor == color ? 0.6 : 0),
                                lineWidth: 2
                            )
                        )
                        .contentShape(Circle())
                        .onTapGesture { settings.spinColor = color }
                    }
                }
            }

            HStack(alignment: .top, spacing: 12) {
                iconChip("circle.lefthalf.filled", .teal)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("圆圈透明度")
                        Spacer()
                        Text("\(Int(settings.spinOpacity * 100))%")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.spinOpacity, in: 0.2...1.0, step: 0.05)
                        .tint(settings.spinColor.color)
                }
            }
        } header: {
            Text("随机抽歌")
        } footer: {
            Text("倒计时归零自动定格选中；颜色与透明度会实时同步到投影端的呼吸圆圈。")
        }
    }

    // MARK: 抽奖次数

    private var drawLimitSection: some View {
        Section {
            HStack(spacing: 12) {
                iconChip("number", .red)
                Toggle(
                    "限制抽奖次数",
                    isOn: Binding(
                        get: { !settings.isUnlimited },
                        set: {
                            settings.maxDraws = $0
                                ? max(1, settings.maxDraws == 0 ? 10 : settings.maxDraws)
                                : 0
                        }
                    )
                )
            }

            if !settings.isUnlimited {
                Stepper(value: $settings.maxDraws, in: 1...200) {
                    HStack {
                        Text("每晚上限")
                        Spacer()
                        Text("\(settings.maxDraws) 次")
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            HStack {
                Text("本场已抽")
                Spacer()
                if let remaining = settings.remaining {
                    Text("\(settings.drawCount) / \(settings.maxDraws) 次 · 剩 \(remaining)")
                        .foregroundColor(remaining == 0 ? .red : .secondary)
                        .monospacedDigit()
                } else {
                    Text("\(settings.drawCount) 次")
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
            }

            Button("重置抽奖次数") {
                showResetDrawConfirm = true
            }
            .disabled(settings.drawCount == 0)
        } header: {
            Text("抽奖次数")
        } footer: {
            Text(
                settings.isUnlimited
                    ? "当前不限次数。例如今晚 20 首歌只抽 10 次，可开启开关并设为 10。"
                    : "今晚最多抽 \(settings.maxDraws) 次，抽满后「随机抽歌」按钮停用。"
            )
        }
    }

    private func iconChip(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(color))
    }
}

// MARK: - 轮唱歌曲选择

struct RotationSongPickerView: View {
    @EnvironmentObject var settings: OpenMicSettings
    @EnvironmentObject var store: OpenMicStore
    @Environment(\.dismiss) private var dismiss

    private var pendingEntries: [PerformanceEntry] {
        store.entries.filter { !$0.isSung }
    }

    var body: some View {
        List {
            rotationOrderSection
            songListSection

            if !settings.rotationSongIds.isEmpty {
                Section {
                    if settings.isRotationReady && settings.rotationNextIndex > 0 {
                        Button {
                            settings.restartRotation()
                        } label: {
                            Label("从第 1 首重新开始", systemImage: "arrow.counterclockwise")
                        }
                    }

                    Button(role: .destructive) {
                        settings.clearRotationSongs()
                    } label: {
                        Label("清空选择", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("选择轮唱歌曲")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
        .onAppear {
            settings.pruneRotationSongs(validIds: Set(store.entries.map(\.id)))
        }
    }

    private var rotationOrderSection: some View {
        Section {
            ForEach(0..<3, id: \.self) { index in
                rotationSlot(index: index)
            }
        } header: {
            Text("轮唱顺序")
        } footer: {
            Text(settings.isRotationReady
                 ? "已生效。修改任意选择后，将从第 1 首重新开始。"
                 : "请从抽歌列表按顺序选择三首歌曲，选满后生效。")
        }
    }

    private var songListSection: some View {
        Section {
            if pendingEntries.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .foregroundColor(.secondary)
                    Text("当前没有待抽歌曲")
                        .foregroundColor(.secondary)
                }
            } else {
                ForEach(pendingEntries) { entry in
                    rotationSelectionRow(entry)
                }
            }
        } header: {
            Text("抽歌列表")
        } footer: {
            Text("数字代表抽奖定格顺序；最多选择三首。")
        }
    }

    private func rotationSlot(index: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(index + 1)")
                .font(.subheadline.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(slotColor(index: index)))

            if index < settings.rotationSongIds.count {
                let id = settings.rotationSongIds[index]
                if let entry = store.entries.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.songName)
                            .foregroundColor(.primary)
                        if !entry.tableNumber.isEmpty {
                            Text("\(entry.tableNumber) 桌")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    rotationSlotStatus(index: index, entry: entry)
                } else {
                    Text("歌曲已删除")
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                Text("请选择歌曲")
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func rotationSlotStatus(index: Int, entry: PerformanceEntry) -> some View {
        if index < settings.rotationNextIndex {
            Text("已出")
                .font(.caption.weight(.semibold))
                .foregroundColor(.green)
        } else if entry.isSung {
            Text("已唱，将跳过")
                .font(.caption.weight(.semibold))
                .foregroundColor(.orange)
        } else if settings.isRotationReady && index == settings.rotationNextIndex {
            Text("下一首")
                .font(.caption.weight(.semibold))
                .foregroundColor(.blue)
        }
    }

    private func slotColor(index: Int) -> Color {
        if index < settings.rotationNextIndex {
            return .green
        }
        if settings.isRotationReady && index == settings.rotationNextIndex {
            return .blue
        }
        return .orange
    }

    private func rotationSelectionRow(_ entry: PerformanceEntry) -> some View {
        let order = settings.rotationOrder(of: entry.id)
        let selectionIsFull = settings.rotationSongIds.count >= 3

        return Button {
            settings.toggleRotationSong(entry.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.songName)
                        .foregroundColor(.primary)
                    Text(entry.tableNumber.isEmpty ? "未填写桌号" : "\(entry.tableNumber) 桌")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if let order {
                    Text("\(order)")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.orange))
                } else {
                    Image(systemName: "circle")
                        .font(.title3)
                        .foregroundColor(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(order == nil && selectionIsFull)
        .opacity(order == nil && selectionIsFull ? 0.45 : 1)
    }
}

// MARK: - 历史记录（日历按天回看歌曲列表）

struct HistoryView: View {
    @EnvironmentObject var store: OpenMicStore
    @State private var selectedDate = Date()

    private var dayEntries: [PerformanceEntry] {
        store.historyEntries(on: selectedDate)
    }

    private var sungCount: Int { dayEntries.filter { $0.isSung }.count }

    var body: some View {
        List {
            Section {
                DatePicker("选择日期", selection: $selectedDate, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "zh_CN"))   // 日历强制中文显示
            }

            Section {
                if dayEntries.isEmpty {
                    HStack {
                        Spacer()
                        Text("这一天没有录入记录")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 8)
                        Spacer()
                    }
                } else {
                    ForEach(Array(dayEntries.enumerated()), id: \.element.id) { i, e in
                        HStack(spacing: 8) {
                            Text("\(i + 1)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 20, alignment: .trailing)
                            Text(Self.timeText(e.createdAt))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                            Text("桌\(e.tableNumber.isEmpty ? "—" : e.tableNumber)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.orange)
                            Text(e.songName)
                                .font(.caption)
                                .foregroundColor(e.isSung ? .secondary : .primary)
                                .lineLimit(1)
                            Spacer()
                            if e.isSung {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.green)
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                }
            } header: {
                if !dayEntries.isEmpty {
                    Text("共 \(dayEntries.count) 首 · 已唱 \(sungCount)")
                }
            }
        }
        .navigationTitle("历史记录")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}

// MARK: - 抽奖圆圈颜色 → SwiftUI Color（App 端弹窗与设置页共用）

extension OpenMicSettings.SpinColor {
    var color: Color {
        switch self {
        case .purple: return .purple
        case .orange: return .orange
        case .blue:   return .blue
        case .green:  return .green
        case .red:    return .red
        case .gold:   return Color(red: 1.0, green: 0.78, blue: 0.1)
        }
    }
}

#Preview {
    RootView()
        .environmentObject(OpenMicStore())
        .environmentObject(OpenMicProjector())
        .environmentObject(OpenMicSettings())
}
