import ActivityKit
import Foundation

public struct ChargingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var socPct: Int
        public var limitSocPct: Int
        public var rangeKm: Int
        public var plugged: Bool
        public var charging: Bool
        public var powerKw: Double
        public var remainChargeMin: Int
        public var statusDesc: String
        public var mode: String
        public var isPreview: Bool

        public init(
            socPct: Int,
            limitSocPct: Int,
            rangeKm: Int,
            plugged: Bool,
            charging: Bool,
            powerKw: Double,
            remainChargeMin: Int,
            statusDesc: String,
            mode: String,
            isPreview: Bool
        ) {
            self.socPct = socPct
            self.limitSocPct = limitSocPct
            self.rangeKm = rangeKm
            self.plugged = plugged
            self.charging = charging
            self.powerKw = powerKw
            self.remainChargeMin = remainChargeMin
            self.statusDesc = statusDesc
            self.mode = mode
            self.isPreview = isPreview
        }
    }

    public var vehicleName: String

    public init(vehicleName: String) {
        self.vehicleName = vehicleName
    }
}
