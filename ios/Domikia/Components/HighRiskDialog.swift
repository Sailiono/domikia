import SwiftUI

public struct HighRiskDialog: View {
    public let title: String
    public let description: String
    public let confirmText: String
    public let palette: ThemePalette
    public let onCancel: () -> Void
    public let onConfirm: () -> Void

    @State private var submitting = false

    public init(
        title: String,
        description: String,
        confirmText: String = "硬件签名并执行",
        palette: ThemePalette,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        self.description = description
        self.confirmText = confirmText
        self.palette = palette
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    public var body: some View {
        ZStack {
            palette.scrim
                .ignoresSafeArea()
                .onTapGesture {
                    if !submitting { onCancel() }
                }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(palette.amber)
                    Text(title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Spacer()
                }

                Text(description)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(palette.inkSecondary)

                Text("Face ID 安全芯片硬件密钥确认（不支持锁屏密码回退）")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkSecondary)

                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button("取消") {
                            onCancel()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .disabled(submitting)

                        Button(submitting ? "请完成识别..." : confirmText) {
                            guard !submitting else { return }
                            submitting = true
                            onConfirm()
                        }
                        .buttonStyle(.glassProminent)
                        .tint(palette.amber)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .disabled(submitting)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 380)
            .glassEffect(.regular.tint(palette.amber.opacity(0.08)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(palette.amber.opacity(0.65), lineWidth: 0.7)
            )
            .padding(.horizontal, 24)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
    }
}
