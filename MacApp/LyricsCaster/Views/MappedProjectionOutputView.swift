import SwiftUI

struct MappedProjectionOutputView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var screenManager: ScreenManager

    let screenID: UInt32
    var showsMappingGuides = false
    var honorsCalibrationMode = true
    var compactBackgroundEffects = false

    var body: some View {
        GeometryReader { geometry in
            let profile = screenManager.profile(for: screenID)

            ZStack {
                Color.black

                if honorsCalibrationMode && screenManager.isCalibrationEnabled(for: screenID) {
                    ProjectionCalibrationView(profile: profile)
                } else if profile.isMappingEnabled {
                    let usesA60ViewportLayout = profile.physicalCanvasSize != nil
                    let layoutCanvasSize = profile.pixelCanvasSize ?? geometry.size
                    let a60SharedTextWidth = profile.minimumPixelViewportWidth

                    ForEach(profile.slices.filter(\.isEnabled)) { slice in
                        MappedProjectionSliceView(
                            slice: slice,
                            outputSize: geometry.size,
                            layoutCanvasSize: layoutCanvasSize,
                            boardMode: screenManager.boardMode,
                            compactBackgroundEffects: compactBackgroundEffects,
                            usesA60ViewportLayout: usesA60ViewportLayout,
                            a60SharedTextWidth: a60SharedTextWidth
                        )
                    }
                } else {
                    ProjectionSourceView(
                        boardMode: screenManager.boardMode,
                        compactBackgroundEffects: compactBackgroundEffects,
                        usesA60Layout: false,
                        lyricsLayoutScale: 1,
                        a60TextWidth: nil
                    )
                        .environmentObject(appState)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }

                if showsMappingGuides && profile.isMappingEnabled {
                    ProjectionMappingGuideOverlay(profile: profile)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .background(Color.black)
    }
}

struct MappedProjectionPhysicalPreviewView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var screenManager: ScreenManager

    let screenID: UInt32
    let physicalCanvasSize: CGSize
    var compactBackgroundEffects = true

    var body: some View {
        GeometryReader { geometry in
            let profile = screenManager.profile(for: screenID)
            let slices = profile.slices
                .filter(\.isEnabled)
                .sorted { $0.destinationRect.x < $1.destinationRect.x }
            let spacing: CGFloat = 8
            let scale = physicalScale(
                for: slices,
                in: geometry.size,
                spacing: spacing
            )
            let controllerCanvasSize = profile.pixelCanvasSize
                ?? screenManager.screen(for: screenID)?.frame.size
                ?? CGSize(
                    width: ProjectionMappingProfile.sourceCanvasWidth,
                    height: ProjectionMappingProfile.sourceCanvasHeight
                )

            VStack(spacing: spacing) {
                ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                    let physicalSize = physicalSize(for: slice)
                    let controllerViewportSize = destinationSize(
                        for: slice,
                        in: controllerCanvasSize
                    )
                    let previewSize = CGSize(
                        width: physicalSize.width * scale,
                        height: physicalSize.height * scale
                    )
                    let color = ProjectionSlicePalette.color(at: index)

                    ProjectionSliceContentView(
                        slice: slice,
                        layoutSize: controllerViewportSize,
                        displaySize: previewSize,
                        boardMode: screenManager.boardMode,
                        compactBackgroundEffects: compactBackgroundEffects,
                        usesA60ViewportLayout: true,
                        a60SharedTextWidth: profile.minimumPixelViewportWidth
                    )
                    .environmentObject(appState)
                    .frame(width: previewSize.width, height: previewSize.height)
                    .overlay(
                        ZStack(alignment: .topLeading) {
                            Rectangle()
                                .stroke(color, lineWidth: 2)
                            Text(
                                "\(slice.name) · \(metersText(physicalSize.width))m × \(metersText(physicalSize.height))m"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(color.opacity(0.88))
                        }
                    )
                }
            }
            .frame(
                width: geometry.size.width,
                height: geometry.size.height,
                alignment: .center
            )
        }
        .background(Color.black)
        .clipped()
    }

    private func physicalSize(for slice: ProjectionSlice) -> CGSize {
        CGSize(
            width: max(
                0.01,
                CGFloat(slice.destinationRect.width) * physicalCanvasSize.width
            ),
            height: max(
                0.01,
                CGFloat(slice.destinationRect.height) * physicalCanvasSize.height
            )
        )
    }

    private func destinationSize(
        for slice: ProjectionSlice,
        in canvasSize: CGSize
    ) -> CGSize {
        CGSize(
            width: max(1, CGFloat(slice.destinationRect.width) * canvasSize.width),
            height: max(1, CGFloat(slice.destinationRect.height) * canvasSize.height)
        )
    }

    private func physicalScale(
        for slices: [ProjectionSlice],
        in availableSize: CGSize,
        spacing: CGFloat
    ) -> CGFloat {
        guard !slices.isEmpty else { return 1 }

        let sizes = slices.map(physicalSize(for:))
        let widestGroup = sizes.map(\.width).max() ?? 1
        let totalHeight = sizes.reduce(CGFloat.zero) { $0 + $1.height }
        let totalSpacing = spacing * CGFloat(max(0, sizes.count - 1))
        let horizontalScale = max(1, availableSize.width - 24) / max(0.01, widestGroup)
        let verticalScale = max(1, availableSize.height - 24 - totalSpacing)
            / max(0.01, totalHeight)
        return max(0.01, min(horizontalScale, verticalScale))
    }

    private func metersText(_ value: CGFloat) -> String {
        if abs(value.rounded() - value) < 0.001 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.2f", Double(value))
    }
}

private struct ProjectionSourceView: View {
    @EnvironmentObject private var appState: AppState
    let boardMode: Bool
    let compactBackgroundEffects: Bool
    let usesA60Layout: Bool
    let lyricsLayoutScale: CGFloat
    let a60TextWidth: CGFloat?

    @ViewBuilder
    var body: some View {
        if boardMode {
            OpenMicBoardView()
                .environmentObject(appState)
                .ignoresSafeArea()
        } else {
            LyricsProjectionView(
                compactBackgroundEffects: compactBackgroundEffects,
                usesA60Layout: usesA60Layout,
                layoutScale: lyricsLayoutScale,
                a60TextWidth: a60TextWidth
            )
                .environmentObject(appState)
                .ignoresSafeArea()
        }
    }
}

private struct MappedProjectionSliceView: View {
    let slice: ProjectionSlice
    let outputSize: CGSize
    let layoutCanvasSize: CGSize
    let boardMode: Bool
    let compactBackgroundEffects: Bool
    let usesA60ViewportLayout: Bool
    let a60SharedTextWidth: CGFloat?

    var body: some View {
        let destinationRect = CGRect(
            x: slice.destinationRect.x * outputSize.width,
            y: slice.destinationRect.y * outputSize.height,
            width: slice.destinationRect.width * outputSize.width,
            height: slice.destinationRect.height * outputSize.height
        )
        let layoutSize = CGSize(
            width: slice.destinationRect.width * layoutCanvasSize.width,
            height: slice.destinationRect.height * layoutCanvasSize.height
        )

        ProjectionSliceContentView(
            slice: slice,
            layoutSize: layoutSize,
            displaySize: destinationRect.size,
            boardMode: boardMode,
            compactBackgroundEffects: compactBackgroundEffects,
            usesA60ViewportLayout: usesA60ViewportLayout,
            a60SharedTextWidth: a60SharedTextWidth
        )
        .frame(width: destinationRect.width, height: destinationRect.height)
        .clipped()
        .position(x: destinationRect.midX, y: destinationRect.midY)
    }
}

private struct ProjectionSliceContentView: View {
    @EnvironmentObject private var appState: AppState

    let slice: ProjectionSlice
    let layoutSize: CGSize
    let displaySize: CGSize
    let boardMode: Bool
    let compactBackgroundEffects: Bool
    let usesA60ViewportLayout: Bool
    let a60SharedTextWidth: CGFloat?

    @ViewBuilder
    var body: some View {
        if usesA60ViewportLayout {
            directViewportContent
        } else {
            mappedSourceContent
        }
    }

    private var directViewportContent: some View {
        let horizontalScale = displaySize.width / max(1, layoutSize.width)
        let verticalScale = displaySize.height / max(1, layoutSize.height)

        return ZStack {
            Color.black

            ProjectionSourceView(
                boardMode: boardMode,
                compactBackgroundEffects: compactBackgroundEffects,
                usesA60Layout: !boardMode,
                lyricsLayoutScale: 1,
                a60TextWidth: a60SharedTextWidth
            )
            .environmentObject(appState)
            .frame(width: layoutSize.width, height: layoutSize.height)
        }
        .frame(width: layoutSize.width, height: layoutSize.height)
        .clipped()
        .scaleEffect(x: horizontalScale, y: verticalScale)
        .frame(width: displaySize.width, height: displaySize.height)
        .clipped()
    }

    private var mappedSourceContent: some View {
        let sourceCanvas = CGSize(
            width: ProjectionMappingProfile.sourceCanvasWidth,
            height: ProjectionMappingProfile.sourceCanvasHeight
        )
        let sourceRect = CGRect(
            x: slice.sourceRect.x * sourceCanvas.width,
            y: slice.sourceRect.y * sourceCanvas.height,
            width: slice.sourceRect.width * sourceCanvas.width,
            height: slice.sourceRect.height * sourceCanvas.height
        )
        let scales = scaleFactors(
            sourceSize: sourceRect.size,
            destinationSize: displaySize,
            mode: slice.scalingMode
        )

        return ZStack {
            Color.black

            ProjectionSourceView(
                boardMode: boardMode,
                compactBackgroundEffects: compactBackgroundEffects,
                usesA60Layout: false,
                lyricsLayoutScale: 1,
                a60TextWidth: nil
            )
            .environmentObject(appState)
            .frame(width: sourceCanvas.width, height: sourceCanvas.height)
            .offset(x: -sourceRect.minX, y: -sourceRect.minY)
            .frame(
                width: sourceRect.width,
                height: sourceRect.height,
                alignment: .topLeading
            )
            .clipped()
            .scaleEffect(x: scales.x, y: scales.y)
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .clipped()
    }

    private func scaleFactors(
        sourceSize: CGSize,
        destinationSize: CGSize,
        mode: ProjectionSliceScalingMode
    ) -> (x: CGFloat, y: CGFloat) {
        let horizontal = destinationSize.width / max(1, sourceSize.width)
        let vertical = destinationSize.height / max(1, sourceSize.height)

        switch mode {
        case .stretch:
            return (horizontal, vertical)
        case .aspectFit:
            let scale = min(horizontal, vertical)
            return (scale, scale)
        case .aspectFill:
            let scale = max(horizontal, vertical)
            return (scale, scale)
        }
    }
}

private struct ProjectionMappingGuideOverlay: View {
    let profile: ProjectionMappingProfile

    var body: some View {
        GeometryReader { geometry in
            ForEach(Array(profile.slices.enumerated()), id: \.element.id) { index, slice in
                if slice.isEnabled {
                    let frame = destinationFrame(for: slice, in: geometry.size)
                    let color = ProjectionSlicePalette.color(at: index)

                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .stroke(color, lineWidth: 2)
                        Text(slice.name)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(color.opacity(0.85))
                    }
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func destinationFrame(for slice: ProjectionSlice, in size: CGSize) -> CGRect {
        CGRect(
            x: slice.destinationRect.x * size.width,
            y: slice.destinationRect.y * size.height,
            width: slice.destinationRect.width * size.width,
            height: slice.destinationRect.height * size.height
        )
    }
}

private struct ProjectionCalibrationView: View {
    let profile: ProjectionMappingProfile

    private var calibrationSlices: [ProjectionSlice] {
        if profile.isMappingEnabled {
            return profile.slices.filter(\.isEnabled)
        }
        return [ProjectionSlice(name: "完整画面")]
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black

                ForEach(Array(calibrationSlices.enumerated()), id: \.element.id) { index, slice in
                    let frame = destinationFrame(for: slice, in: geometry.size)
                    let color = ProjectionSlicePalette.color(at: index)

                    ZStack {
                        color.opacity(0.32)
                        Rectangle()
                            .stroke(color, lineWidth: 5)
                        VStack(spacing: 8) {
                            Text(slice.name)
                                .font(.system(size: max(18, min(frame.height * 0.12, 64)), weight: .bold))
                            Text("\(Int(slice.destinationRect.x * 100))%, \(Int(slice.destinationRect.y * 100))% · \(Int(slice.destinationRect.width * 100))% × \(Int(slice.destinationRect.height * 100))%")
                                .font(.system(size: max(11, min(frame.height * 0.045, 24)), design: .monospaced))
                        }
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(8)
                    }
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                }

                CalibrationGrid()
                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
            }
        }
    }

    private func destinationFrame(for slice: ProjectionSlice, in size: CGSize) -> CGRect {
        CGRect(
            x: slice.destinationRect.x * size.width,
            y: slice.destinationRect.y * size.height,
            width: slice.destinationRect.width * size.width,
            height: slice.destinationRect.height * size.height
        )
    }
}

private struct CalibrationGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 1..<10 {
            let x = rect.width * CGFloat(index) / 10
            let y = rect.height * CGFloat(index) / 10
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return path
    }
}

enum ProjectionSlicePalette {
    static func color(at index: Int) -> Color {
        let colors: [Color] = [
            Color(red: 0.10, green: 0.72, blue: 0.86),
            .green,
            .orange,
            .pink,
            .yellow,
            .blue,
            .purple,
            .red
        ]
        return colors[index % colors.count]
    }
}
