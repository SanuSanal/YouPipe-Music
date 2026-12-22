import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../data/account.dart';
import '../../data/music_languages.dart';
import '../../data/stream_resolver.dart';
import '../../data/updater.dart';
import '../../player/lock_screen.dart';
import '../update/update_sheet.dart';
import 'error_log_screen.dart';
import '../../ui/widgets/thumbnail.dart';
import '../../providers.dart';
import '../../ui/theme/ytm_theme.dart';
import '../../ui/widgets/item_menu.dart';

const _regions = {
  'US': 'United States',
  'GB': 'United Kingdom',
  'IN': 'India',
  'IE': 'Ireland',
  'CA': 'Canada',
  'AU': 'Australia',
  'DE': 'Germany',
  'FR': 'France',
  'ES': 'Spain',
  'IT': 'Italy',
  'BR': 'Brazil',
  'MX': 'Mexico',
  'JP': 'Japan',
  'KR': 'South Korea',
  'ID': 'Indonesia',
  'PH': 'Philippines',
  'NG': 'Nigeria',
  'ZA': 'South Africa',
  'AE': 'United Arab Emirates',
  'TR': 'Türkiye',
  'RU': 'Russia',
  'VN': 'Vietnam',
};
const _languages = {
  'en': 'English',
  'hi': 'Hindi',
  'ml': 'Malayalam',
  'ta': 'Tamil',
  'te': 'Telugu',
  'es': 'Spanish',
  'pt': 'Portuguese',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'ja': 'Japanese',
  'ko': 'Korean',
  'id': 'Indonesian',
  'tr': 'Turkish',
  'ru': 'Russian',
  'vi': 'Vietnamese',
  'ar': 'Arabic',
};

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final controller = ref.read(settingsProvider.notifier);

    Future<void> pick<T>(String title, Map<T, String> options, T current, void Function(T) onPick) async {
      final value = await showModalBottomSheet<T>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(title, style: Theme.of(sheet).textTheme.titleLarge),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final e in options.entries)
                        ListTile(
                          title: Text(e.value),
                          trailing: e.key == current ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.of(sheet).pop(e.key),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (value != null) onPick(value);
    }

    const audioQualities = {
      AudioQuality.high: 'High',
      AudioQuality.normal: 'Normal',
      AudioQuality.low: 'Low (saves data)',
    };
    const videoQualities = {
      VideoQuality.auto: 'Auto (recommended)',
      VideoQuality.high: 'Higher picture quality',
      VideoQuality.dataSaver: 'Data saver',
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const _Header('Account'),
          const _AccountTile(),
          const _Header('Playback'),
          ListTile(
            leading: const Icon(Icons.high_quality_outlined, color: YtmColors.textPrimary),
            title: const Text('Audio quality'),
            subtitle: Text(audioQualities[s.quality]!),
            onTap: () =>
                pick('Audio quality', audioQualities, s.quality, (v) => controller.update(s.copyWith(quality: v))),
          ),
          ListTile(
            leading: const Icon(Icons.hd_outlined, color: YtmColors.textPrimary),
            title: const Text('Video quality'),
            subtitle: Text(videoQualities[s.videoQuality]!),
            onTap: () => pick(
              'Video quality',
              videoQualities,
              s.videoQuality,
              (v) => controller.update(s.copyWith(videoQuality: v)),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.content_cut, color: YtmColors.textPrimary),
            title: const Text('Skip non-music sections'),
            subtitle: const Text('Skips intros, skits and outros in music videos (SponsorBlock)'),
            value: s.skipNonMusic,
            activeTrackColor: YtmColors.brandRed,
            onChanged: (v) => controller.update(s.copyWith(skipNonMusic: v)),
          ),
          const _LockScreenTile(),
          const _Header('Content'),
          ListTile(
            leading: const Icon(Icons.public, color: YtmColors.textPrimary),
            title: const Text('Location'),
            subtitle: Text(_regions[s.gl] ?? s.gl),
            onTap: () => pick('Location', _regions, s.gl, (v) {
              controller.update(s.copyWith(gl: v));
              ref.invalidate(homeProvider);
              ref.invalidate(exploreProvider);
            }),
          ),
          ListTile(
            leading: const Icon(Icons.translate, color: YtmColors.textPrimary),
            title: const Text('Language'),
            subtitle: Text(_languages[s.hl] ?? s.hl),
            onTap: () => pick('Language', _languages, s.hl, (v) {
              controller.update(s.copyWith(hl: v));
              ref.invalidate(homeProvider);
              ref.invalidate(exploreProvider);
            }),
          ),
          ListTile(
            leading: const Icon(Icons.library_music_outlined, color: YtmColors.textPrimary),
            title: const Text('Music languages'),
            subtitle: Text(
              s.musicLanguages.isEmpty
                  ? 'Adds the latest songs in your languages to Home'
                  : musicLanguagesFor(s.musicLanguages).map((l) => l.name).join(', '),
            ),
            onTap: () async {
              final picked = await _pickMusicLanguages(context, s.musicLanguages);
              if (picked == null || listEquals(picked, s.musicLanguages)) return;
              await controller.update(ref.read(settingsProvider).copyWith(musicLanguages: picked));
              ref.invalidate(homeProvider);
            },
          ),
          const _Header('Privacy & storage'),
          SwitchListTile(
            secondary: const Icon(Icons.history, color: YtmColors.textPrimary),
            title: const Text('Save listening history'),
            value: s.saveHistory,
            activeTrackColor: YtmColors.brandRed,
            onChanged: (v) => controller.update(s.copyWith(saveHistory: v)),
          ),
          const _ReportPlaysTile(),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined, color: YtmColors.textPrimary),
            title: const Text('Clear listening history'),
            onTap: () async {
              await ref.read(libraryProvider).clearHistory();
              if (context.mounted) showSnack(context, 'History cleared');
            },
          ),
          ListTile(
            leading: const Icon(Icons.image_not_supported_outlined, color: YtmColors.textPrimary),
            title: const Text('Clear image cache'),
            onTap: () async {
              await DefaultCacheManager().emptyCache();
              PaintingBinding.instance.imageCache.clear();
              if (context.mounted) showSnack(context, 'Image cache cleared');
            },
          ),
          const _Header('About'),
          const _VersionTile(),
          SwitchListTile(
            secondary: const Icon(Icons.update, color: YtmColors.textPrimary),
            title: const Text('Check for updates automatically'),
            subtitle: const Text('Looks for a new version on GitHub when the app opens'),
            value: s.autoUpdateCheck,
            activeTrackColor: YtmColors.brandRed,
            onChanged: (v) => controller.update(s.copyWith(autoUpdateCheck: v)),
          ),
          const _CheckForUpdatesTile(),
        ],
      ),
    );
  }
}

