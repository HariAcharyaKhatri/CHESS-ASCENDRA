import 'package:material_ui/material_ui.dart';

/// The default for a new direct challenge. Existing challenge payloads retain
/// their original mode and accepting them never consults this default.
const defaultFriendChallengeMode = 'ranked';

class FriendChallengeModeSelector extends StatelessWidget {
  final String mode;
  final ValueChanged<String> onChanged;

  const FriendChallengeModeSelector({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: const Text('Rated'),
            selected: mode == 'ranked',
            onSelected: (_) => onChanged('ranked'),
          ),
          ChoiceChip(
            label: const Text('Casual'),
            selected: mode == 'casual',
            onSelected: (_) => onChanged('casual'),
          ),
        ],
      ),
      Text(
        mode == 'ranked'
            ? 'Elo may change. Your opponent must accept a human rated challenge.'
            : 'No rating change or ranked rewards.',
      ),
    ],
  );
}

/// An explicit choice for entry points that already have a time-control picker.
Future<String?> chooseFriendChallengeMode(
  BuildContext context, {
  String title = 'Send challenge',
  String initialMode = defaultFriendChallengeMode,
}) {
  var mode = initialMode == 'casual' ? 'casual' : 'ranked';
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        content: FriendChallengeModeSelector(
          mode: mode,
          onChanged: (value) => setState(() => mode = value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, mode),
            child: Text(mode == 'ranked' ? 'Send rated' : 'Send casual'),
          ),
        ],
      ),
    ),
  );
}
