import Darwin
import Foundation

/// Serves the bundled web build on 127.0.0.1 only. A real HTTP origin is
/// needed for fetch(), ES modules, WebAssembly streaming and browser storage;
/// a file:// or custom-scheme page does not provide all of them on iOS.
///
/// It also carries the routes the hosted website provides: `/__rbx_health`,
/// `/__rbx/<host>/<path>` (Roblox APIs), and `/__ios/stage` (files the app
/// saves through the Files app).
final class LocalWebServer {
    enum ServerError: LocalizedError {
        case socket(Int32)
        case bind(Int32)
        case listen(Int32)
        case name(Int32)

        var errorDescription: String? {
            switch self {
            case .socket(let code):
                return "socket() failed: \(LocalWebServer.errorText(code))"
            case .bind(let code):
                return "bind() failed: \(LocalWebServer.errorText(code))"
            case .listen(let code):
                return "listen() failed: \(LocalWebServer.errorText(code))"
            case .name(let code):
                return "getsockname() failed: \(LocalWebServer.errorText(code))"
            }
        }
    }

    private struct HTTPRequest {
        let method: String
        let target: String
        let headers: [String: String]
        let body: Data
    }

    private enum ReadResult {
        case request(HTTPRequest)
        case tooLarge
        case malformed
    }