/// The About tile. Tapping it three times opens the hidden Error log page (docs/ui.md).
/// Checkbox sheet; returns the codes in the order picked (Home shows the rows in that order), or null
/// when dismissed without Done.
Future<List<String>?> _pickMusicLanguages(BuildContext context, List<String> current) {
  final picked = [...current];
  return showModalBottomSheet<List<String>>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: StatefulBuilder(
          builder: (sheet, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(child: Text('Music languages', style: Theme.of(sheet).textTheme.titleLarge)),
                    TextButton(onPressed: () => Navigator.of(sheet).pop(picked), child: const Text('Done')),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final l in musicLanguages)
                      CheckboxListTile(
                        title: Text(l.name),
                        value: picked.contains(l.code),
                        activeColor: YtmColors.brandRed,
                        onChanged: (on) => setState(() => on! ? picked.add(l.code) : picked.remove(l.code)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Off by default, and turning it on asks first: it writes to the user's YouTube account.
class _ReportPlaysTile extends ConsumerWidget {
  const _ReportPlaysTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final signedIn = ref.watch(authProvider).value?.signedIn ?? false;
    final available = signedIn && s.saveHistory;

    Future<void> set(bool on) async {
      if (on && await _confirmReportPlays(context) != true) return;
      await ref.read(settingsProvider.notifier).update(ref.read(settingsProvider).copyWith(reportPlays: on));
    }

    return SwitchListTile(
      secondary: Icon(Icons.sync, color: available ? YtmColors.textPrimary : null),
      title: const Text('Share plays with YouTube Music'),
      subtitle: Text(switch ((signedIn, s.saveHistory)) {
        (false, _) => 'Sign in to use this',
        (_, false) => 'Needs "Save listening history"',
        _ => 'Adds what you play here to your YouTube history, so Home follows your taste',
      }),
      value: s.reportPlays && available,
      activeTrackColor: YtmColors.brandRed,
      onChanged: available ? set : null,
    );
  }
}

Future<bool?> _confirmReportPlays(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (dialog) => AlertDialog(
    backgroundColor: YtmColors.surface,
    title: const Text('Share plays with YouTube Music?'),
    content: const Text(
      'Songs you play here for 10 seconds or more are added to your YouTube history. YouTube uses it for your '
      'recommendations, in this app and everywhere else you use the account.\n\n'
      "YouTube doesn't officially support this from other apps, so there's a small risk to your account.",
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Cancel')),
      TextButton(onPressed: () => Navigator.of(dialog).pop(true), child: const Text('Turn on')),
    ],
  ),
);

class _VersionTile extends ConsumerStatefulWidget {
  const _VersionTile();

  @override
  ConsumerState<_VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends ConsumerState<_VersionTile> {
  final _taps = <DateTime>[];

  void _onTap() {
    final now = DateTime.now();
    _taps
      ..removeWhere((t) => now.difference(t) > const Duration(milliseconds: 1500))
      ..add(now);
    if (_taps.length < 3) return;
    _taps.clear();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ErrorLogScreen()));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: _onTap,
    child: ListTile(
      leading: const Icon(Icons.info_outline, color: YtmColors.textPrimary),
      title: const Text('YouPipe Music'),
      subtitle: Text(
        'Version ${ref.watch(appInfoProvider).value?.versionName ?? '…'}\n'
        'Ad-free YouTube Music client. Streams via NewPipeExtractor.',
      ),
      isThreeLine: true,
    ),
  );
}

/// "Lock screen player" needs "Display over other apps", granted on a system page; the setting is
/// only saved once the user comes back with it granted. The switch never shows on without the grant
/// (the app root also turns the setting off when the grant is gone, see YouPipeApp).
class _LockScreenTile extends ConsumerStatefulWidget {
  const _LockScreenTile();

  @override
  ConsumerState<_LockScreenTile> createState() => _LockScreenTileState();
}

class _LockScreenTileState extends ConsumerState<_LockScreenTile> with WidgetsBindingObserver {
  bool _granted = true;
  bool _awaitingPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final granted = await LockScreenPlayer.canShow();
    if (!mounted) return;
    setState(() => _granted = granted);
    if (_awaitingPermission && granted) {
      final controller = ref.read(settingsProvider.notifier);
      await controller.update(ref.read(settingsProvider).copyWith(lockScreenPlayer: true));
    }
    _awaitingPermission = false;
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final controller = ref.read(settingsProvider.notifier);
    return SwitchListTile(
      secondary: const Icon(Icons.screen_lock_portrait_outlined, color: YtmColors.textPrimary),
      title: const Text('Lock screen player'),
      subtitle: Text(
        _granted ? 'Full-screen artwork and controls on the lock screen' : 'Needs "Display over other apps"',
      ),
      value: s.lockScreenPlayer && _granted,
      activeTrackColor: YtmColors.brandRed,
      onChanged: (v) {
        if (!v || _granted) {
          controller.update(s.copyWith(lockScreenPlayer: v));
        } else {
          _awaitingPermission = true;
          LockScreenPlayer.requestPermission();
        }
      },
    );
  }
}

class _AccountTile extends ConsumerWidget {
  const _AccountTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider).value ?? const AuthState();
    if (!auth.signedIn) {
      return ListTile(
        leading: const Icon(Icons.account_circle_outlined, color: YtmColors.textPrimary),
        title: const Text('Sign in to YouTube Music'),
        subtitle: const Text('Your library, likes and personalised recommendations'),
        onTap: () async {
          final ok = await context.push<bool>('/login');
          if (ok == true && context.mounted) showSnack(context, 'Signed in');
        },
      );
    }
    final account = auth.account;
    return Column(
      children: [
        ListTile(
          leading: account == null || account.photos.isEmpty
              ? const Icon(Icons.account_circle, color: YtmColors.textPrimary, size: 40)
              : YtImage(thumbnails: account.photos, size: 40, circle: true),
          title: Text(account?.name ?? 'Signed in'),
          subtitle: Text(account?.email ?? account?.handle ?? 'YouTube Music account'),
        ),
        ListTile(
          leading: const Icon(Icons.logout, color: YtmColors.textPrimary),
          title: const Text('Sign out'),
          onTap: () async {
            await ref.read(authProvider.notifier).signOut();
            if (context.mounted) showSnack(context, 'Signed out');
          },
        ),
      ],
    );
  }
}

