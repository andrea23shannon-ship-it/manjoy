import AppKit
import Foundation
import SwiftUI

struct ScreenMappingEditorSheet: View {
    @Environment(\.presentationMode) private var presentationMode
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var screenManager: ScreenManager

    @State private var selectedScreenID: ScreenManager.ScreenID?
    @State private var selectedSliceID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("屏幕映射设置")
                        .font(.title2.weight(.semibold))
                    Text("为每块外接屏设置歌词源画面和实际输出范围")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("完成") {
                    screenManager.disableAllCalibration()
                    presentationMode.wrappedValue.dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()

            Divider()

            HSplitView {
                screenSidebar
                    .frame(minWidth: 220, idealWidth: 250, maxWidth: 280)

                if let screenID = selectedScreenID,
                   let screen = screenManager.screen(for: screenID) {
                    mappingEditor(for: screen, screenID: screenID)
                } else {
                    emptyState
                }
            }
        }
        .frame(minWidth: 980, idealWidth: 1120, minHeight: 680, idealHeight: 760)
        .onAppear {
            selectInitialScreen()
        }
        .onReceive(screenManager.$externalScreens) { _ in
            keepSelectionValid()
        }
        .onDisappear {
            screenManager.disableAllCalibration()
        }
    }

    private var screenSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("外接屏幕")
                    .font(.headline)
                Spacer()
                Text("\(screenManager.externalScreens.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            .padding(12)

            Divider()

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(screenManager.externalScreens, id: \.self) { screen in
                        let identifier = screenManager.screenID(for: screen)
                        Button {
                            selectScreen(identifier)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "display")
                                    .foregroundColor(
                                        screenManager.isProjecting(on: identifier) ? .green : .secondary
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(screen.localizedName)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    Text(screenManager.screenDescription(screen))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if selectedScreenID == identifier {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 54)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(
                                        selectedScreenID == identifier
                                            ? Color.accentColor.opacity(0.14)
                                            : Color.clear
                                    )
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func mappingEditor(
        for screen: NSScreen,
        screenID: ScreenManager.ScreenID
    ) -> some View {
        let profile = profileBinding(for: screenID)

        return VStack(spacing: 0) {
            mappingToolbar(for: screen, screenID: screenID, profile: profile)

            Divider()

            ScreenMappingCanvas(
                screenID: screenID,
                profile: profile,
                selectedSliceID: $selectedSliceID
            )
            .environmentObject(appState)
            .environmentObject(screenManager)
            .padding(14)
            .frame(minHeight: 300)

            Divider()

            sliceConfiguration(profile: profile)
                .frame(height: 245)
        }
    }

    private func mappingToolbar(
        for screen: NSScreen,
        screenID: ScreenManager.ScreenID,
        profile: Binding<ProjectionMappingProfile>
    ) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(screen.localizedName)
                    .font(.headline)
                Text(screenManager.screenDescription(screen))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Toggle(
                "显示测试图",
                isOn: Binding(
                    get: { screenManager.isCalibrationEnabled(for: screenID) },
                    set: { screenManager.setCalibrationEnabled($0, for: screenID) }
                )
            )
            .toggleStyle(.switch)
            .help("在真实外接屏上显示区域名称、边界和坐标网格")

            Toggle("启用映射", isOn: profile.isMappingEnabled)
                .toggleStyle(.switch)

            Menu {
                Button("全屏") {
                    screenManager.applyFullScreenPreset(to: screenID)
                    selectFirstSlice(for: screenID)
                }
                Button("7屏三组（2+3+2）") {
                    screenManager.applySevenPanelPreset(to: screenID)
                    selectFirstSlice(for: screenID)
                }
            } label: {
                Label("应用预设", systemImage: "rectangle.3.group")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(height: 66)
    }

    private func sliceConfiguration(
        profile: Binding<ProjectionMappingProfile>
    ) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("输出区域")
                        .font(.headline)
                    Spacer()
                    Button {
                        addSlice(to: profile)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("添加输出区域")
                    .disabled(profile.wrappedValue.slices.count >= 16)
                }
                .padding(.horizontal, 12)
                .frame(height: 38)

                Divider()

                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(profile.wrappedValue.slices.enumerated()), id: \.element.id) {
                            index,
                            slice in
                            Button {
                                selectedSliceID = slice.id
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(ProjectionSlicePalette.color(at: index))
                                        .frame(width: 8, height: 8)
                                    Text(slice.name)
                                        .lineLimit(1)
                                    Spacer()
                                    if !slice.isEnabled {
                                        Image(systemName: "eye.slash")
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .font(.callout)
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(
                                            selectedSliceID == slice.id
                                                ? Color.accentColor.opacity(0.14)
                                                : Color.clear
                                        )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
            }
            .frame(width: 225)

            Divider()

            if let slice = selectedSliceBinding(in: profile) {
                sliceInspector(slice: slice, profile: profile)
            } else {
                VStack {
                    Spacer()
                    Text("选择一个输出区域进行编辑")
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func sliceInspector(
        slice: Binding<ProjectionSlice>,
        profile: Binding<ProjectionMappingProfile>
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("区域名称", text: slice.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 230)

                Toggle("启用", isOn: slice.isEnabled)
                    .toggleStyle(.checkbox)

                Picker("缩放", selection: slice.scalingMode) {
                    ForEach(ProjectionSliceScalingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .frame(width: 180)

                Spacer()

                Button {
                    deleteSelectedSlice(from: profile)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundColor(.red)
                .help("删除输出区域")
                .disabled(profile.wrappedValue.slices.count <= 1)
            }

            RectPercentageEditor(
                title: "输出范围",
                subtitle: "该区域在 LED / 投影画布上的位置",
                rect: slice.destinationRect
            )

            RectPercentageEditor(
                title: "内容范围",
                subtitle: "从完整歌词源画面中截取的范围",
                rect: slice.sourceRect
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .font(.system(size: 42))
                .foregroundColor(.secondary)
            Text("未检测到外接屏幕")
                .font(.headline)
            Text("连接投影仪或 LED 屏幕后可设置输出映射")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func profileBinding(
        for screenID: ScreenManager.ScreenID
    ) -> Binding<ProjectionMappingProfile> {
        Binding(
            get: { screenManager.profile(for: screenID) },
            set: { screenManager.setProfile($0, for: screenID) }
        )
    }

    private func selectedSliceBinding(
        in profile: Binding<ProjectionMappingProfile>
    ) -> Binding<ProjectionSlice>? {
        guard
            let selectedSliceID = selectedSliceID,
            profile.wrappedValue.slices.contains(where: { $0.id == selectedSliceID })
        else {
            return nil
        }

        return Binding(
            get: {
                profile.wrappedValue.slices.first { $0.id == selectedSliceID }
                    ?? ProjectionSlice(name: "输出区域")
            },
            set: { updated in
                var value = profile.wrappedValue
                guard let index = value.slices.firstIndex(where: { $0.id == selectedSliceID }) else {
                    return
                }
                value.slices[index] = updated
                profile.wrappedValue = value
            }
        )
    }

    private func addSlice(to profile: Binding<ProjectionMappingProfile>) {
        guard profile.wrappedValue.slices.count < 16 else { return }
        var value = profile.wrappedValue
        let newSlice = ProjectionSlice(
            name: "区域\(value.slices.count + 1)",
            destinationRect: NormalizedProjectionRect(
                x: 0.1,
                y: 0.1,
                width: 0.4,
                height: 0.4
            )
        )
        value.isMappingEnabled = true
        value.slices.append(newSlice)
        profile.wrappedValue = value
        selectedSliceID = newSlice.id
    }

    private func deleteSelectedSlice(from profile: Binding<ProjectionMappingProfile>) {
        guard
            profile.wrappedValue.slices.count > 1,
            let selectedSliceID = selectedSliceID
        else {
            return
        }
        var value = profile.wrappedValue
        value.slices.removeAll { $0.id == selectedSliceID }
        profile.wrappedValue = value
        self.selectedSliceID = value.slices.first?.id
    }

    private func selectInitialScreen() {
        guard let screen = screenManager.externalScreens.first else { return }
        selectScreen(screenManager.screenID(for: screen))
    }

    private func selectScreen(_ screenID: ScreenManager.ScreenID) {
        selectedScreenID = screenID
        selectFirstSlice(for: screenID)
    }

    private func selectFirstSlice(for screenID: ScreenManager.ScreenID) {
        selectedSliceID = screenManager.profile(for: screenID).slices.first?.id
    }

    private func keepSelectionValid() {
        let identifiers = Set(screenManager.externalScreens.map { screenManager.screenID(for: $0) })
        if let selectedScreenID = selectedScreenID, identifiers.contains(selectedScreenID) {
            return
        }
        selectInitialScreen()
    }
}

private struct ScreenMappingCanvas: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var screenManager: ScreenManager

    let screenID: ScreenManager.ScreenID
    @Binding var profile: ProjectionMappingProfile
    @Binding var selectedSliceID: UUID?

    var body: some View {
        GeometryReader { geometry in
            let canvasSize = fittedCanvasSize(in: geometry.size)

            ZStack {
                Color.black

                MappedProjectionOutputView(
                    screenID: screenID,
                    showsMappingGuides: false,
                    honorsCalibrationMode: false,
                    compactBackgroundEffects: true
                )
                .environmentObject(appState)
                .environmentObject(screenManager)

                if profile.isMappingEnabled {
                    ForEach(Array(profile.slices.enumerated()), id: \.element.id) { index, slice in
                        EditableProjectionSliceOverlay(
                            slice: sliceBinding(for: slice.id),
                            index: index,
                            canvasSize: canvasSize,
                            isSelected: selectedSliceID == slice.id,
                            onSelect: { selectedSliceID = slice.id }
                        )
                    }
                } else {
                    ZStack {
                        Rectangle()
                            .stroke(Color.green, lineWidth: 2)
                        Text("全屏输出")
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.green.opacity(0.8))
                    }
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .overlay(
                Rectangle()
                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
            )
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    private func fittedCanvasSize(in available: CGSize) -> CGSize {
        guard let screen = screenManager.screen(for: screenID) else {
            return available
        }
        let ratio = max(0.1, screen.frame.width / max(1, screen.frame.height))
        let availableRatio = available.width / max(1, available.height)
        if availableRatio > ratio {
            return CGSize(width: available.height * ratio, height: available.height)
        }
        return CGSize(width: available.width, height: available.width / ratio)
    }

    private func sliceBinding(for id: UUID) -> Binding<ProjectionSlice> {
        Binding(
            get: {
                profile.slices.first { $0.id == id }
                    ?? ProjectionSlice(name: "输出区域")
            },
            set: { updated in
                guard let index = profile.slices.firstIndex(where: { $0.id == id }) else {
                    return
                }
                profile.slices[index] = updated
            }
        )
    }
}

private struct EditableProjectionSliceOverlay: View {
    @Binding var slice: ProjectionSlice

    let index: Int
    let canvasSize: CGSize
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var dragOrigin: NormalizedProjectionRect?
    @State private var resizeOrigin: NormalizedProjectionRect?

    var body: some View {
        let frame = destinationFrame
        let color = ProjectionSlicePalette.color(at: index)

        ZStack(alignment: .bottomTrailing) {
            Rectangle()
                .fill(color.opacity(isSelected ? 0.18 : 0.08))
                .overlay(
                    Rectangle()
                        .stroke(color, lineWidth: isSelected ? 3 : 1.5)
                )
                .contentShape(Rectangle())
                .gesture(moveGesture)
                .onTapGesture {
                    onSelect()
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(slice.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(
                    "\(Int(slice.destinationRect.x * 100))%, \(Int(slice.destinationRect.y * 100))% · \(Int(slice.destinationRect.width * 100))% × \(Int(slice.destinationRect.height * 100))%"
                )
                .font(.system(.caption2, design: .monospaced))
            }
            .foregroundColor(.white)
            .padding(5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)

            if isSelected {
                Circle()
                    .fill(color)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1))
                    .frame(width: 14, height: 14)
                    .padding(-5)
                    .contentShape(Rectangle())
                    .highPriorityGesture(resizeGesture)
                    .help("拖动调整区域大小")
            }
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .opacity(slice.isEnabled ? 1 : 0.45)
    }

    private var destinationFrame: CGRect {
        CGRect(
            x: slice.destinationRect.x * canvasSize.width,
            y: slice.destinationRect.y * canvasSize.height,
            width: slice.destinationRect.width * canvasSize.width,
            height: slice.destinationRect.height * canvasSize.height
        )
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                onSelect()
                if dragOrigin == nil {
                    dragOrigin = slice.destinationRect
                }
                guard var updated = dragOrigin else { return }
                updated.x += Double(value.translation.width / max(1, canvasSize.width))
                updated.y += Double(value.translation.height / max(1, canvasSize.height))
                updated.normalize()
                slice.destinationRect = updated
            }
            .onEnded { _ in
                dragOrigin = nil
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if resizeOrigin == nil {
                    resizeOrigin = slice.destinationRect
                }
                guard var updated = resizeOrigin else { return }
                updated.width += Double(value.translation.width / max(1, canvasSize.width))
                updated.height += Double(value.translation.height / max(1, canvasSize.height))
                updated.normalize()
                slice.destinationRect = updated
            }
            .onEnded { _ in
                resizeOrigin = nil
            }
    }
}

private struct RectPercentageEditor: View {
    let title: String
    let subtitle: String
    @Binding var rect: NormalizedProjectionRect

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .frame(width: 205, alignment: .leading)

            PercentageField(label: "X", value: componentBinding(\.x))
            PercentageField(label: "Y", value: componentBinding(\.y))
            PercentageField(label: "宽", value: componentBinding(\.width))
            PercentageField(label: "高", value: componentBinding(\.height))
        }
    }

    private func componentBinding(
        _ keyPath: WritableKeyPath<NormalizedProjectionRect, Double>
    ) -> Binding<Double> {
        Binding(
            get: { rect[keyPath: keyPath] * 100 },
            set: { percentage in
                var updated = rect
                updated[keyPath: keyPath] = percentage / 100
                updated.normalize()
                rect = updated
            }
        )
    }
}

private struct PercentageField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
            TextField("", value: $value, formatter: Self.numberFormatter)
                .textFieldStyle(.roundedBorder)
                .frame(width: 58)
            Text("%")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        formatter.minimum = 0
        formatter.maximum = 100
        return formatter
    }()
}
