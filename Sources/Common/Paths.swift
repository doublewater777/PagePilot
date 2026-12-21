//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumShared

final class Paths {
    private init() {}

    static let home: FileURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).fileURL!
    static let temporary: FileURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).fileURL!
    static let documents: FileURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!.fileURL!
    static let library: FileURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!.fileURL!
    static let covers: FileURL = {
        let url = library.appendingPath("Covers", isDirectory: true)
        try! FileManager.default.createDirectory(at: url.url, withIntermediateDirectories: true)
        return url
    }()

    static func makeDocumentURL(for source: FileURL? = nil, title: String?, format: Format) -> FileURL {
        if let source, documents.isParent(of: source) { return source }
        let title = title.takeIf { !$0.isEmpty } ?? UUID().uuidString
        return documents.appendingUniquePathComponent(format.fileExtension.appendedToFilename(title.sanitizedPathComponent))
    }

    static func makeTemporaryURL() -> FileURL { temporary.appendingUniquePathComponent() }
    static func isAppFile(at url: FileURL) -> Bool { home.isParent(of: url) }
}

extension FileURL {
    func appendingUniquePathComponent(_ pathComponent: String? = nil) -> FileURL {
        let unique = uniquePathComponent(pathComponent) { candidate in
            !((try? appendingPath(candidate, isDirectory: false).url.checkResourceIsReachable()) ?? false)
        }
        return appendingPath(unique, isDirectory: false)
    }
}
