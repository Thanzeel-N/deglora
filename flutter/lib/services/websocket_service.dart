import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/network/api_client.dart';
import '../core/storage/secure_storage.dart';
import '../core/constants/app_constants.dart';

/// Real-time WebSocket service for live map and timeline updates.
class WebSocketService {
  WebSocketChannel? _liveMapChannel;
  WebSocketChannel? _timelineChannel;
  WebSocketChannel? _visitsChannel;
  StreamSubscription? _liveMapSubscription;
  StreamSubscription? _timelineSubscription;
  StreamSubscription? _visitsSubscription;
  Timer? _liveMapReconnectTimer;
  Timer? _timelineReconnectTimer;
  Timer? _visitsReconnectTimer;

  // Remember last timeline args for reconnection
  int _lastTimelineStaffId = 0;
  String _lastTimelineDateStr = '';

  // Fix (Issue 7c): exponential backoff state for reconnect loops.
  // Previously used a flat 3-second interval forever, which burns battery
  // and floods the server when it's down. Now backs off up to 60s and
  // gives up after 10 consecutive failures.
  static const _maxRetries = 10;
  static const _maxBackoffSeconds = 60;
  static const _baseDelaySeconds = 3;
  int _liveMapRetryCount = 0;
  int _timelineRetryCount = 0;
  int _visitsRetryCount = 0;

  // Fix (Issue 7a): minimum interval between sendLocationUpdate() calls.
  // Prevents rapid GPS updates from flooding the WebSocket with individual
  // messages.
  DateTime? _lastLocationSent;
  static const _minSendInterval = Duration(seconds: 5);

  Uri? _uriFromBase(String base, String path, String token) {
    final parsed = Uri.tryParse(base);
    if (parsed == null || parsed.host.isEmpty) return null;

    final wsScheme = parsed.scheme == 'https' ? 'wss' : 'ws';
    final authority = parsed.hasPort ? '${parsed.host}:${parsed.port}' : parsed.host;
    final safePath = path.startsWith('/') ? path : '/$path';
    final encodedToken = Uri.encodeQueryComponent(token);
    return Uri.parse('$wsScheme://$authority$safePath?token=$encodedToken');
  }

  Future<Uri?> _buildSocketUri(String path, String token) async {
    // Optional override for deployments that expose websocket on a different host/port.
    const wsUrlOverride = String.fromEnvironment('WS_URL', defaultValue: '');
    if (wsUrlOverride.isNotEmpty) {
      final overrideUri = _uriFromBase(wsUrlOverride, path, token);
      if (overrideUri != null) return overrideUri;
    }

    final apiUrl = await resolveApiUrl();
    return _uriFromBase(apiUrl, path, token);
  }

  // Callbacks for consumers
  StreamController<List<dynamic>>? _liveMapController;
  StreamController<Map<String, dynamic>>? _timelineController;
  StreamController<Map<String, dynamic>>? _visitsController;

  /// Get stream of live location updates
  Stream<List<dynamic>> get liveMapStream {
    _liveMapController ??= StreamController<List<dynamic>>.broadcast();
    return _liveMapController!.stream;
  }

  /// Get stream of timeline updates
  Stream<Map<String, dynamic>> get timelineStream {
    _timelineController ??= StreamController<Map<String, dynamic>>.broadcast();
    return _timelineController!.stream;
  }

  /// Get stream of visit updates
  Stream<Map<String, dynamic>> get visitsStream {
    _visitsController ??= StreamController<Map<String, dynamic>>.broadcast();
    return _visitsController!.stream;
  }

