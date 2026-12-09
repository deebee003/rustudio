import Foundation

/// A `/__rbx/<host>/<path>` relay for Roblox HTTP APIs, matching the hosted
/// Cloudflare Worker (`proxy/src/worker.js`) and `scripts/serve-web.mjs`.
///
/// The page runs on `http://127.0.0.1:<port>`, so Roblox APIs are reached from
/// the app itself. That keeps Quick Sign-in's source IP consistent and lets
/// `.ROBLOSECURITY` cookies and CSRF tokens work without a public website.
final class RobloxProxy: NSObject, URLSessionTaskDelegate {
    struct Response {
        let status: Int
        let headers: [String: String]
        let body: Data
    }

    private static let allowedRequestHeaders = [
        "accept",
        "content-type",
        "x-csrf-token",
        "robloxctx-authenticated-userid",
        "roblox-place-id",
        "roblox-universe-id",
        "requester",
        "playercount",
        "rbx-use-universe-rate-limiting",
        "content-md5",
        "if-match",
        "if-none-match",
    ]

    private static let forwardedResponseHeaders = [
        "content-type",
        "x-csrf-token",
        "rblx-challenge-id",
        "roblox-assetversionnumber",
        "etag",
        "content-md5",
        "retry-after",
    ]

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func handle(method: String, target: String, headers: [String: String], body: Data) -> Response {
        let prefix = "/__rbx/"
        guard target.hasPrefix(prefix) else {
            return Self.text(404, "Not found")
        }
        let rest = String(target.dropFirst(prefix.count))
        guard let url = URL(string: "https://" + rest),
              let host = url.host?.lowercased(),
              Self.isAllowedHost(host),
              url.path.hasPrefix("/"),
              url.port == nil || url.port == 443 else {
            return Self.text(403, "Disallowed proxy host")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60

        let rawUserAgent = Self.clean(headers["x-rbx-user-agent"])
        let userAgent: String
        if rawUserAgent.hasPrefix("RobloxStudio/WinInet") || rawUserAgent.hasPrefix("Roblox/WinInet") {
            userAgent = String(rawUserAgent.prefix(180))
        } else if host == "gamejoin.roblox.com" || host == "gamepersistence.roblox.com" {
            userAgent = "RobloxStudio/WinInet"
        } else {
            userAgent = "Roblox/WinInet"
        }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let accept = Self.clean(headers["accept"])
        request.setValue(accept.isEmpty ? "*/*" : accept, forHTTPHeaderField: "Accept")

        for name in Self.allowedRequestHeaders
        where name != "accept" && name != "x-csrf-token" && name != "content-type" {
            if let value = headers[name], !value.isEmpty {
                request.setValue(Self.clean(value), forHTTPHeaderField: name)
            }
        }
        if let contentType = headers["content-type"], !contentType.isEmpty {
            request.setValue(Self.clean(contentType), forHTTPHeaderField: "Content-Type")
        }
        if let csrf = headers["x-csrf-token"], !csrf.isEmpty {
            request.setValue(Self.clean(csrf), forHTTPHeaderField: "x-csrf-token")
        }
        for (name, value) in headers where name.hasPrefix("roblox-object-") {
            request.setValue(Self.clean(value), forHTTPHeaderField: name)
        }

        var cookie = Self.clean(headers["x-rbx-cookie"])
        if cookie.hasPrefix(".ROBLOSECURITY=") {
            cookie.removeFirst(".ROBLOSECURITY=".count)
        }
        if let semicolon = cookie.firstIndex(of: ";") {
            cookie = String(cookie[..<semicolon])
        }
        cookie = cookie.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cookie.isEmpty {
            request.setValue(".ROBLOSECURITY=\(cookie)", forHTTPHeaderField: "Cookie")
        }

        if method != "GET" && method != "HEAD" {
            request.httpBody = body
        }

        var result: Response?
        let semaphore = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            guard let http = response as? HTTPURLResponse else {
                let message = error?.localizedDescription ?? "no response"
                result = Self.text(502, "Roblox proxy error: \(message)")
                return
            }

            var outHeaders: [String: String] = [:]
            for name in Self.forwardedResponseHeaders {
                if let value = http.value(forHTTPHeaderField: name), !value.isEmpty {
                    outHeaders[name] = value
                }
            }
            for (rawName, rawValue) in http.allHeaderFields {
                let name = String(describing: rawName).lowercased()
                if name.hasPrefix("roblox-object-"), let value = rawValue as? String {
                    outHeaders[name] = value
                }
            }
            if let setCookie = Self.robloSecurity(from: http) {
                outHeaders["x-rbx-set-cookie"] = setCookie
            }
            outHeaders["Cache-Control"] = "no-store"

            result = Response(
                status: http.statusCode,
                headers: outHeaders,
                body: method == "HEAD" ? Data() : (data ?? Data())
            )
        }
        task.resume()

        if semaphore.wait(timeout: .now() + 120) == .timedOut {
            task.cancel()
            return Self.text(504, "Roblox proxy timeout")
        }
        return result ?? Self.text(502, "Roblox proxy error")
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let newURL = request.url,
              let newHost = newURL.host?.lowercased(),
              Self.isAllowedHost(newHost) else {
            completionHandler(nil)
            return
        }

        var next = request
        let originalHost = task.originalRequest?.url?.host?.lowercased() ?? ""
        if newHost != originalHost {
            // Asset downloads redirect from *.roblox.com to *.rbxcdn.com; the
            // session cookie must not follow the redirect to the CDN.
            next.setValue(nil, forHTTPHeaderField: "Cookie")
        } else if let cookie = task.originalRequest?.value(forHTTPHeaderField: "Cookie") {
            next.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let userAgent = task.originalRequest?.value(forHTTPHeaderField: "User-Agent") {
            next.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        completionHandler(next)
    }

    private static func isAllowedHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253 else { return false }
        let lower = host.lowercased()
        guard lower.hasSuffix(".roblox.com") || lower.hasSuffix(".rbxcdn.com") else {
            return false
        }
        return lower.split(separator: ".").allSatisfy { label in
            !label.isEmpty && label.utf8.allSatisfy { byte in
                (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 122) || byte == 45
            }
        }
    }

    private static func clean(_ value: String?) -> String {
        guard let value else { return "" }
        return value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func robloSecurity(from response: HTTPURLResponse) -> String? {
        var cookies: [String] = []
        if let value = response.value(forHTTPHeaderField: "Set-Cookie") {
            cookies.append(value)
        }
        for (name, value) in response.allHeaderFields
        where String(describing: name).caseInsensitiveCompare("Set-Cookie") == .orderedSame {
            if let value = value as? String, !cookies.contains(value) {
                cookies.append(value)
            }
        }
        let raw = cookies.joined(separator: ", ")
        guard !raw.isEmpty else { return nil }
        let pattern = #"\.ROBLOSECURITY=([^;,\s]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let text = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: text.length))
        guard let last = matches.last, last.range(at: 1).location != NSNotFound else {
            return nil
        }
        return text.substring(with: last.range(at: 1))
    }

    private static func text(_ status: Int, _ message: String) -> Response {
        Response(
            status: status,
            headers: [
                "Content-Type": "text/plain; charset=utf-8",
                "Cache-Control": "no-store",
            ],
            body: Data((message + "\n").utf8)
        )
    }
}
