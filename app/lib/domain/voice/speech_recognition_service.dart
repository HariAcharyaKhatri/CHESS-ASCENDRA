import 'dart:async';
import 'package:flutter/services.dart';

class VoiceModelStatus {
  final String status;
  final int? progress;
  final String? message;

  const VoiceModelStatus(this.status, {this.progress, this.message});

  bool get isReady => status == 'ready';

  factory VoiceModelStatus.fromMap(Map<dynamic, dynamic> map) =>
      VoiceModelStatus(map['status']?.toString() ?? 'not_downloaded',
          progress: (map['progress'] as num?)?.toInt(),
          message: map['message']?.toString());
}

class VoicePlatformEvent {
  final String type; // 'status' | 'rms' | 'partial' | 'final' | 'error' | 'tts_start' | 'tts_done' | 'tts_error'
  final String? status;
  final String? text;
  final List<String> alternatives;
  final double confidence;
  final List<double?> alternativeConfidences;
  final List<double?> alternativeScores;
  final bool joinedFragment;
  final VoiceModelStatus? modelStatus;
  final int? errorCode;
  final String? errorMessage;
  final double rms;

  const VoicePlatformEvent({
    required this.type,
    this.status,
    this.text,
    this.alternatives = const [],
    this.confidence = 0.0,
    this.alternativeConfidences = const [],
    this.alternativeScores = const [],
    this.joinedFragment = false,
    this.modelStatus,
    this.errorCode,
    this.errorMessage,
    this.rms = 0.0,
  });

  factory VoicePlatformEvent.fromMap(Map<dynamic, dynamic> map) {
    final altsRaw = map['alternatives'];
    List<double?> numericList(Object? values) => values is List
        ? values.map((v) => v is num && v.isFinite ? v.toDouble() : null).toList()
        : const [];
    final rawModelStatus = map['modelStatus'];
    return VoicePlatformEvent(
      type: map['type']?.toString() ?? 'unknown',
      status: map['status']?.toString(),
      text: map['text']?.toString(),
      alternatives: altsRaw is List ? altsRaw.map((e) => e.toString()).toList() : const [],
      confidence: (map['confidence'] as num?)?.toDouble() ?? 0.0,
      alternativeConfidences: numericList(map['alternativeConfidences']),
      alternativeScores: numericList(map['alternativeScores']),
      joinedFragment: map['joinedFragment'] == true,
      modelStatus: rawModelStatus is Map ? VoiceModelStatus.fromMap(rawModelStatus) : null,
      errorCode: (map['code'] as num?)?.toInt(),
      errorMessage: map['message']?.toString(),
      rms: (map['rms'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class VoiceDeviceOption {
  final String name;
  final String locale;
  const VoiceDeviceOption({required this.name, required this.locale});
}

/// Abstract bridge over Android native SpeechRecognizer + TextToSpeech.
/// Enables clean unit testing of echo prevention, timeouts, stale callbacks,
/// permission denial, and confirmation gates without touching host audio hardware.
abstract class VoicePlatformBridge {
  Stream<VoicePlatformEvent> get events;
  Future<bool> hasPermission();
  Future<bool> requestPermission();
  Future<bool> isSpeechAvailable();
  Future<bool> isOnDeviceAvailable();
  Future<bool> isHeadsetConnected();
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    List<String> biasingStrings = const [],
    String engine = 'android',
    List<String> grammar = const [],
  });
  Future<void> updateGrammar(List<String> grammar);
  Future<void> stopListening();
  Future<void> cancelListening();
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required double volume,
  });
  Future<void> stopSpeaking();
  Future<List<VoiceDeviceOption>> listVoices();
  Future<void> release();
}

class AndroidMethodChannelVoiceBridge implements VoicePlatformBridge {
  static const _method = MethodChannel('com.haryx.chessascendra/voice');
  static const _event = EventChannel('com.haryx.chessascendra/voice_events');

  static final _events = _event.receiveBroadcastStream();
  static int _sequence = 0;
  int? _requestId;

  @override
  Stream<VoicePlatformEvent> get events => _events
      .where((e) => e is Map && (e['requestId'] == null || e['requestId'] == _requestId))
      .map((e) => VoicePlatformEvent.fromMap(e as Map<dynamic, dynamic>));

