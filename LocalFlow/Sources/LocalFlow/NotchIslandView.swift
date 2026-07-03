import LocalFlowCore
import SwiftUI

/// The on-screen recording indicator: a black island that hugs the notch
/// (or floats below the menu bar on notchless displays).
///
/// Recording: a mirrored "voiceprint" spectrum — neon bars radiating from a
/// center axis, driven by real microphone levels, color-shifting from deep
/// blue (quiet) through cyan to white-hot (loud), with a glow pass.
/// Processing: a breathing oscilloscope trace — two phase-shifted sine waves
/// in a cyan→magenta gradient.
struct NotchIslandView: View {
    @ObservedObject var state: AppState
    /// Height of the island area that is actually visible below the notch.
    let stripHeight: CGFloat
    /// Portion tucked into the notch / menu-bar band (0 on notchless screens).
    let topInset: CGFloat
    let topRadius: CGFloat
    let bottomRadius: CGFloat

    private static let barCount = 40
    @State private var levels: [Float] = Array(repeating: 0, count: NotchIslandView.barCount)
    @State private var prevLevels: [Float] = Array(repeating: 0, count: NotchIslandView.barCount)
    @State private var lastPush = Date.distantPast

    private var active: Bool {
        state.phase == .recording || state.phase == .processing
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            UnevenRoundedRectangle(
                topLeadingRadius: topRadius,
                bottomLeadingRadius: bottomRadius,
                bottomTrailingRadius: bottomRadius,
                topTrailingRadius: topRadius
            )
            .fill(
                // Near-black with a whisper of blue depth so it still melts
                // into the physical notch.
                LinearGradient(
                    colors: [.black, Color(red: 0.02, green: 0.04, blue: 0.08)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)

            content
                .frame(height: stripHeight)
        }
        .opacity(active ? 1 : 0)
        .offset(y: active ? 0 : -(stripHeight + topInset))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: active)
        .onReceive(state.$audioLevel) { level in
            guard state.phase == .recording else { return }
            prevLevels = levels
            levels = WaveformLevels.push(level, into: levels, cap: Self.barCount)
            lastPush = Date()
        }
        .onChange(of: state.phase) { _, phase in
            if phase == .recording {
                levels = Array(repeating: 0, count: Self.barCount)
                prevLevels = levels
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .recording:
            voiceprint
                .padding(.horizontal, 16)
                .overlay(alignment: .leading) { recordingDot.padding(.leading, 9) }
        case .processing:
            oscilloscope
                .padding(.horizontal, 12)
        default:
            EmptyView()
        }
    }

    // MARK: - Recording: mirrored neon voiceprint

    private var voiceprint: some View {
        TimelineView(.animation) { timeline in
            Canvas { ctx, size in
                let n = Self.barCount
                // Interpolate toward the newest mic sample so bars morph
                // smoothly between ~12 Hz level updates instead of stepping.
                let mix = CGFloat(min(1, timeline.date.timeIntervalSince(lastPush) / 0.09))
                let axisY = size.height / 2
                let spacing = size.width / CGFloat(n + 1)
                let maxHalf = size.height / 2 - 4

                // Faint center axis.
                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: axisY))
                axis.addLine(to: CGPoint(x: size.width, y: axisY))
                ctx.stroke(axis, with: .color(Color(red: 0.3, green: 0.7, blue: 1.0).opacity(0.18)), lineWidth: 1)

                for i in 0..<n {
                    let lvl = prevLevels[i] + (levels[i] - prevLevels[i]) * Float(mix)
                    let half = max(1.5, CGFloat(lvl) * maxHalf)
                    let x = spacing * CGFloat(i + 1)
                    let color = Self.barColor(level: lvl)

                    var bar = Path()
                    bar.move(to: CGPoint(x: x, y: axisY - half))
                    bar.addLine(to: CGPoint(x: x, y: axisY + half))

                    // Glow pass (blurred, wide), then crisp core.
                    ctx.drawLayer { layer in
                        layer.addFilter(.blur(radius: 3))
                        layer.stroke(bar, with: .color(color.opacity(0.6)),
                                     style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    }
                    ctx.stroke(bar, with: .color(color),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
        }
    }

    /// Quiet → deep blue, speech → cyan, peaks → white-hot.
    private static func barColor(level: Float) -> Color {
        let t = Double(min(1, max(0, level)))
        let deep = (r: 0.15, g: 0.35, b: 0.95)
        let cyan = (r: 0.25, g: 0.95, b: 1.0)
        let k = t < 0.5 ? t / 0.5 : 1.0
        var c = (r: deep.r + (cyan.r - deep.r) * k,
                 g: deep.g + (cyan.g - deep.g) * k,
                 b: deep.b + (cyan.b - deep.b) * k)
        if t > 0.8 { // blend toward white at the top end
            let w = (t - 0.8) / 0.2
            c = (r: c.r + (1 - c.r) * w, g: c.g + (1 - c.g) * w, b: c.b + (1 - c.b) * w)
        }
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    private var recordingDot: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .fill(.red)
                .frame(width: 6, height: 6)
                .shadow(color: .red.opacity(0.9), radius: 3)
                .opacity(0.55 + 0.45 * sin(t * 4))
        }
    }

    // MARK: - Processing: breathing oscilloscope trace

    private var oscilloscope: some View {
        TimelineView(.animation) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let axisY = size.height / 2
                let maxAmp = size.height / 2 - 5
                let breath = 0.55 + 0.35 * sin(t * 1.7)

                let gradient = Gradient(colors: [
                    Color(red: 0.25, green: 0.9, blue: 1.0),
                    Color(red: 0.75, green: 0.4, blue: 1.0),
                    Color(red: 1.0, green: 0.35, blue: 0.85),
                ])
                let shading = GraphicsContext.Shading.linearGradient(
                    gradient,
                    startPoint: CGPoint(x: 0, y: axisY),
                    endPoint: CGPoint(x: size.width, y: axisY)
                )

                // (cycles across width, speed, amplitude share, alpha, width)
                let traces: [(Double, Double, Double, Double, CGFloat)] = [
                    (2.0, 4.0, 1.0, 1.0, 2.0),
                    (3.0, -5.2, 0.55, 0.45, 1.5),
                ]

                for (cycles, speed, ampShare, alpha, lineWidth) in traces {
                    var path = Path()
                    var x: CGFloat = 0
                    while x <= size.width {
                        let progress = Double(x / size.width)
                        // Pin the ends to the axis so the energy looks contained.
                        let envelope = sin(progress * .pi)
                        let y = axisY + maxAmp * breath * ampShare * envelope
                            * sin(progress * cycles * 2 * .pi + t * speed)
                        if x == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                        x += 2
                    }
                    ctx.drawLayer { layer in
                        layer.addFilter(.blur(radius: 4))
                        layer.opacity = alpha * 0.6
                        layer.stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth + 2.5, lineCap: .round))
                    }
                    ctx.drawLayer { layer in
                        layer.opacity = alpha
                        layer.stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    }
                }
            }
        }
    }
}
