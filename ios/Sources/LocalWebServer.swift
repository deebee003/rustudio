import Darwin
import Foundation

/// Serves the bundled web build on 127.0.0.1 only. A real HTTP origin is
/// needed for fetch(), ES modules, WebAssembly streaming and browser storage;
/// a file:// or custom-scheme page does not provide all of them on iOS.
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

    private let root: URL
    private let rootPath: String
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

    init(root: URL) {
        let standardized = root.standardizedFileURL
        self.root = standardized
        self.rootPath = standardized.path
    }

    deinit {
        stop()
    }

    func start() throws -> UInt16 {
        if isRunning { return port }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ServerError.socket(errno) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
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

        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(
            fd,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &timeout,
            socklen_t(MemoryLayout<timeval>.size)
        )

        guard let request = readRequest(fd), let head = headerString(request) else {
            respond(
                fd,
                status: 400,
                reason: "Bad Request",
                contentType: "text/plain; charset=utf-8",
                body: Data("Bad Request\n".utf8),
                headOnly: false
            )
            return
        }

        let requestLine = head.components(separatedBy: "\r\n").first ?? ""
        let fields = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 2 else {
            respond(
                fd,
                status: 400,
                reason: "Bad Request",
                contentType: "text/plain; charset=utf-8",
                body: Data("Bad Request\n".utf8),
                headOnly: false
            )
            return
        }

        let method = String(fields[0]).uppercased()
        guard method == "GET" || method == "HEAD" else {
            respond(
                fd,
                status: 405,
                reason: "Method Not Allowed",
                contentType: "text/plain; charset=utf-8",
                body: Data("Method Not Allowed\n".utf8),
                headOnly: false
            )
            return
        }

        guard let file = resolve(String(fields[1])),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            respond(
                fd,
                status: 404,
                reason: "Not Found",
                contentType: "text/plain; charset=utf-8",
                body: Data("Not Found\n".utf8),
                headOnly: method == "HEAD"
            )
            return
        }

        respond(
            fd,
            status: 200,
            reason: "OK",
            contentType: Self.mimeType(for: file.pathExtension),
            body: data,
            headOnly: method == "HEAD"
        )
    }

    private func readRequest(_ fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        let terminator = Data("\r\n\r\n".utf8)
        while data.count < 64 * 1024 {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
            if data.range(of: terminator) != nil { break }
        }
        return data.isEmpty ? nil : data
    }

    private func headerString(_ data: Data) -> String? {
        guard let range = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        return String(decoding: data[..<range.lowerBound], as: UTF8.self)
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
        contentType: String,
        body: Data,
        headOnly: Bool
    ) {
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-cache\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Connection: close\r\n\r\n"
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

    private func setNoSigPipe(_ fd: Int32) {
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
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
