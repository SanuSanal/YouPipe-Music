# Personalization (Home, languages, charts)

YouTube never hears about plays made in this app, so its Home rows stay generic ("Take it easy", mostly English pop) even with the right location. The app adds its own rows and reorders YouTube's.

## Home's own rows (`lib/data/home_personalizer.dart`)

`HomeController` loads YouTube's feed and `HomePersonalizer.rows()` side by side, and puts the app's rows on top, in this order:

| Row | Source |
|---|---|
| Your top songs | Local history and likes, by plays with a 14-day decay. Needs 8 songs |
| Because you listened to … (up to two) | The Related page and radio of a random favourite, without songs already in the history or likes |
| Latest in *language* | One playlist per music language |
| Similar to *artist* | The artists on the first favourite's Related page |
| Playlists in your languages | A featured-playlist search per language, taking turns |

- **A row that fails or takes over 3 s is left out** and logged (`home` in the Error log). `rows()` never throws. Rows normally take under 1 s on the phone. On 2026-12-22 the playlist searches stalled for a whole session (cause unproven; from the PC one search was held for 7 s and then refused with a 403).
- **A Home that failed to load** is retried by Riverpod 10 times (about 40 s), then again whenever the connection changes (`networkProvider`) or the app is reopened. Explore does the same (`_ReloadsAfterFailure` in `providers.dart`). These reloads go through a watched counter (`_reloadsProvider`): `invalidateSelf` wouldn't give the page new retries.
- **Language rows are kept in memory for 6 hours** (`HomeRowCache`), also to send fewer requests. An older row stands in when loading fails, and a row that arrives late is there on the next load.
- **"Save listening history" off:** the rows use likes only.
- **Privacy:** the history stays on the phone, but YouTube sees which songs are used as seeds.
- **A selected chip** shows YouTube's page as it is.
- **Android Auto's Home** still shows YouTube's plain feed.

## The order of YouTube's rows

`rank()` keeps YouTube's order within three groups: rows with the user's artists or languages, the rest, then rows made only of editorial playlists (`RDCLAK5uy_…`) in other languages. It goes by content because titles are translated and change. Users who picked English keep those playlists in place. Without history, likes or languages nothing moves. Later pages are ranked on their own, so rows on screen never jump.

## Music languages (`lib/data/music_languages.dart`)

- Settings → Content → Music languages (`musicLanguages`), several at once. It's separate from Language (`hl`), which only translates titles.
- Each language has a fixed playlist for "Latest in …". Avoid yearly ones ("Malayalam Hits 2026"): they stop being updated. The search finds the current year's.
- The search also returns other languages, so only titles with the language's `keywords` are kept. It's sent with `hl: en` for that reason.
- `live_test.dart` checks every language. Bengali is missing because YouTube Music has no current playlist for it.

## Charts

Charts follow Settings → Location (see innertube.md).

## Reporting plays to YouTube (`lib/player/play_reporter.dart`)

Settings → Privacy & storage → "Share plays with YouTube Music" (`reportPlays`), **off by default**. YouTube then learns from what's played here, so its own Home rows keep up. It needs sign-in and "Save listening history"; signing out turns it off, so the next account is asked again. Turning it on asks first, because it writes to the account and breaks YouTube's terms: an account risk can't be ruled out.

- **What is reported:** real listening only, never past plays. A song counts after 10 s; then the parts heard are sent every 30 s and on pause, seek or song change. Skipped parts aren't sent. Repeating a song is a new play.
- **Offline:** a play whose start couldn't be sent is reported once there's network again, while the song still plays. Nothing is stored for later, and the parts heard offline are lost. A refusal goes in the error log once and ends the reports for that play.
- **Video mode** reports the song, not the video, and never past the song's length: the music video can be longer.
- **`PlayReporter` exists only while the setting is on** (`playReporterProvider`), so its one-second timer costs nothing otherwise.
- **How:** InnerTube `player` returns `playbackTracking`. GET `videostatsPlaybackUrl` at the start, then `videostatsWatchtimeUrl` as it plays, with `ver=2`, `c=WEB_REMIX` and one random `cpn` per play. Each returns 204. `player` needs the current `signatureTimestamp`: without it the answer is UNPLAYABLE, with no `playbackTracking`. It's a day count since 1970, so the app sends today's; on 2026-12-22, 20600 to 20900 worked and 20000 didn't.
- **The account's cookie goes with every report,** so report URLs are only used on `music.youtube.com`.

### What the tests showed (2026-12-22)

- **From the app, on a phone:** 45 s of one song showed up in the account's history, and related songs on its Home, within minutes. A song heard for under 10 s wasn't reported.
- **Phone, everyday use:** 13 songs matched the account's history exactly, with two skipped songs left out. That covered eight automatic song changes with the screen off (on the charger), a seek, repeat one, 2x speed, switching to the video, and Wi-Fi off and on. Not tested: casting, hours in deep sleep on battery, a really expired sign-in.
- **Signed-in test (2026-12-22, spare account, desktop web page):** Home was already Malayalam and Tamil from plays months old. Five fado songs really played on the site put 13 Portuguese songs in the 20 "Song mixes" within minutes. Then three Finnish folk songs were only reported (three requests each, no audio): all three appeared in the history, and a song by one of those artists became the first pick. Removing the plays from the history turned Home back at once. One run, one account. Signing in alone already gave the app a personal Home, with no reporting.
- **Signed-out test (2026-12-22):** fresh anonymous visitors, `gl=US`. Two reported six Malayalam songs in real time (40 s each), one only called `player`, two did nothing. Right after, 90 s later and once more after that, no Home had a single related item (0 of about 90), the same as the controls. `gl=IN` as a check of the detector found 7. A 204 only means the request was received.
- **Limits of that test:** the network was in the EU without cookie consent, where YouTube may not personalize signed-out visitors, and six songs is little. `FEmusic_history` needs sign-in, so signed out there's no way to see whether a play was recorded.
