import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../shared/widgets/square_avatar.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/updates/app_update_service.dart';
import '../../features/online/online_gameplay_screen.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/post_game_result_modal.dart';
import 'api_client.dart';

class IncomingChallenge {
  final String id;
  final String challengerId;
  final String challengerUsername;
  final String challengerDisplayName;
  final String countryCode;
  final int rating;
  final int avatarVersion;
  final String? avatarUrl;
  final String timeControlLabel;
  final int initialSeconds;
  final int incrementSeconds;
  final DateTime expiresAt;
  final bool ranked;
  final String? rematchOfMatchId;

  const IncomingChallenge({
    required this.id,
    required this.challengerId,
    required this.challengerUsername,
    required this.challengerDisplayName,
    required this.countryCode,
    required this.rating,
    this.avatarVersion = 0,
    this.avatarUrl,
    required this.timeControlLabel,
    required this.initialSeconds,
    required this.incrementSeconds,
    required this.expiresAt,
    this.ranked = false,
    this.rematchOfMatchId,
  });

  static IncomingChallenge? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString();
    if (id == null || id.isEmpty) return null;
    final expStr = raw['expiresAt']?.toString();
    final createdStr = raw['createdAt']?.toString();
    final serverNow = (raw['serverTimestampMs'] as num?)?.toInt();
    final serverExpiry = (expStr != null ? DateTime.tryParse(expStr) : null) ??
        (createdStr != null ? DateTime.tryParse(createdStr)?.add(const Duration(seconds: 30)) : null) ??
        DateTime.now().add(const Duration(seconds: 30));
    final now = DateTime.now();
    final exp = serverNow == null ? serverExpiry : now.add(Duration(milliseconds: serverExpiry.millisecondsSinceEpoch - serverNow));
    if (!exp.isAfter(now)) return null;
    final uname = raw['challengerUsername']?.toString() ?? raw['username']?.toString() ?? 'Friend';
    return IncomingChallenge(
      id: id,
      challengerId: raw['challengerId']?.toString() ?? '',
      challengerUsername: uname,
      challengerDisplayName: raw['challengerDisplayName']?.toString() ?? raw['displayName']?.toString() ?? uname,
      countryCode: raw['challengerCountryCode']?.toString() ?? raw['countryCode']?.toString() ?? 'UN',
      rating: (raw['challengerRating'] as num?)?.round() ?? (raw['rating'] as num?)?.round() ?? 1200,
      avatarVersion: (raw['challengerAvatarVersion'] as num?)?.toInt() ?? (raw['avatarVersion'] as num?)?.toInt() ?? 0,
      avatarUrl: raw['challengerAvatarUrl']?.toString() ?? raw['avatarUrl']?.toString(),
      timeControlLabel: raw['timeControlLabel']?.toString() ?? '5+0',
      initialSeconds: (raw['initialSeconds'] as num?)?.toInt() ?? 300,
      incrementSeconds: (raw['incrementSeconds'] as num?)?.toInt() ?? 0,
      expiresAt: exp,
      ranked: raw['mode'] == 'ranked',
      rematchOfMatchId: raw['rematchOfMatchId']?.toString(),
    );
  }
}

class PresenceInfo {
  final bool online;
  final String status; // 'online' | 'in_game' | 'reconnecting' | 'offline'
  final DateTime? lastSeenAt;

  const PresenceInfo({
    required this.online,
    required this.status,
    this.lastSeenAt,
  });

  static const offline = PresenceInfo(online: false, status: 'offline');

  factory PresenceInfo.fromMap(Map raw) {
    final online = raw['online'] == true;
    final st = raw['status']?.toString() ?? raw['presenceStatus']?.toString() ?? (online ? 'online' : 'offline');
    final ls = raw['lastSeenAt']?.toString();
    return PresenceInfo(
      online: online,
      status: st,
      lastSeenAt: ls != null ? DateTime.tryParse(ls) : null,
    );
  }
}

/// Global app-wide Socket.IO coordinator for direct challenges, accepted-match navigation,
/// abort broadcasts, live multi-session presence heartbeats, and >=10-minute active-game recovery.
class RealtimeCoordinator extends ChangeNotifier {
  static final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
  static RealtimeCoordinator? current;

  final AscendraApiClient apiClient;
  final List<TimeControlPreset> Function() timeControlsProvider;
  final Widget Function(String matchId, Map payload)? matchPageBuilder;
  final bool Function()? challengeNotificationsEnabled;

