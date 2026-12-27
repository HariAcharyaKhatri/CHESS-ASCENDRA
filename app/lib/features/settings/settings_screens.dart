import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/updates/app_update_service.dart';
import '../../state/app_state.dart';
import '../legal/legal_documents_screen.dart';
import '../more/more_screen.dart';
import '../profile/edit_profile_screen.dart';
import '../profile/profile_and_settings_screens.dart';
import '../profile/settings_theme_picker.dart';
import '../updates/update_dialog.dart';
import '../voice/voice_settings_screen.dart';

/// Main Settings hub — clean icon-and-text rows organized by single authoritative destination.
/// Every displayed setting is connected to real state/backend behavior (zero dead switches).
class SettingsHomeScreen extends ConsumerWidget {
  const SettingsHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          Card(
            child: Column(
              children: [
                _item(context, Icons.manage_accounts_outlined, 'Account', app.isGuest ? 'Guest mode' : app.username, () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountSettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.edit_outlined, 'Edit Profile', 'Avatar, bio, country & username', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const EditProfileScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.sports_esports_outlined, 'Play', 'Board interaction, premoves & clocks', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const PlaySettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.groups_outlined, 'Social', 'Requests, challenges, visibility & presence', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const SocialSettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.analytics_outlined, 'Analysis', 'Eval bar, arrows & automatic review', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const AnalysisSettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.notifications_outlined, 'Notifications', 'Supported in-app event alerts', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationSettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.palette_outlined, 'Theme', app.appThemeId.displayName, () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemePickerScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.mic_outlined, 'Voice Chess', 'Tap-to-speak & blindfold settings', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const VoiceChessSettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.volume_up_outlined, 'Sound & Haptics', 'Volumes, motion & accessibility', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const SoundHapticsSettingsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.policy_outlined, 'Legal & Privacy', 'Policies, licenses & deletion', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const LegalDocumentsScreen()));
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.system_update_rounded, 'Updates', 'Check verified GitHub Releases', () async {
                  final updater = AppUpdateService();
                  final res = await updater.checkForUpdates();
                  if (!context.mounted) return;
                  if (res == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Could not reach update server right now.')),
                    );
                  } else if (!res.hasUpdate) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Up to date (v${res.installed.versionName}).')),
                    );
                  } else {
                    await showUpdateDialog(context, update: res, service: updater);
                  }
                }),
                const Divider(height: 1, indent: 52),
                _item(context, Icons.info_outline_rounded, 'About', 'Chess Ascendra info & credits', () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const AboutAscendraScreen()));
                }),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              app.backendStatusLabel,
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _item(BuildContext context, IconData icon, String title, String subtitle, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(icon, color: scheme.primary, size: 22),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      trailing: Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
      onTap: onTap,
    );
  }
}

class PlaySettingsScreen extends ConsumerWidget {
  const PlaySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final prefs = app.appPreferences;
    final interactionMode = prefs['interactionMode']?.toString() ?? 'both';
    final allowChallenges = app.privacySettings['allowChallenges'] != false;

    return Scaffold(
      appBar: AppBar(title: const Text('Play Settings')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text('Board Interaction', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final mode in const [('both', 'Tap & Drag'), ('tap', 'Tap Only'), ('drag', 'Drag Only')])
                        ChoiceChip(
                          label: Text(mode.$2),
                          selected: interactionMode == mode.$1,
                          onSelected: (_) => notifier.updateAppPreferences({'interactionMode': mode.$1}),
                        ),
                    ],
                  ),
                ),
                SwitchListTile(
                  title: const Text('Enable Premoves'),
                  subtitle: const Text('Queue one move while waiting in live online games'),
                  value: prefs['enablePremoves'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'enablePremoves': v}),
                ),
                SwitchListTile(
                  title: const Text('Auto-Queen Promotion'),
                  subtitle: const Text('Automatically promote pawns to a queen'),
                  value: prefs['autoQueen'] == true,
                  onChanged: (v) => notifier.updateAppPreferences({'autoQueen': v}),
                ),
                SwitchListTile(
                  title: const Text('Show Board Coordinates'),
                  value: app.showCoordinates,
                  onChanged: notifier.setShowCoordinates,
                ),
                SwitchListTile(
                  title: const Text('Legal Move Highlights'),
                  value: app.showLegalHighlights,
                  onChanged: notifier.setShowLegalHighlights,
                ),
                SwitchListTile(
                  title: const Text('Auto-Rotate in Pass & Play'),
                  value: app.autoRotatePassAndPlay,
                  onChanged: notifier.setAutoRotatePassAndPlay,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: SwitchListTile(
              title: const Text('Allow Direct Friend Challenges'),
              subtitle: const Text('Server-enforced for incoming 1v1 challenges'),
              value: allowChallenges,
              onChanged: (v) => _savePrivacy(context, notifier, {'allowChallenges': v}),
            ),
          ),
        ],
      ),
    );
  }
}

