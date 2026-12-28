//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared

enum LibraryError: Error {
    case publicationIsNotValid
    case bookNotFound
    case bookDeletionFailed(Error?)
    case importFailed(Error)
    case importsFailed([String])
    case publicationIsRestricted(Error)
    case openFailed(Error)
    case downloadFailed(Error?)
    case bookLimitReached
}

extension LibraryError: LocalizedError {
    var errorDescription: String? { userError().message }

    var analyticsCode: String {
        switch self {
        case .publicationIsNotValid:
            return "publication_not_valid"
        case .bookNotFound:
            return "book_not_found"
        case .bookDeletionFailed:
            return "book_deletion_failed"
        case let .importFailed(error):
            return "import_failed:\(Self.underlyingAnalyticsTag(error))"
        case .importsFailed:
            return "imports_failed"
        case let .publicationIsRestricted(error):
            return "publication_restricted:\(Self.underlyingAnalyticsTag(error))"
        case let .openFailed(error):
            return "open_failed:\(Self.underlyingAnalyticsTag(error))"
        case let .downloadFailed(error):
            return error.map { "download_failed:\(Self.underlyingAnalyticsTag($0))" } ?? "download_failed"
        case .bookLimitReached:
            return "book_limit_reached"
        }
    }

    static func analyticsCode(for error: Error) -> String {
        if let libraryError = error as? LibraryError {
            return libraryError.analyticsCode
        }
        return underlyingAnalyticsTag(error)
    }

    private static func underlyingAnalyticsTag(_ error: Error) -> String {
        if let libraryError = error as? LibraryError {
            return libraryError.analyticsCode
        }
        let nsError = error as NSError
        let standardDomains: Set<String> = [
            NSCocoaErrorDomain,
            NSURLErrorDomain,
            NSPOSIXErrorDomain,
            NSOSStatusErrorDomain,
        ]
        if standardDomains.contains(nsError.domain) {
            return "\(nsError.domain).\(nsError.code)"
        }
        return String(describing: type(of: error))
    }
}

extension LibraryError: UserErrorConvertible {
    func userError() -> UserError {
        UserError(cause: self) {
            switch self {
            case .publicationIsNotValid: return "library_error_publicationIsNotValid".localized
            case .bookNotFound: return "library_error_bookNotFound".localized
            case .importFailed: return "library_error_importFailed".localized
            case let .importsFailed(names):
                return "library_error_importsFailed".localized(names.formatted(.list(type: .and).locale(AppAppearancePreferences.locale)))
            case .openFailed: return "library_error_openFailed".localized
            case .downloadFailed: return "library_error_downloadFailed".localized
            case .bookLimitReached: return "library_error_bookLimitReached".localized(ProPurchaseManager.freeBookLimit)
            case .bookDeletionFailed: return "library_error_bookDeletionFailed".localized
            case let .publicationIsRestricted(error):
                return (error as? UserErrorConvertible)?.userError().message ?? "library_error_publicationIsRestricted".localized
            }
        }
    }
}
