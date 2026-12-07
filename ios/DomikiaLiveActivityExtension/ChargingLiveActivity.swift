import ActivityKit
import SwiftUI
import WidgetKit

struct ChargingLiveActivity: Widget {
    private let emerald = Color(red: 0.157, green: 0.780, blue: 0.580)
    private let valleyBlue = Color(red: 0.357, green: 0.486, blue: 0.980)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChargingActivityAttributes.self) { context in
            let s = context.state
            let accent = s.charging ? emerald : valleyBlue

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: s.charging ? "bolt.fill" : "bolt.circle.fill")
                            .foregroundStyle(accent)
                        Text(s.isPreview ? "\(context.attributes.vehicleName) · 实况预览" : "\(context.attributes.vehicleName) \(s.charging ? "充电中" : s.statusDesc)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Text("\(s.socPct)%")
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                }

                ProgressView(value: Double(s.socPct), total: 100.0)
                    .tint(accent)

                HStack {
                    Text(
                        s.charging
                            ? String(format: "%d%% → %d%% · %.1f kW", s.socPct, s.limitSocPct, s.powerKw)
                            : "\(s.mode) · \(s.rangeKm) km"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.82))

                    Spacer()

                    if s.charging && s.remainChargeMin > 0 {
                        Text("约 \(s.remainChargeMin)m")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                    } else {
                        Text("上限 \(s.limitSocPct)%")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.047, green: 0.055, blue: 0.067))
            .activitySystemActionForegroundColor(accent)
            .widgetURL(URL(string: "domikia://tab/1"))
        } dynamicIsland: { context in
            let s = context.state
            let accent = s.charging ? emerald : valleyBlue

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(accent)
                        Text(context.attributes.vehicleName)
                            .font(.system(size: 13, weight: .bold))
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(s.socPct)%")
                            .font(.system(size: 18, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                        if s.charging && s.powerKw > 0.05 {
                            Text(String(format: "%.1f kW", s.powerKw))
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: Double(s.socPct), total: 100.0)
                            .tint(accent)
                        HStack {
                            Text(s.charging ? "目标 \(s.limitSocPct)% · \(s.statusDesc)" : "\(s.mode) · \(s.statusDesc)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(s.rangeKm) km")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: "bolt.fill")
                    .foregroundStyle(accent)
            } compactTrailing: {
                Text("\(s.socPct)%")
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            } minimal: {
                Gauge(value: Double(s.socPct), in: 0 ... 100) {
                    Image(systemName: "bolt.fill")
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(accent)
            }
            .widgetURL(URL(string: "domikia://tab/1"))
            .keylineTint(accent)
        }
    }
}
