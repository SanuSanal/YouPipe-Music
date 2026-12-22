import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/db/app_database.dart';
import 'data/error_log.dart';
import 'data/stream_resolver.dart';
import 'innertube/innertube.dart';
import 'player/audio_handler.dart';
import 'player/lock_screen.dart';
import 'player/playback_session.dart';
import 'providers.dart';
import 'ui/router.dart';
import 'ui/theme/app_skin.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Uncaught errors also go to the hidden Error log page (Settings → About: tap the version 3 times).
  final flutterOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    errorLog.add('flutter', details.exceptionAsString(), stack: details.stack);
    flutterOnError?.call(details);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    errorLog.add('uncaught', error, stack: stack);
    return false;
  };

  final prefs = await SharedPreferences.getInstance();
  final innerTube = InnerTube(visitorData: prefs.getString('visitorData'));
  final resolver = StreamResolver();
  final audioHandler = await AudioService.init<YouPipeAudioHandler>(
    builder: () => YouPipeAudioHandler(resolver),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.youpipe.music.playback',
      androidNotificationChannelName: 'Playback',
      androidNotificationIcon: 'drawable/ic_stat_youpipe',
      androidNotificationOngoing: true,
      androidBrowsableRootExtras: {
        AndroidContentStyle.supportedKey: true,
        AndroidContentStyle.browsableHintKey: AndroidContentStyle.listItemHintValue,
        AndroidContentStyle.playableHintKey: AndroidContentStyle.listItemHintValue,
      },
    ),
  );

  // Pick up where the last run stopped (docs/playback.md). Before the first frame, so the mini player
  // is there at once, and a headset's Play button works too.
  final supportDir = await getApplicationSupportDirectory();
  final sessionStore = PlaybackSessionStore(File('${supportDir.path}/${PlaybackSessionStore.fileName}'), prefs);
  if (await sessionStore.load() case final session?) {
    audioHandler.restore(session.queue, position: session.position, endless: session.endless);
  }

  // Keep the anonymous session stable across launches.
  innerTube.ensureVisitorData().then((v) {
    if (v != null) prefs.setString('visitorData', v);
  }, onError: (_) {});

  runApp(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        innerTubeProvider.overrideWithValue(innerTube),
        streamResolverProvider.overrideWithValue(resolver),
        audioHandlerProvider.overrideWithValue(audioHandler),
        databaseProvider.overrideWithValue(AppDatabase()),
        playbackSessionStoreProvider.overrideWithValue(sessionStore),
      ],
      child: const YouPipeApp(),
    ),
  );
}

class YouPipeApp extends ConsumerStatefulWidget {
  const YouPipeApp({super.key});

  @override
  ConsumerState<YouPipeApp> createState() => _YouPipeAppState();
}

class _YouPipeAppState extends ConsumerState<YouPipeApp> with WidgetsBindingObserver {
  final _router = buildRouter();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(downloadManagerProvider).resumePending();
    _syncLockScreenPermission();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncLockScreenPermission();
  }

  /// Turns "Lock screen player" off when "Display over other apps" is missing. Auto Backup brings the
  /// setting back after a reinstall but not the grant, and the user can revoke it at any time.
  Future<void> _syncLockScreenPermission() async {
    if (!ref.read(settingsProvider).lockScreenPlayer) return;
    try {
      if (await LockScreenPlayer.canShow() || !mounted) return;
      final settings = ref.read(settingsProvider);
      if (settings.lockScreenPlayer) {
        await ref.read(settingsProvider.notifier).update(settings.copyWith(lockScreenPlayer: false));
      }
    } catch (e, st) {
      errorLog.add('lockscreen', e, stack: st);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Applies saved region/language/quality to the services on startup.
    ref.watch(settingsProvider);
    ref.watch(audioEffectsProvider);
    ref.watch(downloadManagerProvider);
    ref.watch(autoBrowserProvider);
    ref.watch(lockScreenLikeProvider);
    ref.watch(castControllerProvider);
    ref.watch(videoOutputProvider);
    ref.watch(playbackSessionProvider);
    final skin = switch (ref.watch(settingsProvider).skin) {
      SkinId.ytm => AppSkin.ytm,
      SkinId.spotify => AppSkin.spotify,
    };
    final theme = skin.buildTheme();
    return SkinScope(
      skin: skin,
      child: MaterialApp.router(
        // Short name shown by the system (recents); in-app branding stays "YouPipe Music".
        title: 'YP Music',
        debugShowCheckedModeBanner: false,
        theme: theme,
        darkTheme: theme,
        themeMode: ThemeMode.dark,
        routerConfig: _router,
      ),
    );
  }
}