  @override
  Future<bool> hasPermission() async {
    try {
      return (await _method.invokeMethod<bool>('hasPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      return (await _method.invokeMethod<bool>('requestPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isSpeechAvailable() async {
    try {
      return (await _method.invokeMethod<bool>('isSpeechAvailable')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isOnDeviceAvailable() async {
    try {
      return (await _method.invokeMethod<bool>('isOnDeviceAvailable')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isHeadsetConnected() async {
    try {
      return (await _method.invokeMethod<bool>('isHeadsetConnected')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    List<String> biasingStrings = const [],
    String engine = 'android',
    List<String> grammar = const [],
  }) async {
    try {
      _requestId = ++_sequence;
      return (await _method.invokeMethod<bool>('startListening', {
            'requestId': _requestId,
            'locale': locale.toLowerCase().startsWith('en-') ? locale : 'en-IN',
            'preferOffline': preferOffline,
            'engine': engine,
            if (biasingStrings.isNotEmpty) 'biasingStrings': biasingStrings,
            if (grammar.isNotEmpty) 'grammar': grammar,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<VoiceModelStatus> getVoskModelStatus() => _modelStatus('getVoskModelStatus');
  Future<VoiceModelStatus> prepareVoskModel() => _modelStatus('prepareVoskModel');

  Future<VoiceModelStatus> _modelStatus(String method) async {
    try {
      final raw = await _method.invokeMapMethod<dynamic, dynamic>(method);
      if (raw != null) return VoiceModelStatus.fromMap(raw);
    } catch (_) {}
    return const VoiceModelStatus('unavailable', message: 'Offline model is unavailable on this device.');
  }

  @override
  Future<void> updateGrammar(List<String> grammar) async {
    try {
      await _method.invokeMethod<void>('updateGrammar', {
        'grammar': grammar,
      });
    } catch (_) {}
  }

  @override
  Future<void> stopListening() async {
    try {
      await _method.invokeMethod<void>('stopListening');
    } catch (_) {}
  }

  @override
  Future<void> cancelListening() async {
    _requestId = null;
    try {
      await _method.invokeMethod<void>('cancelListening');
    } catch (_) {}
  }

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required double volume,
  }) async {
    try {
      return (await _method.invokeMethod<bool>('speak', {
            'text': text,
            'locale': locale,
            'voiceName': voiceName,
            'rate': rate,
            'pitch': pitch,
            'volume': volume,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _method.invokeMethod<void>('stopSpeaking');
    } catch (_) {}
  }

  @override
  Future<List<VoiceDeviceOption>> listVoices() async {
    try {
      final raw = await _method.invokeMethod<List<dynamic>>('listVoices');
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => VoiceDeviceOption(
                name: m['name']?.toString() ?? '',
                locale: m['locale']?.toString() ?? 'en-IN',
              ))
          .where((v) => v.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> release() async {
    _requestId = null;
    try {
      await _method.invokeMethod<void>('release');
    } catch (_) {}
  }
}

/// Thin service wrapper around [VoicePlatformBridge].
class SpeechRecognitionService {
  final VoicePlatformBridge bridge;
  SpeechRecognitionService({VoicePlatformBridge? bridge})
      : bridge = bridge ?? AndroidMethodChannelVoiceBridge();

  Stream<VoicePlatformEvent> get events => bridge.events;
  Future<VoiceModelStatus> getVoskModelStatus() => bridge is AndroidMethodChannelVoiceBridge
      ? (bridge as AndroidMethodChannelVoiceBridge).getVoskModelStatus()
      : Future.value(const VoiceModelStatus('unavailable'));
  Future<VoiceModelStatus> prepareVoskModel() => bridge is AndroidMethodChannelVoiceBridge
      ? (bridge as AndroidMethodChannelVoiceBridge).prepareVoskModel()
      : Future.value(const VoiceModelStatus('unavailable'));
  Future<bool> isOnDeviceAvailable() => bridge.isOnDeviceAvailable();
  Future<bool> isSpeechAvailable() => bridge.isSpeechAvailable();
  Future<bool> isHeadsetConnected() => bridge.isHeadsetConnected();
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    List<String> biasingStrings = const [],
    String engine = 'android',
    List<String> grammar = const [],
  }) =>
      bridge.startListening(
        locale: locale,
        preferOffline: preferOffline,
        biasingStrings: biasingStrings,
        engine: engine,
        grammar: grammar,
      );
  Future<void> updateGrammar(List<String> grammar) => bridge.updateGrammar(grammar);
  Future<void> stopListening() => bridge.stopListening();
  Future<void> cancelListening() => bridge.cancelListening();
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required double volume,
  }) =>
      bridge.speak(
        text: text,
        locale: locale,
        voiceName: voiceName,
        rate: rate,
        pitch: pitch,
        volume: volume,
      );
  Future<void> stopSpeaking() => bridge.stopSpeaking();
  Future<List<VoiceDeviceOption>> listVoices() => bridge.listVoices();
  Future<void> release() => bridge.release();
}