  io.Socket? _socket;
  bool _connected = false;
  bool _reconnecting = false;
  bool _authRejected = false;
  bool _inForeground = true;
  bool _starting = false;
  bool _restartRequested = false;
  bool _disposed = false;
  String? _lastError;
  final Map<String, PresenceInfo> _presence = {};
  int socialRevision = 0;
  final List<IncomingChallenge> _incoming = [];
  final List<String> _popupQueue = [];
  final Set<String> _seenChallengeIds = {};
  final Set<String> _navigatedMatchIds = {};
  final Set<String> _responding = {};
  String? _popupTimerFor;
  Timer? _challengePollTimer;
  bool _pollingChallenges = false;
  DateTime? _lastChallengePoll;
  bool _hasOutgoingChallenge = false;
  int _challengeRevision = 0;
  Map<String, dynamic>? _recoverableMatch;
  String? _lastNotice;
  Timer? _pruneTimer;
  Timer? _heartbeatTimer;
  Timer? _popupTimer;
  final List<(String event, dynamic handler)> _listeners = [];
  final List<(String event, dynamic handler)> _managerListeners = [];

  RealtimeCoordinator({
    required this.apiClient,
    required this.timeControlsProvider,
    this.matchPageBuilder,
    this.challengeNotificationsEnabled,
  }) {
    current = this;
    apiClient.onTokenChanged = (token) {
      if (_disposed) return;
      _authRejected = false;
      _lastError = null;
      ++_challengeRevision;
      _incoming.clear();
      _popupQueue.clear();
      _seenChallengeIds.clear();
      _navigatedMatchIds.clear();
      _responding.clear();
      _hasOutgoingChallenge = false;
      _lastChallengePoll = null;
      _recoverableMatch = null;
      _popupTimer?.cancel();
      _popupTimerFor = null;
      _challengePollTimer?.cancel();
      _challengePollTimer = null;
      _presence.clear();
      _connected = false;
      _reconnecting = false;
      _unbindAll();
      _socket = null;
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      notifyListeners();
      if (token == null || token.isEmpty) {
        _connected = false;
        _reconnecting = false;
        _presence.clear();
        _incoming.clear();
        _popupQueue.clear();
        _recoverableMatch = null;
        _unbindAll();
        _socket = null;
        _heartbeatTimer?.cancel();
        _heartbeatTimer = null;
        notifyListeners();
      } else {
        unawaited(start());
      }
    };
  }

  bool get connected => _connected;
  bool get reconnecting => _reconnecting;
  bool get authRejected => _authRejected;
  bool get inForeground => _inForeground;
  String? get lastError => _lastError;
  String get myPresenceStatus {
    if (_connected) return AppUpdateService.isInActiveGame ? 'in_game' : 'online';
    if (_reconnecting) return 'reconnecting';
    return 'offline';
  }

  /// Pure lifecycle predicate: ignore transient `inactive` (notification shade, dialogs,
  /// split-screen transitions) so active heartbeats are not torn down unnecessarily.
  static bool shouldSetForeground(AppLifecycleState state) => state == AppLifecycleState.resumed;

  static bool shouldSetBackground(AppLifecycleState state) =>
      state == AppLifecycleState.paused ||
      state == AppLifecycleState.detached ||
      state == AppLifecycleState.hidden;

  PresenceInfo presenceFor(String userId, {bool? fallbackOnline, String? fallbackStatus}) {
    final live = _presence[userId];
    if (live != null) return live;
    if (fallbackOnline == true) {
      return PresenceInfo(online: true, status: fallbackStatus ?? 'online');
    }
    return PresenceInfo.offline;
  }

  void seedPresenceFromList(Iterable<Map<String, dynamic>> items) {
    var changed = false;
    for (final it in items) {
      final id = it['id']?.toString() ?? it['userId']?.toString();
      if (id == null || id.isEmpty) continue;
      if (!it.containsKey('online') && !it.containsKey('presenceStatus')) continue;
      final next = PresenceInfo.fromMap(it);
      final prev = _presence[id];
      if (prev == null || prev.online != next.online || prev.status != next.status) {
        _presence[id] = next;
        changed = true;
      }
    }
    if (changed && !_disposed) notifyListeners();
  }

