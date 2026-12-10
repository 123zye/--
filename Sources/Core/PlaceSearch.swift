import Foundation
import MapKit

struct PlaceHit: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let subtitle: String
    let position: LatLng

    static func == (lhs: PlaceHit, rhs: PlaceHit) -> Bool {
        return lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// 地点搜索：输入时给联想（`MKLocalSearchCompleter`），点选后再解析成坐标。
///
/// 联想是增量的、便宜的；解析才发网络请求。这样输入框不会每敲一个字就打一次 MapKit。
@MainActor
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var completions: [MKLocalSearchCompletion] = []
    @Published private(set) var results: [PlaceHit] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorText: String?

    /// 不用 `override init()`，避免 MainActor 类重写 NSObject 的非隔离初始化器时产生隔离告警。
    private lazy var completer: MKLocalSearchCompleter = {
        let completer = MKLocalSearchCompleter()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .physicalFeature]
        return completer
    }()

    private var pendingTask: Task<Void, Never>?
    private var bias: LatLng?

    /// 把搜索偏向当前位置附近，避免「人民路」搜到别的城市。
    func setBias(_ position: LatLng?) {
        bias = position
        guard let position = position, position.isUsable else { return }
        completer.region = MKCoordinateRegion(
            center: position.coordinate,
            latitudinalMeters: 40_000,
            longitudinalMeters: 40_000
        )
    }

    func update(query: String, bias position: LatLng? = nil) {
        if let position = position {
            setBias(position)
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completions = []
            return
        }
        completer.queryFragment = trimmed
    }

    func clear() {
        pendingTask?.cancel()
        completions = []
        results = []
        errorText = nil
    }

    // MARK: - MKLocalSearchCompleterDelegate

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        completions = Array(completer.results.prefix(8))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        errorText = error.localizedDescription
    }

    // MARK: - 解析

    func resolve(_ completion: MKLocalSearchCompletion) {
        pendingTask?.cancel()
        isSearching = true
        errorText = nil
        let request = MKLocalSearch.Request(completion: completion)
        pendingTask = Task { [weak self] in
            guard let self = self else { return }
            defer { self.isSearching = false }
            do {
                let response = try await MKLocalSearch(request: request).start()
                self.results = Self.hits(from: response)
            } catch {
                self.errorText = error.localizedDescription
            }
        }
    }

    func search(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingTask?.cancel()
        isSearching = true
        errorText = nil

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        if let bias = bias {
            request.region = MKCoordinateRegion(
                center: bias.coordinate,
                latitudinalMeters: 60_000,
                longitudinalMeters: 60_000
            )
        }

        pendingTask = Task { [weak self] in
            guard let self = self else { return }
            defer { self.isSearching = false }
            do {
                let response = try await MKLocalSearch(request: request).start()
                self.results = Self.hits(from: response)
                if self.results.isEmpty {
                    self.errorText = "没有匹配的地点，换个关键词试试"
                }
            } catch {
                self.results = []
                self.errorText = error.localizedDescription
            }
        }
    }

    private static func hits(from response: MKLocalSearch.Response) -> [PlaceHit] {
        return response.mapItems.prefix(20).compactMap { item in
            guard let name = item.name else { return nil }
            let position = LatLng(item.placemark.coordinate)
            guard position.isUsable else { return nil }
            return PlaceHit(
                title: name,
                subtitle: item.placemark.title ?? "",
                position: position
            )
        }
    }
}
