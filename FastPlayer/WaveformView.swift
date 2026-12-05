import SwiftUI
import AppKit


struct WaveformView: View {
    let data: [Float]
    let currentTime: Double
    let duration: Double
    let onPreview: (Double) -> Void
    let onSeek: (Double) -> Void
    @State private var dragging = false
    private let accent = Color(red: 0.42, green: 0.88, blue: 0.73)

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let progress = duration > 0 ? min(1, max(0, currentTime / duration)) : 0
                let head = size.width * progress
                let mid = size.height / 2
                var grid = Path()
                for fraction in [0.25, 0.5, 0.75] {
                    let y = size.height * fraction
                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(.white.opacity(0.045)), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                let maximum = max(0.02, CGFloat(data.max() ?? 0))
                let count = max(1, Int(size.width / 3))
                for index in 0..<count {
                    let from = index * data.count / count
                    let to = min(data.count, max(from + 1, (index + 1) * data.count / count))
                    let peak = from < data.count ? CGFloat(data[from..<to].max() ?? 0) : 0
                    let height = max(2, peak / maximum * size.height * 0.76)
                    let x = CGFloat(index) * size.width / CGFloat(count)
                    let rect = CGRect(x: x, y: mid - height / 2, width: 1.7, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(x < head ? accent : .white.opacity(0.32)))
                }
                var line = Path()
                line.move(to: CGPoint(x: head, y: 0)); line.addLine(to: CGPoint(x: head, y: size.height))
                context.stroke(line, with: .color(dragging ? accent : .white.opacity(0.85)), lineWidth: 1)
                context.fill(Path(ellipseIn: CGRect(x: head - 3, y: 0, width: 6, height: 6)), with: .color(accent))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard geometry.size.width > 0 else { return }
                    dragging = true
                    onPreview(min(1, max(0, value.location.x / geometry.size.width)))
                }
                .onEnded { value in
                    guard geometry.size.width > 0 else { return }
                    dragging = false
                    onSeek(min(1, max(0, value.location.x / geometry.size.width)))
                })
            .onHover { inside in if inside { NSCursor.crosshair.set() } else { NSCursor.arrow.set() } }
        }
    }
}
