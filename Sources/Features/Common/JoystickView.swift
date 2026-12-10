import SwiftUI

/// 手动挪位置的摇杆。
///
/// 不做加速度/惯性 —— 这里要的是「按多久走多远」的可控性，
/// 引擎那边按 `14 m/s × 推杆幅度` 积分。
struct JoystickView: View {
    var diameter: CGFloat = 116
    var onChange: (CGVector) -> Void

    @State private var knob: CGSize = .zero

    private var limit: CGFloat {
        return diameter / 2 - 22
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .overlay(Circle().fill(Color.black.opacity(0.25)))
            Circle()
                .strokeBorder(Theme.stroke, lineWidth: 1)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.3))
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Theme.accent, Theme.accent.opacity(0.65)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 46, height: 46)
                .overlay(
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black.opacity(0.75))
                )
                .offset(knob)
                .shadow(color: Theme.accent.opacity(0.4), radius: 8)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let center = CGPoint(x: diameter / 2, y: diameter / 2)
                    var dx = value.location.x - center.x
                    var dy = value.location.y - center.y
                    let length = max(0.001, hypot(dx, dy))
                    if length > limit {
                        dx = dx / length * limit
                        dy = dy / length * limit
                    }
                    knob = CGSize(width: dx, height: dy)
                    onChange(CGVector(dx: dx / limit, dy: dy / limit))
                }
                .onEnded { _ in
                    knob = .zero
                    onChange(.zero)
                }
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }
}
