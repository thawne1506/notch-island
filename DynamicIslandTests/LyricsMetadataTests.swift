/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import XCTest
@testable import NotchIsland

/// The line between metadata that identifies a song and metadata that only
/// looks like it does.
///
/// The bug these guard: an untagged rip reported itself as "Track 7" by
/// "Unknown artist", lrclib returned twenty *different* songs filed under
/// exactly that title and artist, and the winner scrolled Beyoncé's lyrics
/// past an unrelated track.
final class LyricsMetadataTests: XCTestCase {

    // MARK: - Metadata that names nothing

    func testUnknownArtistNamesNoParticularTrack() {
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "Track 7", artist: "Unknown artist"))
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "Sweet Dreams", artist: "Unknown Artist"))
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "Sweet Dreams", artist: "  UNKNOWN  "))
    }

    func testNumberedTitlesNameAPositionNotASong() {
        for title in ["Track 7", "track7", "Track_02", "Audio Track 3", "Untitled 4"] {
            XCTAssertTrue(
                LyricsMetadata.namesNoParticularTrack(title: title, artist: "Crystal Castles"),
                "\(title) is a position on a disc, not a song"
            )
        }
    }

    func testEmptyFieldsNameNoParticularTrack() {
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "", artist: "Crystal Castles"))
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "Crimewave", artist: ""))
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "   ", artist: "   "))
    }

    // MARK: - Metadata that does name something

    func testRealMetadataIsLookedUp() {
        XCTAssertFalse(LyricsMetadata.namesNoParticularTrack(title: "Crimewave", artist: "Crystal Castles"))
        XCTAssertFalse(LyricsMetadata.namesNoParticularTrack(title: "If I Were a Boy", artist: "Beyoncé"))
    }

    /// "Untitled" is a title an artist chose, and the artist identifies it.
    /// Only "Untitled 4" -- a position again -- is refused.
    func testNamedUntitledTracksSurvive() {
        XCTAssertFalse(LyricsMetadata.namesNoParticularTrack(title: "Untitled", artist: "Interpol"))
        XCTAssertTrue(LyricsMetadata.namesNoParticularTrack(title: "Untitled 4", artist: "Interpol"))
    }

    /// Real songs whose titles merely contain a number must not be caught by
    /// the anchored patterns.
    func testTitlesContainingNumbersSurvive() {
        for title in ["Track 7 Blues", "1979", "99 Problems", "22", "Soundtrack 2 My Life"] {
            XCTAssertFalse(
                LyricsMetadata.namesNoParticularTrack(title: title, artist: "Smashing Pumpkins"),
                "\(title) is a real title"
            )
        }
    }
}

/// Picking a row out of an lrclib search response.
final class LyricsSearchResultsTests: XCTestCase {

    private func result(
        title: String,
        artist: String,
        album: String = "",
        synced: String = "[00:01.00] la"
    ) -> [String: Any] {
        [
            "trackName": title,
            "artistName": artist,
            "albumName": album,
            "syncedLyrics": synced
        ]
    }

    // MARK: - Accented fields

    /// The request is folded to "Beyonce" before it is sent, but lrclib answers
    /// "Beyoncé". Folding one side only used to reject the correct lyrics.
    func testAccentedResultFieldsStillMatchAFoldedRequest() {
        let results = [result(title: "If I Were a Boy", artist: "Beyoncé")]

        XCTAssertNotNil(
            LyricsSearchResults.bestMatch(in: results, artist: "Beyonce", title: "If I Were a Boy", album: "")
        )
    }

    func testAccentsAreFoldedInBothDirections() {
        let results = [result(title: "Déjà Vu", artist: "Olivia Rodrigo")]

        XCTAssertNotNil(
            LyricsSearchResults.bestMatch(in: results, artist: "Olivia Rodrigo", title: "Deja Vu", album: "")
        )
        XCTAssertNotNil(
            LyricsSearchResults.bestMatch(in: results, artist: "Olivia Rodrigo", title: "Déjà Vu", album: "")
        )
    }

    // MARK: - Filter before ranking

    /// A wrong artist can outscore a right one: an exact title, an exact album
    /// and synced lyrics beat an artist matched only by containment. Ranking
    /// first and checking the winner afterwards threw the good row away.
    func testAHighScoringWrongArtistDoesNotHideAValidResult() {
        let results = [
            result(title: "Crimewave", artist: "HEALTH", album: "Crimewave EP"),
            result(title: "Crimewave", artist: "Crystal Castles (Alice Glass)", album: "")
        ]

        let match = LyricsSearchResults.bestMatch(
            in: results,
            artist: "Crystal Castles",
            title: "Crimewave",
            album: "Crimewave EP"
        )

        XCTAssertEqual(match?["artistName"] as? String, "Crystal Castles (Alice Glass)")
    }

    // MARK: - The floor

    func testAResultAgreeingOnNeitherFieldIsRefused() {
        let results = [result(title: "Some Other Song", artist: "Another Band")]

        XCTAssertNil(
            LyricsSearchResults.bestMatch(in: results, artist: "Crystal Castles", title: "Crimewave", album: "")
        )
    }

    /// Agreeing on the title alone is how covers and karaoke versions get in.
    func testATitleOnlyAgreementIsRefused() {
        let results = [result(title: "Crimewave", artist: "Karaoke Hits Vol 3")]

        XCTAssertNil(
            LyricsSearchResults.bestMatch(in: results, artist: "Crystal Castles", title: "Crimewave", album: "")
        )
    }

    /// Nothing filters on the album, so an empty one must simply score
    /// nothing rather than earning a containment bonus against an empty needle.
    func testAnEmptyAlbumEarnsNoBonus() {
        let withAlbum = result(title: "Crimewave", artist: "Crystal Castles", album: "Crimewave EP")
        let withoutAlbum = result(title: "Crimewave", artist: "Crystal Castles", album: "")

        let match = LyricsSearchResults.bestMatch(
            in: [withoutAlbum, withAlbum],
            artist: "Crystal Castles",
            title: "Crimewave",
            album: "Crimewave EP"
        )

        XCTAssertEqual(match?["albumName"] as? String, "Crimewave EP")
        XCTAssertGreaterThan(
            LyricsSearchResults.score(for: withAlbum, artist: "crystal castles", title: "crimewave", album: "crimewave ep"),
            LyricsSearchResults.score(for: withoutAlbum, artist: "crystal castles", title: "crimewave", album: "crimewave ep")
        )
    }

    // MARK: - Version variants

    /// The words are right but the timings are not, so these drift.
    func testUnrequestedVersionVariantsAreRefused() {
        for variant in [
            "Crimewave (Karaoke Version)",
            "Crimewave (Sped Up)",
            "Crimewave - Nightcore",
            "Crimewave (Slowed + Reverb)",
            "Crimewave (Instrumental)",
            "Crimewave (Bloody Beetroots Remix)",
            "Crimewave (Remixed)",
            "Crimewave (Re-Recorded)",
            "Crimewave (Rerecorded)",
            "Crimewave (Re-Recording)",
            "Crimewave (Taylor's Version)",
            "Crimewave (Acapella)"
        ] {
            XCTAssertNil(
                LyricsSearchResults.bestMatch(
                    in: [result(title: variant, artist: "Crystal Castles")],
                    artist: "Crystal Castles",
                    title: "Crimewave",
                    album: ""
                ),
                "\(variant) has different timings than the requested track"
            )
        }
    }

    /// Playing the sped-up version should still find the sped-up lyrics.
    func testARequestedVariantStillMatches() {
        let results = [result(title: "Crimewave (Sped Up)", artist: "Crystal Castles")]

        XCTAssertNotNil(
            LyricsSearchResults.bestMatch(in: results, artist: "Crystal Castles", title: "Crimewave (Sped Up)", album: "")
        )
    }