  void queryPresence(List<String> userIds) {
    if (userIds.isEmpty || _disposed) return;
    final clean = userIds.where((id) => id.isNotEmpty).toSet().take(100).toList();
    if (clean.isEmpty) return;
    final s = _socket;
    if (s != null && s.connected) {
      try {
        s.emit('presence:query', clean);
      } catch (_) {}
      return;
    }
    unawaited(() async {
      try {
        final res = await apiClient.getJson('/presence?ids=${Uri.encodeComponent(clean.join(','))}');
        final states = res['states'];
        if (states is Map && !_disposed) {
          var changed = false;
          states.forEach((k, v) {
            if (v is Map) {
              _presence[k.toString()] = PresenceInfo.fromMap(v);
              changed = true;
            }
          });
          if (changed) notifyListeners();
        }
      } catch (_) {}
    }());
  }

  void setForeground(bool inForeground) {
    _inForeground = inForeground;
    if (inForeground) {
      if (_authRejected) _authRejected = false;
      unawaited(start());
      unawaited(reconcileState());
      _syncHeartbeatTimer();
      _syncChallengePoll();
      _schedulePopupAutoDismiss();
    } else {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      _challengePollTimer?.cancel();
      _challengePollTimer = null;
      _popupTimer?.cancel();
      _popupTimerFor = null;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void>? _retryInFlight;

  /// Retry the live connection and wake the backend via its lightweight
  /// health endpoint. Do not replace the shared socket while a game is active.
  Future<void> retryConnection() {
    if (_disposed || _authRejected || _connected) return Future<void>.value();
    final existing = _retryInFlight;
    if (existing != null) return existing;
    final task = _retryConnectionOnce();
    _retryInFlight = task;
    return task.whenComplete(() {
      if (identical(_retryInFlight, task)) _retryInFlight = null;
    });
  }

  Future<void> _retryConnectionOnce() async {
    final token = await apiClient.loadToken();
    final revision = apiClient.authRevision;
    bool current() => !_disposed && !_authRejected &&
        token != null && apiClient.isCurrentAuth(token, revision);
    if (!current()) return;
    _reconnecting = true;
    _lastError = 'Checking connection…';
    notifyListeners();
    final healthy = await apiClient.checkHealth(onStatus: (message) {
      if (current() && !_connected) {
        _lastError = 'Server is waking up. Reconnecting…';
        notifyListeners();
      }
    });
    if (!current() || _connected) return;
    _lastError = healthy
        ? 'Live connection interrupted. Reconnecting…'
        : 'Server temporarily unavailable. Retrying automatically…';
    notifyListeners();
    await start();
    if (current()) await reconcileState();
  }

  void _syncHeartbeatTimer() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    if (_disposed || !_inForeground || !_connected) return;
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_disposed || !_inForeground) return;
      final s = _socket;
      if (s != null && s.connected) {
        try {
          s.emit('presence:heartbeat');
        } catch (_) {}
      }
    });
  }
  List<IncomingChallenge> get incomingChallenges => List.unmodifiable(_incoming);
  int get pendingCount => _incoming.length;
  Map<String, dynamic>? get recoverableMatch => _recoverableMatch;
  String? get lastNotice => _lastNotice;

  bool get _challengeNotificationsEnabled => challengeNotificationsEnabled?.call() ?? true;

  // Preferences control alerts, not challenge availability or accepted games.
  void reconcileChallengeNotifications() {
    if (_disposed) return;
    if (!_challengeNotificationsEnabled && _popupQueue.isNotEmpty) {
      _popupQueue.clear();
      _popupTimer?.cancel();
      _popupTimerFor = null;
      notifyListeners();
    }
  }

  IncomingChallenge? get activePopup {
    if (!_challengeNotificationsEnabled || !_inForeground || AppUpdateService.isInActiveGame) return null;
    final now = DateTime.now();
    for (final id in _popupQueue) {
      for (final c in _incoming) {
        if (c.id == id && c.expiresAt.isAfter(now)) return c;
      }
    }
    return null;
  }

  void clearNotice() {
    if (_lastNotice == null) return;
    _lastNotice = null;
    if (!_disposed) notifyListeners();
  }

  void dismissPopup(String challengeId) {
    _popupTimer?.cancel();
    _popupTimerFor = null;
    _popupQueue.remove(challengeId);
    _schedulePopupAutoDismiss();
    if (!_disposed) notifyListeners();
  }

  void _schedulePopupAutoDismiss() {
    final cur = activePopup;
    if (cur?.id == _popupTimerFor && _popupTimer?.isActive == true) return;
    _popupTimer?.cancel();
    _popupTimerFor = cur?.id;
    if (cur == null) return;
    final leftMs = cur.expiresAt.difference(DateTime.now()).inMilliseconds;
    final waitMs = leftMs.clamp(0, 8000);
    _popupTimer = Timer(Duration(milliseconds: waitMs), () {
      dismissPopup(cur.id);
    });
  }

  void _handleConnected(io.Socket sock) {
    if (_disposed || !identical(_socket, sock)) return;
    _connected = true;
    _reconnecting = false;
    _authRejected = false;
    _lastError = null;
    final tr = sock.io.engine?.transport?.name ?? 'unknown';
    debugPrint('[Realtime] connected sid=${sock.id ?? "n/a"} transport=$tr');
    _syncHeartbeatTimer();
    try {
      sock.emit('presence:heartbeat');
    } catch (_) {}
    unawaited(reconcileState());
    // Changes made while disconnected are reconciled by visible social screens.
    socialRevision++;
    notifyListeners();
  }

  Future<void> start() async {
    if (_disposed) return;
    if (_starting) {
      _restartRequested = true;
      return;
    }
    _starting = true;
    try {
      do {
        _restartRequested = false;
        await _startOnce();
      } while (_restartRequested && !_disposed);
    } finally {
      _starting = false;
    }
  }

  Future<void> _startOnce() async {
    final token = await apiClient.loadToken();
    if (token == null || token.isEmpty || _disposed) {
      debugPrint('[Realtime] start skipped: no auth token');
      return;
    }

    _syncChallengePoll();
    unawaited(_pollChallenges());
    final auth = apiClient.authRevision;
    final sock = await apiClient.ensureRealtimeSocket(connectIfDisconnected: false);
    if (sock == null || _disposed || !apiClient.isCurrentAuth(token, auth)) return;
    if (!identical(_socket, sock)) {
      _unbindAll();
      _socket = sock;
      _bind(sock, 'connect', (_) => _handleConnected(sock));
      _bind(sock, 'disconnect', (reason) {
        if (_disposed) return;
        final r = AscendraApiClient.redactForLog(reason);
        debugPrint('[Realtime] disconnected reason=$r');
        _connected = false;
        _reconnecting = !_authRejected && _inForeground && apiClient.authenticatedUserId != null;
        _heartbeatTimer?.cancel();
        _heartbeatTimer = null;
        notifyListeners();
      });
      _bind(sock, 'connect_error', (err) {
        if (_disposed) return;
        final redacted = AscendraApiClient.redactForLog(err);
        final isAuth = AscendraApiClient.isAuthRejectionMessage(err);
        debugPrint('[Realtime] connect_error authRejected=$isAuth err=$redacted');
        _connected = false;
        if (isAuth) {
          _authRejected = true;
          _reconnecting = false;
          _lastError = 'Session expired — please sign in again.';
          try {
            sock.io.skipReconnect = true;
            sock.disconnect();
          } catch (_) {}
        } else {
          _lastError = AscendraApiClient.connectionErrorMessage(err);
          _reconnecting = _inForeground && apiClient.authenticatedUserId != null;
        }
        notifyListeners();
      });
      _bindManager(sock, 'reconnect_attempt', (attempt) {
        if (_disposed || _authRejected) return;
        debugPrint('[Realtime] reconnect_attempt=$attempt');
        _reconnecting = true;
        notifyListeners();
      });
      _bindManager(sock, 'reconnect', (attempt) {
        if (_disposed) return;
        debugPrint('[Realtime] reconnected after attempt=$attempt');
        _handleConnected(sock);
      });
      _bindManager(sock, 'reconnect_error', (err) {
        if (_disposed) return;
        final redacted = AscendraApiClient.redactForLog(err);
        debugPrint('[Realtime] reconnect_error err=$redacted');
        _lastError = AscendraApiClient.connectionErrorMessage(err);
        notifyListeners();
      });
      _bindManager(sock, 'error', (err) {
        if (_disposed) return;
        debugPrint('[Realtime] manager_error err=${AscendraApiClient.redactForLog(err)}');
      });
      _bind(sock, 'presence:ack', (data) {
        if (_disposed) return;
        debugPrint('[Realtime] presence:ack $data');
      });
      _bind(sock, 'presence:update', (data) {
        if (_disposed || data is! Map) return;
        final uid = data['userId']?.toString();
        if (uid == null || uid.isEmpty) return;
        _presence[uid] = PresenceInfo.fromMap(data);
        notifyListeners();
      });
      _bind(sock, 'presence:snapshot', (data) {
        if (_disposed || data is! Map) return;
        final states = data['states'];
        if (states is Map) {
          states.forEach((k, v) {
            if (v is Map) _presence[k.toString()] = PresenceInfo.fromMap(v);
          });
          notifyListeners();
        }
      });
      for (final event in ['friend:request', 'friend:accepted', 'friend:changed']) {
        _bind(sock, event, (_) {
          if (_disposed || !identical(_socket, sock)) return;
          socialRevision++;
          notifyListeners();
        });
      }
      _bind(sock, 'friend:challenge', (data) {
        if (_disposed) return;
        _enqueueChallenge(data);
      });
      _bind(sock, 'friend:challenge_accepted', (data) {
        if (_disposed || data is! Map) return;
        final cid = data['challengeId']?.toString();
        if (cid != null) _removeChallenge(cid);
        final mid = data['matchId']?.toString() ??
            (data['match'] is Map ? (data['match'] as Map)['id']?.toString() : null);
        if (mid != null && mid.isNotEmpty) {
          _navigateToMatchOnce(mid, data);
        }
      });
      _bind(sock, 'friend:challenge_declined', (data) {
        if (_disposed || data is! Map) return;
        final cid = data['challengeId']?.toString();
        if (cid != null) _removeChallenge(cid);
        _lastNotice = data['status'] == 'cancelled' ? 'Challenge cancelled.' : 'Challenge declined.';
        notifyListeners();
      });
      _bind(sock, 'friend:challenge_expired', (data) {
        if (_disposed || data is! Map) return;
        final cid = data['challengeId']?.toString();
        if (cid != null) _removeChallenge(cid);
      });
      _bind(sock, 'match:aborted', (data) {
        if (_disposed || data is! Map) return;
        final mid = (data['matchId'] ?? data['id'])?.toString();
        if (mid != null && _recoverableMatch?['id']?.toString() == mid) {
          _recoverableMatch = null;
        }
        _lastNotice = data['abortWarning']?.toString() ??
            formatTerminationReason(data['terminationReason']?.toString() ?? 'aborted', isDraw: false, isWin: false, isAbort: true);
        notifyListeners();
      });
    }

    _pruneTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed || _incoming.isEmpty) return;
      final before = _incoming.length;
      final now = DateTime.now();
      _incoming.removeWhere((c) => !c.expiresAt.isAfter(now));
      if (_incoming.length != before) {
        final valid = _incoming.map((c) => c.id).toSet();
        _popupQueue.removeWhere((id) => !valid.contains(id));
        _schedulePopupAutoDismiss();
        notifyListeners();
      }
    });

    if (sock.connected) {
      _handleConnected(sock);
    } else if (!_authRejected) {
      _reconnecting = _inForeground;
      notifyListeners();
      debugPrint('[Realtime] connecting socket url=${apiClient.socketServerUrl}');
      sock.connect();
    }
  }

  void _bind(io.Socket sock, String event, dynamic Function(dynamic) handler) {
    _listeners.add((event, handler));
    sock.on(event, handler);
  }

  void _bindManager(io.Socket sock, String event, dynamic Function(dynamic) handler) {
    _managerListeners.add((event, handler));
    sock.io.on(event, handler);
  }

  void _unbindAll() {
    final s = _socket;
    if (s != null) {
      for (final (ev, fn) in _listeners) {
        try {
          s.off(ev, fn);
        } catch (_) {}
      }
      for (final (ev, fn) in _managerListeners) {
        try {
          s.io.off(ev, fn);
        } catch (_) {}
      }
    }
    _listeners.clear();
    _managerListeners.clear();
  }

  void _enqueueChallenge(dynamic raw) {
    ++_challengeRevision;
    final item = IncomingChallenge.tryParse(raw);
    if (item == null) return;
    if (_incoming.any((c) => c.expiresAt.isAfter(DateTime.now()) &&
        (c.id == item.id || (item.challengerId.isNotEmpty && c.challengerId == item.challengerId)))) {
      return;
    }
    if (!_incoming.any((c) => c.id == item.id)) {
      _incoming.removeWhere((c) => !c.expiresAt.isAfter(DateTime.now()));
      _incoming.insert(0, item);
      if (_incoming.length > 10) _incoming.removeLast();
    }
    if (_seenChallengeIds.add(item.id) && _challengeNotificationsEnabled) {
      if (AppUpdateService.isInActiveGame) {
        HapticFeedback.lightImpact();
      } else {
        if (!_popupQueue.contains(item.id)) {
          _popupQueue.add(item.id);
          if (_popupQueue.length > 5) _popupQueue.removeAt(0);
        }
        _schedulePopupAutoDismiss();
      }
    }
    notifyListeners();
  }

  void _removeChallenge(String id) {
    ++_challengeRevision;
    _incoming.removeWhere((c) => c.id == id);
    _popupQueue.remove(id);
    _schedulePopupAutoDismiss();
    notifyListeners();
  }

  void _syncChallengePoll() {
    if (_disposed || !_inForeground || _authRejected || apiClient.authenticatedUserId == null) return;
    _challengePollTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
      // Socket events are the fast path. Healthy idle connections only need a
      // periodic safety reconciliation; pending/disconnected sessions poll faster.
      final last = _lastChallengePoll;
      if (_connected && !_hasOutgoingChallenge && _incoming.isEmpty &&
          last != null && DateTime.now().difference(last) < const Duration(seconds: 9)) {
        return;
      }
      unawaited(_pollChallenges());
    });
  }

  Future<void> _pollChallenges() async {
    if (_disposed || !_inForeground || _authRejected || _pollingChallenges) return;
    _pollingChallenges = true;
    try {
      final token = await apiClient.loadToken();
      final auth = apiClient.authRevision;
      final revision = _challengeRevision;
      if (token == null || token.isEmpty || _disposed) return;
      _lastChallengePoll = DateTime.now();
      final result = await apiClient.getJson('/friends/challenges', timeout: const Duration(seconds: 8));
      if (_disposed || !_inForeground || !apiClient.isCurrentAuth(token, auth)) return;
      final outgoing = result['outgoing'];
      _hasOutgoingChallenge = outgoing is List && outgoing.isNotEmpty;
      // A late REST response must not undo a newer socket removal or enqueue.
      if (revision == _challengeRevision) {
        final incRaw = result['incoming'];
        if (incRaw is List) {
          _incoming.clear();
          final senders = <String>{};
          for (final raw in incRaw) {
            final parsed = IncomingChallenge.tryParse(raw);
            if (parsed == null ||
                (parsed.challengerId.isNotEmpty && !senders.add(parsed.challengerId))) {
              continue;
            }
            _incoming.add(parsed);
            if (_seenChallengeIds.add(parsed.id) && _challengeNotificationsEnabled && !AppUpdateService.isInActiveGame) {
              _popupQueue.add(parsed.id);
            }
          }
          final validIds = _incoming.map((c) => c.id).toSet();
          _popupQueue.removeWhere((id) => !validIds.contains(id));
          _schedulePopupAutoDismiss();
        }
      }
      final accepted = result['recentlyAccepted'];
      if (accepted is List) {
        for (final item in accepted) {
          if (item is! Map || item['match'] is! Map) continue;
          final match = item['match'] as Map;
          final id = match['id']?.toString();
          if (id != null && match['status'] == 'waiting_for_players') {
            _navigateToMatchOnce(id, item);
          }
        }
      }
      notifyListeners();
    } catch (_) {
      // Socket events continue to work. Retry on the next foreground poll.
    } finally {
      _pollingChallenges = false;
    }
  }

  Future<void> reconcileState() async {
    await _pollChallenges();
    final token = await apiClient.loadToken();
    final auth = apiClient.authRevision;
    if (token == null || token.isEmpty || _disposed) return;
    try {
      final result = await apiClient.getJson('/matches');
      if (_disposed || !apiClient.isCurrentAuth(token, auth)) return;
      final matchesRaw = result['matches'];
      Map<String, dynamic>? eligible;
      if (matchesRaw is List) {
        for (final item in matchesRaw) {
          if (item is! Map<String, dynamic>) continue;
          final status = item['status']?.toString() ?? '';
          final initSec = (item['initialSeconds'] as num?)?.toInt() ?? 0;
          if ((status == 'active' || status == 'waiting_for_players') && initSec >= 600) {
            eligible = item;
            break;
          }
        }
      }
      _recoverableMatch = eligible;
      notifyListeners();
    } catch (_) {
      // Match recovery failure must never suppress incoming challenges.
    }
  }
  TimeControlPreset _presetFromMatch(Map match) {
    final initSec = (match['initialSeconds'] as num?)?.toInt() ?? 300;
    final incSec = (match['incrementSeconds'] as num?)?.toInt() ?? 0;
    final label = match['timeControlLabel']?.toString() ?? '${initSec ~/ 60}+$incSec';
    for (final p in timeControlsProvider()) {
      if (p.label == label && p.initialSeconds == initSec && p.incrementSeconds == incSec) {
        return p;
      }
    }
    final cat = classifyCompetitiveTimeControl(initSec, incSec,
      serverCategory: match['timeCategory']?.toString());
    return TimeControlPreset(
      label: label,
      category: cat,
      initialSeconds: initSec,
      incrementSeconds: incSec,
    );
  }

  void _navigateToMatchOnce(String matchId, Map payload) {
    if (_disposed || !_inForeground || apiClient.authenticatedUserId == null || _navigatedMatchIds.contains(matchId) || AppUpdateService.isInActiveGame) return;
    final nav = rootNavigatorKey.currentState;
    if (nav == null) return;
    _navigatedMatchIds.add(matchId);
    final authRevision = apiClient.authRevision;

    final match = payload['match'] is Map ? Map<String, dynamic>.from(payload['match'] as Map) : <String, dynamic>{};
    final identity = apiClient.authenticatedUserId;
    final whiteId = (match['whiteUserId'] ?? match['whitePlayerId'] ?? payload['whiteUserId'] ?? payload['whitePlayerId'])?.toString();
    final blackId = (match['blackUserId'] ?? match['blackPlayerId'] ?? payload['blackUserId'] ?? payload['blackPlayerId'])?.toString();
    if (whiteId != null && blackId != null && identity != whiteId && identity != blackId) {
      _navigatedMatchIds.remove(matchId);
      return;
    }
    final tc = _presetFromMatch(match.isNotEmpty ? match : payload);
    // Phase 9: NEVER hardcode or trust navigation color blindly — let OnlineGameplayScreen
    // derive local player color strictly from server whitePlayerId/blackPlayerId vs JWT sub!
    final parts = payload['participants'] is Map
        ? Map<String, dynamic>.from(payload['participants'] as Map)
        : (match['participants'] is Map ? Map<String, dynamic>.from(match['participants'] as Map) : null);

    final finishTransition = AppUpdateService.beginMatchTransition();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !_inForeground || authRevision != apiClient.authRevision || !nav.mounted || AppUpdateService.isInActiveGame) {
        finishTransition();
        _navigatedMatchIds.remove(matchId);
        return;
      }
      try {
        nav.push(
          MaterialPageRoute(
            builder: (_) => matchPageBuilder?.call(matchId, payload) ?? OnlineGameplayScreen(
              mode: (match['mode']?.toString() == 'ranked_online') ? 'ranked' : 'casual',
              timeControl: tc,
              existingMatchId: matchId,
              assignedColor: null,
              initialFen: match['currentFen']?.toString() ?? payload['initialFen']?.toString(),
              initialParticipants: parts,
            ),
          ),
        );
      } catch (_) {
        _navigatedMatchIds.remove(matchId);
      } finally {
        finishTransition();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  Future<void> respondChallenge(String challengeId, bool accept, {bool ranked = false}) async {
    if (_disposed || (accept && AppUpdateService.isInstallerLaunching) ||
        !_responding.add(challengeId)) {
      return;
    }
    final finishTransition = accept ? AppUpdateService.beginMatchTransition() : null;
    final revision = apiClient.authRevision;
    notifyListeners();
    try {
      final res = await apiClient.postJson(
        '/friends/challenges/$challengeId/respond',
        {'accept': accept, if (accept && ranked) 'mode': 'ranked'},
      );
      if (_disposed || revision != apiClient.authRevision) return;
      _removeChallenge(challengeId);
      if (accept && res['match'] is Map) {
        final m = Map<String, dynamic>.from(res['match'] as Map);
        final mid = m['id']?.toString();
        if (mid != null && mid.isNotEmpty) {
          _navigateToMatchOnce(mid, res);
        }
      }
    } catch (e) {
      if (_disposed || revision != apiClient.authRevision) return;
      _lastNotice = 'Challenge unavailable: $e';
      unawaited(_pollChallenges());
    } finally {
      finishTransition?.call();
      _responding.remove(challengeId);
      if (!_disposed) notifyListeners();
    }
  }

  bool responsePending(String id) => _responding.contains(id);

  /// Sends force immediate reconciliation, even when initiated from a pushed profile.
  void outgoingChallengeSent() {
    _hasOutgoingChallenge = true;
    _syncChallengePoll();
    unawaited(_pollChallenges());
  }

  void openAcceptedChallenge(Map payload) {
    final match = payload['match'];
    if (match is! Map) return;
    final id = match['id']?.toString();
    if (id != null && id.isNotEmpty) _navigateToMatchOnce(id, payload);
  }

  void openRecoverableMatch() {
    final m = _recoverableMatch;
    if (m == null) return;
    final mid = m['id']?.toString();
    if (mid == null || mid.isEmpty) return;
    if (!AppUpdateService.isInActiveGame) _navigatedMatchIds.remove(mid);
    _navigateToMatchOnce(mid, {'match': m, 'participants': m['participants']});
  }

  @override
  void dispose() {
    _disposed = true;
    if (identical(current, this)) current = null;
    apiClient.onTokenChanged = null;
    _pruneTimer?.cancel();
    _challengePollTimer?.cancel();
    _heartbeatTimer?.cancel();
    _popupTimer?.cancel();
    _unbindAll();
    super.dispose();
  }
}

