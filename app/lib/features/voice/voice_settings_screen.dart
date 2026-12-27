import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/voice/speech_recognition_service.dart';
import '../../domain/voice/voice_attempt_log.dart';
import '../../domain/voice/voice_permission_manager.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../state/app_state.dart';

class VoiceChessSettingsScreen extends ConsumerStatefulWidget {
  const VoiceChessSettingsScreen({super.key});

  @override
  ConsumerState<VoiceChessSettingsScreen> createState() => _VoiceChessSettingsScreenState();
}

class _VoiceChessSettingsScreenState extends ConsumerState<VoiceChessSettingsScreen> {
  final _bridge = AndroidMethodChannelVoiceBridge();
  VoicePermissionStatus? _permStatus;
  List<VoiceDeviceOption> _voices = const [];
  bool _testingTts = false;
  VoiceModelStatus? _modelStatus;
  StreamSubscription<VoicePlatformEvent>? _modelSubscription;
  Timer? _modelPoll;
  bool _preparingModel = false;

  @override
  void initState() {
    super.initState();
    unawaited(VoiceAttemptLog.instance.load());
    _refreshDeviceInfo();
    _modelSubscription = _bridge.events.listen((event) {
      if (mounted && event.type == 'model_status' && event.modelStatus != null) {
        setState(() => _modelStatus = event.modelStatus);
      }
    });
    _refreshModelStatus();
    _modelPoll = Timer.periodic(const Duration(seconds: 2), (_) => _refreshModelStatus());
  }

  @override
  void dispose() {
    _modelPoll?.cancel();
    final subscription = _modelSubscription;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }

  Future<void> _refreshModelStatus() async {
    try {
      final status = await _bridge.getVoskModelStatus();
      if (mounted) setState(() => _modelStatus = status);
    } catch (_) {
      // Android recognition remains available when model preparation is unsupported.
    }
  }

  Future<void> _prepareModel() async {
    if (_preparingModel) return;
    setState(() => _preparingModel = true);
    try {
      final status = await _bridge.prepareVoskModel();
      if (mounted) setState(() => _modelStatus = status);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not prepare model: $e')));
    } finally {
      if (mounted) setState(() => _preparingModel = false);
    }
  }

  Future<void> _refreshDeviceInfo() async {
    final perm = await VoicePermissionManager(_bridge).checkStatus();
    final voices = await _bridge.listVoices();
    if (!mounted) return;
    setState(() {
      _permStatus = perm;
      _voices = voices.where((v) => v.locale.toLowerCase().startsWith('en')).toList(growable: false);
    });
  }