  /// Connect to live map WebSocket
  Future<void> connectLiveMap() async {
    try {
      final token = await SecureStorageService.read(AppConstants.accessTokenKey);
      if (token == null) return;

      final url = await _buildSocketUri('/ws/live-map/', token);
      if (url == null) return;

      _liveMapChannel = WebSocketChannel.connect(url);
      _liveMapSubscription = _liveMapChannel!.stream.listen(
        (message) {
          try {
            final data = jsonDecode(message) as dynamic;
            if (data is List) {
              _liveMapController?.add(data);
            }
          } catch (e) {
            // Fix (Issue 8): log parse errors instead of silently swallowing.
            debugPrint('Live map WS parse error: $e');
          }
        },
        onError: (e) {
          debugPrint('Live map WS error: $e');
          _reconnectLiveMap();
        },
        onDone: () => _reconnectLiveMap(),
      );

      // Fix (Issue 7c): reset retry counter on successful connection so
      // backoff restarts from the base delay on the next disconnect.
      _liveMapRetryCount = 0;
    } catch (e) {
      // Fix (Issue 8): log connection errors instead of silently swallowing.
      debugPrint('Live map WS connect failed: $e');
      _reconnectLiveMap();
    }
  }

  /// Connect to timeline WebSocket
  Future<void> connectTimeline(int staffId, String dateStr) async {
    // Guard: don't attempt connection with invalid args
    if (staffId <= 0 || dateStr.isEmpty) return;
    _lastTimelineStaffId = staffId;
    _lastTimelineDateStr = dateStr;

    try {
      final token = await SecureStorageService.read(AppConstants.accessTokenKey);
      if (token == null) return;

      final url = await _buildSocketUri('/ws/timeline/$staffId/$dateStr/', token);
      if (url == null) return;

      _timelineChannel = WebSocketChannel.connect(url);
      _timelineSubscription = _timelineChannel!.stream.listen(
        (message) {
          try {
            final data = jsonDecode(message) as Map<String, dynamic>;
            _timelineController?.add(data);
          } catch (e) {
            // Fix (Issue 8): log parse errors instead of silently swallowing.
            debugPrint('Timeline WS parse error: $e');
          }
        },
        onError: (e) {
          debugPrint('Timeline WS error: $e');
          _reconnectTimeline();
        },
        onDone: () => _reconnectTimeline(),
      );

      // Fix (Issue 7c): reset retry counter on successful connection.
      _timelineRetryCount = 0;
    } catch (e) {
      // Fix (Issue 8): log connection errors instead of silently swallowing.
      debugPrint('Timeline WS connect failed: $e');
      _reconnectTimeline();
    }
  }

  /// Connect to visits WebSocket
  Future<void> connectVisits() async {
    try {
      final token = await SecureStorageService.read(AppConstants.accessTokenKey);
      if (token == null) return;

      final url = await _buildSocketUri('/ws/visits/', token);
      if (url == null) return;

      _visitsChannel = WebSocketChannel.connect(url);
      _visitsSubscription = _visitsChannel!.stream.listen(
        (message) {
          try {
            final data = jsonDecode(message) as Map<String, dynamic>;
            _visitsController?.add(data);
          } catch (e) {
            debugPrint('Visits WS parse error: $e');
          }
        },
        onError: (e) {
          debugPrint('Visits WS error: $e');
          _reconnectVisits();
        },
        onDone: () => _reconnectVisits(),
      );

      _visitsRetryCount = 0;
    } catch (e) {
      debugPrint('Visits WS connect failed: $e');
      _reconnectVisits();
    }
  }

  // Fix (Issue 7c): exponential backoff helper — returns a Duration that
  // doubles with each retry, capped at _maxBackoffSeconds.
  Duration _backoffDelay(int retryCount) {
    final seconds = math.min(
      _maxBackoffSeconds,
      _baseDelaySeconds * math.pow(2, retryCount).toInt(),
    );
    return Duration(seconds: seconds);
  }

  void _reconnectLiveMap() {
    _liveMapSubscription?.cancel();
    _liveMapChannel?.sink.close();
    _liveMapReconnectTimer?.cancel();

    // Fix (Issue 7c): stop retrying after _maxRetries consecutive failures
    // instead of looping forever on a flat 3-second interval.
    if (_liveMapRetryCount >= _maxRetries) {
      debugPrint('Live map WS: gave up after $_maxRetries retries');
      return;
    }

    final delay = _backoffDelay(_liveMapRetryCount);
    _liveMapRetryCount++;
    debugPrint('Live map WS: reconnecting in ${delay.inSeconds}s '
        '(attempt $_liveMapRetryCount/$_maxRetries)');

    _liveMapReconnectTimer = Timer(delay, connectLiveMap);
  }

