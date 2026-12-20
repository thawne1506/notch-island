/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import Foundation

/// Line-synced lyrics from QQ Music, asked after LRCLIB and NetEase.
///
/// QQ Music's catalogue covers a lot that LRCLIB never received -- Asian
/// releases especially, but plenty of Western pop as well -- and, unlike
/// Musixmatch (whose desktop API now hands anonymous clients a decoy track),
/// it answers without an account. As with NetEase the player gives no song
/// id, so the track is found by search and accepted only when title, artist
/// and length all agree (`NetEaseLyrics.bestMatch`).
enum QQMusicLyrics {
    private static let referer = "https://y.qq.com/portal/player.html"

    /// Throws only on transport failure, so the caller can tell "nothing
    /// there" from "could not ask".
    static func fetch(
        title: String,
        artist: String,
        duration: TimeInterval,
        session: URLSession = .shared
    ) async throws -> LyricsResolution {
        guard let searchURL = searchURL(title: title, artist: artist) else { return LyricsResolution() }

        let (searchData, searchResponse) = try await session.data(for: request(searchURL))
        guard (searchResponse as? HTTPURLResponse)?.statusCode == 200 else { return LyricsResolution() }

        let songs = parseSearchResponse(searchData)
        guard let match = NetEaseLyrics.bestMatch(
            in: songs.map(\.song),
            title: title,
            artist: artist,
            duration: duration
        ),
            let mid = songs.first(where: { $0.song == match })?.mid,
            let lyricURL = lyricURL(songMID: mid)
        else {
            Logger.log("QQ Music lyrics: no match title=\(title) artist=\(artist) duration=\(duration) songs=\(songs.count)", category: .debug)
            return LyricsResolution()
        }

        let (lyricData, lyricResponse) = try await session.data(for: request(lyricURL))
        guard (lyricResponse as? HTTPURLResponse)?.statusCode == 200,
              let lrc = parseLyricResponse(lyricData)
        else { return LyricsResolution() }

        Logger.log("QQ Music lyrics: match mid=\(mid) name=\(match.name) for title=\(title) artist=\(artist)", category: .debug)
        return LyricsResolution(lines: LRCParser.parse(lrc))
    }

    // MARK: - Requests

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 10)
        // Both endpoints refuse requests that do not come from their player page.
        request.setValue(referer, forHTTPHeaderField: "Referer")
        return request
    }

    private static let queryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=/?#")
        return allowed
    }()

    static func searchURL(title: String, artist: String) -> URL? {
        let query = "\(title) \(artist.replacingOccurrences(of: "/", with: " "))"
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: queryValueAllowed)
        else { return nil }
        return URL(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?w=\(encoded)&format=json&p=1&n=10")
    }

    static func lyricURL(songMID: String) -> URL? {
        guard let encoded = songMID.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) else { return nil }
        return URL(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(encoded)&format=json&nobase64=1&g_tk=5381")
    }

    // MARK: - Responses

    struct Result {
        let mid: String
        let song: NetEaseLyrics.Song
    }

    static func parseSearchResponse(_ data: Data) -> [Result] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let songSection = payload["song"] as? [String: Any],
              let list = songSection["list"] as? [[String: Any]]
        else { return [] }

        return list.enumerated().compactMap { index, item in
            guard let mid = item["songmid"] as? String, !mid.isEmpty,
                  let name = item["songname"] as? String
            else { return nil }
            let artists = (item["singer"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let seconds = (item["interval"] as? Double) ?? Double(item["interval"] as? Int ?? 0)
            // The id only has to be unique within this response.
            return Result(mid: mid, song: .init(id: index, name: name, artists: artists, duration: seconds))
        }
    }

    /// The LRC body, or nil when QQ Music has none (retcode -1901).
    static func parseLyricResponse(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["retcode"] as? Int) == 0,
              let lyric = json["lyric"] as? String
        else { return nil }

        let decoded = decodeEntities(lyric).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    /// The body comes HTML-escaped (`&apos;`, `&#39;`, `&amp;` ...).
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        let named = ["&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (entity, value) in named {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        // Numeric entities, decimal and hex.
        let pattern = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);")
        if let pattern {
            let ns = result as NSString
            var output = ""
            var last = 0
            for match in pattern.matches(in: result, range: NSRange(location: 0, length: ns.length)) {
                output += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                let isHex = ns.substring(with: match.range(at: 1)) == "x"
                let digits = ns.substring(with: match.range(at: 2))
                if let code = UInt32(digits, radix: isHex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                    output += String(Character(scalar))
                } else {
                    output += ns.substring(with: match.range)
                }
                last = match.range.location + match.range.length
            }
            output += ns.substring(from: last)
            result = output
        }
        // Last, so "&amp;apos;" stays "&apos;" as written.
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}
