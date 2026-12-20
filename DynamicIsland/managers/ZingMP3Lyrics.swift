/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import CryptoKit
import Foundation

/// Word-timed lyrics from Zing MP3, for Vietnamese music.
///
/// LRCLIB, NetEase and QQ Music rarely carry Vietnamese releases; Zing MP3,
/// the largest Vietnamese service, has most of them, timed word by word.
/// Its web API is unofficial: every request carries a signature made the way
/// zingmp3.vn's own player makes it, plus the session cookie the site sets on
/// the first visit. Should Zing change either, this source finds nothing and
/// the others carry on as before.
///
/// As elsewhere, the track is found by search and accepted only when title,
/// artist and length agree (`NetEaseLyrics.bestMatch`).
enum ZingMP3Lyrics {
    private static let host = "https://zingmp3.vn"
    private static let version = "1.11.11"
    private static let secretKey = "acOrvUS15XRW2o9JksiK1KgQ6Vbds8ZW"
    private static let apiKey = "X5BM3w8N7MKozC0B85o4KMlzLZKhV00y"
    private static let searchPath = "/api/v2/search/multi"
    private static let lyricPath = "/api/v2/lyric/get/lyric"

    /// Throws only on transport failure, so the caller can tell "nothing
    /// there" from "could not ask".
    static func fetch(
        title: String,
        artist: String,
        duration: TimeInterval,
        session: URLSession = .shared
    ) async throws -> LyricsResolution {
        let query = "\(title) \(artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return LyricsResolution() }

        try await ensureSessionCookie(session)

        let ctime = String(Int(Date().timeIntervalSince1970))
        guard let searchURL = url(
            searchPath,
            query: [("q", query)],
            ctime: ctime,
            signedID: nil
        ) else { return LyricsResolution() }

        let (searchData, _) = try await session.data(for: request(searchURL))
        let songs = parseSearchResponse(searchData)
        guard let match = NetEaseLyrics.bestMatch(
            in: songs.map(\.song),
            title: title,
            artist: artist,
            duration: duration
        ),
            let id = songs.first(where: { $0.song == match })?.id,
            let lyricURL = url(lyricPath, query: [], ctime: ctime, signedID: id)
        else {
            Logger.log("Zing MP3 lyrics: no match title=\(title) artist=\(artist) duration=\(duration) songs=\(songs.count)", category: .debug)
            return LyricsResolution()
        }

        let (lyricData, _) = try await session.data(for: request(lyricURL))
        let lines = parseLyricResponse(lyricData)
        Logger.log("Zing MP3 lyrics: match id=\(id) name=\(match.name) lines=\(lines.count) for title=\(title) artist=\(artist)", category: .debug)
        return LyricsResolution(lines: lines)
    }

    // MARK: - Session

    private static let cookieState = CookieState()

    private actor CookieState {
        var hasCookie = false
        func markReady() { hasCookie = true }
    }

    /// The API answers only requests carrying the cookie zingmp3.vn sets on a
    /// first visit; the shared cookie store keeps it after that.
    private static func ensureSessionCookie(_ session: URLSession) async throws {
        guard await !cookieState.hasCookie, let url = URL(string: host) else { return }
        _ = try await session.data(for: request(url))
        await cookieState.markReady()
    }

    // MARK: - Requests

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.httpShouldHandleCookies = true
        return request
    }

    /// The site's signature: HMAC-SHA512 over the path followed by the
    /// SHA-256 of the signed parameters, written `keyvalue` in key order.
    static func signature(path: String, ctime: String, id: String?) -> String {
        var signed = "ctime=\(ctime)"
        if let id { signed += "id=\(id)" }
        signed += "version=\(version)"
        let paramHash = SHA256.hash(data: Data(signed.utf8)).map { String(format: "%02x", $0) }.joined()
        let mac = HMAC<SHA512>.authenticationCode(
            for: Data((path + paramHash).utf8),
            using: SymmetricKey(data: Data(secretKey.utf8))
        )
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private static func url(_ path: String, query: [(String, String)], ctime: String, signedID: String?) -> URL? {
        var components = URLComponents(string: host + path)
        var items = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        if let signedID { items.append(URLQueryItem(name: "id", value: signedID)) }
        items += [
            URLQueryItem(name: "ctime", value: ctime),
            URLQueryItem(name: "version", value: version),
            URLQueryItem(name: "sig", value: signature(path: path, ctime: ctime, id: signedID)),
            URLQueryItem(name: "apiKey", value: apiKey),
        ]
        components?.queryItems = items
        // `+` is a space to the server; URLComponents leaves it literal.
        let encodedQuery = components?.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encodedQuery
        return components?.url
    }

    // MARK: - Responses

    struct Result {
        let id: String
        let song: NetEaseLyrics.Song
    }

    static func parseSearchResponse(_ data: Data) -> [Result] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["err"] as? Int) == 0,
              let payload = json["data"] as? [String: Any],
              let songs = payload["songs"] as? [[String: Any]]
        else { return [] }

        return songs.enumerated().compactMap { index, item in
            guard let id = item["encodeId"] as? String, !id.isEmpty,
                  let title = item["title"] as? String
            else { return nil }
            var artists = (item["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            if artists.isEmpty, let names = item["artistsNames"] as? String {
                artists = names.components(separatedBy: ", ")
            }
            let seconds = (item["duration"] as? Double) ?? Double(item["duration"] as? Int ?? 0)
            return Result(id: id, song: .init(id: index, name: title, artists: artists, duration: seconds))
        }
    }

    /// Each "sentence" is a line of words with their own start and end in
    /// milliseconds. A long silence between lines gets the same blank marker
    /// LRC and the yrc parser use, so instrumental breaks still show.
    static func parseLyricResponse(_ data: Data) -> [LyricLine] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["err"] as? Int) == 0,
              let payload = json["data"] as? [String: Any],
              let sentences = payload["sentences"] as? [[String: Any]]
        else { return [] }

        var lines: [LyricLine] = []
        var previousEnd: TimeInterval = 0

        for sentence in sentences {
            let rawWords = sentence["words"] as? [[String: Any]] ?? []
            let parsed: [(text: String, start: TimeInterval, end: TimeInterval)] = rawWords.compactMap { word in
                guard let text = word["data"] as? String, !text.isEmpty,
                      let start = number(word["startTime"])
                else { return nil }
                let end = number(word["endTime"]) ?? start
                return (text, start / 1000, max(start, end) / 1000)
            }
            guard !parsed.isEmpty else { continue }

            // Zing gives bare words; the space after each but the last is
            // what marks the word boundary for the sweep.
            let words = parsed.enumerated().map { index, word in
                LyricWord(
                    text: index < parsed.count - 1 ? word.text + " " : word.text,
                    start: word.start,
                    end: word.end
                )
            }

            let start = words[0].start
            if !lines.isEmpty, start - previousEnd >= MusicManager.instrumentalBreakThreshold {
                lines.append(LyricLine(timestamp: previousEnd, text: ""))
            }
            let text = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            lines.append(LyricLine(timestamp: start, text: text, words: words))
            previousEnd = max(previousEnd, words.map(\.end).max() ?? start)
        }

        return lines.sorted { $0.timestamp < $1.timestamp }
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }
}
