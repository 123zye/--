import Foundation

/// 统一的显示格式。数字在界面上跳来跳去很难看，这里集中处理。
enum Fmt {
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    static func distance(_ meters: Double, metric: Bool = true) -> String {
        guard meters.isFinite, meters >= 0 else { return "—" }
        if metric {
            if meters >= 1000 {
                return String(format: "%.2f km", meters / 1000)
            }
            if meters >= 100 {
                return String(format: "%.0f m", meters)
            }
            return String(format: "%.1f m", meters)
        } else {
            let feet = meters * 3.28084
            if feet >= 5280 {
                return String(format: "%.2f mi", feet / 5280)
            }
            return String(format: "%.0f ft", feet)
        }
    }

    static func speed(_ kph: Double, metric: Bool = true) -> String {
        guard kph.isFinite else { return "—" }
        if metric {
            return String(format: "%.1f km/h", kph)
        }
        return String(format: "%.1f mph", kph * 0.621371)
    }

    /// 秒 → `1:02:03` / `02:03`
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func clock(_ date: Date = Date()) -> String {
        return clockFormatter.string(from: date)
    }

    static func day(_ date: Date) -> String {
        return dayFormatter.string(from: date)
    }

    static func coordinate(_ value: LatLng) -> String {
        return value.display
    }

    /// 按当前速度估算走完全程需要多久。
    static func eta(distance: Double, speedKPH: Double) -> String {
        guard speedKPH > 0.1, distance > 0 else { return "—" }
        return duration(distance / (speedKPH / 3.6))
    }
}
