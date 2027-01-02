//
//  StreamingTitle.swift
//  DynamicIsland
//
//  What a film or series playing on Netflix or Disney+ in a browser is:
//  its name, episode, year, genres, cast and crew, for the player and the
//  details panel that replaces the lyrics. Browsers tell macOS only
//  "Netflix" for whatever plays there, so the playing tab's address is read
//  (as for YouTube's Up Next) and the title looked up in public pages:
//  - Netflix: the title's own page (netflix.com/title/<id>), whose
//    schema.org data names the cast and crew and whose page data lists the
//    episodes. An episode's id leads to its series' page.
//  - Disney+: its pages carry no id a player's address can be matched to,
//    so the title is read from the tab and looked up on TVmaze (series) or
//    Wikidata (films). Nothing is sent but the title.
//
//  Parsing and scripts only; `StreamingTitleManager` does the fetching.
//

import Foundation

enum StreamingService: String, Equatable, Sendable {
    case netflix
    case disneyPlus

    var name: String {
        switch self {
        case .netflix: return "Netflix"
        case .disneyPlus: return "Disney+"
        }
    }

    static let allNames: Set<String> = ["Netflix", "Disney+"]
}

struct StreamingTitleInfo: Equatable, Sendable {
    let service: StreamingService
    var title: String
    /// "S1, E3 · The Title" for an episode; nil for a film or an unknown episode.
    var episode: String?
    /// The episode's synopsis when known, otherwise the title's.
    var synopsis: String?
    /// "2017", or "2019–2023" for a series that ended.
    var year: String?
    var genres: [String] = []
    /// The age rating, as the service shows it ("16+").
    var rating: String?
    var seasons: Int?
    var directors: [String] = []
    var creators: [String] = []
    var cast: [String] = []
    var artworkURL: URL?
    var isSeries = false
    /// The episodes either side of the playing one, in the series' order
    /// across seasons; nil at either end, for a film, or where unknown.
    var previousEpisodeID: String?
    var nextEpisodeID: String?

    /// The line under the title in the player: the episode, or the service.
    var subtitle: String { episode ?? service.name }

    /// The line under the closed notch: the title, with the season and
    /// episode when it is one ("Cunk On Earth · S1, E5").
    var closedNotchLine: String {
        guard let episode,
              let code = episode.components(separatedBy: " · ").first,
              code.hasPrefix("S"), code.contains("E") else { return title }
        return "\(title) · \(code)"
    }
}

enum StreamingTitle {
    // MARK: Tabs

    /// Web apps made from a site: Safari's "Add to Dock", and the apps
    /// Chrome, Edge and Brave install. None takes scripts.
    static func isWebApp(_ bundleIdentifier: String?) -> Bool {
        browser(ofWebApp: bundleIdentifier) != nil
    }

    private static let webAppPrefixes = [
        "com.apple.Safari.WebApp.", "com.google.Chrome.app.", "com.microsoft.edgemac.app.", "com.brave.Browser.app.",
    ]

    /// The browser a web app was made with ("com.apple.Safari" for a
    /// Safari web app); nil for anything else.
    static func browser(ofWebApp bundleIdentifier: String?) -> String? {
        guard let bundleIdentifier,
              let prefix = webAppPrefixes.first(where: { bundleIdentifier.hasPrefix($0) }) else { return nil }
        return String(prefix.dropLast(prefix.hasSuffix(".WebApp.") ? ".WebApp.".count : ".app.".count))
    }

    /// Whether Netflix or Disney+ can play in this app: a browser or a web app.
    static func canPlayStreaming(_ bundleIdentifier: String?) -> Bool {
        YouTubeRelated.browserKind(for: bundleIdentifier) != nil || isWebApp(bundleIdentifier)
    }

