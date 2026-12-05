import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'auth_provider.dart';
import '../services/punch_service.dart';
import '../services/background_tracking.dart';
import '../services/fieldwork_store.dart';
import '../services/location_queue.dart';
import '../services/offline_sync_service.dart';
import '../services/pending_punch_service.dart';
import '../utils/notification_service.dart';

class PunchSession {
  final DateTime punchInTime;
  final int? id;
  const PunchSession({required this.punchInTime, this.id});
  factory PunchSession.fromJson(Map<String, dynamic> json) => PunchSession(
      punchInTime: DateTime.parse(json['punch_in_time'] as String),
      id: json['id'] as int?);
}

class PunchState {
  final PunchSession? activeSession;
  final bool isLoading;
  final bool isInitialized;
  final int pendingSyncCount;
  final String? syncMessage;
  final String? statusError;
  const PunchState(
      {this.activeSession,
      this.isLoading = false,
      this.isInitialized = false,
      this.pendingSyncCount = 0,
      this.syncMessage,
      this.statusError});
  PunchState copyWith(
          {PunchSession? activeSession,
          bool? isLoading,
          bool? isInitialized,
          bool clearSession = false,
          int? pendingSyncCount,
          String? syncMessage,
          String? statusError,
          bool clearStatusError = false,
          bool clearMessage = false}) =>
      PunchState(
          activeSession:
              clearSession ? null : (activeSession ?? this.activeSession),
          isLoading: isLoading ?? this.isLoading,
          isInitialized: isInitialized ?? this.isInitialized,
          pendingSyncCount: pendingSyncCount ?? this.pendingSyncCount,
          syncMessage: clearMessage ? null : (syncMessage ?? this.syncMessage),
          statusError:
              clearStatusError ? null : (statusError ?? this.statusError));
}

class PunchNotifier extends Notifier<PunchState> {
  PunchService get _service => ref.read(punchServiceProvider);
  Timer? _trackingTimer, _syncTimer, _midnightTimer;
  int? _owner;
  bool _changing = false, _capturing = false, _startingTracker = false;
  int _version = 0;
  int? _uploadOwner;
  Future<void>? _refreshFuture;
  Future<void> _sessionWrites = Future<void>.value();
  @override
  PunchState build() {
    _owner = ref.watch(authProvider.select((a) => a.user?.id));
    _version++;
    _refreshFuture = null;
    _changing = false;
    final owner = _owner;
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _syncTimer?.cancel();
    _midnightTimer?.cancel();
    if (owner != null) {
      Future.microtask(loadActiveSession);
      _syncTimer = Timer.periodic(
          const Duration(seconds: 30), (_) => loadActiveSession());
    } else {
      unawaited(stopTracking());
    }
    ref.onDispose(() {
      _version++;
      _syncTimer?.cancel();
      _trackingTimer?.cancel();
      _midnightTimer?.cancel();
    });
    return PunchState(isLoading: owner != null);
  }

  bool _current(int owner) => ref.mounted && _owner == owner;
  bool _valid(int owner, int version) => _current(owner) && _version == version;

  Future<void> _serializeSession(Future<void> Function() action) {
    final work = _sessionWrites.then((_) => action());
    _sessionWrites = work.catchError((_) {});
    return work;
  }

  Future<void> _restore(int owner, int version) async {
    final cached = await FieldworkStore.session(owner);
    final pendingOut = await FieldworkStore.storage.list(owner, 'punchout');
    if (!_valid(owner, version)) return;
    final closedLocally =
        pendingOut.any((e) => e['punch_session'] == cached?['id']);
    if (cached != null &&
        cached['punch_out_time'] == null &&
        !closedLocally &&
        !FieldworkStore.sessionExpired(cached)) {
      state = state.copyWith(
          activeSession: PunchSession.fromJson(cached),
          isInitialized: true,
          isLoading: false);
      _scheduleMidnight(cached);
      startTracking();
    } else {
      _midnightTimer?.cancel();
      state = state.copyWith(
          clearSession: true,
          isInitialized:
              state.isInitialized || cached != null || pendingOut.isNotEmpty);
      await stopTracking();
    }
  }

