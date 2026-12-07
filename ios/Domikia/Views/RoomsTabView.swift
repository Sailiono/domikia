import SwiftUI

struct RoomsTabView: View {
    @Environment(DomikiaStore.self) private var store
    @Environment(AppleFeatures.self) private var appleFeatures

    let palette: ThemePalette
    let isWideLayout: Bool
    let onRunCommand: (String, String, String) -> Void

    @State private var sliderBrightness: Double = 80
    @State private var sliderKelvin: Double = 4500

    private var ent: EntertainmentState { store.snapshot.entertainment }
    private var living: LivingRoomState { store.snapshot.livingRoom }

    private let lightingModes: [(String, String)] = [
        ("auto", "自动"),
        ("daily", "日常"),
        ("pc", "电脑"),
        ("game", "游戏"),
        ("movie", "观影"),
        ("music", "音乐"),
        ("night", "夜灯"),
    ]

    private func roomCardLabel(_ card: LivingRoomCard) -> String {
        if card.type == "control.climate" {
            let t = card.hasTemperature ? "\(Int(card.temperature.rounded()))°C" : ""
            return card.state == "unavailable" ? "离线" : "\(card.state) \(t)"
        }
        return card.state == "on" ? "开启" : "关闭"
    }

    private var dpadHorizontalAlign: Alignment {
        switch appleFeatures.handPreference {
        case .left: return .leading
        case .right: return .trailing
        case .center: return .center
        }
    }

    private var atvStatusLabel: String {
        switch ent.atvState {
        case "playing": return "播放中"
        case "paused": return "暂停"
        case "idle": return "待机"
        default: return "关"
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                if isWideLayout {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(spacing: 12) {
                            pcSceneCard
                            lightCard
                            livingRoomCard
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: 12) {
                            remoteCard
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    pcSceneCard
                    lightCard
                    remoteCard
                    livingRoomCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 58)
            .padding(.bottom, 28)
        }
        .onAppear {
            if ent.brightnessPct > 0 { sliderBrightness = ent.brightnessPct.rounded() }
            if ent.colorTempK >= 2000 { sliderKelvin = ent.colorTempK.rounded() }
        }
    }

    private var pcSceneCard: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("娱乐室")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("\(ent.pcStage) · \(ent.lightingStatus)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(ent.pcOnline ? "PC 在线" : "PC 关机")
                    .font(.system(size: 11))
                    .foregroundStyle(ent.pcOnline ? palette.teal : palette.inkMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.surfaceElevated))
            }