    /// The service and the id in a watch page's address.
    static func watchTarget(fromURL string: String) -> (service: StreamingService, id: String)? {
        guard let url = URL(string: string), let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if host == "netflix.com" || host.hasSuffix(".netflix.com") {
            guard let index = parts.firstIndex(of: "watch"), index + 1 < parts.count else { return nil }
            let id = parts[index + 1]
            return id.allSatisfy(\.isNumber) && !id.isEmpty ? (.netflix, id) : nil
        }
        if host == "disneyplus.com" || host.hasSuffix(".disneyplus.com") {
            guard let index = parts.firstIndex(where: { $0 == "play" || $0 == "video" }), index + 1 < parts.count else { return nil }
            return (.disneyPlus, parts[index + 1])
        }
        return nil
    }

    struct Tab: Equatable {
        let url: String
        let title: String
        var target: (service: StreamingService, id: String)? { StreamingTitle.watchTarget(fromURL: url) }

        static func == (lhs: Tab, rhs: Tab) -> Bool { lhs.url == rhs.url && lhs.title == rhs.title }
    }

    /// A script listing the browser's Netflix and Disney+ tabs as
    /// `url<TAB>title` lines, front window first.
    static func listTabsScript(bundleIdentifier: String, kind: YouTubeRelated.BrowserKind) -> String {
        let titleProperty = kind == .safari ? "name" : "title"
        return """
        tell application id "\(bundleIdentifier)"
            set out to ""
            repeat with w in windows
                try
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of urls
                        set u to item i of urls
                        if u is not missing value and (u contains "netflix.com/" or u contains "disneyplus.com/") then
                            set out to out & u & (character id 9) & (\(titleProperty) of tab i of w) & (character id 10)
                        end if
                    end repeat
                end try
            end repeat
            return out
        end tell
        """
    }

