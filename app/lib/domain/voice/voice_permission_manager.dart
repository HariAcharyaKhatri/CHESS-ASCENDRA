import 'speech_recognition_service.dart';

class VoicePermissionStatus {
  final bool microphoneGranted;
  final bool speechServiceAvailable;
  final bool onDeviceAvailable;
  final bool headsetConnected;

  const VoicePermissionStatus({
    required this.microphoneGranted,
    required this.speechServiceAvailable,
    required this.onDeviceAvailable,
    required this.headsetConnected,
  });

  bool get canUseVoice => microphoneGranted && speechServiceAvailable;
}

class VoicePermissionManager {
  final VoicePlatformBridge bridge;
  const VoicePermissionManager(this.bridge);

  Future<VoicePermissionStatus> checkStatus() async {
    final mic = await bridge.hasPermission();
    final speech = await bridge.isSpeechAvailable();
    final onDevice = await bridge.isOnDeviceAvailable();
    final headset = await bridge.isHeadsetConnected();
    return VoicePermissionStatus(
      microphoneGranted: mic,
      speechServiceAvailable: speech,
      onDeviceAvailable: onDevice,
      headsetConnected: headset,
    );
  }

  Future<bool> ensureMicrophonePermission() async {
    if (await bridge.hasPermission()) return true;
    return bridge.requestPermission();
  }
}
