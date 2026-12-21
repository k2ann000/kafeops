import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';

/// What the app needs from Firebase; tests replace it.
abstract interface class PushService {
  /// The Firebase installation ID, which is the address the server sends to.
  Stream<String> get ids;

  /// Text of notifications that arrive while the app is open; the phone shows the others itself.
  Stream<String> get messages;

  /// Asks for permission if needed; the ID then arrives on [ids].
  Future<void> register();
}

class FirebasePushService implements PushService {
  @override
  Stream<String> get ids => FirebaseMessaging.instance.onRegistered;

  @override
  Stream<String> get messages => FirebaseMessaging.onMessage
      .map((m) => [?m.notification?.title, ?m.notification?.body].join('\n'))
      .where((text) => text.isNotEmpty);

  @override
  Future<void> register() async {
    await FirebaseMessaging.instance.requestPermission();
    await FirebaseMessaging.instance.register();
  }
}

/// Null without Firebase, as in most tests.
final pushServiceProvider = Provider<PushService?>((ref) => null);

final pushMessagesProvider = StreamProvider<String>(
  (ref) => ref.watch(pushServiceProvider)?.messages ?? const Stream.empty(),
);

final pushRegistrationProvider = Provider((ref) {
  final registration = PushRegistration(ref.watch(apiProvider), ref.watch(pushServiceProvider));
  ref.onDispose(registration.dispose);
  return registration;
});

/// Keeps the server informed about who uses this phone. Never throws: the app has to work without notifications.
class PushRegistration {
  PushRegistration(this._api, this._service) {
    _subscription = _service?.ids.listen((id) {
      _id = id;
      _sent = false;
      unawaited(_send());
    });
  }

  final Api _api;
  final PushService? _service;
  StreamSubscription<String>? _subscription;
  String? _id;
  var _loggedIn = false;
  var _sent = false;

  /// After every login and start of the app. Tries again if an earlier attempt failed.
  Future<void> start() async {
    _loggedIn = true;
    if (_sent) return;
    if (_id != null) return _send();
    try {
      await _service?.register();
    } on Exception catch (e) {
      debugPrint('Push registration failed: $e');
    }
  }

  /// Before logging out, while the server still accepts the login.
  Future<void> stop() async {
    final id = _id;
    forget();
    if (id == null) return;
    try {
      await _api.post('/devices/unregister', {'fid': id});
    } on ApiException catch (e) {
      debugPrint('Push could not be unregistered: $e');
    }
  }

  /// The login is gone; the next one registers the phone again.
  void forget() => _loggedIn = _sent = false;

  void dispose() => _subscription?.cancel();

  Future<void> _send() async {
    if (!_loggedIn || _sent) return;
    _sent = true;
    try {
      await _api.post('/devices', {'fid': _id});
    } on ApiException catch (e) {
      _sent = false;
      debugPrint('Push ID could not be sent: $e');
    }
  }
}