    private let root: URL
    private let rootPath: String
    private let stagingRoot: URL
    private let proxy = RobloxProxy()
    private let acceptQueue = DispatchQueue(label: "org.rustudio.localweb.accept")
    private let workQueue = DispatchQueue(
        label: "org.rustudio.localweb.work",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let stateLock = NSLock()
    private var listenFD: Int32 = -1
    private var running = false
    private(set) var port: UInt16 = 0

    private static let maxRequestBytes = 512 * 1024 * 1024

    /// The app always serves from this loopback port. WebKit keys
    /// localStorage, IndexedDB and CacheStorage by origin (scheme, host and
    /// port), so a fixed port keeps downloaded Studio content, accounts and
    /// settings on the iPad between launches.
    static let stablePort: UInt16 = 8088

    private let preferredPort: UInt16?

    init(root: URL, stagingRoot: URL? = nil, preferredPort: UInt16? = nil) {
        let standardized = root.standardizedFileURL
        self.root = standardized
        self.rootPath = standardized.path
        self.stagingRoot = (stagingRoot ?? Self.defaultStagingRoot()).standardizedFileURL
        if let preferredPort, preferredPort > 0 {
            self.preferredPort = preferredPort
        } else {
            self.preferredPort = nil
        }
    }

    deinit {
        stop()
    }

    func start() throws -> UInt16 {
        if isRunning { return port }
        prepareStaging()
        return try bindAndListen(on: preferredPort ?? 0)
    }

    /// Binds and listens. Requesting 0 lets the system pick a port; the app
    /// passes `stablePort` so the page origin does not change.
    private func bindAndListen(on requestedPort: UInt16) throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ServerError.socket(errno) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = requestedPort.bigEndian
        var loopback = in_addr()
        guard inet_pton(AF_INET, "127.0.0.1", &loopback) == 1 else {
            close(fd)
            throw ServerError.bind(EINVAL)
        }
        addr.sin_addr = loopback

        let bindResult = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw ServerError.bind(code)
        }

        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw ServerError.listen(code)
        }

        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard nameResult == 0 else {
            let code = errno
            close(fd)
            throw ServerError.name(code)
        }

        port = UInt16(bigEndian: bound.sin_port)
        stateLock.lock()
        listenFD = fd
        running = true
        stateLock.unlock()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(fd)
        }
        return port
    }

    func stop() {
        stateLock.lock()
        running = false
        let fd = listenFD
        listenFD = -1
        stateLock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running
    }

    private func acceptLoop(_ fd: Int32) {
        while isRunning {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                if !isRunning { break }
                usleep(10_000)
                continue
            }
            workQueue.async { [weak self] in
                self?.handle(client)
            }
        }
    }

    private func handle(_ fd: Int32) {
        defer { close(fd) }
        setNoSigPipe(fd)
        setTimeout(fd, seconds: 30)

        switch readRequest(fd) {
        case .tooLarge:
            respond(
                fd,
                status: 413,
                reason: "Payload Too Large",
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Payload Too Large\n".utf8),
                headOnly: false
            )
        case .malformed:
            respond(
                fd,
                status: 400,
                reason: "Bad Request",
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Bad Request\n".utf8),
                headOnly: false
            )
        case .request(let request):
            route(fd, request)
        }
    }

    private func route(_ fd: Int32, _ request: HTTPRequest) {
        let path = Self.path(of: request.target)

        if path == "/__rbx_health" {
            if request.method == "OPTIONS" {
                respond(
                    fd,
                    status: 204,
                    reason: "No Content",
                    headers: Self.corsHeaders,
                    body: Data(),
                    headOnly: false
                )
                return
            }
            respond(
                fd,
                status: 200,
                reason: "OK",
                headers: [
                    "Content-Type": "text/plain; charset=utf-8",
                    "Cache-Control": "no-store",
                ],
                body: Data("ok\n".utf8),
                headOnly: request.method == "HEAD"
            )
            return
        }

        if path.hasPrefix("/__rbx/") {
            let allowed = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]
            guard allowed.contains(request.method) else {
                respond(
                    fd,
                    status: 405,
                    reason: "Method Not Allowed",
                    headers: Self.corsHeaders,
                    body: Data("Method Not Allowed\n".utf8),
                    headOnly: false
                )
                return
            }
            if request.method == "OPTIONS" {
                respond(
                    fd,
                    status: 204,
                    reason: "No Content",
                    headers: Self.corsHeaders,
                    body: Data(),
                    headOnly: false
                )
                return
            }

            let result = proxy.handle(
                method: request.method,
                target: request.target,
                headers: request.headers,
                body: request.body
            )
            var headers = result.headers
            for (name, value) in Self.corsHeaders {
                headers[name] = value
            }
            respond(
                fd,
                status: result.status,
                reason: Self.reason(for: result.status),
                headers: headers,
                body: result.body,
                headOnly: request.method == "HEAD"
            )
            return
        }

        if path.hasPrefix("/__rbx_ws/") {
            respond(
                fd,
                status: 501,
                reason: "Not Implemented",
                headers: [
                    "Content-Type": "text/plain; charset=utf-8",
                    "Cache-Control": "no-store",
                ],
                body: Data("WebSocket relay is not available in the app.\n".utf8),
                headOnly: false
            )
            return
        }

        if path == "/__diag" && request.method == "POST" {
            respond(
                fd,
                status: 204,
                reason: "No Content",
                headers: [:],
                body: Data(),
                headOnly: false
            )
            return
        }

        if path == "/__ios/stage" {
            handleStage(fd, request)
            return
        }

        guard request.method == "GET" || request.method == "HEAD" else {
            respond(
                fd,
                status: 405,
                reason: "Method Not Allowed",
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Method Not Allowed\n".utf8),
                headOnly: false
            )
            return
        }

        guard let file = resolve(request.target),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            respond(
                fd,
                status: 404,
                reason: "Not Found",
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Not Found\n".utf8),
                headOnly: request.method == "HEAD"
            )
            return
        }

        respond(
            fd,
            status: 200,
            reason: "OK",
            headers: [
                "Content-Type": Self.mimeType(for: file.pathExtension),
                "Cache-Control": "no-cache",
            ],
            body: data,
            headOnly: request.method == "HEAD"
        )
    }

    /// Writes one file into the app's staging folder and returns its token.
    /// The app then offers that file through `UIDocumentPickerViewController`.
    private func handleStage(_ fd: Int32, _ request: HTTPRequest) {
        guard request.method == "POST" else {
            respond(
                fd,
                status: 405,
                reason: "Method Not Allowed",
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Method Not Allowed\n".utf8),
                headOnly: false
            )
            return
        }

        let components = URLComponents(string: "http://127.0.0.1" + request.target)
        let rawName = components?.queryItems?.first(where: { $0.name == "name" })?.value
        var name = (rawName ?? "file.bin")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        name = name.components(separatedBy: .controlCharacters).joined()
        if name.isEmpty || name == "." || name == ".." {
            name = "file.bin"
        }

        let token = UUID().uuidString
            .replacingOccurrences(of: "-", with: "")
            .lowercased()
        let directory = stagingRoot.appendingPathComponent(token, isDirectory: true)
        let file = directory.appendingPathComponent(name)

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try request.body.write(to: file, options: .atomic)
        } catch {
            respond(
                fd,
                status: 500,
                reason: "Internal Server Error",
                headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data("Could not stage the file.\n".utf8),
                headOnly: false
            )
            return
        }

        respond(
            fd,
            status: 200,
            reason: "OK",
            headers: [
                "Content-Type": "text/plain; charset=utf-8",
                "Cache-Control": "no-store",
            ],
            body: Data(token.utf8),
            headOnly: false
        )
    }

    static func defaultStagingRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("RustudioStaging", isDirectory: true)
    }

    /// The file `handleStage` wrote, after checking the token and file name.
    static func stagedFile(token: String, name: String) -> URL? {
        let cleanToken = token.lowercased()
        guard !cleanToken.isEmpty,
              cleanToken.count <= 40,
              cleanToken.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        var cleanName = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        cleanName = cleanName.components(separatedBy: .controlCharacters).joined()
        guard !cleanName.isEmpty, cleanName != ".", cleanName != ".." else {
            return nil
        }
        return defaultStagingRoot()
            .appendingPathComponent(cleanToken, isDirectory: true)
            .appendingPathComponent(cleanName)
    }

    private func prepareStaging() {
        let manager = FileManager.default
        try? manager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        guard let items = try? manager.contentsOfDirectory(
            at: stagingRoot,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-86_400)
        for item in items {
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = values?.contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? manager.removeItem(at: item)
            }
        }
    }

    private func readRequest(_ fd: Int32) -> ReadResult {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let terminator = Data("\r\n\r\n".utf8)
        var headerEnd: Range<Data.Index>?

        while data.count <= 128 * 1024 {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
            if let range = data.range(of: terminator) {
                headerEnd = range
                break
            }
        }
        guard let headerEnd else { return .malformed }

        let head = String(decoding: data[..<headerEnd.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let fields = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 2 else { return .malformed }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon])
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            let value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            headers[name] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        guard contentLength >= 0 else { return .malformed }
        guard contentLength <= Self.maxRequestBytes else { return .tooLarge }

        var body = Data(data[headerEnd.upperBound...])
        while body.count < contentLength {
            let want = min(buffer.count, contentLength - body.count)
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, want) }
            if count <= 0 { break }
            body.append(contentsOf: buffer[0..<count])
        }
        guard body.count >= contentLength else { return .malformed }
        if body.count > contentLength {
            body = Data(body.prefix(contentLength))
        }

        return .request(
            HTTPRequest(
                method: String(fields[0]).uppercased(),
                target: String(fields[1]),
                headers: headers,
                body: body
            )
        )
    }

    private func resolve(_ target: String) -> URL? {
        let pathPart = target
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? "/"
        guard let decoded = pathPart.removingPercentEncoding,
              !decoded.contains("\0") else {
            return nil
        }

        var relative = decoded
        while relative.hasPrefix("/") { relative.removeFirst() }
        if relative.isEmpty { relative = "index.html" }

        let parts = relative
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        guard !parts.contains(where: {
            $0 == "." || $0 == ".." || $0.contains("\\") || $0.contains(":")
        }) else {
            return nil
        }

        var file = root
        for part in parts {
            file.appendPathComponent(part)
        }
        file = file.standardizedFileURL

        guard file.path == rootPath || file.path.hasPrefix(rootPath + "/") else {
            return nil
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else {
            return nil
        }
        if isDirectory.boolValue {
            file.appendPathComponent("index.html")
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                return nil
            }
        }
        return file
    }

    private func respond(
        _ fd: Int32,
        status: Int,
        reason: String,
        headers: [String: String],
        body: Data,
        headOnly: Bool
    ) {
        var merged = headers
        if merged["Content-Type"] == nil {
            merged["Content-Type"] = "application/octet-stream"
        }
        if merged["Cache-Control"] == nil {
            merged["Cache-Control"] = "no-store"
        }
        merged["Content-Length"] = "\(body.count)"
        merged["Connection"] = "close"
        merged["X-Content-Type-Options"] = "nosniff"
        merged["Access-Control-Allow-Origin"] = "*"

        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        for (name, value) in merged {
            header += "\(name): \(value)\r\n"
        }
        header += "\r\n"

        writeAll(fd, Data(header.utf8))
        if !headOnly {
            writeAll(fd, body)
        }
    }

    private func writeAll(_ fd: Int32, _ data: Data) {
        guard !data.isEmpty else { return }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return
            }
            var offset = 0
            while offset < data.count {
                let count = write(fd, base + offset, data.count - offset)
                if count > 0 {
                    offset += count
                    continue
                }
                if count < 0 && errno == EINTR { continue }
                return
            }
        }
    }

    private func setTimeout(_ fd: Int32, seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(
            fd,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )
        setsockopt(
            fd,
            SOL_SOCKET,
            SO_SNDTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )
    }

    private func setNoSigPipe(_ fd: Int32) {
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    private static func path(of target: String) -> String {
        target
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? "/"
    }

    private static let corsHeaders: [String: String] = [
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Methods": "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS",
        "Access-Control-Allow-Headers":
            "Content-Type, Accept, x-csrf-token, x-rbx-cookie, x-rbx-user-agent, robloxctx-authenticated-userid, roblox-place-id, roblox-universe-id, requester, playercount, rbx-use-universe-rate-limiting, content-md5, if-match, if-none-match, roblox-object-attributes, roblox-object-userids",
        "Access-Control-Expose-Headers":
            "x-csrf-token, x-rbx-set-cookie, rblx-challenge-id, etag, content-md5, retry-after, roblox-assetversionnumber, roblox-object-version-id, roblox-object-created-time, roblox-object-version-created-time, roblox-object-attributes, roblox-object-userids",
        "Access-Control-Max-Age": "86400",
    ]

    private static func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 201: return "Created"
        case 202: return "Accepted"
        case 204: return "No Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 307: return "Temporary Redirect"
        case 308: return "Permanent Redirect"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Content"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return "OK"
        }
    }

    private static func mimeType(for pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html", "htm":
            return "text/html; charset=utf-8"
        case "js", "mjs":
            return "text/javascript; charset=utf-8"
        case "css":
            return "text/css; charset=utf-8"
        case "wasm":
            return "application/wasm"
        case "json", "map":
            return "application/json; charset=utf-8"
        case "webmanifest":
            return "application/manifest+json; charset=utf-8"
        case "png":
            return "image/png"
        case "jpg", "jpeg":
            return "image/jpeg"
        case "svg":
            return "image/svg+xml"
        case "ico":
            return "image/x-icon"
        case "ttf":
            return "font/ttf"
        case "otf":
            return "font/otf"
        case "woff":
            return "font/woff"
        case "woff2":
            return "font/woff2"
        case "mp3":
            return "audio/mpeg"
        case "ogg":
            return "audio/ogg"
        case "wav":
            return "audio/wav"
        case "gz":
            return "application/gzip"
        default:
            return "application/octet-stream"
        }
    }

    fileprivate static func errorText(_ code: Int32) -> String {
        String(cString: strerror(code))
    }
}
