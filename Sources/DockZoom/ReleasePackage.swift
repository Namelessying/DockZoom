import Foundation

enum UpdateSchedule {
    static func isDue(enabled: Bool, last: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        guard let last else { return true }
        let delta = now.timeIntervalSince(last)
        return delta < 0 || delta >= 24 * 3600
    }
}

struct DockRelease: Decodable {
    static let latestURL = URL(string: "https://api.github.com/repos/Namelessying/DockZoom/releases/latest")!
    struct Asset: Decodable {
        let name: String
        var browser_download_url: String
        var size: Int
    }

    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    var assets: [Asset]

    var version: String? {
        guard !draft, !prerelease else { return nil }
        let version = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ part in
            guard let value = UInt32(part) else { return false }
            return String(value) == part
        }) else { return nil }
        return version
    }

    func package(after current: String) -> ReleasePackage? {
        guard let version, UpdateChecker.isNewer(version, than: current) else { return nil }
        let root = "https://github.com/Namelessying/DockZoom/releases/download/\(tag_name)/"
        for name in ["DockZoom-\(version).dmg", "DockZoom-全套-\(version).dmg"] {
            guard let image = asset(name, root: root), image.size > 0, image.size <= 128 * 1024 * 1024,
                  let signature = asset(name + ".sig", root: root), (1...512).contains(signature.size),
                  let imageURL = URL(string: image.browser_download_url),
                  let signatureURL = URL(string: signature.browser_download_url) else { continue }
            return ReleasePackage(version: version, imageURL: imageURL, signatureURL: signatureURL,
                                  byteCount: image.size, signatureSize: signature.size)
        }
        return nil
    }

    private func asset(_ name: String, root: String) -> Asset? {
        let matches = assets.filter { $0.name == name && $0.browser_download_url.removingPercentEncoding == root + name }
        return matches.count == 1 ? matches[0] : nil
    }
}

struct ReleasePackage {
    let version: String
    let imageURL: URL
    let signatureURL: URL
    let byteCount: Int
    let signatureSize: Int

    func verify(_ image: Data, signature: Data, publicKey: Data) -> Bool {
        image.count == byteCount && signature.count <= 512 &&
            UpdateSignature.isValid(signature, for: image, version: version, publicKey: publicKey)
    }
}

/// Limit responses even when the remote host omits Content-Length. Only the
/// release API, GitHub and its official asset service are allowed on redirects.
final class ReleaseTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct RejectedResponse: LocalizedError {
        let status: Int
        var errorDescription: String? {
            if status == 429 { return "GitHub 请求过于频繁（HTTP 429），请稍后再试。" }
            return "GitHub 暂时无法提供更新（HTTP \(status)）。"
        }
    }

    private let limit: Int
    private let completion: (Result<Data, Error>) -> Void
    private var bytes = Data()
    private var rejection: Error?

    init(limit: Int, completion: @escaping (Result<Data, Error>) -> Void) {
        self.limit = limit
        self.completion = completion
    }

    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return ["api.github.com", "github.com", "release-assets.githubusercontent.com",
                "objects.githubusercontent.com", "github-releases.githubusercontent.com"].contains(host)
    }

    func start(_ url: URL) -> URLSessionDataTask {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("DockZoom/\(kDockZoomVersion)", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request)
        task.resume()
        return task
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.allowed(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if !Self.allowed(response.url) {
            rejection = URLError(.badURL)
        } else if let http = response as? HTTPURLResponse {
            if http.statusCode != 200 {
                rejection = RejectedResponse(status: http.statusCode)
            } else if response.expectedContentLength > Int64(limit) {
                rejection = URLError(.dataLengthExceedsMaximum)
            }
        } else {
            rejection = URLError(.badServerResponse)
        }
        completionHandler(rejection == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= limit - bytes.count else {
            rejection = URLError(.dataLengthExceedsMaximum)
            dataTask.cancel()
            return
        }
        bytes.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        let result = (rejection ?? error).map { Result<Data, Error>.failure($0) } ?? .success(bytes)
        DispatchQueue.main.async { self.completion(result) }
    }
}
