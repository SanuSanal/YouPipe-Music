/// A language the user listens to (Settings → Content → Music languages). It's separate from the
/// app language (`hl`), which only translates YouTube's titles.
class MusicLanguage {
  const MusicLanguage(this.code, this.name, {required this.latest, this.query, this.keywords = const []});

  final String code;
  final String name;

  /// YouTube Music's own, regularly updated playlist of new or current songs in the language.
  final String latest;

  /// Featured-playlist search behind "Playlists for you"; null adds none.
  final String? query;

  /// Lower-case words that mark a playlist as being in this language. The search also returns other
  /// languages' playlists, so only titles with one of these are kept.
  final List<String> keywords;

  bool matches(String title) {
    final t = title.toLowerCase();
    return keywords.any(t.contains);
  }
}

/// The playlist ids were checked against the live API on 2026-12-22 (docs/innertube.md). `live_test.dart`
/// loads each one. Bengali is missing because YouTube Music has no current playlist for it.
const musicLanguages = [
  MusicLanguage(
    'ar',
    'Arabic',
    latest: 'RDCLAK5uy_ksrOxmH_kkt-K2VZcdozM8yfRKExbPdv8',
    query: 'Arabic hits',
    keywords: ['arabic', 'araby'],
  ),
  MusicLanguage(
    'bho',
    'Bhojpuri',
    latest: 'RDCLAK5uy_nlUHwf0SaQlGN6n_1ZtWhhplysMPwjP2k',
    query: 'Bhojpuri hits',
    keywords: ['bhojpuri'],
  ),
  MusicLanguage('en', 'English', latest: 'RDCLAK5uy_lx_HcGQ3dqhBbBk3aaZPWoy2trdcdhfio'),
  MusicLanguage(
    'fr',
    'French',
    latest: 'RDCLAK5uy_mCvOm3kQy1RTBwDOGYkNhtHwMO89ffquk',
    query: 'French hits',
    keywords: ['french', 'français'],
  ),
  MusicLanguage(
    'de',
    'German',
    latest: 'PL4fGSI1pDJn6KpOXlp0MH8qA9tngXaUJ-',
    query: 'Deutsche hits',
    keywords: ['german', 'deutsch'],
  ),
  MusicLanguage(
    'gu',
    'Gujarati',
    latest: 'RDCLAK5uy_n2S5rcCsh7xTdULPMqgPaFdaleM43gKGg',
    query: 'Gujarati hits',
    keywords: ['gujarati'],
  ),
  MusicLanguage(
    'hi',
    'Hindi',
    latest: 'RDCLAK5uy_nNhhgRET3NcJ4SJBvqhAIJ6t7vjsQYowc',
    query: 'Bollywood Hitlist',
    keywords: ['hindi', 'bollywood'],
  ),
  MusicLanguage(
    'id',
    'Indonesian',
    latest: 'PL4fGSI1pDJn5ObxTlEPlkkornHXUiKX1z',
    query: 'Indonesian hits',
    keywords: ['indonesia'],
  ),
  MusicLanguage(
    'it',
    'Italian',
    latest: 'PL4fGSI1pDJn5JiDypHxveEplQrd7XQMlX',
    query: 'Italian hits',
    keywords: ['italian', 'italy', 'sanremo'],
  ),
  MusicLanguage(
    'ja',
    'Japanese',
    latest: 'RDCLAK5uy_nbK9qSkqYZvtMXH1fLCMmC1yn8HEm0W90',
    query: 'Japanese hits',
    keywords: ['japan', 'j-pop', 'j-hits', 'anime'],
  ),
  MusicLanguage(
    'kn',
    'Kannada',
    latest: 'RDCLAK5uy_k2CeIv7y1di4d2-Hu2fSz8o9lqwaccApA',
    query: 'Kannada hits',
    keywords: ['kannada', 'sandalwood'],
  ),
  MusicLanguage(
    'ko',
    'Korean',
    latest: 'RDCLAK5uy_mVBAam6Saaqa_DeJRxGkawqqxwPTBrGXM',
    query: 'K-Pop Hitlist',
    keywords: ['korean', 'k-pop'],
  ),
  MusicLanguage(
    'ml',
    'Malayalam',
    latest: 'RDCLAK5uy_kyttsX1y1cRq3B6X-ohiJJHwxkCArzPds',
    query: 'Malayalam hits',
    keywords: ['malayalam', 'mollywood'],
  ),
  MusicLanguage(
    'mr',
    'Marathi',
    latest: 'RDCLAK5uy_lPLkuWxHLB8T7LtGhgvzV96RZjkpI93pg',
    query: 'Marathi hits',
    keywords: ['marathi'],
  ),
  MusicLanguage(
    'pt',
    'Portuguese (Brazil)',
    latest: 'RDCLAK5uy_k5faEHND0iXJljeASESqJ3A8UtRr2FL00',
    query: 'Sertanejo hits',
    keywords: ['sertanejo', 'topnejo', 'brazil', 'brega'],
  ),
  MusicLanguage(
    'pa',
    'Punjabi',
    latest: 'RDCLAK5uy_mk3xwsayv9PxawuXS-U6ao9eMeNmSwYAM',
    query: 'Punjabi hits',
    keywords: ['punjab'],
  ),
  MusicLanguage(
    'ru',
    'Russian',
    latest: 'PL4fGSI1pDJn5C8dBiYt0BTREyCHbZ47qc',
    query: 'Russian hits',
    keywords: ['russia'],
  ),
  MusicLanguage(
    'es',
    'Spanish',
    latest: 'RDCLAK5uy_npkgrjOge0uceDgFNjxp5ymEDMdUUHQ_4',
    query: 'Éxitos Latinos',
    keywords: ['latin', 'spanish', 'éxitos'],
  ),
  MusicLanguage(
    'ta',
    'Tamil',
    latest: 'RDCLAK5uy_nVQAtE2KBWk-ROQIc5o39Oup3hOLnYV0g',
    query: 'Tamil hits',
    keywords: ['tamil', 'kollywood'],
  ),
  MusicLanguage(
    'te',
    'Telugu',
    latest: 'RDCLAK5uy_l8CaYQvBQWVT2st1VsW9JjODWisR_vd3U',
    query: 'Telugu hits',
    keywords: ['telugu', 'tollywood'],
  ),
  MusicLanguage(
    'tr',
    'Turkish',
    latest: 'RDCLAK5uy_k31GPZp_nSsHeJEniR4MqtqFBRJatI-JI',
    query: 'Turkish hits',
    keywords: ['turkish', 'turkey'],
  ),
  MusicLanguage(
    'vi',
    'Vietnamese',
    latest: 'PL4fGSI1pDJn4bRKr6tjRWaGlqRg_zY_is',
    query: 'Vietnamese hits',
    keywords: ['vietnam', 'v-pop'],
  ),
];

/// The languages with these [codes], in the order the user picked them.
List<MusicLanguage> musicLanguagesFor(List<String> codes) => [
  for (final code in codes) ...musicLanguages.where((l) => l.code == code),
];
