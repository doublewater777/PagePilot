//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumGCDWebServer

/// Lightweight local HTTP server serving a browser drag-and-drop upload page for WiFi transfer.
final class WiFiTransferServer {
    private var server: ReadiumGCDWebServer?
    private var sessionToken: String?

    private static let maxUploadBytes = 200 * 1024 * 1024
    private static let allowedFileExtensions: Set<String> = [
        "epub", "pdf", "cbz", "mobi", "azw", "azw3", "prc", "lcpdf", "webpub", "audiobook", "lcpa", "lcpl", "zip", "txt", "md", "markdown",
    ]

    var onFileUploaded: (@MainActor (URL) async throws -> Void)?

    @discardableResult
    func start() throws -> String {
        if let server, server.isRunning { return displayURL(port: server.port) ?? "" }

        let token = String(format: "%06d", Int.random(in: 0...999_999))
        sessionToken = token

        let webServer = ReadiumGCDWebServer()
        webServer.addHandler(forMethod: "GET", path: "/\(token)", request: ReadiumGCDWebServerRequest.self) { [weak self] _ in
            self.flatMap { ReadiumGCDWebServerDataResponse(html: $0.uploadPageHTML()) }
        }
        webServer.addHandler(forMethod: "POST", path: "/\(token)/upload", request: ReadiumGCDWebServerMultiPartFormRequest.self) { [weak self] request, complete in
            Task { complete(await self?.handleUpload(request: request)) }
        }

        try webServer.start(options: [
            ReadiumGCDWebServerOption_Port: 0,
            ReadiumGCDWebServerOption_BonjourName: "PagePilot",
            ReadiumGCDWebServerOption_AutomaticallySuspendInBackground: false,
        ])
        self.server = webServer
        return displayURL(port: webServer.port) ?? ""
    }

    func stop() {
        server?.stop()
        server = nil
        sessionToken = nil
    }

    var isRunning: Bool { server?.isRunning ?? false }
    var serverURL: String? {
        guard let server, server.isRunning else { return nil }
        return displayURL(port: server.port)
    }

    // MARK: - Upload Handling