    /// The request has remaster, live, mono and stereo stripped before it gets
    /// here, so those must not be treated as markers.
    func testStrippedSuffixesAreNotTreatedAsVariants() {
        for suffix in ["Crimewave (Remastered)", "Crimewave (Live)", "Crimewave (Mono)", "Crimewave - 2011 Remaster"] {
            XCTAssertNotNil(
                LyricsSearchResults.bestMatch(
                    in: [result(title: suffix, artist: "Crystal Castles")],
                    artist: "Crystal Castles",
                    title: "Crimewave",
                    album: ""
                ),
                "\(suffix) is what the request was stripped to find"
            )
        }
    }

    /// A marker covers its own inflections, because only the leading boundary
    /// is anchored.
    func testMarkersMatchTheirInflections() {
        for variant in ["Crimewave (Remixes)", "Crimewave (Re-Recorded Version)", "Crimewave (Karaoke)"] {
            XCTAssertNil(
                LyricsSearchResults.bestMatch(
                    in: [result(title: variant, artist: "Crystal Castles")],
                    artist: "Crystal Castles",
                    title: "Crimewave",
                    album: ""
                ),
                "\(variant) is still a variant"
            )
        }
    }

    /// A bare "version" is not a marker: "(Album Version)" is just the track.
    func testAlbumAndSingleVersionsAreNotVariants() {
        for title in ["Crimewave (Album Version)", "Crimewave (Single Version)"] {
            XCTAssertNotNil(
                LyricsSearchResults.bestMatch(
                    in: [result(title: title, artist: "Crystal Castles")],
                    artist: "Crystal Castles",
                    title: "Crimewave",
                    album: ""
                ),
                "\(title) is the track itself"
            )
        }
    }

    /// Whole-word matching, so a real title is not caught by a substring.
    func testTitlesContainingMarkerSubstringsSurvive() {
        for title in ["Undercover Martyn", "Coverdale Blues", "Live and Let Die"] {
            XCTAssertNotNil(
                LyricsSearchResults.bestMatch(
                    in: [result(title: title, artist: "Some Artist")],
                    artist: "Some Artist",
                    title: title,
                    album: ""
                ),
                "\(title) is a real title"
            )
        }
    }

    /// The plain row still wins when both exist -- the variant guard is only
    /// load-bearing when the variant is all there is.
    func testThePlainRowIsPreferredOverAVariant() {
        let results = [
            result(title: "Crimewave (Sped Up)", artist: "Crystal Castles"),
            result(title: "Crimewave", artist: "Crystal Castles")
        ]

        let match = LyricsSearchResults.bestMatch(in: results, artist: "Crystal Castles", title: "Crimewave", album: "")
        XCTAssertEqual(match?["trackName"] as? String, "Crimewave")
    }

    func testEmptyResultsYieldNoMatch() {
        XCTAssertNil(
            LyricsSearchResults.bestMatch(in: [], artist: "Crystal Castles", title: "Crimewave", album: "")
        )
    }
}

final class InstrumentalRecordingMatchTests: XCTestCase {
    private func result(title: String = "深呼吸", duration: Double = 214.826) -> [String: Any] {
        ["trackName": title, "artistName": "ハナレグミ", "albumName": "深呼吸",
         "duration": duration, "instrumental": true]
    }

    private func match(_ rows: [[String: Any]], duration: Double = 214) -> [String: Any]? {
        LyricsSearchResults.bestMatch(in: rows, artist: "ハナレグミ", title: "深呼吸",
                                     album: "深呼吸", duration: duration)
    }

    func testDeepBreathAlternateInstrumentalDoesNotBlockFallback() {
        // Metadata from LRCLIB's real search response; no copyrighted lyrics.
        let alternate = result(title: "深呼吸（遠慮すんなよミズノ買ってやるよ！ver.）", duration: 76)
        XCTAssertNil(match([alternate]))
    }

    func testExactTitleWithWrongDurationDoesNotBlockFallback() {
        XCTAssertNil(match([result(duration: 76)]))
    }

    func testSameRecordingPreservesInstrumentalState() {
        let selected = match([result()])
        XCTAssertNotNil(selected)
        XCTAssertEqual(LyricsResolution.lrclib(selected!).availability, .instrumental)
    }

    func testReportedDurationAllowsRoundingButNotAnotherRecording() {
        XCTAssertNotNil(match([result(duration: 216)], duration: 214))
        XCTAssertNil(match([result(duration: 217)], duration: 214))
    }

    func testMissingDurationStillRequiresExactTitle() {
        XCTAssertNotNil(match([result()], duration: 0))
        XCTAssertNil(match([result(title: "深呼吸（別バージョン）")], duration: 0))
    }

    func testUntrustedInstrumentalDoesNotHideValidUntimedLyrics() {
        let plain: [String: Any] = ["trackName": "深呼吸", "artistName": "ハナレグミ",
                                   "plainLyrics": "Test lyric", "instrumental": false]
        let selected = match([result(duration: 76), plain])
        XCTAssertEqual(selected?["plainLyrics"] as? String, "Test lyric")
    }

    func testExplicitlyRequestedAlternateCanStillBeInstrumental() {
        let title = "深呼吸（遠慮すんなよミズノ買ってやるよ！ver.）"
        let selected = LyricsSearchResults.bestMatch(in: [result(title: title, duration: 76)],
            artist: "ハナレグミ", title: title, album: "深呼吸", duration: 76)
        XCTAssertNotNil(selected)
    }
}

