import SwiftUI

public struct HoldButton: View {
    public let label: String
    public let accentColor: Color
    public let dimColor: Color
    public let textColor: Color
    public let disabled: Bool
    public let palette: ThemePalette
    public let durationMs: Double
    public let onConfirmed: () -> Void

    @State private var pressing = false
    @State private var progress: Double = 0
    @State private var holdTask: Task<Void, Never>?

    public init(
        label: String,
        accentColor: Color,
        dimColor: Color,
        textColor: Color,
        disabled: Bool,
        palette: ThemePalette,
        durationMs: Double = 600,
        onConfirmed: @escaping () -> Void
    ) {
        self.label = label
        self.accentColor = accentColor
        self.dimColor = dimColor
        self.textColor = textColor
        self.disabled = disabled
        self.palette = palette
        self.durationMs = durationMs
        self.onConfirmed = onConfirmed
    }

    private func startHold() {
        guard !disabled, holdTask == nil else { return }
        pressing = true
        let start = Date()
        HapticEngine.trigger(.tick)
        holdTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(24))
                guard !Task.isCancelled else { break }
                let elapsedMs = Date().timeIntervalSince(start) * 1000.0
                let ratio = min(1.0, max(0.0, elapsedMs / durationMs))
                progress = ratio
                if ratio >= 1.0 {
                    HapticEngine.trigger(.threshold)
                    onConfirmed()
                    cancelHold()
                    break
                }
            }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        pressing = false
        withAnimation(DomikiaSprings.interactive) {
            progress = 0
        }
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                if progress > 0.01 {
                    Rectangle()
                        .fill(dimColor)
                        .frame(width: geo.size.width * progress)
                }

                Text(pressing ? "\(Int((progress * 100).rounded()))%" : label)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(disabled ? palette.inkMuted : textColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.surfaceElevated))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(pressing ? accentColor : palette.border, lineWidth: 0.6)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .scaleEffect(pressing ? 0.985 : 1.0)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressing { startHold() }
                }
                .onEnded { _ in
                    cancelHold()
                }
        )
        .onDisappear { cancelHold() }
    }
}
