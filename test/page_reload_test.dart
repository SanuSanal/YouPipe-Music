import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youpipe_music/data/account.dart';
import 'package:youpipe_music/data/db/app_database.dart';
import 'package:youpipe_music/data/network.dart';
import 'package:youpipe_music/data/stream_resolver.dart';
import 'package:youpipe_music/innertube/innertube.dart';
import 'package:youpipe_music/player/audio_handler.dart';
import 'package:youpipe_music/providers.dart';

class _FakeHandler extends Fake implements YouPipeAudioHandler {
  @override
  SegmentLoader? segmentLoader;
}

class _SignedOut extends AuthController {
  @override
  Future<AuthState> build() async => const AuthState();
}

const _offline = NetworkStatus(online: false, label: 'offline');
const _mobile = NetworkStatus(online: true, label: 'mobile data');

void main() {
  late NetworkMonitor network;
  late ProviderContainer container;
  var up = false;
  var requests = 0;

  /// Opens a page with the server down, until its automatic retries have run out.
  Future<void> fail(WidgetTester tester, ProviderListenable<AsyncValue<Object?>> page, String fixture) async {
    up = false;
    requests = 0;
    final data = jsonDecode(File('test/innertube/fixtures/$fixture').readAsStringSync()) as Map<String, dynamic>;
    final dio = Dio(BaseOptions(baseUrl: 'https://music.youtube.com/youtubei/v1/'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests++;
            up
                ? handler.resolve(Response(requestOptions: options, statusCode: 200, data: data))
                : handler.reject(DioException(requestOptions: options, message: 'offline'));
          },
        ),
      );
    SharedPreferences.setMockInitialValues({'saveHistory': false});
    final db = AppDatabase(NativeDatabase.memory());
    network = NetworkMonitor()..value = _offline;
    container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
        innerTubeProvider.overrideWithValue(InnerTube(dio: dio, visitorData: 'test')),
        streamResolverProvider.overrideWithValue(StreamResolver()),
        audioHandlerProvider.overrideWithValue(_FakeHandler()),
        databaseProvider.overrideWithValue(db),
        authProvider.overrideWith(_SignedOut.new),
        networkProvider.overrideWithValue(network),
      ],
    );
    container.listen(page, (_, _) {});
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(container.read(page), isA<AsyncError<Object?>>());
    expect(requests, 11);
  }

  Future<void> failHome(WidgetTester tester) => fail(tester, homeProvider, 'home.json');

  Future<void> finish(WidgetTester tester) async {
    container.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a failed Home loads again when the connection is back', (tester) async {
    await failHome(tester);
    up = true;
    network.value = _mobile;
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(homeProvider).value!.value.sections, isNotEmpty);

    // A Home that's there stays as it is.
    final loaded = requests;
    network
      ..value = _offline
      ..value = _mobile;
    await tester.pump(const Duration(seconds: 1));
    expect(requests, loaded);
    await finish(tester);
  });

  testWidgets('so does a failed Explore', (tester) async {
    await fail(tester, exploreProvider, 'explore.json');
    up = true;
    network.value = _mobile;
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(exploreProvider).value!.sections, isNotEmpty);
    expect(requests, 12);
    await finish(tester);
  });

  testWidgets('it retries again when the first load after the outage fails too', (tester) async {
    await failHome(tester);
    network.value = _mobile;
    await tester.pump(const Duration(milliseconds: 100));
    expect(requests, 12);
    up = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(homeProvider).hasValue, isTrue);
    await finish(tester);
  });

  testWidgets('a failed Home loads again when the app is reopened, but not while offline', (tester) async {
    await failHome(tester);
    void reopen() {
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    reopen();
    await tester.pump(const Duration(seconds: 1));
    expect(requests, 11);

    // The server was the problem, not the connection.
    network.value = _mobile;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(requests, 22);
    up = true;
    reopen();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(homeProvider).hasValue, isTrue);
    await finish(tester);
  });
}
