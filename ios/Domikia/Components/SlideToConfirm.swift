import SwiftUI

public struct SlideToConfirm: View {
    public let plugged: Bool
    public let charging: Bool
    public let stale: Bool
    public let busy: Bool
    public let palette: ThemePalette
    public let onTriggered: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var dragging: Bool = false
    @State private var fired: Bool = false

    private let thumbSize: CGFloat = 44
    private let trackHeight: CGFloat = 52
    private let pad: CGFloat = 4

    public init(
        plugged: Bool,
        charging: Bool,
        stale: Bool,
        busy: Bool,
        palette: ThemePalette,
        onTriggered: @escaping () -> Void
    ) {
        self.plugged = plugged
        self.charging = charging
        self.stale = stale
        self.busy = busy
        self.palette = palette
        self.onTriggered = onTriggered
    }

    private var isInteractive: Bool {
        plugged && !stale && !busy
    }

    private var labelText: String {
        if busy { return "执行中..." }
        if stale { return "同步中" }
        if !plugged { return "未插枪" }
        return charging ? "滑动停止" : "滑动充电"
    }

    private var activeColor: Color {
        guard isInteractive else { return palette.inkMuted }
        return charging ? palette.coral : palette.teal
    }

    private var trackBg: Color {
        guard isInteractive else { return palette.surfaceElevated }
        return charging ? palette.coralDim : palette.tealDim
    }

    public var body: some View {
        GeometryReader { geo in
            let maxTravel = max(120, geo.size.width - thumbSize - pad * 2)

            ZStack(alignment: .leading) {
                if dragX > 2 && isInteractive {
                    Capsule()
                        .fill(charging ? palette.coralDim : palette.tealDim)
                        .frame(width: dragX + thumbSize + pad, height: trackHeight)
                }

                HStack(spacing: 6) {
                    Text(labelText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isInteractive ? palette.inkPrimary : palette.inkMuted)
                        .opacity(dragX > 32 ? 0.25 : 0.94)
                    if isInteractive && dragX < 24 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(activeColor)
                            .opacity(0.85)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, 28)

                Image(systemName: charging ? "power" : "bolt.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.isDark ? Color.black : Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .background(
                        Circle()
                            .fill(activeColor)
                            .shadow(color: dragging ? palette.tealGlow : palette.cardShadow, radius: 6, x: 0, y: 2)
                    )
                    .offset(x: pad + dragX)
                    .scaleEffect(dragging ? 1.06 : 1.0)
                    .allowsHitTesting(isInteractive)
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                guard isInteractive, !fired else { return }
                                if !dragging {
                                    dragging = true
                                    HapticEngine.trigger(.confirm)
                                }
                                let next = max(0, min(maxTravel, value.translation.width))
                                dragX = next
                                if next >= maxTravel * 0.85 && !fired {
                                    fired = true
                                    dragX = maxTravel
                                    HapticEngine.trigger(.threshold)
                                    onTriggered()
                                }
                            }
                            .onEnded { _ in
                                dragging = false
                                fired = false
                                withAnimation(DomikiaSprings.interactive) {
                                    dragX = 0
                                }
                            }
                    )
            }
            .frame(height: trackHeight)
            .background(Capsule().fill(trackBg))
            .overlay(Capsule().strokeBorder(isInteractive ? activeColor : palette.border, lineWidth: 0.6))
            .clipShape(Capsule())
        }
        .frame(height: trackHeight)
    }
}