    static func parseTabs(_ output: String) -> [Tab] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let url = parts.first, !url.isEmpty else { return nil }
            return Tab(url: String(url), title: parts.count > 1 ? String(parts[1]) : "")
        }
    }

    /// The tab playing what macOS calls `playingTitle`. Netflix names
    /// everything "Netflix", so its watch tab is taken as it is; otherwise
    /// the tab whose title holds the playing title, or a Disney+ tab when
    /// the title names the service.
    static func playingTab(in tabs: [Tab], playingTitle: String) -> Tab? {
        let watching = tabs.filter { $0.target != nil }
        let wanted = normalized(playingTitle)
        guard !wanted.isEmpty else { return nil }
        if wanted == "netflix" {
            return watching.first { $0.target?.service == .netflix }
        }
        if let tab = watching.first(where: { normalized($0.title).contains(wanted) }) {
            return tab
        }
        if wanted.contains("disney") {
            return watching.first { $0.target?.service == .disneyPlus }
        }
        return nil
    }

    /// The title a Disney+ tab names ("Watch Loki | Disney+" → "Loki").
    static func disneyTitle(fromTabTitle title: String) -> String? {
        var name = title
        for suffix in [" | Disney+", " | Disney Plus", " - Disney+", " – Disney+"] {
            if let range = name.range(of: suffix, options: [.caseInsensitive, .backwards]) {
                name = String(name[..<range.lowerBound])
            }
        }
        if name.lowercased().hasPrefix("watch ") { name = String(name.dropFirst(6)) }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = name.lowercased()
        return name.isEmpty || lowered == "disney+" || lowered == "disney plus" ? nil : name
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Netflix

    /// The title page's schema.org data, and the episode `watchID` when it
    /// is one of the series' episodes rather than the title itself.
    static func netflix(fromHTML html: String, watchID: String) -> StreamingTitleInfo? {
        guard let json = firstMatch(#"<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>"#, in: html),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String, !name.isEmpty else { return nil }

        let names: (String) -> [String] = { key in
            (object[key] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        var info = StreamingTitleInfo(service: .netflix, title: name)
        info.isSeries = (object["@type"] as? String) == "TVSeries"
        info.synopsis = object["description"] as? String
        info.rating = object["contentRating"] as? String
        info.year = (object["dateCreated"] as? String).map { String($0.prefix(4)) }
        info.genres = (object["genre"] as? String).map { [$0] } ?? []
        info.cast = names("actors")
        info.directors = names("directors")
        info.creators = names("creators")
        info.seasons = object["numberOfSeasons"] as? Int
        info.artworkURL = (object["image"] as? String).flatMap(URL.init(string:))

        if info.isSeries, let episode = netflixEpisode(watchID, in: html) {
            info.episode = episode.label
            if let synopsis = episode.synopsis { info.synopsis = synopsis }
            let order = netflixEpisodeIDs(in: html)
            if let index = order.firstIndex(of: watchID) {
                info.previousEpisodeID = index > 0 ? order[index - 1] : nil
                info.nextEpisodeID = index + 1 < order.count ? order[index + 1] : nil
            }
        }
        return info
    }

    /// Every episode's id in the series' order: season by season, each in
    /// the order the page lists it.
    static func netflixEpisodeIDs(in html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #""__typename":"Episode","videoId":(\d+),"#) else { return [] }
        var seen = Set<String>()
        var ids: [String] = []
        for season in html.components(separatedBy: #""__typename":"Season""#).dropFirst() {
            for match in regex.matches(in: season, range: NSRange(season.startIndex..., in: season)) {
                guard let range = Range(match.range(at: 1), in: season) else { continue }
                let id = String(season[range])
                if seen.insert(id).inserted { ids.append(id) }
            }
        }
        return ids
    }

    // MARK: Player (JavaScript in the tab)

    /// Where the player is, read from its page.
    struct NetflixPlayback: Equatable {
        let elapsed: TimeInterval
        let duration: TimeInterval
        /// The episode or film the tab plays now.
        let watchID: String?
    }

    /// Reads the position through Netflix's own player, or the video
    /// element where that isn't reachable.
    static let netflixStateJavaScript = """
    (function(){var t=null,d=null;try{var vp=netflix.appContext.state.playerApp.getAPI().videoPlayer;\
    var p=vp.getVideoPlayerBySessionId(vp.getAllPlayerSessionIds()[0]);t=p.getCurrentTime()/1000;d=p.getDuration()/1000;}\
    catch(e){var v=document.querySelector('video');if(v){t=v.currentTime;d=v.duration;}}\
    return JSON.stringify({t:t,d:d,path:location.pathname});})()
    """

    /// Seeks through Netflix's player: setting the video element's time
    /// directly stops Netflix with an error.
    static func netflixSeekJavaScript(to seconds: TimeInterval) -> String {
        let milliseconds = max(0, Int((seconds * 1000).rounded()))
        return """
        (function(){try{var vp=netflix.appContext.state.playerApp.getAPI().videoPlayer;\
        var p=vp.getVideoPlayerBySessionId(vp.getAllPlayerSessionIds()[0]);p.seek(\(milliseconds));return 'ok';}\
        catch(e){return 'error';}})()
        """
    }

    /// Disney+ reads and moves its video element directly: the longest one,
    /// as trailers and previews may sit beside the film.
    static let disneyStateJavaScript = """
    (function(){var b=null;document.querySelectorAll('video').forEach(function(v){if(isFinite(v.duration)&&(!b||v.duration>b.duration))b=v;});\
    return JSON.stringify({t:b?b.currentTime:null,d:b?b.duration:null,path:location.pathname});})()
    """

    static func disneySeekJavaScript(to seconds: TimeInterval) -> String {
        """
        (function(){var b=null;document.querySelectorAll('video').forEach(function(v){if(isFinite(v.duration)&&(!b||v.duration>b.duration))b=v;});\
        if(!b)return 'error';b.currentTime=\(max(0, seconds));return 'ok';})()
        """
    }

    static func stateJavaScript(for service: StreamingService) -> String {
        service == .netflix ? netflixStateJavaScript : disneyStateJavaScript
    }

    static func seekJavaScript(for service: StreamingService, to seconds: TimeInterval) -> String {
        service == .netflix ? netflixSeekJavaScript(to: seconds) : disneySeekJavaScript(to: seconds)
    }

    /// What the watch tab's address must hold, per service.
    static func watchURLFragment(for service: StreamingService) -> String {
        service == .netflix ? "netflix.com/watch/" : "disneyplus.com/"
    }

    static func playback(fromJSON json: String, service: StreamingService) -> NetflixPlayback? {
        guard let reply = netflixPlayback(fromJSON: json) else { return nil }
        guard service == .disneyPlus else { return reply }
        // The path was read as Netflix's; read it again as Disney+'s.
        let path = (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["path"] as? String ?? ""
        return NetflixPlayback(elapsed: reply.elapsed, duration: reply.duration,
                               watchID: watchTarget(fromURL: "https://www.disneyplus.com\(path)")?.id)
    }

    static func netflixPlayback(fromJSON json: String) -> NetflixPlayback? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elapsed = object["t"] as? Double, let duration = object["d"] as? Double,
              elapsed.isFinite, duration.isFinite, duration > 0 else { return nil }
        let path = object["path"] as? String ?? ""
        let watchID = watchTarget(fromURL: "https://www.netflix.com\(path)")?.id
        return NetflixPlayback(elapsed: max(0, elapsed), duration: duration, watchID: watchID)
    }

    /// Runs `javaScript` in the browser's Netflix watch tab and returns
    /// what it returns. Safari needs "Allow JavaScript from Apple Events"
    /// (Settings › Developer), Chrome and its kin the same item in View ›
    /// Developer.
    static func netflixJavaScriptScript(bundleIdentifier: String, kind: YouTubeRelated.BrowserKind, javaScript: String,
                                        urlFragment: String = "netflix.com/watch/") -> String {
        let source = appleScriptString(javaScript)
        let run = kind == .safari ? "do JavaScript \(source) in t" : "execute t javascript \(source)"
        return """
        tell application id "\(bundleIdentifier)"
            repeat with w in windows
                repeat with t in tabs of w
                    if URL of t contains "\(urlFragment)" then return \(run)
                end repeat
            end repeat
            return ""
        end tell
        """
    }

    /// An episode's player page, started at `seconds` when given (Netflix
    /// honours `?t=`, in whole seconds). Nil for an id that isn't a number.
    static func netflixWatchURL(id: String, at seconds: TimeInterval? = nil) -> URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        var address = "https://www.netflix.com/watch/\(id)"
        if let seconds, seconds.isFinite {
            address += "?t=\(max(0, Int(seconds)))"
        }
        return URL(string: address)
    }

    /// Points the browser's Netflix watch tab at another episode.
    static func netflixNavigateScript(bundleIdentifier: String, watchID: String) -> String? {
        guard !watchID.isEmpty, watchID.allSatisfy(\.isNumber) else { return nil }
        return """
        tell application id "\(bundleIdentifier)"
            repeat with w in windows
                repeat with t in tabs of w
                    if URL of t contains "netflix.com/watch/" then
                        set URL of t to "https://www.netflix.com/watch/\(watchID)"
                        return true
                    end if
                end repeat
            end repeat
            return false
        end tell
        """
    }

    /// `text` as an AppleScript string literal.
    static func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// "S2, E3 · Title" for the episode with `id`, read from the page data,
    /// whose seasons come in order, each listing its episodes.
    private static func netflixEpisode(_ id: String, in html: String) -> (label: String, synopsis: String?)? {
        let seasons = html.components(separatedBy: #""__typename":"Season""#).dropFirst()
        for (index, season) in seasons.enumerated() {
            guard let range = season.range(of: #""__typename":"Episode","videoId":\#(id),"#) else { continue }
            let node = String(season[range.upperBound...].prefix(2500))
            let number = firstMatch(#"^"number":(\d+)"#, in: node)
            let title = firstMatch(#""title":"((?:[^"\\]|\\.)*)""#, in: node).map(unescapeJavaScript)
            let synopsis = firstMatch(#""shortSynopsis":"((?:[^"\\]|\\.)*)""#, in: node).map(unescapeJavaScript)
            var label = "S\(index + 1)"
            if let number { label += ", E\(number)" }
            if let title, !title.isEmpty { label += " · \(title)" }
            return (label, synopsis)
        }
        return nil
    }

    // MARK: Disney+

    /// The title's page on Disney+ (`browse/entity-<id>`, where the id is
    /// the one in the player's address): its `MediaDetails` block names it
    /// exactly, with its credits, so two films of one name can't be confused.
    static func disneyPlus(fromHTML html: String) -> StreamingTitleInfo? {
        guard let marker = html.range(of: #""_type":"MediaDetails""#),
              let json = enclosingJSONObject(in: html, around: marker.lowerBound),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = object["title"] as? String, !title.isEmpty else { return nil }

        var info = StreamingTitleInfo(service: .disneyPlus, title: title)
        info.synopsis = object["summary"] as? String
        info.year = (object["release"] as? String).flatMap { firstMatch(#"(\d{4}(?:\s*[–-]\s*\d{4})?)"#, in: $0) }
            .map { $0.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "–") }
        info.genres = object["genres"] as? [String] ?? []
        info.rating = (object["ratings"] as? [[String: Any]])?.first
            .flatMap { ($0["image"] as? [String: Any])?["alt"] as? String }
        for credit in object["credits"] as? [[String: Any]] ?? [] {
            let heading = (credit["heading"] as? String ?? "").lowercased()
            let names = (credit["items"] as? [[String: Any]] ?? []).compactMap { $0["displayText"] as? String }
            if heading.hasPrefix("director") {
                info.directors = names
            } else if heading.hasPrefix("cast") || heading.hasPrefix("starring") {
                info.cast = names
            } else if heading.hasPrefix("creator") {
                info.creators = names
            }
        }
        let category = (object["customFields"] as? [[String: Any]] ?? [])
            .compactMap { $0["value"] as? String }.joined(separator: " ").lowercased()
        info.isSeries = category.contains("series")
        if let image = firstMatch(#"<meta property="og:image" content="([^"]+)""#, in: html) {
            info.artworkURL = URL(string: image.replacingOccurrences(of: "&amp;", with: "&"))
        }
        return info
    }

    /// Whether a Disney+ player's address says it plays a film (true) or an
    /// episode (false): its `contextId` is base64 that names the kind
    /// (`urn:ds:cmp:eva:movie`). Nil when it doesn't say.
    static func disneyPlayIsMovie(url string: String) -> Bool? {
        guard let context = URLComponents(string: string)?.queryItems?
                .first(where: { $0.name == "contextId" })?.value else { return nil }
        var base64 = context.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        if text.contains("eva:movie") { return true }
        if text.contains("eva:series") || text.contains("eva:episode") { return false }
        return nil
    }

    /// The JSON object that encloses `index`, read brace by brace, skipping
    /// braces inside strings.
    static func enclosingJSONObject(in text: String, around index: String.Index) -> String? {
        guard let start = text[..<index].lastIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var position = start
        while position < text.endIndex {
            let character = text[position]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 { return String(text[start...position]) }
            }
            position = text.index(after: position)
        }
        return nil
    }

    // MARK: TVmaze (series)

    /// A show from TVmaze's `singlesearch/shows?embed[]=cast&embed[]=crew`,
    /// when its name is `title`.
    static func tvmaze(from data: Data, title: String, service: StreamingService) -> StreamingTitleInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String,
              normalized(name) == normalized(title) else { return nil }

        var info = StreamingTitleInfo(service: service, title: name)
        info.isSeries = true
        info.genres = object["genres"] as? [String] ?? []
        let start = (object["premiered"] as? String).map { String($0.prefix(4)) }
        let end = (object["ended"] as? String).map { String($0.prefix(4)) }
        if let start {
            info.year = (end != nil && end != start) ? "\(start)–\(end!)" : start
        }
        info.synopsis = (object["summary"] as? String).map(stripHTML)
        info.artworkURL = ((object["image"] as? [String: Any])?["original"] as? String).flatMap(URL.init(string:))
        let embedded = object["_embedded"] as? [String: Any] ?? [:]
        info.cast = (embedded["cast"] as? [[String: Any]] ?? [])
            .compactMap { ($0["person"] as? [String: Any])?["name"] as? String }
            .uniqued()
        let crew = embedded["crew"] as? [[String: Any]] ?? []
        info.creators = crew.filter { ($0["type"] as? String) == "Creator" }
            .compactMap { ($0["person"] as? [String: Any])?["name"] as? String }
            .uniqued()
        return info
    }

    // MARK: Wikidata (films)

    /// The film among Wikidata's `wbsearchentities` results for a title.
    static func wikidataFilmID(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["search"] as? [[String: Any]] else { return nil }
        return results.first { ($0["description"] as? String)?.lowercased().contains("film") == true }?["id"] as? String
    }

    /// The ids a film's claims point at, to be named in a second request.
    struct WikidataFilm: Equatable {
        var directors: [String] = []
        var cast: [String] = []
        var genres: [String] = []
        var year: String?
        /// The English Wikipedia article, for the poster.
        var article: String?
        var allIDs: [String] { directors + cast + genres }
    }

    /// The director (P57), cast and voice cast (P161, P725), genre (P136),
    /// first release (P577) of the film `id` from `wbgetentities`.
    static func wikidataFilm(from data: Data, id: String) -> WikidataFilm? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entity = (object["entities"] as? [String: Any])?[id] as? [String: Any],
              let claims = entity["claims"] as? [String: Any] else { return nil }

        func ids(_ property: String) -> [String] {
            (claims[property] as? [[String: Any]] ?? []).compactMap {
                (($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])
                    .flatMap { $0["value"] as? [String: Any] }?["id"] as? String
            }
        }
        var film = WikidataFilm()
        film.directors = Array(ids("P57").prefix(3))
        film.cast = Array((ids("P161") + ids("P725")).uniqued().prefix(8))
        film.genres = Array(ids("P136").prefix(3))
        let times = (claims["P577"] as? [[String: Any]] ?? []).compactMap {
            (($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])
                .flatMap { $0["value"] as? [String: Any] }?["time"] as? String
        }
        film.year = times.compactMap { firstMatch(#"^\+?(\d{4})"#, in: $0) }.min()
        film.article = ((entity["sitelinks"] as? [String: Any])?["enwiki"] as? [String: Any])?["title"] as? String
        return film
    }

    /// English labels from a `wbgetentities` `props=labels` reply.
    static func wikidataLabels(from data: Data) -> [String: String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entities = object["entities"] as? [String: Any] else { return [:] }
        var labels: [String: String] = [:]
        for (id, value) in entities {
            if let label = (((value as? [String: Any])?["labels"] as? [String: Any])?["en"] as? [String: Any])?["value"] as? String {
                labels[id] = label
            }
        }
        return labels
    }

    /// A Wikidata genre as a genre: "science fiction film" → "Science fiction".
    static func wikidataGenre(_ label: String) -> String {
        var genre = label
        for suffix in [" film", " movie"] where genre.lowercased().hasSuffix(suffix) {
            genre = String(genre.dropLast(suffix.count))
        }
        return genre.prefix(1).uppercased() + genre.dropFirst()
    }

    // MARK: Helpers

    static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    /// Undoes a JavaScript string's escapes (`\x20`, `é`, `\'`, `\"`).
    static func unescapeJavaScript(_ text: String) -> String {
        var result = ""
        var iterator = Array(text)[...]
        while let character = iterator.popFirst() {
            guard character == "\\", let next = iterator.popFirst() else {
                result.append(character)
                continue
            }
            switch next {
            case "x", "u":
                let length = next == "x" ? 2 : 4
                let hex = String(iterator.prefix(length))
                if hex.count == length, let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) {
                    result.unicodeScalars.append(scalar)
                    iterator = iterator.dropFirst(length)
                } else {
                    result.append(next)
                }
            case "n": result.append("\n")
            case "t": result.append("\t")
            default: result.append(next)
            }
        }
        return result
    }

    static func stripHTML(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
