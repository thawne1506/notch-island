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
