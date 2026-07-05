import SwiftUI
import simd

/// Interactive 4-corner editor. The rounded rectangle represents the projector
/// output; drag each handle to place the corresponding corner of the desktop.
struct QuadEditorView: View {
    @ObservedObject var controller: AppController
    @State private var selected: Int = 0

    private let labels = ["TL", "TR", "BR", "BL"]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let points = controller.corners.map { CGPoint(x: CGFloat($0.x) * w,
                                                          y: CGFloat($0.y) * h) }

            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.black.opacity(0.35))
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.secondary.opacity(0.5),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                // The warped desktop outline.
                Path { path in
                    guard points.count == 4 else { return }
                    path.move(to: points[0])
                    path.addLine(to: points[1])
                    path.addLine(to: points[2])
                    path.addLine(to: points[3])
                    path.closeSubpath()
                }
                .fill(Color.accentColor.opacity(0.12))

                Path { path in
                    guard points.count == 4 else { return }
                    path.move(to: points[0])
                    path.addLine(to: points[1])
                    path.addLine(to: points[2])
                    path.addLine(to: points[3])
                    path.closeSubpath()
                }
                .stroke(Color.accentColor, lineWidth: 2)

                ForEach(0..<4, id: \.self) { i in
                    handle(index: i, at: points[i], width: w, height: h)
                }
            }
        }
        .frame(height: 220)
        .focusable()
        .onMoveCommand { direction in
            let step: Float = 1.0 / 400.0
            switch direction {
            case .left:  controller.nudge(corner: selected, dx: -step, dy: 0)
            case .right: controller.nudge(corner: selected, dx:  step, dy: 0)
            case .up:    controller.nudge(corner: selected, dx: 0, dy: -step)
            case .down:  controller.nudge(corner: selected, dx: 0, dy:  step)
            default: break
            }
        }
    }

    private func handle(index i: Int, at point: CGPoint, width w: CGFloat, height h: CGFloat) -> some View {
        let isSelected = selected == i
        return ZStack {
            Circle()
                .fill(isSelected ? Color.accentColor : Color.white)
                .frame(width: 16, height: 16)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                .shadow(radius: 1)
            Text(labels[i])
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(isSelected ? .white : .accentColor)
        }
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    selected = i
                    var updated = controller.corners
                    updated[i] = SIMD2(
                        controller.clampCoord(Float(value.location.x / w)),
                        controller.clampCoord(Float(value.location.y / h))
                    )
                    controller.corners = updated
                }
                .onEnded { _ in controller.save() }
        )
    }
}
