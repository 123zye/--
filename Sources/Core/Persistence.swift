import Foundation

/// 极简本地存储：一个模型一个 JSON 文件，写在 Application Support/GhostRoute/。
///
/// 不引 SwiftData / CoreData 的原因：这里的数据量是「几条路线 + 几十个收藏」，
/// 用一个文件反而更容易备份、排错、和用户手动导出。
enum LocalStore {
    static let folderName = "GhostRoute"

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    static func fileURL(_ name: String) -> URL {
        return directory.appendingPathComponent(name + ".json")
    }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        let url = fileURL(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            print("[GhostRoute] 读取 \(name) 失败: \(error)")
            return nil
        }
    }

    @discardableResult
    static func save<T: Encodable>(_ value: T, _ name: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(value)
            try data.write(to: fileURL(name), options: .atomic)
            return true
        } catch {
            print("[GhostRoute] 写入 \(name) 失败: \(error)")
            return false
        }
    }

    static func remove(_ name: String) {
        try? FileManager.default.removeItem(at: fileURL(name))
    }
}