            HStack(spacing: 8) {
                Button {
                    HapticEngine.trigger(.confirm)
                    onRunCommand("room.entertainment", "pc_power_on", "{}")
                } label: {
                    Text("唤醒电脑")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(RoundedRectangle(cornerRadius: 12).fill(palette.tealDim))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.teal, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(store.busyAction)

                HoldButton(
                    label: "长按关机",
                    accentColor: palette.coral,
                    dimColor: palette.coralDim,
                    textColor: palette.coral,
                    disabled: store.busyAction,
                    palette: palette,
                    durationMs: 600
                ) {
                    onRunCommand("room.entertainment", "pc_power_off", "{}")
                }
                .frame(maxWidth: .infinity)
            }

            Button {
                HapticEngine.trigger(.confirm)
                onRunCommand("room.entertainment", "scene_cinema", "{}")
            } label: {
                Text("影院氛围")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 12).fill(palette.accentDim))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(store.busyAction)
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private var lightCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("吸顶灯")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { ent.lightOn },
                    set: { next in
                        if next != ent.lightOn {
                            HapticEngine.trigger(.tick)
                            onRunCommand("room.entertainment", "light_toggle", "{}")
                        }
                    }
                ))
                .labelsHidden()
                .tint(palette.amber)
                .disabled(store.busyAction)
            }

            HStack(spacing: 8) {
                Text("亮度 \(Int(sliderBrightness.rounded()))%")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 72, alignment: .leading)
                Slider(value: $sliderBrightness, in: 5 ... 100, step: 5) { editing in
                    if !editing {
                        onRunCommand("room.entertainment", "light_set", "{\"brightnessPct\":\(Int(sliderBrightness.rounded()))}")
                    }
                }
                .tint(palette.amber)
            }

            HStack(spacing: 8) {
                Text("色温 \(Int(sliderKelvin.rounded()))K")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 72, alignment: .leading)
                Slider(value: $sliderKelvin, in: 2700 ... 6500, step: 100) { editing in
                    if !editing {
                        onRunCommand("room.entertainment", "light_set", "{\"colorTempK\":\(Int(sliderKelvin.rounded()))}")
                    }
                }
                .tint(sliderKelvin < 4200 ? Color(hex: 0xD99B4E) : Color(hex: 0x7BA7CC))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(lightingModes, id: \.0) { modeId, label in
                        let selected = ent.activeMode == modeId
                        Button {
                            HapticEngine.trigger(.tick)
                            onRunCommand("room.entertainment", "mode_select", "{\"mode\":\"\(modeId)\"}")
                        } label: {
                            Text(label)
                                .font(.system(size: 11, weight: selected ? .bold : .regular))
                                .foregroundStyle(selected ? palette.onAccent : palette.inkPrimary)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(Capsule().fill(selected ? palette.teal : palette.surfaceElevated))
                                .overlay(Capsule().strokeBorder(selected ? palette.teal : palette.border, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.busyAction)
                    }
                }
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private var livingRoomCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(living.name)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(palette.inkPrimary)

            ForEach(living.cards) { card in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.inkPrimary)
                        if card.type != "control.climate" {
                            Text(roomCardLabel(card))
                                .font(.system(size: 12))
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                    Spacer()

                    if card.type == "control.light" {
                        Toggle("", isOn: Binding(
                            get: { card.state == "on" },
                            set: { next in
                                if (card.state == "on") != next {
                                    onRunCommand("room.living_room", "toggle", "{\"cardId\":\"\(card.id)\"}")
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(palette.accent)
                        .disabled(store.busyAction)
                    } else if card.type == "control.climate" {
                        Text(roomCardLabel(card))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .domikiaInnerPill(palette, radius: 10)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private var remoteCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("电视 & ATV")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)

                if appleFeatures.handPreference != .center {
                    HStack(spacing: 3) {
                        Image(systemName: "hand.point.up.left.fill")
                            .font(.system(size: 10))
                        Text(appleFeatures.handPreference == .left ? "左手侧" : "右手侧")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(palette.teal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.tealDim))
                }

                Spacer()
                Text("电视\(ent.tvState == "on" ? "开" : "关") · 媒体盒 \(atvStatusLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.inkMuted)
            }

            HStack(spacing: 6) {
                remoteKeyBtn(ent.tvState == "on" ? "关电视" : "开电视", width: nil) {
                    let targetOn = ent.tvState != "on"
                    onRunCommand("room.entertainment", "tv_power", "{\"on\":\(targetOn)}")
                }
                remoteKeyBtn("−", width: 46) {
                    onRunCommand("room.entertainment", "tv_volume", "{\"dir\":\"down\"}")
                }
                remoteKeyBtn("静音", width: 54) {
                    onRunCommand("room.entertainment", "tv_volume", "{\"dir\":\"mute\"}")
                }
                remoteKeyBtn("+", width: 46) {
                    onRunCommand("room.entertainment", "tv_volume", "{\"dir\":\"up\"}")
                }
            }

            VStack(spacing: 8) {
                dpadArrowBtn("chevron.up", width: 78, height: 36, cmd: "up")

                HStack(spacing: 8) {
                    dpadArrowBtn("chevron.left", width: 64, height: 42, cmd: "left")

                    Button {
                        HapticEngine.trigger(.confirm)
                        onRunCommand("room.entertainment", "atv_key", "{\"command\":\"select\"}")
                    } label: {
                        Text("确认")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(palette.onAccent)
                            .frame(width: 78, height: 42)
                            .background(Capsule().fill(palette.teal))
                    }
                    .buttonStyle(.plain)

                    dpadArrowBtn("chevron.right", width: 64, height: 42, cmd: "right")
                }

                dpadArrowBtn("chevron.down", width: 78, height: 36, cmd: "down")
            }
            .frame(maxWidth: .infinity, alignment: dpadHorizontalAlign)
            .animation(DomikiaSprings.layout, value: appleFeatures.handPreference)

            HStack(spacing: 8) {
                remoteKeyBtn("返回", width: nil) {
                    onRunCommand("room.entertainment", "atv_key", "{\"command\":\"menu\"}")
                }
                remoteKeyBtn("播放/暂停", width: nil) {
                    onRunCommand("room.entertainment", "atv_key", "{\"command\":\"play_pause\"}")
                }
                remoteKeyBtn("语音", width: nil) {
                    onRunCommand("room.entertainment", "speaker_media", "{\"command\":\"media_play_pause\"}")
                }
            }
        }
        .padding(16)
        .domikiaCard(palette, radius: 20)
    }

    private func remoteKeyBtn(_ title: String, width: CGFloat?, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.trigger(.tick)
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: width == nil ? .infinity : width)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.surfaceElevated))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(store.busyAction)
    }

    private func dpadArrowBtn(_ systemImage: String, width: CGFloat, height: CGFloat, cmd: String) -> some View {
        Button {
            HapticEngine.trigger(.tick)
            onRunCommand("room.entertainment", "atv_key", "{\"command\":\"\(cmd)\"}")
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .frame(width: width, height: height)
                .background(RoundedRectangle(cornerRadius: 10).fill(palette.surfaceElevated))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}
