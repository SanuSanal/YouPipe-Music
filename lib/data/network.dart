import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'error_log.dart';

@immutable
class NetworkStatus {
  const NetworkStatus({required this.online, required this.label});

  /// Whether the phone has a network. Its internet access may still be unconfirmed ([label] says so).
  final bool online;

  /// "Wi-Fi", "mobile data, VPN", "offline".
  final String label;

  @override
  bool operator ==(Object other) => other is NetworkStatus && other.online == online && other.label == label;

  @override
  int get hashCode => Object.hash(online, label);
}

/// The phone's connection, from NetworkChannel.kt. Null until the first report, or if it can't be followed.
class NetworkMonitor extends ValueNotifier<NetworkStatus?> {
  NetworkMonitor() : super(null);

  static const _events = EventChannel('youpipe/network');
  StreamSubscription<Object?>? _sub;

  /// Starts following the connection, also for the Error log's entries.
  void start() {
    _sub ??= _events.receiveBroadcastStream().listen((event) {
      final m = event! as Map<Object?, Object?>;
      value = NetworkStatus(online: m['online']! as bool, label: m['label']! as String);
      errorLog.network = value?.label;
    }, onError: (Object e) => debugPrint('YouPipe: the network state failed: $e'));
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