  void _scheduleMidnight(Map<String, dynamic> session) {
    _midnightTimer?.cancel();
    final owner = _owner;
    final sessionId = session['id'];
    final delay =
        FieldworkStore.midnightFor(session).difference(DateTime.now().toUtc());
    _midnightTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (!ref.mounted ||
          _owner != owner ||
          state.activeSession?.id != sessionId) {
        return;
      }
      state = state.copyWith(
          clearSession: true,
          isInitialized: true,
          syncMessage:
              'Shift automatically ended at 12:00 AM. Punch in to start today’s work.');
      unawaited(stopTracking());
      unawaited(
          NotificationService.clearPunchedInNotification().catchError((_) {}));
      unawaited(
          NotificationService.cancelPunchOutReminder().catchError((_) {}));
      unawaited(loadActiveSession());
    });
  }

  Future<void> loadActiveSession() {
    final owner = _owner;
    if (owner == null || _changing) return Future<void>.value();
    if (_refreshFuture != null) return _refreshFuture!;
    final version = _version;
    final work = _loadActiveSession(owner, version);
    _refreshFuture = work;
    return work;
  }

  Future<void> _loadActiveSession(int owner, int version) async {
    var readingServer = false;
    try {
      await _serializeSession(() async {
        if (_valid(owner, version)) {
          await _restore(owner, version);
        }
      });
      if (!_valid(owner, version)) return;
      if (!state.isInitialized) state = state.copyWith(isLoading: true);
      readingServer = true;
      final data =
          await _service.activeSession().timeout(const Duration(seconds: 15));
      readingServer = false;
      await _serializeSession(() async {
        if (!_valid(owner, version)) return;
        final pending = await FieldworkStore.storage.list(owner, 'punchout');
        final cached = await FieldworkStore.session(owner);
        if (!_valid(owner, version)) return;
        // A locally closed shift must never reopen from an older GET, even if
        // its punch-out finished uploading while the GET was in flight.
        final locallyClosed = data != null &&
            cached?['id'] == data['id'] &&
            cached?['punch_out_time'] != null;
        if (pending.isEmpty && !locallyClosed) {
          if (data != null) {
            await FieldworkStore.saveSession(owner, data);
          } else {
            await FieldworkStore.storage.remove(owner, 'session', 'active');
          }
        }
        if (!_valid(owner, version)) return;
        await _restore(owner, version);
        if (_valid(owner, version)) {
          state = state.copyWith(
              isInitialized: true,
              isLoading: false,
              clearMessage: true,
              clearStatusError: true);
        }
      });
    } catch (error) {
      // Log the failure category without tokens, response bodies or staff data.
      debugPrint(
          'Punch status failed (${readingServer ? 'server' : 'storage'}): '
          '${error.runtimeType}'
          '${error is DioException ? ' ${error.type.name} HTTP ${error.response?.statusCode}' : ''}');
      if (_valid(owner, version)) {
        final message =
            _statusErrorMessage(error, readingServer: readingServer);
        state = state.copyWith(
            isLoading: false, statusError: message, syncMessage: message);
      }
    } finally {
      if (_valid(owner, version)) {
        _refreshFuture = null;
        unawaited(_syncQueuedWork(owner));
      }
    }
  }

  String _statusErrorMessage(Object error, {required bool readingServer}) {
    if (!readingServer) {
      return 'Could not open saved punch data. Retry; if this continues, restart the app.';
    }
    if (error is TimeoutException) {
      return 'Punch status check timed out. Please retry.';
    }
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code == 401) {
        return 'Your login has expired. Sign in again to check punch status.';
      }
      if (code == 403) {
        return 'Your account cannot access punch status. Contact your administrator.';
      }
      if (code != null) {
        return 'The server could not check punch status (HTTP $code). Please retry.';
      }
      return 'Could not reach the server. Check your connection and retry.';
    }
    return 'The punch status response could not be read. Please retry.';
  }

  Future<void> _syncQueuedWork(int owner) async {
    if (!_current(owner) || _uploadOwner == owner) return;
    _uploadOwner = owner;
    try {
      await PendingPunchService.instance.sync();
      if (!_current(owner)) return;
      await OfflineSyncService.instance.syncPendingDrafts();
      if (!_current(owner)) return;
      await LocationQueue.instance.sync();
    } catch (_) {
      // Keep uploads independent of restoring the punch status.
    } finally {
      if (_uploadOwner == owner) _uploadOwner = null;
      try {
        await refreshPendingStatus(owner);
      } catch (_) {}
    }
  }

  Future<void> refreshPendingStatus(int owner) async {
    final records = [
      ...await FieldworkStore.storage.list(owner, 'visit'),
      ...await FieldworkStore.storage.list(owner, 'location'),
      ...await FieldworkStore.storage.list(owner, 'punchout')
    ];
    if (!_current(owner)) return;
    final errors = records.where((r) => r['_syncError'] != null);
    state = state.copyWith(
        pendingSyncCount: records.length,
        syncMessage: errors.isEmpty
            ? null
            : 'Pending upload: ${errors.first['_syncError']}');
  }

  Future<void> punchIn(
      {required double? latitude, required double? longitude}) async {
    final owner = await FieldworkStore.requireOwner();
    if (!_current(owner) || _changing) return;
    if (state.activeSession != null) return;
    _changing = true;
    final version = ++_version;
    _refreshFuture = null;
    state = state.copyWith(isLoading: true);
    try {
      // Starting a new shift always requires server confirmation.
      await PendingPunchService.instance.sync();
      if ((await FieldworkStore.storage.list(owner, 'punchout')).isNotEmpty) {
        throw StateError('Connect to sync the previous punch-out first.');
      }
      if (!_valid(owner, version)) return;
      final data =
          await _service.punchIn(latitude: latitude, longitude: longitude);
      await _serializeSession(() async {
        if (!_valid(owner, version)) return;
        await FieldworkStore.saveSession(owner, data);
        if (!_valid(owner, version)) return;
        await _restore(owner, version);
        if (!_valid(owner, version)) return;
        state = state.copyWith(
            isInitialized: true,
            isLoading: false,
            clearMessage: true,
            clearStatusError: true);
      });
      if (!_valid(owner, version)) return;
      unawaited(
          NotificationService.showPunchedInNotification().catchError((_) {}));
      unawaited(
          NotificationService.schedulePunchOutReminder().catchError((_) {}));
      startTracking();
      unawaited(OfflineSyncService.instance.refreshCaches());
    } finally {
      if (_valid(owner, version)) {
        _changing = false;
        state = state.copyWith(isLoading: false);
        unawaited(loadActiveSession());
      }
    }
  }

  Future<void> punchOut({double? latitude, double? longitude}) async {
    final owner = await FieldworkStore.requireOwner();
    if (!_current(owner) || _changing) return;
    _changing = true;
    final version = ++_version;
    _refreshFuture = null;
    state = state.copyWith(isLoading: true);
    try {
      await _serializeSession(() async {
        if (!_valid(owner, version)) return;
        await PendingPunchService.instance
            .savePunchOut(owner, latitude: latitude, longitude: longitude);
        if (!_valid(owner, version)) return;
        state = state.copyWith(
            clearSession: true,
            isInitialized: true,
            isLoading: false,
            syncMessage: 'Punch-out saved. Waiting for upload.');
        await stopTracking();
      });
      if (!_valid(owner, version)) return;
      unawaited(
          NotificationService.clearPunchedInNotification().catchError((_) {}));
      unawaited(
          NotificationService.cancelPunchOutReminder().catchError((_) {}));
      await refreshPendingStatus(owner);
    } finally {
      if (_valid(owner, version)) {
        _changing = false;
        state = state.copyWith(isLoading: false);
        unawaited(loadActiveSession());
      }
    }
  }

  Future<void> stopTracking() async {
    _trackingTimer?.cancel();
    _trackingTimer = null;
    try {
      await BackgroundTrackingService.stop();
    } catch (_) {}
  }

  void startTracking() {
    if (_startingTracker) return;
    final owner = _owner, version = _version;
    if (owner == null || state.activeSession == null) return;
    _startingTracker = true;
    () async {
      try {
        if (!kIsWeb) {
          final running = await BackgroundTrackingService.isRunning;
          if (!_valid(owner, version) || state.activeSession == null) return;
          if (!running) await BackgroundTrackingService.start();
          if (ref.mounted && state.activeSession == null) await stopTracking();
          return;
        }
        _trackingTimer ??=
            Timer.periodic(const Duration(seconds: 15), (_) => _captureWeb());
      } catch (_) {
        if (_valid(owner, version))
          state = state.copyWith(
              syncMessage:
                  'Location tracking could not start. Check location permissions.');
      } finally {
        _startingTracker = false;
      }
    }();
  }

  Future<void> _captureWeb() async {
    final owner = _owner, sessionId = state.activeSession?.id;
    if (owner == null || sessionId == null || _capturing) return;
    _capturing = true;
    try {
      final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 12)));
      await LocationQueue.instance.capture(
          owner: owner,
          sessionId: sessionId,
          latitude: pos.latitude,
          longitude: pos.longitude,
          capturedAt: pos.timestamp,
          accuracy: pos.accuracy,
          speed: pos.speed);
      unawaited(LocationQueue.instance.sync().catchError((_) {}));
    } catch (_) {
    } finally {
      _capturing = false;
    }
  }
}

final punchProvider =
    NotifierProvider<PunchNotifier, PunchState>(PunchNotifier.new);
final punchServiceProvider = Provider<PunchService>((ref) => PunchService());
