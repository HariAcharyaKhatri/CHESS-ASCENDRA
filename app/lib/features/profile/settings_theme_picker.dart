import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';

/// Shared 6-theme selector with live preview, Apply, Cancel, and Reset to Default.
/// Matches Web `SettingsPage.tsx` (`obsidian_emerald`, `classic_olive`, `midnight_blue`,
/// `royal_gold`, `graphite`, `ivory_light`).
class ThemePickerScreen extends ConsumerStatefulWidget {
  const ThemePickerScreen({super.key});

  @override
  ConsumerState<ThemePickerScreen> createState() => _ThemePickerScreenState();
}

class _ThemePickerScreenState extends ConsumerState<ThemePickerScreen> {
  late AscendraThemeId _draft;
  late AscendraThemeId _original;

  @override
  void initState() {
    super.initState();
    _original = ref.read(appStateProvider).appThemeId;
    _draft = _original;
  }

  @override
  Widget build(BuildContext context) {
    final preview = AscendraThemePalette.byId(_draft);
    final changed = _draft != _original;

    return Scaffold(
      backgroundColor: preview.bg,
      appBar: AppBar(
        backgroundColor: preview.nav,
        foregroundColor: preview.textPrimary,
        title: const Text('Interface Theme'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  // Live Mini Preview Card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: preview.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: preview.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'LIVE PREVIEW · ${_draft.displayName}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: preview.accent,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: preview.gold.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _draft.isLight ? 'Light' : 'Dark',
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: preview.gold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: preview.elevated,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: preview.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Quick Online Match · 5+0',
                                  style: TextStyle(fontWeight: FontWeight.w700, color: preview.textPrimary),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: preview.primary,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  'Play',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: preview.onPrimary),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final p in AscendraThemePalette.all) ...[
                    InkWell(
                      borderRadius: BorderRadius.circular(11),
                      onTap: () => setState(() => _draft = p.id),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: preview.surface,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: _draft == p.id ? preview.accent : preview.border,
                            width: _draft == p.id ? 2 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Row(
                              children: [
                                for (final c in [p.nav, p.bg, p.surface, p.primary, p.gold])
                                  Container(
                                    width: 16,
                                    height: 28,
                                    color: c,
                                  ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p.id.displayName,
                                    style: TextStyle(fontWeight: FontWeight.w800, color: preview.textPrimary),
                                  ),
                                  Text(
                                    p.id.description,
                                    style: TextStyle(fontSize: 11.5, color: preview.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            if (_draft == p.id)
                              Icon(Icons.check_circle, color: preview.accent, size: 20),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              decoration: BoxDecoration(
                color: preview.nav,
                border: Border(top: BorderSide(color: preview.border)),
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () {
                      setState(() => _draft = _original);
                      Navigator.pop(context);
                    },
                    child: Text('Cancel', style: TextStyle(color: preview.textSecondary)),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _draft = AscendraThemeId.obsidianEmerald),
                    child: Text('Reset', style: TextStyle(color: preview.gold)),
                  ),
                  const Spacer(),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: preview.primary,
                      foregroundColor: preview.onPrimary,
                    ),
                    onPressed: () async {
                      await ref.read(appStateProvider.notifier).setAppThemeId(_draft);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Theme set to ${_draft.displayName}')),
                        );
                        Navigator.pop(context);
                      }
                    },
                    child: Text(changed ? 'Apply Theme' : 'Done'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
