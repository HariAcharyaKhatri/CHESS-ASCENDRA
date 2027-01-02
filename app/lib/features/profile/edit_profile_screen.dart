import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/country_catalog.dart';
import '../../domain/models/profile_changes.dart';
import '../../domain/models/username_validator.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/country_picker_sheet.dart';
import '../../state/app_state.dart';
import 'avatar_upload_sheet.dart';
import 'profile_and_settings_screens.dart';

/// Dedicated Edit Profile screen synced with the shared backend & website.
/// Location is strictly optional & manual (never GPS or IP).
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  late TextEditingController _usernameCtrl;
  late TextEditingController _displayNameCtrl;
  late TextEditingController _firstNameCtrl;
  late TextEditingController _lastNameCtrl;
  late TextEditingController _bioCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _openingCtrl;
  late String _countryCode;
  late Map<String, String> _initialFields;
  bool _saving = false;
  bool _checkingUsername = false;
  String? _usernameError;
  bool? _usernameAvailable;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    final app = ref.read(appStateProvider);
    _usernameCtrl = TextEditingController(text: app.username);
    _displayNameCtrl = TextEditingController(text: app.displayName.isEmpty ? app.username : app.displayName);
    _firstNameCtrl = TextEditingController(text: app.firstName);
    _lastNameCtrl = TextEditingController(text: app.lastName);
    _bioCtrl = TextEditingController(text: app.bio);
    _locationCtrl = TextEditingController(text: app.location);
    _openingCtrl = TextEditingController(text: app.favoriteOpening);
    _countryCode = app.countryCode;
    _initialFields = _fieldValues();
  }

  Map<String, String> _fieldValues() => {
    'username': _usernameCtrl.text.trim(),
    'displayName': _displayNameCtrl.text.trim(),
    'firstName': _firstNameCtrl.text.trim(),
    'lastName': _lastNameCtrl.text.trim(),
    'bio': _bioCtrl.text.trim(),
    'location': _locationCtrl.text.trim(),
    'countryCode': _countryCode,
    'favoriteOpening': _openingCtrl.text.trim(),
  };

  @override
  void dispose() {
    _debounce?.cancel();
    _usernameCtrl.dispose();
    _displayNameCtrl.dispose();
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _bioCtrl.dispose();
    _locationCtrl.dispose();
    _openingCtrl.dispose();
    super.dispose();
  }

  void _onUsernameChanged(String raw) {
    _debounce?.cancel();
    final original = ref.read(appStateProvider).username;
    final clean = raw.trim();
    if (clean.toLowerCase() == original.toLowerCase()) {
      setState(() {
        _usernameError = null;
        _usernameAvailable = true;
        _checkingUsername = false;
      });
      return;
    }
    final localCheck = UsernameValidator.validate(clean);
    if (!localCheck.valid) {
      setState(() {
        _usernameError = localCheck.error ?? 'Invalid username.';
        _usernameAvailable = false;
        _checkingUsername = false;
      });
      return;
    }
    setState(() {
      _checkingUsername = true;
      _usernameError = null;
      _usernameAvailable = null;
    });
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final res = await ref.read(appStateProvider.notifier).checkUsernameAvailability(clean);
      if (!mounted || _usernameCtrl.text.trim() != clean) return;
      setState(() {
        _checkingUsername = false;
        _usernameAvailable = res.valid && res.available;
        _usernameError = res.error ?? (!res.available ? 'Username already taken.' : null);
      });
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_usernameError != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_usernameError!)));
      return;
    }
    setState(() => _saving = true);
    final values = _fieldValues();
    final changes = changedProfileFields(values, _initialFields);
    final err = await ref.read(appStateProvider.notifier).updateProfileFull(
          username: changes['username'],
          displayName: changes['displayName'],
          firstName: changes['firstName'],
          lastName: changes['lastName'],
          bio: changes['bio'],
          location: changes['location'],
          countryCode: changes['countryCode'],
          favoriteOpening: changes['favoriteOpening'],
        );
    if (!mounted) return;
    setState(() => _saving = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved and synchronized.')),
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final api = ref.read(appStateProvider.notifier).apiClient;
    final relic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);
    final country = CountryInfo.byCode(_countryCode);
    final suggested = CountryInfo.suggestFromRegion(PlatformDispatcher.instance.locale.countryCode);
    final avUrl = app.isGuest ? null : api.avatarUrlForUser(api.authenticatedUserId, api.cachedAvatarVersion, thumb: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Profile'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            // Avatar + Relic row
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    PlayerAvatarWidget(
                      resolver: boot.resolver,
                      armyId: app.cosmetics.avatarArmyId,
                      pieceColor: app.cosmetics.avatarPieceColor,
                      pieceRole: app.cosmetics.avatarPieceRole,
                      frameColor: AscendraColors.gold,
                      size: 62,
                      avatarUrl: avUrl,
                      displayName: app.username,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(minimumSize: const Size(0, 42)),
                            icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                            label: const Text('Change Photo'),
                            onPressed: () async {
                              if (app.isGuest) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Sign in online to upload a custom profile photo.')),
                                );
                                return;
                              }
                              final revision = api.authRevision;
                              final changed = await showAvatarUploadSheet(context, apiClient: api, hasExistingPhoto: api.cachedAvatarVersion > 0);
                              if (changed == true && mounted && revision == api.authRevision) {
                                final notifier = ref.read(appStateProvider.notifier);
                                notifier.notifyAvatarChanged();
                                await notifier.refreshServerProfile();
                              }
                            },
                          ),
                          const SizedBox(height: 6),
                          InkWell(
                            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RelicShowcaseScreen())),
                            child: Row(
                              children: [
                                RelicBadgeWidget(tier: relic, size: 18),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Relic: ${relic.name}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, color: AscendraColors.gold, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormFieldCaption(label: 'Username', child: TextField(
                      controller: _usernameCtrl,
                      onChanged: _onUsernameChanged,
                      decoration: InputDecoration(
                        helperText: '3–24 chars, letters, numbers & underscore only',
                        errorText: _usernameError,
                        suffixIcon: _checkingUsername
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            : (_usernameAvailable == true
                                ? const Icon(Icons.check_circle, color: AscendraColors.success, size: 19)
                                : null),
                      ),
                    )),
                    const SizedBox(height: 12),
                    FormFieldCaption(label: 'Display Name', child: TextField(
                      controller: _displayNameCtrl,
                      maxLength: 32,
                      decoration: const InputDecoration(),
                    )),
                    const SizedBox(height: 8),
                    LayoutBuilder(builder: (context, constraints) {
                      final scale = MediaQuery.textScalerOf(context).scale(1);
                      final first = FormFieldCaption(label: 'First Name (optional)', child: TextField(
                        controller: _firstNameCtrl, maxLength: 40,
                        decoration: const InputDecoration(counterText: ''),
                      ));
                      final last = FormFieldCaption(label: 'Last Name (optional)', child: TextField(
                        controller: _lastNameCtrl, maxLength: 40,
                        decoration: const InputDecoration(counterText: ''),
                      ));
                      if (constraints.maxWidth / scale < 420) {
                        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          first, const SizedBox(height: 12), last,
                        ]);
                      }
                      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: first), const SizedBox(width: 12), Expanded(child: last),
                      ]);
                    }),
                    const SizedBox(height: 12),
                    FormFieldCaption(label: 'Short Bio', child: TextField(
                      controller: _bioCtrl,
                      maxLength: 240,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        alignLabelWithHint: true,
                      ),
                    )),
                    const SizedBox(height: 8),
                    FormFieldCaption(label: 'Favorite Opening (optional)', child: TextField(
                      controller: _openingCtrl,
                      maxLength: 80,
                      decoration: const InputDecoration(),
                    )),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 28, height: 20),
                      title: const Text('Country / Region'),
                      subtitle: Text(country.name),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final picked = await showCountryPickerSheet(context, selectedCode: _countryCode);
                        if (picked != null && mounted) {
                          setState(() => _countryCode = picked.code);
                        }
                      },
                    ),
                    if (country.code == 'UN' && suggested != null)
                      TextButton(
                        onPressed: () => setState(() => _countryCode = suggested.code),
                        child: Text('Use suggested region: ${suggested.name}'),
                      ),
                    const SizedBox(height: 8),
                    FormFieldCaption(label: 'Location (optional, manual only)', child: TextField(
                      controller: _locationCtrl,
                      maxLength: 80,
                      decoration: const InputDecoration(
                        helperText: 'Never inferred from GPS or IP address.',
                      ),
                    )),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving Changes…' : 'Save Changes'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
