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

## Considered: reporting plays to YouTube

InnerTube `player` returns `playbackTracking.videostatsPlaybackUrl`; a GET with `ver=2`, `c=WEB_REMIX` and a random `cpn` returns 204. Tested signed out on 2026-12-22: accepted, but Home didn't visibly change 15 s later. It isn't built. If it is: opt-in, each real play once, no backfill, off when history is off. It breaks YouTube's terms and an account risk can't be ruled out.
