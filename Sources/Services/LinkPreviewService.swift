import Foundation

struct LinkMetadata {
    let url: URL
    let host: String
    let title: String
    let description: String?
}

/// Mengambil metadata pratinjau link secara ringan dan asynchronous untuk iOS 12.
final class LinkPreviewService {

    static let shared = LinkPreviewService()

    private let cache = NSCache<NSString, LinkMetadataBox>()
    private var inFlight: [String: [(LinkMetadata?) -> Void]] = [:]
    private let lock = NSLock()
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private final class LinkMetadataBox: NSObject {
        let value: LinkMetadata?
        init(_ value: LinkMetadata?) {
            self.value = value
        }
    }

    private init() {
        cache.countLimit = 150
    }

    func firstURL(in text: String) -> URL? {
        return urlMatches(in: text).first?.0
    }

    func urlMatches(in text: String) -> [(URL, NSRange)] {
        guard !text.isEmpty, let detector = Self.linkDetector else {
            return []
        }
        let range = NSRange(location: 0, length: text.utf16.count)
        let matches = detector.matches(in: text, options: [], range: range)
        var results: [(URL, NSRange)] = []
        for match in matches {
            if let url = match.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                results.append((url, match.range))
            }
        }
        return results
    }

    func cachedMetadata(for url: URL) -> LinkMetadata? {
        return cache.object(forKey: url.absoluteString as NSString)?.value
    }

    func fetchMetadata(for url: URL, completion: @escaping (LinkMetadata?) -> Void) {
        let key = url.absoluteString as NSString
        if let boxed = cache.object(forKey: key) {
            completion(boxed.value)
            return
        }

        lock.lock()
        if inFlight[url.absoluteString] != nil {
            inFlight[url.absoluteString]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[url.absoluteString] = [completion]
        lock.unlock()

        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4.0)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 12_5_7 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-32767", forHTTPHeaderField: "Range")

        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            var parsed: LinkMetadata?
            if let data = data,
               let mime = response?.mimeType?.lowercased(),
               mime.contains("html") || mime.contains("xhtml") {
                // Batasi parsing ke 64 KB awal agar hemat CPU/RAM di iPhone 5s
                let headData = data.prefix(65536)
                if let html = String(data: headData, encoding: .utf8) ?? String(data: headData, encoding: .ascii) {
                    parsed = Self.parseHTML(html, url: url)
                }
            }

            self?.cache.setObject(LinkMetadataBox(parsed), forKey: key)

            self?.lock.lock()
            let callbacks = self?.inFlight.removeValue(forKey: url.absoluteString) ?? []
            self?.lock.unlock()

            DispatchQueue.main.async {
                for cb in callbacks {
                    cb(parsed)
                }
            }
        }.resume()
    }

    private static func parseHTML(_ html: String, url: URL) -> LinkMetadata? {
        let ogTitle = extractMeta(html: html, attr: "property", key: "og:title")
            ?? extractMeta(html: html, attr: "name", key: "twitter:title")
            ?? extractTitleTag(html: html)

        guard let rawTitle = ogTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty else {
            return nil
        }

        let ogDesc = extractMeta(html: html, attr: "property", key: "og:description")
            ?? extractMeta(html: html, attr: "name", key: "description")

        return LinkMetadata(
            url: url,
            host: url.host ?? url.absoluteString,
            title: decodeEntities(rawTitle),
            description: ogDesc.map { decodeEntities($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        )
    }

    private static func extractMeta(html: String, attr: String, key: String) -> String? {
        let patterns = [
            "<meta[^>]*\(attr)=[\"']\(NSRegularExpression.escapedPattern(for: key))[\"'][^>]*content=[\"']([^\"']+)[\"'][^>]*>",
            "<meta[^>]*content=[\"']([^\"']+)[\"'][^>]*\(attr)=[\"']\(NSRegularExpression.escapedPattern(for: key))[\"'][^>]*>"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: html.utf16.count)),
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range])
            }
        }
        return nil
    }

    private static func extractTitleTag(html: String) -> String? {
        let pattern = "<title[^>]*>([^<]+)</title>"
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: html.utf16.count)),
           let range = Range(match.range(at: 1), in: html) {
            return String(html[range])
        }
        return nil
    }

    private static func decodeEntities(_ str: String) -> String {
        return str
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