    private func handleUpload(request: ReadiumGCDWebServerRequest?) async -> ReadiumGCDWebServerResponse? {
        guard let multipart = request as? ReadiumGCDWebServerMultiPartFormRequest else {
            return jsonResponse(["success": false, "uploaded": [], "failed": [], "errors": ["request": "Invalid upload request"]], statusCode: 400)
        }

        var uploadedFiles: [String] = []
        var failedFiles: [String] = []
        var errors: [String: String] = [:]

        for file in multipart.files {
            let originalName = file.fileName
            let sanitized = originalName.sanitizedPathComponent
            let ext = (sanitized as NSString).pathExtension.lowercased()

            guard Self.allowedFileExtensions.contains(ext) else {
                failedFiles.append(originalName)
                errors[originalName] = "Unsupported file type"
                continue
            }

            let fileSize = ((try? FileManager.default.attributesOfItem(atPath: file.temporaryPath))?[.size] as? NSNumber)?.intValue ?? 0
            let isMarkdown = MarkdownToEPUBConverter.isMarkdownFileExtension(ext)
            let maxBytes = isMarkdown ? Int(MarkdownToEPUBConverter.maxMarkdownBytes) : Self.maxUploadBytes
            guard fileSize <= maxBytes else {
                failedFiles.append(originalName)
                errors[originalName] = isMarkdown ? "markdown_error_file_too_large".localized : "File is larger than 200 MB"
                continue
            }

            let directory = Paths.makeTemporaryURL().url
            let destination = directory.appendingPathComponent(sanitized)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: directory) }
                try FileManager.default.copyItem(atPath: file.temporaryPath, toPath: destination.path)
                guard let importFile = onFileUploaded else { throw CancellationError() }
                try await importFile(destination)
                uploadedFiles.append(originalName)
            } catch {
                failedFiles.append(originalName)
                errors[originalName] = UserError(error).message
            }
        }

        let statusCode = uploadedFiles.isEmpty && !failedFiles.isEmpty ? 400 : 200
        return jsonResponse(["success": failedFiles.isEmpty, "uploaded": uploadedFiles, "failed": failedFiles, "errors": errors], statusCode: statusCode)
    }

    // MARK: - Helpers

    private func displayURL(port: UInt) -> String? {
        guard let ip = Self.wifiIPAddress(), let sessionToken else { return nil }
        return "http://\(ip):\(port)/\(sessionToken)"
    }

    private func jsonResponse(_ object: [String: Any], statusCode: Int) -> ReadiumGCDWebServerResponse? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else {
            let fallback = ReadiumGCDWebServerDataResponse(data: Data(#"{"success":false,"error":"Invalid response"}"#.utf8), contentType: "application/json")
            fallback.statusCode = 500
            return fallback
        }
        let response = ReadiumGCDWebServerDataResponse(data: data, contentType: "application/json")
        response.statusCode = statusCode
        return response
    }

    static func wifiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard iface.ifa_addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: iface.ifa_name) == "en0" else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(iface.ifa_addr, socklen_t(iface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
            address = String(cString: hostname)
        }
        return address
    }

    // MARK: - HTML

    private struct PageStrings {
        let lang, title, subtitle, dropText, formats, uploading, done, failed, unknown, tip: String
    }

    private static let pageStrings: [String: PageStrings] = [
        "zh": PageStrings(
            lang: "zh-CN", title: "WiFi 传书", subtitle: "将文件从电脑传输到 PagePilot",
            dropText: "拖拽文件到这里，或点击选择文件", formats: "支持 EPUB、PDF、CBZ、TXT、Markdown 等格式",
            uploading: "上传中...", done: "✓ 完成", failed: "✗ 失败", unknown: "✗ 未知",
            tip: "💡 提示：请确保电脑和手机连接同一个 WiFi 网络。传输完成后文件会自动出现在书架中。"
        ),
        "en": PageStrings(
            lang: "en", title: "WiFi Transfer", subtitle: "Transfer files from your computer to PagePilot",
            dropText: "Drag files here, or click to select", formats: "Supports EPUB, PDF, CBZ, TXT, Markdown and more",
            uploading: "Uploading...", done: "✓ Done", failed: "✗ Failed", unknown: "✗ Unknown",
            tip: "💡 Tip: Make sure your computer and device are on the same WiFi network. Files will appear on your bookshelf after transfer."
        ),
    ]

    private func uploadPageHTML() -> String {
        let langKey = String(AppAppearancePreferences.language.rawValue.prefix(2)).lowercased()
        let s = Self.pageStrings[langKey] ?? Self.pageStrings["en"]!

        return """
        <!DOCTYPE html>
        <html lang="\(s.lang)">
        <head>
            <meta charset="UTF-8"><meta name="viewport" content="width=device-width, initial-scale=1.0">
            <title>PagePilot - \(s.title)</title>
            <style>
                * { margin: 0; padding: 0; box-sizing: border-box; }
                body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f5f5f7; color: #1d1d1f; min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 20px; }
                .container { background: white; border-radius: 20px; padding: 40px; max-width: 560px; width: 100%; box-shadow: 0 4px 24px rgba(0,0,0,0.08); }
                h1 { font-size: 24px; font-weight: 700; margin-bottom: 8px; }
                .subtitle { color: #86868b; font-size: 15px; margin-bottom: 32px; }
                .drop-zone { border: 2px dashed #d2d2d7; border-radius: 16px; padding: 48px 24px; text-align: center; cursor: pointer; transition: all 0.2s; margin-bottom: 20px; }
                .drop-zone:hover, .drop-zone.dragover { border-color: #007aff; background: #f0f7ff; }
                .drop-zone .icon { font-size: 48px; margin-bottom: 12px; }
                .drop-zone p { color: #86868b; font-size: 15px; }
                .drop-zone .formats { font-size: 13px; color: #aeaeb2; margin-top: 8px; }
                input[type="file"] { display: none; }
                .file-list { list-style: none; margin-top: 16px; }
                .file-list li { padding: 12px 16px; background: #f5f5f7; border-radius: 10px; margin-bottom: 8px; display: flex; align-items: center; justify-content: space-between; font-size: 14px; }
                .file-list li .name { flex: 1; word-break: break-all; }
                .file-list li .status { margin-left: 12px; font-size: 13px; white-space: nowrap; }
                .status.uploading { color: #007aff; } .status.done { color: #34c759; } .status.error { color: #ff3b30; }
                .tip { margin-top: 24px; padding: 16px; background: #f0f7ff; border-radius: 12px; font-size: 13px; color: #555; line-height: 1.5; }
            </style>
        </head>
        <body>
            <div class="container">
                <h1>📚 \(s.title)</h1>
                <p class="subtitle">\(s.subtitle)</p>
                <div class="drop-zone" id="dropZone"><div class="icon">📁</div><p>\(s.dropText)</p><p class="formats">\(s.formats)</p></div>
                <input type="file" id="fileInput" multiple accept=".epub,.pdf,.cbz,.mobi,.azw,.azw3,.prc,.lcpdf,.webpub,.audiobook,.lcpa,.lcpl,.zip,.txt,.md,.markdown">
                <ul class="file-list" id="fileList"></ul>
                <div class="tip">\(s.tip)</div>
            </div>
            <script>
                const L10N = { uploading: '\(s.uploading)', done: '\(s.done)', failed: '\(s.failed)', unknown: '\(s.unknown)' };
                const dropZone = document.getElementById('dropZone'), fileInput = document.getElementById('fileInput'), fileList = document.getElementById('fileList');
                dropZone.addEventListener('click', () => fileInput.click());
                dropZone.addEventListener('dragover', (e) => { e.preventDefault(); dropZone.classList.add('dragover'); });
                dropZone.addEventListener('dragleave', () => { dropZone.classList.remove('dragover'); });
                dropZone.addEventListener('drop', (e) => { e.preventDefault(); dropZone.classList.remove('dragover'); handleFiles(e.dataTransfer.files); });
                fileInput.addEventListener('change', () => { handleFiles(fileInput.files); fileInput.value = ''; });
                function handleFiles(files) { for (const file of files) { uploadFile(file); } }
                function uploadFile(file) {
                    const li = document.createElement('li');
                    li.innerHTML = '<span class="name">' + file.name + '</span><span class="status uploading">' + L10N.uploading + '</span>';
                    fileList.prepend(li);
                    const status = li.querySelector('.status'), formData = new FormData();
                    formData.append('files', file, file.name);
                    fetch(window.location.pathname + '/upload', { method: 'POST', body: formData })
                        .then(r => r.json())
                        .then(data => {
                            if (data.failed && data.failed.includes(file.name)) {
                                status.textContent = (data.errors && data.errors[file.name]) || L10N.failed;
                                status.className = 'status error';
                            } else if (data.uploaded && data.uploaded.includes(file.name)) {
                                status.textContent = L10N.done;
                                status.className = 'status done';
                            } else {
                                status.textContent = L10N.unknown;
                                status.className = 'status error';
                            }
                        })
                        .catch(() => { status.textContent = L10N.failed; status.className = 'status error'; });
                }
            </script>
        </body>
        </html>
        """
    }
}
