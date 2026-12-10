import Foundation

/// GPX 读写。
///
/// 只支持路线相关的三个元素：`wpt`（航点）、`rtept`（路线点）、`trkpt`（轨迹点）。
/// 这是各类运动 App、地图工具都能导出的交集，够用且不会引入 XML 依赖。
enum GPXCodec {
    struct Payload {
        var track: [LatLng]
        var waypoints: [Waypoint]
    }

    enum ParseError: LocalizedError {
        case empty
        case malformed

        var errorDescription: String? {
            switch self {
            case .empty:
                return "文件里没有可用的坐标点"
            case .malformed:
                return "不是合法的 GPX / XML 文件"
            }
        }
    }

    // MARK: - 导出

    static func export(_ route: RoutePlan, speedKPH: Double) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let stamp = formatter.string(from: Date())
        let points = route.sourcePoints

        var lines: [String] = []
        lines.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        lines.append("<gpx version=\"1.1\" creator=\"GhostRoute 1.0\" xmlns=\"http://www.topografix.com/GPX/1/1\">")
        lines.append("  <metadata>")
        lines.append("    <name>\(escape(route.name))</name>")
        lines.append("    <time>\(stamp)</time>")
        lines.append("  </metadata>")

        for (index, waypoint) in route.waypoints.enumerated() {
            let name = waypoint.name.isEmpty ? "WP\(index + 1)" : waypoint.name
            lines.append("  <wpt lat=\"\(coordinate(waypoint.position.latitude))\" lon=\"\(coordinate(waypoint.position.longitude))\">")
            lines.append("    <name>\(escape(name))</name>")
            lines.append("  </wpt>")
        }

        if points.count >= 2 {
            lines.append("  <trk>")
            lines.append("    <name>\(escape(route.name))</name>")
            lines.append("    <trkseg>")
            var seconds: Double = 0
            let step: Double = speedKPH > 0.1 ? speedKPH / 3.6 : 1
            for (index, point) in points.enumerated() {
                if index > 0 {
                    seconds += GeoMath.distance(points[index - 1], point) / step
                }
                let time = formatter.string(from: Date().addingTimeInterval(seconds))
                lines.append("      <trkpt lat=\"\(coordinate(point.latitude))\" lon=\"\(coordinate(point.longitude))\">")
                lines.append("        <time>\(time)</time>")
                lines.append("      </trkpt>")
            }
            lines.append("    </trkseg>")
            lines.append("  </trk>")
        }

        lines.append("</gpx>")
        return lines.joined(separator: "\n")
    }

    private static func coordinate(_ value: Double) -> String {
        return String(format: "%.7f", value)
    }

    private static func escape(_ text: String) -> String {
        var output = text.replacingOccurrences(of: "&", with: "&amp;")
        output = output.replacingOccurrences(of: "<", with: "&lt;")
        output = output.replacingOccurrences(of: ">", with: "&gt;")
        output = output.replacingOccurrences(of: "\"", with: "&quot;")
        output = output.replacingOccurrences(of: "'", with: "&apos;")
        return output
    }

    // MARK: - 导入

    static func parse(data: Data) throws -> Payload {
        let parser = XMLParser(data: data)
        let collector = Collector()
        parser.delegate = collector
        guard parser.parse() else {
            throw ParseError.malformed
        }

        var track = collector.track
        let waypoints = collector.waypoints
        if track.count < 2 {
            track = waypoints.map { $0.position }
        }
        guard track.count >= 2 || !waypoints.isEmpty else {
            throw ParseError.empty
        }
        return Payload(track: track, waypoints: waypoints)
    }

    private final class Collector: NSObject, XMLParserDelegate {
        var track: [LatLng] = []
        var waypoints: [Waypoint] = []

        private var pendingPoint: LatLng?
        private var pendingIsWaypoint = false
        private var textBuffer = ""
        private var collectingName = false

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let tag = elementName.lowercased()
            switch tag {
            case "wpt", "trkpt", "rtept":
                guard
                    let latText = attributeDict["lat"],
                    let lonText = attributeDict["lon"],
                    let lat = Double(latText),
                    let lon = Double(lonText)
                else {
                    pendingPoint = nil
                    return
                }
                pendingPoint = LatLng(latitude: lat, longitude: lon)
                pendingIsWaypoint = (tag == "wpt")
                textBuffer = ""
            case "name":
                collectingName = true
                textBuffer = ""
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard collectingName else { return }
            textBuffer += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let tag = elementName.lowercased()
            switch tag {
            case "wpt", "trkpt", "rtept":
                if let point = pendingPoint, point.isUsable {
                    if pendingIsWaypoint {
                        let name = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                        waypoints.append(Waypoint(position: point, name: name))
                    } else {
                        track.append(point)
                    }
                }
                pendingPoint = nil
                pendingIsWaypoint = false
                collectingName = false
                textBuffer = ""
            case "name":
                collectingName = false
            default:
                break
            }
        }
    }
}
