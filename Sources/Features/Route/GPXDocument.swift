import SwiftUI
import UniformTypeIdentifiers

/// `fileExporter` / `fileImporter` 需要的东西。
struct GPXDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        return [UTType.gpxRoute, .xml]
    }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        return FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension UTType {
    /// 系统没有内置 `.gpx` 的公开 UTType，按扩展名临时造一个，仅用于文件选择器过滤。
    static var gpxRoute: UTType {
        return UTType(filenameExtension: "gpx", conformingTo: .xml) ?? .xml
    }
}