class SocialSettingsScreen extends ConsumerWidget {
  const SocialSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final p = app.privacySettings;
    final friendsVis = p['friendsListVisibility']?.toString() ?? 'everyone';

    return Scaffold(
      appBar: AppBar(title: const Text('Social Settings')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Allow Friend Requests'),
                  subtitle: const Text('Enforced on the server when players search for you'),
                  value: p['allowFriendRequests'] != false,
                  onChanged: (v) => _savePrivacy(context, notifier, {'allowFriendRequests': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Allow Challenges from Friends'),
                  value: p['allowChallenges'] != false,
                  onChanged: (v) => _savePrivacy(context, notifier, {'allowChallenges': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Online Presence'),
                  subtitle: const Text('Let other players see when you are Online or In Game'),
                  value: p['showOnlineStatus'] != false,
                  onChanged: (v) => _savePrivacy(context, notifier, {'showOnlineStatus': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Country Flag'),
                  value: p['showCountry'] != false,
                  onChanged: (v) => _savePrivacy(context, notifier, {'showCountry': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Recent Games on Profile'),
                  value: p['showRecentGames'] != false,
                  onChanged: (v) => _savePrivacy(context, notifier, {'showRecentGames': v}),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Friends List Visibility', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final opt in const [('everyone', 'Everyone'), ('friends', 'Friends Only'), ('nobody', 'Only Me')])
                        ChoiceChip(
                          label: Text(opt.$2),
                          selected: friendsVis == opt.$1,
                          onSelected: (_) => _savePrivacy(context, notifier, {'friendsListVisibility': opt.$1}),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AnalysisSettingsScreen extends ConsumerWidget {
  const AnalysisSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final prefs = app.appPreferences;

    return Scaffold(
      appBar: AppBar(title: const Text('Analysis Settings')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Quick Analysis (Auto-Start)'),
                  subtitle: const Text('Automatically review completed games free of charge'),
                  value: prefs['reviewAutoStart'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'reviewAutoStart': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Evaluation Bar'),
                  value: prefs['reviewShowEvalBar'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'reviewShowEvalBar': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Suggestion Arrows'),
                  value: prefs['reviewShowBestArrow'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'reviewShowBestArrow': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Threat Arrows'),
                  value: prefs['reviewShowThreatArrows'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'reviewShowThreatArrows': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Engine Lines'),
                  value: prefs['reviewShowEngineLines'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'reviewShowEngineLines': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Show Move Feedback Badges'),
                  subtitle: const Text('Brilliant, Great, Best, Mistake, and Blunder markers'),
                  value: prefs['reviewShowMoveFeedback'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'reviewShowMoveFeedback': v}),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Local Engine Depth Cap: ${app.aiDepthCap}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Slider(
                    min: 1,
                    max: 3,
                    divisions: 2,
                    value: app.aiDepthCap.toDouble(),
                    onChanged: (v) => notifier.setAiDepthCap(v.round()),
                  ),
                  Text(
                    'Fair Play: Engine assistance is strictly blocked during active competitive games.',
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appStateProvider).appPreferences;
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Friend Requests'),
                  value: prefs['notifyFriendRequests'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyFriendRequests': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Friend Request Accepted'),
                  value: prefs['notifyFriendAccepted'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyFriendAccepted': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Incoming Challenges'),
                  value: prefs['notifyChallenges'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyChallenges': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Challenge Accepted'),
                  value: prefs['notifyChallengeAccepted'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyChallengeAccepted': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Game Completion'),
                  value: prefs['notifyGameOver'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyGameOver': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Review Completion'),
                  value: prefs['notifyReviewComplete'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyReviewComplete': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Kingdom Rewards'),
                  value: prefs['notifyKingdomRewards'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyKingdomRewards': v}),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Application Updates'),
                  value: prefs['notifyAppUpdates'] != false,
                  onChanged: (v) => notifier.updateAppPreferences({'notifyAppUpdates': v}),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SoundHapticsSettingsScreen extends ConsumerWidget {
  const SoundHapticsSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Sound & Haptics')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Gameplay Sounds'),
                  value: app.audioSettings.gameplaySoundsEnabled,
                  onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(gameplaySoundsEnabled: v)),
                ),
                SwitchListTile(
                  title: const Text('Notification Sounds'),
                  value: app.audioSettings.notificationSoundsEnabled,
                  onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(notificationSoundsEnabled: v)),
                ),
                SwitchListTile(
                  title: const Text('Haptic Feedback'),
                  value: app.audioSettings.hapticsEnabled,
                  onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(hapticsEnabled: v)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Master Volume: ${(app.audioSettings.masterVolume * 100).round()}%'),
                      Slider(
                        value: app.audioSettings.masterVolume,
                        onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(masterVolume: v)),
                      ),
                      Text('Music Volume: ${(app.audioSettings.musicVolume * 100).round()}%'),
                      Slider(
                        value: app.audioSettings.musicVolume,
                        onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(musicVolume: v)),
                      ),
                      Text('SFX Volume: ${(app.audioSettings.sfxVolume * 100).round()}%'),
                      Slider(
                        value: app.audioSettings.sfxVolume,
                        onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(sfxVolume: v)),
                      ),
                      Text('Animation Speed: ${app.animationSpeed.toStringAsFixed(1)}x'),
                      Slider(
                        min: 0.5,
                        max: 2.0,
                        divisions: 3,
                        value: app.animationSpeed,
                        onChanged: notifier.setAnimationSpeed,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('High-Contrast Mode'),
                  value: app.highContrast,
                  onChanged: notifier.setHighContrast,
                ),
                SwitchListTile(
                  title: const Text('Reduced Motion'),
                  value: app.reducedMotion,
                  onChanged: notifier.setReducedMotion,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AccountSettingsScreen extends ConsumerStatefulWidget {
  const AccountSettingsScreen({super.key});

  @override
  ConsumerState<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends ConsumerState<AccountSettingsScreen> {
  late TextEditingController _urlCtrl;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: ref.read(appStateProvider).backendUrl);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Username'),
                  trailing: Text(app.username, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                const Divider(height: 1),
                if (!app.isGuest && app.email.isNotEmpty) ...[
                  ListTile(
                    title: const Text('Registered Email'),
                    subtitle: const Text('Visible only to you'),
                    trailing: Text(app.email, style: const TextStyle(fontSize: 12.5)),
                  ),
                  const Divider(height: 1),
                ],
                ListTile(
                  leading: const Icon(Icons.login, color: AscendraColors.mint),
                  title: Text(app.isGuest ? 'Sign In / Create Account' : 'Security & Password Change'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AuthScreen())),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.backup_outlined, color: AscendraColors.gold),
                  title: const Text('Export Local Backup (JSON)'),
                  trailing: const Icon(Icons.copy, size: 18),
                  onTap: () {
                    final jsonStr = const JsonEncoder.withIndent('  ').convert(notifier.exportLocalBackupJson());
                    Clipboard.setData(ClipboardData(text: jsonStr));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Local backup snapshot copied to clipboard.')),
                    );
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.policy_outlined),
                  title: const Text('Terms of Service & Privacy Policy'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LegalDocumentsScreen())),
                ),
                if (!app.isGuest && app.sessionActive) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.logout, color: AscendraColors.warning),
                    title: const Text('Log Out'),
                    onTap: () async {
                      await notifier.logout();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Signed out cleanly.')),
                        );
                        Navigator.pop(context);
                      }
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.delete_forever_outlined, color: AscendraColors.danger),
                    title: const Text('Delete Account', style: TextStyle(color: AscendraColors.danger)),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LegalDocumentsScreen(initialDocType: 'privacy_policy')),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!kReleaseMode) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Dev Server Endpoint', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    FormFieldCaption(label: 'Backend URL', child: TextField(controller: _urlCtrl, decoration: const InputDecoration())),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () => notifier.setBackendUrl(_urlCtrl.text),
                      child: const Text('Save & Test Connection'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _savePrivacy(BuildContext context, AppStateNotifier notifier,
    Map<String, dynamic> patch) async {
  final error = await notifier.updatePrivacySettings(patch);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(error ?? 'Privacy settings saved.')),
  );
}
