import 'package:chess_ascendra/domain/voice/speech_recognition_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native confidence is preserved without fabricating unknown scores', () {
    final event = VoicePlatformEvent.fromMap({
      'type': 'final',
      'alternatives': ['knight h4', 'knight f3', 'h4'],
      'confidence': null,
      'alternativeConfidences': [null, 0.43, null],
      'alternativeScores': [32.4, 29.3, null],
      'joinedFragment': true,
    });
    expect(event.confidence, 0);
    expect(event.alternativeConfidences, [null, 0.43, null]);
    expect(event.alternativeScores, [32.4, 29.3, null]);
    expect(event.joinedFragment, isTrue);
  });
  test('model preparation is separate from mic and progress survives cancel', () async {
    const method = MethodChannel('com.haryx.chessascendra/voice');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(method, (call) async {
      calls.add(call);
      return switch (call.method) {
        'prepareVoskModel' || 'getVoskModelStatus' => {
            'status': 'downloading', 'progress': 55, 'message': 'Downloading'
          },
        _ => true,
      };
    });
    final service = SpeechRecognitionService();
    final status = await service.prepareVoskModel();
    expect(status.status, 'downloading');
    expect(status.progress, 55);
    await service.cancelListening();
    expect((await service.getVoskModelStatus()).progress, 55);
    expect(calls.map((c) => c.method), [
      'prepareVoskModel', 'cancelListening', 'getVoskModelStatus'
    ]);
    await service.startListening(locale: 'hi-IN', preferOffline: true);
    expect(calls.last.arguments['locale'], 'en-IN');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(method, null);
  });
  test('model status events decode progress', () {
    final event = VoicePlatformEvent.fromMap({
      'type': 'model_status',
      'modelStatus': {'status': 'ready', 'progress': 100},
    });
    expect(event.modelStatus?.isReady, isTrue);
    expect(event.modelStatus?.progress, 100);
  });
}