/// Keep challenge presentation above the root Navigator, not inside an obscured tab.
class GlobalChallengeHost extends StatefulWidget {
  final Widget child;
  final RealtimeCoordinator? coordinator;
  final VoidCallback onOpenSocial;
  const GlobalChallengeHost({super.key, required this.child, required this.coordinator, required this.onOpenSocial});
  @override
  State<GlobalChallengeHost> createState() => _GlobalChallengeHostState();
}

class _GlobalChallengeHostState extends State<GlobalChallengeHost> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (widget.coordinator != null)
          ChallengePopupOverlay(coordinator: widget.coordinator!, onOpenSocial: widget.onOpenSocial),
      ],
    ),
  );

  @override
  void didUpdateWidget(covariant GlobalChallengeHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}
/// Compact non-stacking floating challenge popup rendered above the root Navigator.
class ChallengePopupOverlay extends StatelessWidget {
  final RealtimeCoordinator coordinator;
  final VoidCallback onOpenSocial;

  const ChallengePopupOverlay({
    super.key,
    required this.coordinator,
    required this.onOpenSocial,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        final ch = coordinator.activePopup;
        if (AppUpdateService.isInActiveGame && coordinator.pendingCount > 0) {
          return Positioned(
            top: 8,
            right: 12,
            child: SafeArea(
              child: GestureDetector(
                onTap: onOpenSocial,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2C3540),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AscendraColors.gold),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.sports_esports, size: 14, color: AscendraColors.gold),
                      const SizedBox(width: 4),
                      Text(
                        '${coordinator.pendingCount}',
                        style: const TextStyle(color: AscendraColors.gold, fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        if (ch == null) {
          final note = coordinator.lastNotice;
          if (note == null) return const SizedBox.shrink();
          return Positioned(
            top: 10,
            left: 14,
            right: 14,
            child: SafeArea(
              child: Material(
                color: const Color(0xFF2C3540),
                elevation: 6,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(child: Text(note, style: const TextStyle(fontSize: 12.5))),
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: coordinator.clearNotice,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return Positioned(
          top: 10,
          left: 14,
          right: 14,
          child: SafeArea(
            child: Material(
              elevation: 10,
              color: const Color(0xFF2C3540),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AscendraColors.gold.withValues(alpha: 0.7)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (coordinator.apiClient.resolveAbsoluteUrl(ch.avatarUrl) != null) ...[
                          ClipRRect(borderRadius: BorderRadius.circular(4),
                            child: Image.network(
                              coordinator.apiClient.resolveAbsoluteUrl(ch.avatarUrl)!,
                              width: 34,
                              height: 34,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const SquareAvatar(
                                radius: 17,
                                backgroundColor: Color(0xFF191E25),
                                child: Icon(Icons.person, size: 18, color: AscendraColors.gold),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        CountryFlagWidget(countryCode: ch.countryCode, width: 22, height: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                ch.rematchOfMatchId != null ? '${ch.challengerDisplayName} requested a rematch' : '${ch.challengerDisplayName} challenged you',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                              ),
                              Text(
                                'Rating ${ch.rating} • ${ch.timeControlLabel} • ${ch.ranked ? 'Ranked (Elo may change)' : 'Casual 1v1'}',
                                style: const TextStyle(fontSize: 11.5, color: Color(0xFFA8B3C0)),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Dismiss',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => coordinator.dismissPopup(ch.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: coordinator.responsePending(ch.id) ? null : () => coordinator.respondChallenge(ch.id, true, ranked: ch.ranked),
                            child: Text(ch.ranked ? 'Accept ranked' : 'Accept'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: coordinator.responsePending(ch.id) ? null : () => coordinator.respondChallenge(ch.id, false),
                            child: const Text('Decline'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
