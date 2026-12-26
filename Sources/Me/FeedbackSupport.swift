import Foundation
import UIKit

struct FeedbackPayload: Equatable, Encodable {
    let message: String
    let appVersion: String
    let osVersion: String
}

enum FeedbackValidationError: Error, Equatable { case emptyMessage, messageTooLong }

struct FeedbackPayloadBuilder {
    static let maximumMessageLength = 2_000

    var appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    var osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString

    static func messageLength(_ message: String) -> Int { message.unicodeScalars.count }

    func build(message: String) throws -> FeedbackPayload {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FeedbackValidationError.emptyMessage }
        guard Self.messageLength(message) <= Self.maximumMessageLength else { throw FeedbackValidationError.messageTooLong }
        return FeedbackPayload(message: trimmed, appVersion: appVersion, osVersion: osVersion)
    }
}

enum FeedbackSubmissionError: Error, Equatable {
    case networkFailure, messageTooLong, rateLimited, rejected

    var localizationKey: String {
        switch self {
        case .networkFailure: return "feedback_network_failure"
        case .messageTooLong: return "feedback_message_too_long"
        case .rateLimited: return "feedback_rate_limited"
        case .rejected: return "feedback_rejected"
        }
    }
}

struct FeedbackSubmissionService {
    var session: URLSession = .shared
    private static let direct = URL(string: "https://beforeshow-d2g0gv0zz4cc249dc-1312569550.ap-shanghai.app.tcloudbase.com/pagepilotFeedback")!
    private static let mailWorker = URL(string: "https://pagepilot-feedback.panyang20020203.workers.dev/pagepilotFeedback")!
    var regionCode: String? = Locale.current.region?.identifier

    // Never fail over between destinations. Only the mainland service stores feedback in CloudBase.
    var endpoint: URL { regionCode?.uppercased() == "CN" ? Self.direct : Self.mailWorker }

    /// Silently pre-warms DNS, TLS connection pooling, and serverless cold start while the user types.
    func warmUp() {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "OPTIONS"
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let task = session.dataTask(with: request) { _, _, _ in }
        task.priority = URLSessionTask.lowPriority
        task.resume()
    }

    @MainActor
    func submit(_ payload: FeedbackPayload) async throws {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 12
        request.httpBody = try JSONEncoder().encode(RequestBody(
            appInstanceId: UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString,
            appSignature: "pagepilot-app-signature-v1",
            message: payload.message,
            appVersion: payload.appVersion,
            osVersion: payload.osVersion
        ))

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw FeedbackSubmissionError.networkFailure
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let result = try? JSONDecoder().decode(ResponseBody.self, from: data) else {
            throw FeedbackSubmissionError.rejected
        }
        guard result.ok else {
            switch result.error?.code {
            case "MESSAGE_TOO_LONG": throw FeedbackSubmissionError.messageTooLong
            case "RATE_LIMITED": throw FeedbackSubmissionError.rateLimited
            default: throw FeedbackSubmissionError.rejected
            }
        }
    }

    private struct RequestBody: Encodable {
        let appInstanceId, appSignature, message, appVersion, osVersion: String
    }

    private struct ResponseBody: Decodable {
        let ok: Bool
        let error: BackendError?
        struct BackendError: Decodable { let code: String }
    }
}

/// Email route for feedback that needs a reply, screenshots, or file attachments.
enum FeedbackEmail {
    static let address = "return_panyang@163.com"

    static func mailtoURL(message: String, bundle: Bundle = .main) -> URL? {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let device = UIDevice.current
        let body = [
            message.trimmingCharacters(in: .whitespacesAndNewlines),
            "",
            "—",
            "\(meL10n("feedback_body_device_info")): \(device.model), \(device.systemName) \(device.systemVersion), PagePilot \(version) (\(build))",
        ].joined(separator: "\n")
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [
            URLQueryItem(name: "subject", value: meL10n("feedback_subject_other")),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }
}