/// The YouTube suggestions shown in place of lyrics.
final class YouTubeRelatedTests: XCTestCase {
    func testVideoIDFromWatchAndShortLinks() {
        XCTAssertEqual(YouTubeRelated.videoID(fromURL: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s"), "dQw4w9WgXcQ")
        XCTAssertEqual(YouTubeRelated.videoID(fromURL: "https://m.youtube.com/watch?list=PL1&v=dQw4w9WgXcQ"), "dQw4w9WgXcQ")
        XCTAssertEqual(YouTubeRelated.videoID(fromURL: "https://youtu.be/dQw4w9WgXcQ?si=abc"), "dQw4w9WgXcQ")
    }

    func testVideoIDRejectsOtherPages() {
        XCTAssertNil(YouTubeRelated.videoID(fromURL: "https://music.youtube.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(YouTubeRelated.videoID(fromURL: "https://www.youtube.com/shorts/dQw4w9WgXcQ"))
        XCTAssertNil(YouTubeRelated.videoID(fromURL: "https://www.youtube.com/@channel"))
        XCTAssertNil(YouTubeRelated.videoID(fromURL: "https://example.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(YouTubeRelated.videoID(fromURL: "https://www.youtube.com/watch?v=short"))
        XCTAssertNil(YouTubeRelated.videoID(fromURL: "https://www.youtube.com/watch?v=abc\"def\"ghi"))
    }

    func testParsesLockupsAndCompactRenderersSkippingPlaylists() throws {
        let json = """
        {"contents":{"twoColumnWatchNextResults":{"secondaryResults":{"secondaryResults":{"results":[
          {"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_VIDEO","contentId":"YpSwEhKjZxk",
            "contentImage":{"thumbnailViewModel":{
              "image":{"sources":[{"url":"https://i.ytimg.com/a.jpg","width":168},{"url":"https://i.ytimg.com/b.jpg","width":336}]},
              "overlays":[{"thumbnailBottomOverlayViewModel":{"badges":[{"thumbnailBadgeViewModel":{"text":"38:35"}}]}}]}},
            "metadata":{"lockupMetadataViewModel":{"title":{"content":"Kinh tế học"},
              "metadata":{"contentMetadataViewModel":{"metadataRows":[
                {"metadataParts":[{"text":{"content":"Lóng"}}]},
                {"metadataParts":[{"text":{"content":"167K"}},{"text":{"content":"3d ago"}}]}]}}}}}},
          {"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_PLAYLIST","contentId":"PLxxxxxxxxxx",
            "metadata":{"lockupMetadataViewModel":{"title":{"content":"Mix"}}}}},
          {"itemSectionRenderer":{"contents":[
            {"compactVideoRenderer":{"videoId":"yPYZpwSpKmA","title":{"simpleText":"Together Forever"},
              "longBylineText":{"runs":[{"text":"Rick Astley"}]},"shortViewCountText":{"simpleText":"210M views"},
              "lengthText":{"simpleText":"3:24"},"thumbnail":{"thumbnails":[{"url":"//i.ytimg.com/c.jpg","width":168}]}}},
            {"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_VIDEO","contentId":"YpSwEhKjZxk",
              "metadata":{"lockupMetadataViewModel":{"title":{"content":"Duplicate"}}}}}]}},
          {"continuationItemRenderer":{}}
        ]}}}}}
        """
        let videos = YouTubeRelated.relatedVideos(from: Data(json.utf8))
        XCTAssertEqual(videos.map(\.id), ["YpSwEhKjZxk", "yPYZpwSpKmA"])

        let first = try XCTUnwrap(videos.first)
        XCTAssertEqual(first.title, "Kinh tế học")
        XCTAssertEqual(first.channel, "Lóng")
        XCTAssertEqual(first.views, "167K")
        XCTAssertEqual(first.published, "3d ago")
        XCTAssertEqual(first.duration, "38:35")
        XCTAssertEqual(first.thumbnailURL?.absoluteString, "https://i.ytimg.com/b.jpg")

        let second = videos[1]
        XCTAssertEqual(second.channel, "Rick Astley")
        XCTAssertEqual(second.duration, "3:24")
        XCTAssertEqual(second.thumbnailURL?.absoluteString, "https://i.ytimg.com/c.jpg")
    }

    func testPlaylistIDFromWatchLinks() {
        XCTAssertEqual(YouTubeRelated.playlistID(fromURL: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ&index=2"), "RDdQw4w9WgXcQ")
        XCTAssertNil(YouTubeRelated.playlistID(fromURL: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(YouTubeRelated.playlistID(fromURL: "https://www.youtube.com/playlist?list=PL123456"))
        XCTAssertNil(YouTubeRelated.playlistID(fromURL: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL%22x"))
        XCTAssertEqual(YouTubeRelated.watchURL(for: "dQw4w9WgXcQ", playlistID: "PLab_-9").absoluteString,
                       "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLab_-9")
        XCTAssertEqual(YouTubeRelated.watchURL(for: "dQw4w9WgXcQ", playlistID: "bad\"id").absoluteString,
                       "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    func testPlaylistKeepsEveryEntryAndMarksThePlayingOne() throws {
        let json = """
        {"contents":{"twoColumnWatchNextResults":{"playlist":{"playlist":{
          "title":"Mix - Test Subject 1","playlistId":"RDaaaaaaaaaaa","currentIndex":1,"contents":[
            {"playlistPanelVideoRenderer":{"videoId":"aaaaaaaaaaa","title":{"simpleText":"First"},"selected":false,
              "navigationEndpoint":{"watchEndpoint":{"index":0}}}},
            {"playlistPanelVideoRenderer":{"videoId":"bbbbbbbbbbb","title":{"simpleText":"Playing"},"selected":true,
              "navigationEndpoint":{"watchEndpoint":{"index":1}}}},
            {"playlistPanelVideoRenderer":{"videoId":"ccccccccccc","title":{"simpleText":"Next"},
              "shortBylineText":{"runs":[{"text":"Test Subject 2"}]},"lengthText":{"simpleText":"3:24"},
              "thumbnail":{"thumbnails":[{"url":"https://i.ytimg.com/s.jpg","width":168},{"url":"https://i.ytimg.com/l.jpg","width":336}]},
              "selected":false}}
          ]}}}}}
        """
        let playlist = try XCTUnwrap(YouTubeRelated.playlist(from: Data(json.utf8)))
        XCTAssertEqual(playlist.id, "RDaaaaaaaaaaa")
        XCTAssertTrue(playlist.isMix)
        XCTAssertEqual(playlist.title, "Mix - Test Subject 1")
        XCTAssertEqual(playlist.videos.map(\.id), ["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc"])
        XCTAssertEqual(playlist.positions, [1, 2, 3])
        XCTAssertEqual(playlist.currentIndex, 1)
        XCTAssertEqual(playlist.videos[2].channel, "Test Subject 2")
        XCTAssertEqual(playlist.videos[2].duration, "3:24")
        XCTAssertEqual(playlist.videos[2].thumbnailURL?.absoluteString, "https://i.ytimg.com/l.jpg")
        XCTAssertNil(YouTubeRelated.playlist(from: Data(#"{"contents":{"twoColumnWatchNextResults":{}}}"#.utf8)))
    }

    func testPagePlaylistReadsTheUsersOwnMix() throws {
        let json = #"""
        {"title":" Mix - Test Subject 1 ","items":[
          {"id":"aaaaaaaaaaa","i":1,"s":false,"t":"Played","c":"Test Subject 1","d":"5:11"},
          {"id":"ccccccccccc","i":2,"s":true,"t":"\n  Playing ","c":" Test Subject 2 ","d":"\n 4:39 "},
          {"id":"bad","i":3,"s":false,"t":"Not a video","c":"","d":""},
          {"id":"ddddddddddd","i":4,"s":false,"t":"Later","c":"Test Subject 3","d":""}
        ]}
        """#
        let page = try XCTUnwrap(YouTubeRelated.pagePlaylist(fromJSON: json, playlistID: "RDaaaaaaaaaaa"))
        XCTAssertEqual(page.title, "Mix - Test Subject 1")
        XCTAssertEqual(page.videos.map(\.id), ["aaaaaaaaaaa", "ccccccccccc", "ddddddddddd"])
        XCTAssertEqual(page.positions, [1, 2, 4])
        XCTAssertEqual(page.currentIndex, 1)
        XCTAssertEqual(page.videos[1].title, "Playing")
        XCTAssertEqual(page.videos[1].channel, "Test Subject 2")
        XCTAssertEqual(page.videos[1].duration, "4:39")
        XCTAssertNil(page.videos[2].duration)
        XCTAssertEqual(page.videos[1].thumbnailURL?.absoluteString, "https://i.ytimg.com/vi/ccccccccccc/mqdefault.jpg")
        XCTAssertNil(YouTubeRelated.pagePlaylist(fromJSON: "", playlistID: "RDaaaaaaaaaaa"))
    }

    func testPageLinksGiveTheWholeMix() throws {
        let list = "RDaaaaaaaaaaa"
        func link(_ id: String, _ index: Int, _ texts: [String]) -> YouTubeRelated.PageLink {
            .init(url: "https://www.youtube.com/watch?v=\(id)&list=\(list)&index=\(index)&pp=8AUB", texts: texts)
        }
        let links = [
            link("aaaaaaaaaaa", 1, []),
            link("aaaaaaaaaaa", 1, ["Playing", "Test Subject 1"]),
            link("bbbbbbbbbbb", 3, ["Third", " Test Subject 3 "]),
            link("ccccccccccc", 2, []),
            link("ccccccccccc", 2, ["Second", "Test Subject 2"]),
            // Another playlist, and the first video again later in the mix.
            .init(url: "https://www.youtube.com/watch?v=ddddddddddd&list=PLother&index=4", texts: ["Other"]),
            link("aaaaaaaaaaa", 5, ["Playing again", "Test Subject 1"]),
        ]
        let known = [YouTubeRelatedVideo(id: "ccccccccccc", title: "", channel: "", views: nil,
                                         published: nil, duration: "4:39", thumbnailURL: nil)]
        let playlist = try XCTUnwrap(YouTubeRelated.playlist(
            fromPageLinks: links, videoID: "aaaaaaaaaaa", playlistID: list,
            playingPosition: nil, title: "Mix", known: known))
        XCTAssertEqual(playlist.videos.map(\.title), ["Playing", "Second", "Third", "Playing again"])
        XCTAssertEqual(playlist.positions, [1, 2, 3, 5])
        XCTAssertEqual(playlist.currentIndex, 0)
        XCTAssertEqual(playlist.videos[1].channel, "Test Subject 2")
        XCTAssertEqual(playlist.videos[1].duration, "4:39")
        XCTAssertEqual(playlist.videos[2].channel, "Test Subject 3")
        XCTAssertNil(playlist.videos[2].duration)

        // The tab's own &index= tells the repeat apart.
        let later = try XCTUnwrap(YouTubeRelated.playlist(
            fromPageLinks: links, videoID: "aaaaaaaaaaa", playlistID: list,
            playingPosition: 5, title: "Mix", known: []))
        XCTAssertEqual(later.currentIndex, 3)

        // No row of the playing video: the page shows another list.
        XCTAssertNil(YouTubeRelated.playlist(fromPageLinks: links, videoID: "eeeeeeeeeee", playlistID: list,
                                             playingPosition: nil, title: "", known: []))
    }

    func testSwitchKeepsThePlaylistAndItsEntry() throws {
        let script = try XCTUnwrap(YouTubeRelated.switchTabScript(
            bundleIdentifier: "com.apple.Safari", currentVideoID: "aaaaaaaaaaa", newVideoID: "bbbbbbbbbbb",
            playlistID: "RDaaaaaaaaaaa", position: 7))
        XCTAssertTrue(script.contains("watch?v=bbbbbbbbbbb&list=RDaaaaaaaaaaa&index=7"))
        XCTAssertEqual(YouTubeRelated.Tab(url: "https://www.youtube.com/watch?v=bbbbbbbbbbb&list=RDx&index=7", title: "").playlistPosition, 7)
    }


    func testUnexpectedReplyGivesNoVideos() {
        XCTAssertTrue(YouTubeRelated.relatedVideos(from: Data("{}".utf8)).isEmpty)
        XCTAssertTrue(YouTubeRelated.relatedVideos(from: Data("not json".utf8)).isEmpty)
    }

    func testReadsThePlayingVideosCounts() {
        // Trimmed from a real reply (January 2027).
        let json = """
        {"contents":{"twoColumnWatchNextResults":{"results":{"results":{"contents":[
          {"videoPrimaryInfoRenderer":{
            "viewCount":{"videoViewCountRenderer":{"viewCount":{"simpleText":"1,852,283,136 views"},"extraShortViewCount":{"simpleText":"1.8B"}}},
            "videoActions":{"menuRenderer":{"topLevelButtons":[{"segmentedLikeDislikeButtonViewModel":{"likeCountEntity":{"likeCountIfIndifferent":{"content":"19M"}}}}]}}
          }}
        ]}}}},
        "engagementPanels":[
          {"engagementPanelSectionListRenderer":{"panelIdentifier":"engagement-panel-structured-description"}},
          {"engagementPanelSectionListRenderer":{"panelIdentifier":"engagement-panel-comments-section",
            "header":{"engagementPanelTitleHeaderRenderer":{"contextualInfo":{"runs":[{"text":"2.4M"}]}}}}}
        ]}
        """
        XCTAssertEqual(YouTubeRelated.videoStats(from: Data(json.utf8)),
                       YouTubeVideoStats(views: "1.8B", likes: "19M", comments: "2.4M"))
    }

    func testHiddenLikesAndNoCountsGiveWhatIsThere() {
        // A channel hiding its likes shows the word "Like" instead.
        let json = """
        {"contents":{"twoColumnWatchNextResults":{"results":{"results":{"contents":[
          {"videoPrimaryInfoRenderer":{
            "viewCount":{"videoViewCountRenderer":{"extraShortViewCount":{"simpleText":"12K"}}},
            "videoActions":{"menuRenderer":{"topLevelButtons":[{"segmentedLikeDislikeButtonViewModel":{"likeCountEntity":{"likeCountIfIndifferent":{"content":"Like"}}}}]}}
          }}
        ]}}}}}
        """
        XCTAssertEqual(YouTubeRelated.videoStats(from: Data(json.utf8)),
                       YouTubeVideoStats(views: "12K", likes: nil, comments: nil))
        XCTAssertNil(YouTubeRelated.videoStats(from: Data("{}".utf8)))
    }

    func testReadsLikesAndViewsFromTheNewerReply() {
        // Newer replies leave the like button empty and write "453M views";
        // the likes are in the description's header, before the views.
        let json = """
        {"contents":{"twoColumnWatchNextResults":{"results":{"results":{"contents":[
          {"videoPrimaryInfoRenderer":{
            "viewCount":{"videoViewCountRenderer":{"shortViewCount":{"simpleText":"453M views"},"originalViewCount":"453445327"}},
            "videoActions":{"menuRenderer":{"topLevelButtons":[{"segmentedLikeDislikeButtonViewModel":{"likeCountEntity":{"key":"unset_like_count_entity_key"}}}]}}
          }}
        ]}}}},
        "engagementPanels":[
          {"engagementPanelSectionListRenderer":{"content":{"structuredDescriptionContentRenderer":{"items":[
            {"videoDescriptionHeaderRenderer":{"factoid":[
              {"factoidRenderer":{"value":{"simpleText":"20M"},"label":{"simpleText":"Likes"}}},
              {"viewCountFactoidRenderer":{"factoid":{"factoidRenderer":{"value":{"simpleText":"453,445,327"},"label":{"simpleText":"Views"}}}}},
              {"factoidRenderer":{"value":{"simpleText":"2005"},"label":{"simpleText":"Apr 24"}}}
            ]}}
          ]}}}}
        ]}
        """
        XCTAssertEqual(YouTubeRelated.videoStats(from: Data(json.utf8)),
                       YouTubeVideoStats(views: "453M", likes: "20M", comments: nil))
        // Only "453M views": the word goes.
        let short = json.replacingOccurrences(of: #","originalViewCount":"453445327""#, with: "")
        XCTAssertEqual(YouTubeRelated.videoStats(from: Data(short.utf8))?.views, "453M")
        // A placeholder "0" beside the full count written out.
        let placeholder = json.replacingOccurrences(of: #""originalViewCount":"453445327""#,
                                                    with: #""viewCount":{"simpleText":"23,612 views"},"originalViewCount":"0""#)
        XCTAssertEqual(YouTubeRelated.videoStats(from: Data(placeholder.utf8))?.views, "23K")
    }

    func testWritesCountsShortLikeYouTube() {
        XCTAssertEqual(YouTubeRelated.compactCount(1_852_283_136), "1.8B")
        XCTAssertEqual(YouTubeRelated.compactCount(12_345), "12K")
        XCTAssertEqual(YouTubeRelated.compactCount(1_000_000), "1M")
        XCTAssertEqual(YouTubeRelated.compactCount(987), "987")
    }

    func testPicksTheTabPlayingTheTitle() {
        let tabs = YouTubeRelated.parseTabs("""
        https://www.youtube.com/watch?v=aaaaaaaaaaa\t(3) Something else - YouTube
        https://www.youtube.com/watch?v=bbbbbbbbbbb\tHệ SI - Một Mét Dài Bằng Cái Gì? - YouTube

        """)
        XCTAssertEqual(tabs.count, 2)
        XCTAssertEqual(YouTubeRelated.playingTab(in: tabs, playingTitle: "hệ si - một mét dài bằng cái gì?")?.videoID, "bbbbbbbbbbb")
        // Two YouTube tabs and no title match: unknown, so lyrics stay.
        XCTAssertNil(YouTubeRelated.playingTab(in: tabs, playingTitle: "Unrelated song"))
        // A lone YouTube tab named otherwise isn't playing: the song comes from
        // elsewhere (Spotify's web player, named after its playlist).
        XCTAssertNil(YouTubeRelated.playingTab(in: Array(tabs.prefix(1)), playingTitle: "Unrelated song"))
        let withSpotify = YouTubeRelated.parseTabs("https://www.youtube.com/watch?v=aaaaaaaaaaa\tA video - YouTube\nhttps://open.spotify.com/\tSky - playlist | Spotify\n")
        XCTAssertNil(YouTubeRelated.playingTab(in: withSpotify, playingTitle: "bittersweet"))
        XCTAssertEqual(YouTubeRelated.playingTab(in: withSpotify, playingTitle: "a video")?.videoID, "aaaaaaaaaaa")
    }

    func testBrowsersWithScripting() {
        XCTAssertEqual(YouTubeRelated.browserKind(for: "com.apple.Safari"), .safari)
        XCTAssertEqual(YouTubeRelated.browserKind(for: "wang.zigao.zigzag"), .safari)
        XCTAssertNil(YouTubeRelated.browserKind(for: "app.zen-browser.zen"))
        XCTAssertEqual(YouTubeRelated.browserKind(for: "com.google.Chrome"), .chromium)
        XCTAssertEqual(YouTubeRelated.browserKind(for: "company.thebrowser.Browser"), .chromium)
        XCTAssertEqual(YouTubeRelated.browserKind(for: "company.thebrowser.dia"), .chromium)
        XCTAssertNil(YouTubeRelated.browserKind(for: "org.mozilla.firefox"))
        XCTAssertNil(YouTubeRelated.browserKind(for: "com.spotify.client"))
        XCTAssertNil(YouTubeRelated.browserKind(for: nil))
        XCTAssertTrue(YouTubeRelated.listTabsScript(bundleIdentifier: "com.apple.Safari", kind: .safari).contains("name of tab i"))
        XCTAssertTrue(YouTubeRelated.listTabsScript(bundleIdentifier: "com.google.Chrome", kind: .chromium).contains("title of tab i"))
    }

    func testSwitchScriptOnlyTakesValidIDs() throws {
        XCTAssertNil(YouTubeRelated.switchTabScript(bundleIdentifier: "com.apple.Safari", currentVideoID: "aaaaaaaaaaa", newVideoID: "x\" & do shell"))
        let script = try XCTUnwrap(YouTubeRelated.switchTabScript(bundleIdentifier: "com.apple.Safari", currentVideoID: "aaaaaaaaaaa", newVideoID: "bbbbbbbbbbb"))
        XCTAssertTrue(script.contains("\"https://www.youtube.com/watch?v=bbbbbbbbbbb\""))
    }
}

/// The Now Playing queue read by the bundled helper (Up Next in the lyrics panel).
final class NowPlayingQueueTests: XCTestCase {
    private let reply = """
    {"location":0,"items":[
      {"id":"A1","title":"bittersweet","artist":"Test Subject 1","album":"bittersweet - Single","duration":194.5,"artwork":"aGVsbG8="},
      {"id":"B2","title":"Second Song","artist":"Test Subject 2","album":""},
      {"id":"","title":"No identifier"},
      {"id":"C3","title":"Third Song"}
    ]}
    """

    func testListsTheSongsAfterThePlayingOne() throws {
        let items = try XCTUnwrap(NowPlayingQueue.upcoming(from: Data(reply.utf8), playingTitle: "Bittersweet "))
        XCTAssertEqual(items.map(\.id), ["B2", "C3"])
        XCTAssertEqual(items[0].artist, "Test Subject 2")
        XCTAssertNil(items[0].duration)
        XCTAssertNil(items[1].artwork)
    }

    func testReadsDurationAndArtwork() throws {
        let one = reply.replacingOccurrences(of: #""title":"bittersweet""#, with: #""title":"Other""#)
            .replacingOccurrences(of: #""title":"Second Song""#, with: #""title":"bittersweet""#)
        // Still nothing: the first item must be the song that plays.
        XCTAssertNil(NowPlayingQueue.upcoming(from: Data(one.utf8), playingTitle: "bittersweet"))

        let shifted = """
        {"location":0,"items":[{"id":"Z","title":"Now"},{"id":"A1","title":"Next","duration":194.5,"artwork":"aGVsbG8="}]}
        """
        let item = try XCTUnwrap(NowPlayingQueue.upcoming(from: Data(shifted.utf8), playingTitle: "Now")?.first)
        XCTAssertEqual(item.duration, 194.5)
        XCTAssertEqual(item.artwork, Data("hello".utf8))
    }

    func testAnotherAppsQueueOrAnErrorGivesNothing() {
        XCTAssertNil(NowPlayingQueue.upcoming(from: Data(reply.utf8), playingTitle: "A video in a browser"))
        XCTAssertNil(NowPlayingQueue.upcoming(from: Data(#"{"error":"timeout"}"#.utf8), playingTitle: "bittersweet"))
        XCTAssertNil(NowPlayingQueue.upcoming(from: Data("not json".utf8), playingTitle: "bittersweet"))
        // Only the playing song: nothing comes after it.
        XCTAssertEqual(NowPlayingQueue.upcoming(from: Data(#"{"location":0,"items":[{"id":"A","title":"Solo"}]}"#.utf8), playingTitle: "Solo"), [])
    }
}

final class StreamingTitleTests: XCTestCase {
    func testWatchTargets() {
        XCTAssertEqual(StreamingTitle.watchTarget(fromURL: "https://www.netflix.com/watch/80077368?trackId=1")?.id, "80077368")
        XCTAssertEqual(StreamingTitle.watchTarget(fromURL: "https://www.netflix.com/watch/80077368")?.service, .netflix)
        XCTAssertNil(StreamingTitle.watchTarget(fromURL: "https://www.netflix.com/browse"))
        XCTAssertEqual(StreamingTitle.watchTarget(fromURL: "https://www.disneyplus.com/en-gb/play/2f1b6f1c-aaaa")?.id, "2f1b6f1c-aaaa")
        XCTAssertEqual(StreamingTitle.watchTarget(fromURL: "https://www.disneyplus.com/video/abc")?.service, .disneyPlus)
        XCTAssertNil(StreamingTitle.watchTarget(fromURL: "https://www.disneyplus.com/browse/entity-1"))
        XCTAssertNil(StreamingTitle.watchTarget(fromURL: "https://notnetflix.com/watch/1"))
    }

    func testPlayingTab() {
        let tabs = StreamingTitle.parseTabs(
            "https://www.netflix.com/browse\tNetflix\n"
            + "https://www.netflix.com/watch/1\tNetflix\n"
            + "https://www.disneyplus.com/play/x\tWatch Test Show | Disney+\n"
        )
        XCTAssertEqual(StreamingTitle.playingTab(in: tabs, playingTitle: "Netflix")?.url, "https://www.netflix.com/watch/1")
        XCTAssertEqual(StreamingTitle.playingTab(in: tabs, playingTitle: "Test Show")?.url, "https://www.disneyplus.com/play/x")
        XCTAssertEqual(StreamingTitle.playingTab(in: tabs, playingTitle: "Disney+")?.url, "https://www.disneyplus.com/play/x")
        XCTAssertNil(StreamingTitle.playingTab(in: tabs, playingTitle: "Some Song"))
    }

    func testDisneyTitleFromTab() {
        XCTAssertEqual(StreamingTitle.disneyTitle(fromTabTitle: "Watch Test Show | Disney+"), "Test Show")
        XCTAssertEqual(StreamingTitle.disneyTitle(fromTabTitle: "Test Film"), "Test Film")
        XCTAssertNil(StreamingTitle.disneyTitle(fromTabTitle: "Disney+"))
    }

    func testNetflixSeriesWithEpisode() {
        let html = #"""
        <script type="application/ld+json">{"@type":"TVSeries","name":"Test Show","description":"A show.","genre":"Horror","contentRating":"16+","dateCreated":"2016-7-15","numberOfSeasons":2,"image":"https://example.com/p.jpg","actors":[{"name":"Test Subject 1"},{"name":"Test Subject 2"}],"creators":[{"name":"Test Subject 3"}]}</script>
        "__typename":"Season","x":1,"__typename":"Episode","videoId":11,"number":1,"title":"One"
        "__typename":"Season","x":2,"__typename":"Episode","videoId":21,"number":1,"runtimeSec":3000,"shortSynopsis":"It\x27s back.","title":"Chapter\x20Two"
        """#
        let info = StreamingTitle.netflix(fromHTML: html, watchID: "21")
        XCTAssertEqual(info?.title, "Test Show")
        XCTAssertEqual(info?.isSeries, true)
        XCTAssertEqual(info?.episode, "S2, E1 · Chapter Two")
        XCTAssertEqual(info?.synopsis, "It's back.")
        XCTAssertEqual(info?.year, "2016")
        XCTAssertEqual(info?.genres, ["Horror"])
        XCTAssertEqual(info?.rating, "16+")
        XCTAssertEqual(info?.seasons, 2)
        XCTAssertEqual(info?.cast, ["Test Subject 1", "Test Subject 2"])
        XCTAssertEqual(info?.creators, ["Test Subject 3"])
        XCTAssertEqual(info?.subtitle, "S2, E1 · Chapter Two")
    }

    func testNetflixFilm() {
        let html = #"<script type="application/ld+json">{"@type":"Movie","name":"Test Film","dateCreated":"2021-11-12","directors":[{"name":"Test Subject 1"}]}</script>"#
        let info = StreamingTitle.netflix(fromHTML: html, watchID: "5")
        XCTAssertEqual(info?.isSeries, false)
        XCTAssertNil(info?.episode)
        XCTAssertEqual(info?.directors, ["Test Subject 1"])
        XCTAssertEqual(info?.subtitle, "Netflix")
        XCTAssertNil(StreamingTitle.netflix(fromHTML: "<html></html>", watchID: "5"))
    }

    func testTVmaze() {
        let json = #"{"name":"Test Show","genres":["Drama","Fantasy"],"premiered":"2021-06-09","ended":"2023-11-09","summary":"<p>A <b>show</b> &amp; more.</p>","image":{"original":"https://example.com/o.jpg"},"_embedded":{"cast":[{"person":{"name":"Test Subject 1"}},{"person":{"name":"Test Subject 1"}}],"crew":[{"type":"Creator","person":{"name":"Test Subject 2"}},{"type":"Producer","person":{"name":"Test Subject 3"}}]}}"#
        let info = StreamingTitle.tvmaze(from: Data(json.utf8), title: "test show", service: .disneyPlus)
        XCTAssertEqual(info?.year, "2021–2023")
        XCTAssertEqual(info?.synopsis, "A show & more.")
        XCTAssertEqual(info?.cast, ["Test Subject 1"])
        XCTAssertEqual(info?.creators, ["Test Subject 2"])
        XCTAssertNil(StreamingTitle.tvmaze(from: Data(json.utf8), title: "Another Show", service: .disneyPlus))
    }

    func testWikidata() {
        let search = #"{"search":[{"id":"Q1","description":"2019 song"},{"id":"Q2","description":"2019 American animated film"}]}"#
        XCTAssertEqual(StreamingTitle.wikidataFilmID(from: Data(search.utf8)), "Q2")

        func claim(_ id: String) -> String { #"{"mainsnak":{"datavalue":{"value":{"id":"\#(id)"}}}}"# }
        let entity = #"{"entities":{"Q2":{"claims":{"P57":[\#(claim("Q10"))],"P161":[\#(claim("Q20"))],"P725":[\#(claim("Q20")),\#(claim("Q21"))],"P136":[\#(claim("Q30"))],"P577":[{"mainsnak":{"datavalue":{"value":{"time":"+2020-01-01T00:00:00Z"}}}},{"mainsnak":{"datavalue":{"value":{"time":"+2019-11-22T00:00:00Z"}}}}]},"sitelinks":{"enwiki":{"title":"Test Film"}}}}}"#
        let film = StreamingTitle.wikidataFilm(from: Data(entity.utf8), id: "Q2")
        XCTAssertEqual(film?.directors, ["Q10"])
        XCTAssertEqual(film?.cast, ["Q20", "Q21"])
        XCTAssertEqual(film?.genres, ["Q30"])
        XCTAssertEqual(film?.year, "2019")
        XCTAssertEqual(film?.article, "Test Film")

        let labels = #"{"entities":{"Q10":{"labels":{"en":{"value":"Test Subject 1"}}}}}"#
        XCTAssertEqual(StreamingTitle.wikidataLabels(from: Data(labels.utf8)), ["Q10": "Test Subject 1"])
        XCTAssertEqual(StreamingTitle.wikidataGenre("science fiction film"), "Science fiction")
    }
}

final class StreamingPlaybackTests: XCTestCase {
    func testEpisodeNeighboursAcrossSeasons() {
        let html = #"""
        <script type="application/ld+json">{"@type":"TVSeries","name":"Test Show"}</script>
        "__typename":"Season","__typename":"Episode","videoId":11,"number":1,"title":"A","__typename":"Episode","videoId":12,"number":2,"title":"B"
        "__typename":"Season","__typename":"Episode","videoId":21,"number":1,"title":"C"
        """#
        XCTAssertEqual(StreamingTitle.netflixEpisodeIDs(in: html), ["11", "12", "21"])
        let middle = StreamingTitle.netflix(fromHTML: html, watchID: "12")
        XCTAssertEqual(middle?.previousEpisodeID, "11")
        XCTAssertEqual(middle?.nextEpisodeID, "21")
        let first = StreamingTitle.netflix(fromHTML: html, watchID: "11")
        XCTAssertNil(first?.previousEpisodeID)
        XCTAssertEqual(first?.nextEpisodeID, "12")
        XCTAssertNil(StreamingTitle.netflix(fromHTML: html, watchID: "21")?.nextEpisodeID)
    }

    func testPlaybackJSON() {
        let playback = StreamingTitle.netflixPlayback(fromJSON: #"{"t":61.5,"d":1800,"path":"/watch/81594703"}"#)
        XCTAssertEqual(playback, .init(elapsed: 61.5, duration: 1800, watchID: "81594703"))
        XCTAssertNil(StreamingTitle.netflixPlayback(fromJSON: #"{"t":null,"d":null,"path":"/browse"}"#))
    }

    func testScripts() {
        XCTAssertEqual(StreamingTitle.appleScriptString(#"a"b\c"#), #""a\"b\\c""#)
        XCTAssertNil(StreamingTitle.netflixNavigateScript(bundleIdentifier: "com.apple.Safari", watchID: "1\" & evil"))
        XCTAssertTrue(StreamingTitle.netflixSeekJavaScript(to: 12.34).contains("seek(12340)"))
        XCTAssertTrue(StreamingTitle.netflixJavaScriptScript(bundleIdentifier: "com.apple.Safari", kind: .safari, javaScript: "1").contains("do JavaScript \"1\" in t"))
    }
}

final class DisneyPlusTitleTests: XCTestCase {
    func testMediaDetailsBlock() {
        let html = #"""
        <meta property="og:image" content="https://example.com/i.jpg?a=1&amp;b=2">
        <script>{"sections":[{"_type":"Hero","x":"{not json}"},{"_type":"MediaDetails","_id":"x","title":"Test Film","summary":"A \"film\" {with braces}.","runtimeMs":6527000,"release":"2000","genres":["Comedy"],"ratings":[{"title":"Rating:","image":{"alt":"12+"}}],"credits":[{"heading":"Director:","items":[{"displayText":"Test Subject 1"}]},{"heading":"Cast:","items":[{"displayText":"Test Subject 2"},{"displayText":"Test Subject 3"}]}],"customFields":[{"heading":"Category:","value":"Movies"}]}]}</script>
        """#
        let info = StreamingTitle.disneyPlus(fromHTML: html)
        XCTAssertEqual(info?.title, "Test Film")
        XCTAssertEqual(info?.synopsis, #"A "film" {with braces}."#)
        XCTAssertEqual(info?.year, "2000")
        XCTAssertEqual(info?.genres, ["Comedy"])
        XCTAssertEqual(info?.rating, "12+")
        XCTAssertEqual(info?.directors, ["Test Subject 1"])
        XCTAssertEqual(info?.cast, ["Test Subject 2", "Test Subject 3"])
        XCTAssertEqual(info?.isSeries, false)
        XCTAssertEqual(info?.artworkURL?.absoluteString, "https://example.com/i.jpg?a=1&b=2")
        XCTAssertNil(StreamingTitle.disneyPlus(fromHTML: "<html>404</html>"))
    }

    func testPlayKindFromContext() {
        let movie = Data("x urn:ds:cmp:eva:movie".utf8).base64EncodedString()
        XCTAssertEqual(StreamingTitle.disneyPlayIsMovie(url: "https://www.disneyplus.com/play/a?contextId=\(movie.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)"), true)
        let episode = Data("x urn:ds:cmp:eva:episode".utf8).base64EncodedString()
        XCTAssertEqual(StreamingTitle.disneyPlayIsMovie(url: "https://www.disneyplus.com/play/a?contextId=\(episode.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)"), false)
        XCTAssertNil(StreamingTitle.disneyPlayIsMovie(url: "https://www.disneyplus.com/play/a"))
    }
}

final class StreamingPlaybackServiceTests: XCTestCase {
    func testDisneyPlaybackReadsItsOwnPath() {
        let reply = StreamingTitle.playback(fromJSON: #"{"t":10,"d":6527,"path":"/eu/en-gb/play/d207a962-45f1"}"#, service: .disneyPlus)
        XCTAssertEqual(reply, .init(elapsed: 10, duration: 6527, watchID: "d207a962-45f1"))
        XCTAssertTrue(StreamingTitle.disneySeekJavaScript(to: 42).contains("b.currentTime=42"))
        XCTAssertEqual(StreamingTitle.watchURLFragment(for: .netflix), "netflix.com/watch/")
    }

    func testNetflixWatchURLStartsAtWholeSeconds() {
        XCTAssertEqual(StreamingTitle.netflixWatchURL(id: "81594704")?.absoluteString,
                       "https://www.netflix.com/watch/81594704")
        XCTAssertEqual(StreamingTitle.netflixWatchURL(id: "81594704", at: 61.8)?.absoluteString,
                       "https://www.netflix.com/watch/81594704?t=61")
        XCTAssertEqual(StreamingTitle.netflixWatchURL(id: "81594704", at: -3)?.absoluteString,
                       "https://www.netflix.com/watch/81594704?t=0")
        XCTAssertNil(StreamingTitle.netflixWatchURL(id: "8159/../x"))
        XCTAssertNil(StreamingTitle.netflixWatchURL(id: ""))
    }
}

final class NotchTooltipPlacementTests: XCTestCase {
    func testTipNearAnEdgeMovesInside() {
        // A 200-wide tip under a button 10 from the right edge of a 600 layer.
        XCTAssertEqual(NotchTooltipLayer.centreX(590, width: 200, in: 600), 492)
        XCTAssertEqual(NotchTooltipLayer.centreX(5, width: 200, in: 600), 108)
        XCTAssertEqual(NotchTooltipLayer.centreX(300, width: 200, in: 600), 300)
        // Wider than the layer: centred.
        XCTAssertEqual(NotchTooltipLayer.centreX(590, width: 700, in: 600), 300)
    }
}

final class ScrubberHoverAndScrollingLineTests: XCTestCase {
    func testHoverTimeFollowsThePointerAlongTheTrack() {
        XCTAssertEqual(MusicSliderView.time(atX: 50, width: 200, duration: 1800), 450)
        XCTAssertEqual(MusicSliderView.time(atX: -10, width: 200, duration: 1800), 0)
        XCTAssertEqual(MusicSliderView.time(atX: 250, width: 200, duration: 1800), 1800)
        XCTAssertEqual(MusicSliderView.time(atX: 50, width: 0, duration: 1800), 0)
    }

    func testHoverTimeSitsBesideThePointer() {
        // Room on the right: just past the pointer.
        XCTAssertEqual(MusicSliderView.tipCentreX(pointerX: 100, tipWidth: 40, trackWidth: 300), 136)
        // Near the end: on the pointer's left instead.
        XCTAssertEqual(MusicSliderView.tipCentreX(pointerX: 280, tipWidth: 40, trackWidth: 300), 254)
    }

    func testOnlyALongLineScrolls() {
        XCTAssertEqual(ScrollingLine.overflow(textWidth: 120, room: 200), 0)
        XCTAssertEqual(ScrollingLine.overflow(textWidth: 260, room: 200), 60)
        XCTAssertEqual(ScrollingLine.overflow(textWidth: 260, room: 0), 0)
    }

    func testMarqueeRunsOnAndWrapsAroundWithoutGoingBack() {
        let cycle: CGFloat = 280
        XCTAssertEqual(ScrollingLine.offset(elapsed: -1, cycle: cycle), 0)
        XCTAssertEqual(ScrollingLine.offset(elapsed: 5, cycle: cycle), -140, accuracy: 0.001)
        // One whole cycle (10 s at 28 pt/s) later it is where it began, and
        // it keeps moving left from there rather than turning back.
        XCTAssertEqual(ScrollingLine.offset(elapsed: 10, cycle: cycle), 0, accuracy: 0.001)
        XCTAssertEqual(ScrollingLine.offset(elapsed: 11, cycle: cycle), -28, accuracy: 0.001)
    }
}

final class SiteIconTests: XCTestCase {
    func testLargestIconComesFirst() {
        let page = URL(string: "https://www.example.com/")!
        let html = """
        <link rel="shortcut icon" href="/favicon.ico">
        <link rel="icon" href="https://www.example.com/img/favicon_32x32.png" sizes="32x32">
        <link rel='icon' sizes='144x144' href='/img/favicon_144x144.png'>
        <link rel="mask-icon" href="/mask.svg">
        <link rel="stylesheet" href="/style.css">
        """
        XCTAssertEqual(SiteIcon.iconURLs(inHTML: html, page: page).map(\.absoluteString), [
            "https://www.example.com/img/favicon_144x144.png",
            "https://www.example.com/img/favicon_32x32.png",
            "https://www.example.com/favicon.ico",
        ])
    }

    func testAppleTouchIconWithoutSizeCountsAsLarge() {
        let page = URL(string: "https://www.example.com/")!
        let html = #"<link rel="icon" href="/a.png" sizes="64x64"><link rel="apple-touch-icon" href="/touch.png">"#
        XCTAssertEqual(SiteIcon.iconURLs(inHTML: html, page: page).first?.absoluteString,
                       "https://www.example.com/touch.png")
    }

    func testWebAppsShowTheirBrowser() {
        XCTAssertEqual(StreamingTitle.browser(ofWebApp: "com.apple.Safari.WebApp.00000000-0000-0000-0000-000000000000"), "com.apple.Safari")
        XCTAssertEqual(StreamingTitle.browser(ofWebApp: "com.google.Chrome.app.abcdef"), "com.google.Chrome")
        XCTAssertNil(StreamingTitle.browser(ofWebApp: "com.apple.Safari"))
        XCTAssertTrue(StreamingTitle.isWebApp("com.brave.Browser.app.abcdef"))
    }
}

final class PinnedVideoTitleTests: XCTestCase {
    private let safari = "com.apple.Safari"
    private let webApp = "com.apple.Safari.WebApp.00000000-0000-0000-0000-000000000000"

    func testEpisodeLineKeepsSeasonAndEpisode() {
        var info = StreamingTitleInfo(service: .netflix, title: "Test Show")
        XCTAssertEqual(info.closedNotchLine, "Test Show")
        info.episode = "S1, E5 · Test Episode"
        XCTAssertEqual(info.closedNotchLine, "Test Show · S1, E5")
    }

    func testFilmOrEpisodeNameWinsOverTheBrowsersTitle() {
        var info = StreamingTitleInfo(service: .netflix, title: "Test Show")
        info.episode = "S2, E1 · Test Episode"
        XCTAssertEqual(PinnedLyricsView.videoTitleLine(streaming: info, songTitle: "Test Show",
            bundleIdentifier: webApp, availability: .unavailable), "Test Show · S2, E1")
    }

    func testVideoTitleInABrowser() {
        XCTAssertEqual(PinnedLyricsView.videoTitleLine(streaming: nil, songTitle: "Test Video",
            bundleIdentifier: safari, availability: .unavailable), "Test Video")
        // Netflix's placeholder name says nothing.
        XCTAssertNil(PinnedLyricsView.videoTitleLine(streaming: nil, songTitle: "Netflix",
            bundleIdentifier: safari, availability: .unavailable))
    }

    func testLyricsAndMusicAppsKeepTheirLine() {
        XCTAssertNil(PinnedLyricsView.videoTitleLine(streaming: nil, songTitle: "Test Song",
            bundleIdentifier: safari, availability: .timed))
        XCTAssertNil(PinnedLyricsView.videoTitleLine(streaming: nil, songTitle: "Test Song",
            bundleIdentifier: "com.apple.Music", availability: .unavailable))
    }
}

final class TrackGapTests: XCTestCase {
    func testNothingPlayingReportsAreGaps() {
        XCTAssertTrue(MusicManager.isTrackGap(title: "", artist: ""))
        XCTAssertTrue(MusicManager.isTrackGap(title: "  ", artist: "Unknown"))
        XCTAssertTrue(MusicManager.isTrackGap(title: "Not Playing", artist: ""))
        XCTAssertFalse(MusicManager.isTrackGap(title: "Vết Mưa", artist: ""))
        XCTAssertFalse(MusicManager.isTrackGap(title: "", artist: "Test Subject 1"))
    }
}

final class YouTubeMusicQueueTests: XCTestCase {
    func testPlayerPageAndList() {
        let page = "https://music.youtube.com/watch?v=7A2IpdzV9GU&list=RDAMVM7A2IpdzV9GU"
        XCTAssertTrue(YouTubeMusicQueue.isPlayerPage(page))
        XCTAssertFalse(YouTubeMusicQueue.isPlayerPage("https://www.youtube.com/watch?v=7A2IpdzV9GU"))
        XCTAssertFalse(YouTubeMusicQueue.isPlayerPage("https://music.youtube.com/library"))
        XCTAssertEqual(YouTubeMusicQueue.listID(fromURL: page), "RDAMVM7A2IpdzV9GU")
        XCTAssertEqual(YouTubeMusicQueue.playerURL(videoID: "abcdefghijk", listID: "RDAMVM7A2IpdzV9GU")?.absoluteString,
                       "https://music.youtube.com/watch?v=abcdefghijk&list=RDAMVM7A2IpdzV9GU")
        XCTAssertNil(YouTubeMusicQueue.playerURL(videoID: "bad\"id", listID: nil))
    }

    func testQueueFromPageJSON() throws {
        let json = """
        {"title":"Test Radio","items":[
          {"t":"Song One","a":"Test Subject 1","d":"3:18","id":"aaaaaaaaaaa","s":false,"img":"https://lh3.googleusercontent.com/x"},
          {"t":" Song Two ","a":"Test Subject 2","d":"4:01","id":"bbbbbbbbbbb","s":true,"img":""},
          {"t":"","a":"","d":"","id":"","s":false,"img":""}
        ]}
        """
        let queue = try XCTUnwrap(YouTubeMusicQueue.queue(fromJSON: json))
        XCTAssertEqual(queue.source, "Test Radio")
        XCTAssertEqual(queue.tracks.count, 2)
        XCTAssertEqual(queue.currentIndex, 1)
        XCTAssertEqual(queue.tracks[1].title, "Song Two")
        XCTAssertEqual(queue.tracks[0].videoID, "aaaaaaaaaaa")
        XCTAssertNil(queue.tracks[1].thumbnailURL)
    }

    func testPlayingRowIsTheOneWithTheOtherVerb() throws {
        let rows = [
            YouTubeMusicQueue.AXRow(title: "Song One", artist: "A", duration: "3:00", playLabel: "Phát Song One"),
            YouTubeMusicQueue.AXRow(title: "Song Two", artist: "B", duration: "3:10", playLabel: "Tạm dừng Song Two"),
            YouTubeMusicQueue.AXRow(title: "Song Three", artist: "C", duration: "2:50", playLabel: "Phát Song Three")
        ]
        let queue = try XCTUnwrap(YouTubeMusicQueue.queue(fromRows: rows, source: "Mix", playingTitle: "Song One"))
        XCTAssertEqual(queue.currentIndex, 1)
        XCTAssertEqual(queue.source, "Mix")
    }

    func testPlayingRowFallsBackToTheTitle() throws {
        let rows = [
            YouTubeMusicQueue.AXRow(title: "Song One", artist: "A", duration: nil, playLabel: ""),
            YouTubeMusicQueue.AXRow(title: "Sóng Two", artist: "B", duration: nil, playLabel: "")
        ]
        let queue = try XCTUnwrap(YouTubeMusicQueue.queue(fromRows: rows, source: "", playingTitle: "song two"))
        XCTAssertEqual(queue.currentIndex, 1)
    }

    func testSearchPicksTheSameTitleAndLength() {
        func item(_ id: String, _ title: String, _ details: String) -> String {
            """
            {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"\(id)"},
              "thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://lh3.example/\(id)=w60"},{"url":"https://lh3.example/\(id)=w120"}]}}},
              "flexColumns":[
              {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"\(title)"}]}}},
              {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Test Subject 1"},{"text":" • "},{"text":"\(details)"}]}}}
            ]}}
            """
        }
        let data = Data("""
        {"contents":{"list":[\(item("rrrrrrrrrrr", "Song One (Remix)", "4:40")),
                             \(item("lllllllllll", "Song One", "5:02")),
                             \(item("ooooooooooo", "Song One", "3:18"))]}}
        """.utf8)
        let track = YouTubeMusicTrack(title: "Song One", artist: "Test Subject 1", duration: "3:18", videoID: nil, thumbnailURL: nil)
        let match = YouTubeMusicQueue.match(inSearch: data, for: track)
        XCTAssertEqual(match?.videoID, "ooooooooooo")
        XCTAssertEqual(match?.thumbnailURL?.absoluteString, "https://lh3.example/ooooooooooo=w120")
        let other = YouTubeMusicTrack(title: "Song One", artist: "", duration: "9:99", videoID: nil, thumbnailURL: nil)
        XCTAssertEqual(YouTubeMusicQueue.match(inSearch: data, for: other)?.videoID, "lllllllllll")
        let missing = YouTubeMusicTrack(title: "Nothing", artist: "", duration: nil, videoID: nil, thumbnailURL: nil)
        XCTAssertNil(YouTubeMusicQueue.match(inSearch: data, for: missing))
    }
}