  void _reconnectTimeline() {
    _timelineSubscription?.cancel();
    _timelineChannel?.sink.close();
    _timelineReconnectTimer?.cancel();
    // Only reconnect if we have valid args
    if (_lastTimelineStaffId <= 0 || _lastTimelineDateStr.isEmpty) return;

    // Fix (Issue 7c): stop retrying after _maxRetries consecutive failures.
    if (_timelineRetryCount >= _maxRetries) {
      debugPrint('Timeline WS: gave up after $_maxRetries retries');
      return;
    }

    final delay = _backoffDelay(_timelineRetryCount);
    _timelineRetryCount++;
    debugPrint('Timeline WS: reconnecting in ${delay.inSeconds}s '
        '(attempt $_timelineRetryCount/$_maxRetries)');

    _timelineReconnectTimer = Timer(
      delay,
      () => connectTimeline(_lastTimelineStaffId, _lastTimelineDateStr),
    );
  }

  void _reconnectVisits() {
    _visitsSubscription?.cancel();
    _visitsChannel?.sink.close();
    _visitsReconnectTimer?.cancel();

    if (_visitsRetryCount >= _maxRetries) {
      debugPrint('Visits WS: gave up after $_maxRetries retries');
      return;
    }

    final delay = _backoffDelay(_visitsRetryCount);
    _visitsRetryCount++;
    debugPrint('Visits WS: reconnecting in ${delay.inSeconds}s (attempt $_visitsRetryCount/$_maxRetries)');

    _visitsReconnectTimer = Timer(delay, connectVisits);
  }

  /// Send a location+battery update from the staff device over the live-map
  /// WebSocket so supervisors receive it instantly.
  void sendLocationUpdate({
    required double latitude,
    required double longitude,
    int? batteryLevel,
    String activityType = 'idle',
  }) {
    if (_liveMapChannel == null) return;

    // Fix (Issue 7a): throttle rapid GPS updates to at most one message
    // every 5 seconds, so burst-mode GPS doesn't flood the socket.
    final now = DateTime.now();
    if (_lastLocationSent != null &&
        now.difference(_lastLocationSent!) < _minSendInterval) {
      return;
    }
    _lastLocationSent = now;

    try {
      _liveMapChannel!.sink.add(jsonEncode({
        'latitude': latitude,
        'longitude': longitude,
        if (batteryLevel != null) 'battery_level': batteryLevel,
        'activity_type': activityType,
        'is_active': true,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      }));
    } catch (e) {
      // Fix (Issue 8): log send errors instead of silently swallowing.
      debugPrint('sendLocationUpdate failed: $e');
    }
  }

  /// Disconnect from all WebSocket connections
  void disconnectAll() {
    _liveMapReconnectTimer?.cancel();
    _timelineReconnectTimer?.cancel();
    _visitsReconnectTimer?.cancel();
    _liveMapSubscription?.cancel();
    _timelineSubscription?.cancel();
    _visitsSubscription?.cancel();
    _liveMapChannel?.sink.close();
    _timelineChannel?.sink.close();
    _visitsChannel?.sink.close();
    _lastTimelineStaffId = 0;
    _lastTimelineDateStr = '';

    // Fix (Issue 7c): reset retry counters on intentional disconnect so a
    // fresh connect starts with zero backoff.
    _liveMapRetryCount = 0;
    _timelineRetryCount = 0;
    _visitsRetryCount = 0;
  }

  /// Dispose all resources
  void dispose() {
    disconnectAll();
    _liveMapController?.close();
    _timelineController?.close();
    _visitsController?.close();
  }
}

final webSocketService = WebSocketService();