  Future<void> _testSpeech(VoicePreferences prefs) async {
    setState(() => _testingTts = true);
    const phrase = 'Voice chess ready. White Bishop from C One to F Four.';
    await _bridge.speak(
      text: phrase,
      locale: prefs.language,
      voiceName: prefs.voiceName,
      rate: prefs.speakingSpeed,
      pitch: prefs.pitch,
      volume: prefs.volume,
    );
    if (mounted) setState(() => _testingTts = false);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appStateProvider).voicePreferences;
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Voice & Blindfold Chess')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // Device capability status card
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Device Speech Status', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  _permStatus == null
                      ? 'Checking microphone & Android SpeechRecognizer...'
                      : 'Microphone: ${_permStatus!.microphoneGranted ? "Granted" : "Not granted"} • '
                          'Speech Service: ${_permStatus!.speechServiceAvailable ? "Available" : "Missing"} • '
                          'On-Device: ${_permStatus!.onDeviceAvailable ? "Supported" : "Fallback to network"} • '
                          'Headset: ${_permStatus!.headsetConnected ? "Connected" : "Speaker"}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade300),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Privacy: Chess Ascendra never records or stores raw audio. When offline language packs are unavailable, Android SpeechRecognizer may use network recognition.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.mic_outlined, size: 16),
                      label: const Text('Grant Mic'),
                      onPressed: () async {
                        await VoicePermissionManager(_bridge).ensureMicrophonePermission();
                        await _refreshDeviceInfo();
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.volume_up_outlined, size: 16),
                      label: Text(_testingTts ? 'Speaking...' : 'Test Voice'),
                      onPressed: _testingTts ? null : () => _testSpeech(prefs),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text('Voice Mode', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in {
                VoiceMode.off: 'Off',
                VoiceMode.tapToSpeak: 'Tap to Speak',
                VoiceMode.handsFree: 'Hands-Free',
                VoiceMode.blindfold: 'Blindfold',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: prefs.mode == entry.key,
                  onSelected: (_) => notifier.updateVoicePreferences(prefs.copyWith(mode: entry.key)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Recognition Engine', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text(
            'Vosk recognizes English chess commands offline; Android SpeechRecognizer is an English fallback. Preparing the model does not turn on the microphone.',
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Vosk (Chess-Only)'),
                selected: prefs.recognitionEngine == VoiceRecognitionEngine.vosk,
                onSelected: (_) => notifier.updateVoicePreferences(
                  prefs.copyWith(recognitionEngine: VoiceRecognitionEngine.vosk),
                ),
              ),
              ChoiceChip(
                label: const Text('Android SpeechRecognizer'),
                selected: prefs.recognitionEngine == VoiceRecognitionEngine.android,
                onSelected: (_) => notifier.updateVoicePreferences(
                  prefs.copyWith(recognitionEngine: VoiceRecognitionEngine.android),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Offline model: ${_modelStatus?.status ?? "Checking…"}', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (_modelStatus?.message != null) Text(_modelStatus!.message!, style: const TextStyle(fontSize: 12)),
                if (_modelStatus?.progress != null && _modelStatus?.isReady != true) ...[
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: (_modelStatus!.progress! / 100).clamp(0.0, 1.0).toDouble()),
                  Text('${_modelStatus!.progress}%'),
                ],
                if (_modelStatus?.isReady != true)
                  OutlinedButton(
                    onPressed: _preparingModel || const ['downloading', 'extracting', 'loading'].contains(_modelStatus?.status) ? null : _prepareModel,
                    child: Text(_modelStatus?.status == 'failed' ? 'Retry offline model' : 'Prepare offline model'),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          const Text('Speak English: “knight golf four”, “echo four”, “bishop takes charlie six”, “from bravo one to charlie three”.', style: TextStyle(fontSize: 12)),
          const SizedBox(height: 14),
          const Text('Recognition Language', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {
                'en-IN': 'English (India)',
                'en-US': 'English (US)',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: prefs.language == entry.key,
                  onSelected: (_) => notifier.updateVoicePreferences(prefs.copyWith(language: entry.key)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Announcement Style', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in {
                VoiceAnnouncementStyle.shortNotation: 'Short ("B F Four")',
                VoiceAnnouncementStyle.standard: 'Standard ("Bishop F Four")',
                VoiceAnnouncementStyle.detailed: 'Detailed',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: prefs.announcementStyle == entry.key,
                  onSelected: (_) => notifier.updateVoicePreferences(prefs.copyWith(announcementStyle: entry.key)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Move Confirmation Policy', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final entry in {
                VoiceConfirmPolicy.instant: 'Instant',
                VoiceConfirmPolicy.uncertainOnly: 'Uncertain Only',
                VoiceConfirmPolicy.always: 'Always Confirm',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: prefs.confirmPolicy == entry.key,
                  onSelected: (_) => notifier.updateVoicePreferences(prefs.copyWith(confirmPolicy: entry.key)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Blindfold Display', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Hide Pieces Only'),
                selected: prefs.blindfoldHideMode == BlindfoldHideMode.hidePieces,
                onSelected: (_) =>
                    notifier.updateVoicePreferences(prefs.copyWith(blindfoldHideMode: BlindfoldHideMode.hidePieces)),
              ),
              ChoiceChip(
                label: const Text('Hide Entire Board'),
                selected: prefs.blindfoldHideMode == BlindfoldHideMode.hideBoard,
                onSelected: (_) =>
                    notifier.updateVoicePreferences(prefs.copyWith(blindfoldHideMode: BlindfoldHideMode.hideBoard)),
              ),
            ],
          ),
          if (_voices.isNotEmpty) ...[
            const SizedBox(height: 14),
            FormFieldCaption(label: 'Device TTS Voice', child: DropdownButtonFormField<String?>(
              isExpanded: true,
              itemHeight: null,
              initialValue: _voices.any((v) => v.name == prefs.voiceName) ? prefs.voiceName : null,
              decoration: const InputDecoration(),
              items: [
                const DropdownMenuItem(value: null, child: Text('System Default')),
                ..._voices.map((v) => DropdownMenuItem(value: v.name, child: Text('${v.locale} • ${v.name}', overflow: TextOverflow.ellipsis))),
              ],
              onChanged: (v) => notifier.updateVoicePreferences(
                v == null ? prefs.copyWith(clearVoiceName: true) : prefs.copyWith(voiceName: v),
              ),
            )),
          ],
          const SizedBox(height: 14),
          Text('Speaking Speed: ${prefs.speakingSpeed.toStringAsFixed(2)}x'),
          Slider(
            min: 0.5,
            max: 1.8,
            value: prefs.speakingSpeed,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(speakingSpeed: v)),
          ),
          Text('Pitch: ${prefs.pitch.toStringAsFixed(2)}x'),
          Slider(
            min: 0.6,
            max: 1.5,
            value: prefs.pitch,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(pitch: v)),
          ),
          Text('Voice Volume: ${(prefs.volume * 100).round()}%'),
          Slider(
            min: 0.0,
            max: 1.0,
            value: prefs.volume,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(volume: v)),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Auto-Listen on My Turn (Hands-Free)'),
            value: prefs.autoListenOnMyTurn,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(autoListenOnMyTurn: v)),
          ),
          SwitchListTile(
            title: const Text('Prefer On-Device Recognition'),
            value: prefs.preferOnDeviceRecognition,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(preferOnDeviceRecognition: v)),
          ),
          SwitchListTile(
            title: const Text('Announce Opponent Moves'),
            value: prefs.announceOpponentMoves,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(announceOpponentMoves: v)),
          ),
          SwitchListTile(
            title: const Text('Announce My Moves'),
            value: prefs.announceMyMoves,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(announceMyMoves: v)),
          ),
          SwitchListTile(
            title: const Text('Announce Captures'),
            value: prefs.announceCaptures,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(announceCaptures: v)),
          ),
          SwitchListTile(
            title: const Text('Announce Checks'),
            value: prefs.announceChecks,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(announceChecks: v)),
          ),
          SwitchListTile(
            title: const Text('Announce Low Time Warnings'),
            value: prefs.announceTime,
            onChanged: (v) => notifier.updateVoicePreferences(prefs.copyWith(announceTime: v)),
          ),
          const Divider(height: 28),
          _VoiceLogSection(log: VoiceAttemptLog.instance),
        ],
      ),
    );
  }
}

class _VoiceLogSection extends StatelessWidget {
  final VoiceAttemptLog log;
  const _VoiceLogSection({required this.log});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final entries = log.entries;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            borderRadius: BorderRadius.circular(AscendraRadii.lg),
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Voice Log (${entries.length}/${VoiceAttemptLog.maxEntries})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Clear Voice Log',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: entries.isEmpty ? null : log.clear,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: log.formatForClipboard()));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Voice log copied')),
                        );
                      }
                    },
                  ),
                ],
              ),
              const Text(
                'Last 30 attempts (all alternatives, chosen move, result). No audio stored.',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
              const SizedBox(height: 8),
              if (entries.isEmpty)
                const Text('No voice attempts yet.', style: TextStyle(fontSize: 12, color: Colors.grey))
              else
                ...entries.map(
                  (e) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      e.formatLine(),
                      style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
