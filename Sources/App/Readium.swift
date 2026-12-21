//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumNavigator
import ReadiumShared
import ReadiumStreamer

final class Readium {
    lazy var httpClient: HTTPClient = DefaultHTTPClient()
    lazy var formatSniffer: FormatSniffer = DefaultFormatSniffer()
    lazy var assetRetriever = AssetRetriever(httpClient: httpClient)
    let contentProtections: [ContentProtection] = []

    lazy var publicationOpener = PublicationOpener(
        parser: DefaultPublicationParser(httpClient: httpClient, assetRetriever: assetRetriever, pdfFactory: DefaultPDFDocumentFactory()),
        contentProtections: contentProtections
    )
}

private extension Error {
    func userError(key: String) -> UserError { UserError(key.localized, cause: self) }
    func userError(wrapping inner: UserErrorConvertible) -> UserError { UserError(inner.userError().message, cause: self) }
}

extension ReadiumShared.ReadError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case let .access(error): return userError(wrapping: error)
        case .decoding: return userError(key: "error_decoding")
        case .outOfMemory, .unsupportedOperation: return userError(key: "error_read")
        case .cancelled: return userError(key: "error_cancelled")
        }
    }
}

extension ReadiumShared.AccessError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case let .http(error): return error.userError()
        case let .fileSystem(error): return error.userError()
        case .other: return userError(key: "error_read")
        }
    }
}

extension ReadiumShared.HTTPError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case let .errorResponse(response):
            switch response.status {
            case .notFound: return userError(key: "error_not_found")
            case .unauthorized, .forbidden: return userError(key: "error_forbidden")
            default: return userError(key: "error_network")
            }
        case let .fileSystem(error): return userError(wrapping: error)
        case .cancelled: return userError(key: "error_cancelled")
        case .malformedRequest, .malformedResponse, .timeout, .unreachable, .redirection, .security, .rangeNotSupported, .offline, .other:
            return userError(key: "error_network")
        }
    }
}

extension ReadiumShared.FileSystemError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .fileNotFound: return userError(key: "error_not_found")
        case .forbidden: return userError(key: "error_forbidden")
        case .outOfSpace: return userError(key: "error_out_of_space")
        case .io: return userError(key: "error_io")
        }
    }
}

extension ReadiumShared.AssetRetrieveError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .formatNotSupported: return userError(key: "reader_error_formatNotSupported")
        case let .reading(error): return userError(wrapping: error)
        }
    }
}

extension ReadiumShared.AssetRetrieveURLError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .schemeNotSupported: return userError(key: "reader_error_schemeNotSupported")
        case .formatNotSupported: return userError(key: "reader_error_formatNotSupported")
        case let .reading(error): return userError(wrapping: error)
        }
    }
}

extension ReadiumShared.SearchError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .publicationNotSearchable, .badQuery: return userError(key: "reader_error_search")
        case let .reading(error): return userError(wrapping: error)
        }
    }
}

extension ReadiumStreamer.PublicationOpenError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .formatNotSupported: return userError(key: "reader_error_formatNotSupported")
        case let .reading(error): return userError(wrapping: error)
        }
    }
}

extension ReadiumNavigator.NavigatorError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .copyForbidden: return userError(key: "reader_error_copyForbidden")
        }
    }
}

extension ReadiumNavigator.TTSError: UserErrorConvertible {
    func userError() -> UserError {
        switch self {
        case .languageNotSupported: return userError(key: "reader_error_tts_language_not_supported")
        case .other: return userError(key: "reader_error_tts")
        }
    }
}
