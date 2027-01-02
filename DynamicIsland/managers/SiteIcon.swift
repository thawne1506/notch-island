//
//  SiteIcon.swift
//  DynamicIsland
//
//  The logo of the site a browser plays from (YouTube, Netflix, Disney+),
//  shown small on the browser's icon beside the artwork. Read from the
//  site itself: the largest icon its home page names, or its favicon.
//  Nothing is bundled, and only the site's address is asked for.
//

import AppKit

enum SiteIcon {
    /// The sites whose logo is shown, by what plays.
    static let youTube = URL(string: "https://www.youtube.com/")!
    static let youTubeMusic = URL(string: "https://music.youtube.com/")!

    /// Icons fetched directly: from Europe an anonymous request for the
    /// site's page lands on Google's cookie consent page, whose icon is
    /// Google's.
    static let knownIcons: [String: URL] = [
        "music.youtube.com": URL(string: "https://music.youtube.com/img/favicon_144.png")!,
    ]

    static func site(for service: StreamingService) -> URL {
        switch service {
        case .netflix: return URL(string: "https://www.netflix.com/")!
        case .disneyPlus: return URL(string: "https://www.disneyplus.com/")!
        }
    }

    /// The icons a page names in its `<link rel="…icon…">` tags, largest
    /// first, resolved against `page`. An `apple-touch-icon` without a size
    /// counts as 180 points, a plain icon without one as 16.
    static func iconURLs(inHTML html: String, page: URL) -> [URL] {
        guard let linkTag = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        var found: [(url: URL, size: Int)] = []
        let range = NSRange(html.startIndex..., in: html)
        for match in linkTag.matches(in: html, range: range) {
            guard let tagRange = Range(match.range, in: html) else { continue }
            let tag = String(html[tagRange])
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  !rel.contains("mask-icon"),
                  let href = attribute("href", in: tag),
                  let url = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: page)?.absoluteURL,
                  url.scheme == "https" else { continue }
            let declared = attribute("sizes", in: tag)
                .flatMap { $0.lowercased().split(separator: "x").first }
                .flatMap { Int($0) }
            let size = declared ?? (rel.contains("apple-touch-icon") ? 180 : 16)
            found.append((url, size))
        }
        return found.sorted { $0.size > $1.size }.map(\.url)
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for group in 1...3 {
            if let range = Range(match.range(at: group), in: tag) { return String(tag[range]) }
        }
        return nil
    }
}

/// Fetches and keeps each site's logo for the session.
@MainActor
final class SiteIconStore: ObservableObject {
    static let shared = SiteIconStore()

    @Published private(set) var icons: [String: NSImage] = [:]
    private var asked: Set<String> = []

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
        ]
        return URLSession(configuration: configuration)
    }()

    private init() {}

    /// The site's logo once fetched.
    func icon(for site: URL) -> NSImage? {
        site.host.flatMap { icons[$0] }
    }

    /// Fetches the site's logo, once a session.
    func load(_ site: URL) async {
        guard let host = site.host, !asked.contains(host) else { return }
        asked.insert(host)
        await fetch(site, host: host)
    }

    private func fetch(_ site: URL, host: String) async {
        var candidates: [URL] = SiteIcon.knownIcons[host].map { [$0] } ?? []
        if candidates.isEmpty, let (data, response) = try? await session.data(from: site),
           // A redirect elsewhere (a consent page) names another site's icons.
           response.url?.host == host,
           let html = String(data: data.prefix(600_000), encoding: .utf8) {
            candidates = SiteIcon.iconURLs(inHTML: html, page: site)
        }
        if let favicon = URL(string: "/favicon.ico", relativeTo: site)?.absoluteURL {
            candidates.append(favicon)
        }
        for url in candidates.prefix(4) {
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = NSImage(data: data), image.isValid,
                  image.size.width >= 16 else { continue }
            icons[host] = image
            return
        }
    }
}