class _CheckForUpdatesTile extends ConsumerWidget {
  const _CheckForUpdatesTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateProvider);
    final subtitle = switch (state) {
      UpdateChecking() => 'Checking…',
      UpdateAvailable(:final update) => 'Version ${update.version} is available',
      UpdateDownloading(:final update, :final progress) =>
        'Downloading ${update.version}${progress == null ? '' : ' (${(progress * 100).round()}%)'}',
      UpdateInstalling(:final update) => 'Installing ${update.version}…',
      UpdateFailed() => "Couldn't update. Tap to see why",
      UpdateIdle() => null,
    };
    return ListTile(
      leading: const Icon(Icons.system_update_outlined, color: YtmColors.textPrimary),
      title: const Text('Check for updates'),
      subtitle: subtitle == null ? null : Text(subtitle),
      onTap: state is UpdateChecking
          ? null
          : () async {
              final current = switch (state) {
                UpdateAvailable(:final update) ||
                UpdateDownloading(:final update) ||
                UpdateInstalling(:final update) => update,
                UpdateFailed(:final update) => update,
                _ => null,
              };
              try {
                final update = current ?? await ref.read(updateProvider.notifier).checkNow();
                if (!context.mounted) return;
                if (update == null) {
                  showSnack(context, "You're on the latest version");
                } else {
                  await showUpdateSheet(context, update);
                }
              } on UpdateException catch (e) {
                if (context.mounted) {
                  showSnack(context, e.code == 'NO_APK' ? 'No update for this device' : "Couldn't check for updates");
                }
              }
            },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: YtmColors.brandRed)),
  );
}
