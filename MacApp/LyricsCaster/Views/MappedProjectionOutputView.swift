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
                    ForEach(profile.slices.filter(\.isEnabled)) { slice in
                        MappedProjectionSliceView(
                            slice: slice,
                            outputSize: geometry.size,
                            boardMode: screenManager.boardMode,
                            compactBackgroundEffects: compactBackgroundEffects
                        )
                    }
                } else {
                    ProjectionSourceView(
                        boardMode: screenManager.boardMode,
                        compactBackgroundEffects: compactBackgroundEffects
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

private struct ProjectionSourceView: View {
    @EnvironmentObject private var appState: AppState
    let boardMode: Bool
    let compactBackgroundEffects: Bool

    @ViewBuilder
    var body: some View {
        if boardMode {
            OpenMicBoardView()
                .environmentObject(appState)
                .ignoresSafeArea()
        } else {
            LyricsProjectionView(compactBackgroundEffects: compactBackgroundEffects)
                .environmentObject(appState)
                .ignoresSafeArea()
        }
    }
}

private struct MappedProjectionSliceView: View {
    @EnvironmentObject private var appState: AppState

    let slice: ProjectionSlice
    let outputSize: CGSize
    let boardMode: Bool
    let compactBackgroundEffects: Bool

    var body: some View {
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
        let destinationRect = CGRect(
            x: slice.destinationRect.x * outputSize.width,
            y: slice.destinationRect.y * outputSize.height,
            width: slice.destinationRect.width * outputSize.width,
            height: slice.destinationRect.height * outputSize.height
        )
        let scales = scaleFactors(
            sourceSize: sourceRect.size,
            destinationSize: destinationRect.size,
            mode: slice.scalingMode
        )

        ZStack {
            Color.black

            ProjectionSourceView(
                boardMode: boardMode,
                compactBackgroundEffects: compactBackgroundEffects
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
        .frame(width: destinationRect.width, height: destinationRect.height)
        .clipped()
        .position(x: destinationRect.midX, y: destinationRect.midY)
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
