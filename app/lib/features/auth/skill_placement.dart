import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../state/app_state.dart';
import 'placement_move.dart';

/// Registration only. Scores are checked by the server, never by the client.
class SkillPlacement extends ConsumerStatefulWidget {
  final Map<String, dynamic>? value;
  final ValueChanged<Map<String, dynamic>> onChanged;
  const SkillPlacement({super.key, required this.value, required this.onChanged});
  @override
  ConsumerState<SkillPlacement> createState() => _SkillPlacementState();
}

class _SkillPlacementState extends ConsumerState<SkillPlacement> {
  static const levels = {'beginner': 400, 'novice': 800, 'intermediate': 1200, 'advanced': 1600, 'master': 2000};
  List<Map<String, dynamic>>? puzzles;
  bool loading = false, failed = false;
  String? from;
  String? moveError;
  Future<void> load() async {
    if (loading) return;
    setState(() { loading = true; failed = false; });
    try {
      final data = await ref.read(appStateProvider.notifier).apiClient.getJson('/auth/placement-puzzles');
      final items = (data['puzzles'] as List).whereType<Map>().map((p) => Map<String, dynamic>.from(p)).toList();
      if (items.length != 3 || items.any((p) => p['fen'] is! String)) throw const FormatException();
      if (mounted) setState(() { puzzles = items; loading = false; });
    } catch (_) {
      if (mounted) setState(() { loading = false; failed = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final level = widget.value?['level'];
    final advanced = level == 'advanced' || level == 'master';
    final answers = List<String>.from(widget.value?['answers'] ?? const <String>[]);
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Choose your chess level', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      const Text('Starting ratings are provisional. Advanced and Master require 2 of 3 puzzles.'),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: levels.entries.map((entry) => ChoiceChip(
        label: Text('${entry.key[0].toUpperCase()}${entry.key.substring(1)} · ${entry.value}'),
        selected: level == entry.key,
        onSelected: (_) {
          setState(() { from = null; moveError = null; });
          widget.onChanged({'level': entry.key});
          if ((entry.key == 'advanced' || entry.key == 'master') && puzzles == null) load();
        },
      )).toList()),
      if (advanced) ...[
        const SizedBox(height: 12),
        if (loading) const LinearProgressIndicator()
        else if (failed) TextButton(onPressed: load, child: const Text('Could not load puzzles. Retry'))
        else if (puzzles == null) TextButton(onPressed: load, child: const Text('Load puzzles'))
        else if (answers.length >= 3) ...[
          const Text('All answers recorded.'),
          TextButton(onPressed: () => widget.onChanged({'level': level, 'answers': <String>[]}), child: const Text('Reset puzzles')),
        ] else ...[
          Text('Position ${answers.length + 1} of 3 · White to move. Find checkmate in one.'),
          if (moveError != null) ...[
            const SizedBox(height: 4),
            Text(moveError!, style: TextStyle(fontSize: 12.5, color: scheme.error, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 8),
          LayoutBuilder(builder: (context, constraints) {
            final fen = puzzles![answers.length]['fen'] as String;
            Position? parsedPos;
            try {
              parsedPos = Chess.fromSetup(Setup.parseFen(fen));
            } catch (_) {
              return const Text('Invalid puzzle.');
            }
            final squares = <String>[];
            for (final c in fen.split(' ').first.split('')) {
              if (c == '/') continue;
              final n = int.tryParse(c);
              if (n != null) { squares.addAll(List.filled(n, '')); } else { squares.add(c); }
            }
            if (squares.length != 64) return const Text('Invalid puzzle.');
            const glyphs = {'K':'♔','Q':'♕','R':'♖','B':'♗','N':'♘','P':'♙','k':'♚','q':'♛','r':'♜','b':'♝','n':'♞','p':'♟'};
            final size = constraints.maxWidth / 8;
            return Column(mainAxisSize: MainAxisSize.min, children: List.generate(8, (r) => Row(
              children: List.generate(8, (c) {
                final square = '${String.fromCharCode(97+c)}${8-r}';
                final piece = squares[r*8+c];
                return Semantics(label: '$square ${glyphs[piece] ?? 'empty'}', button: true,
                  child: GestureDetector(onTap: () {
                    if (from == square) { setState(() { from = null; moveError = null; }); return; }
                    if (from == null || piece.isNotEmpty && piece == piece.toUpperCase()) {
                      if (piece.isNotEmpty && piece == piece.toUpperCase()) setState(() { from = square; moveError = null; });
                      return;
                    }
                    final fromSq = Square.parse(from!);
                    final toSq = Square.parse(square);
                    if (fromSq == null || toSq == null || parsedPos == null) {
                      setState(() { from = null; moveError = 'Illegal move — try again.'; });
                      return;
                    }
                    final isPromo = parsedPos.board.pieceAt(fromSq)?.role == Role.pawn && toSq.rank == Rank.eighth;
                    final move = isPromo ? '$from${square}q' : '$from$square';
                    if (!isLegalPlacementMove(fen, move)) {
                      setState(() { from = null; moveError = 'Illegal move — try again.'; });
                      return;
                    }
                    widget.onChanged({'level': level, 'answers': [...answers, move]});
                    setState(() { from = null; moveError = null; });
                  }, child: Container(width: size, height: size, alignment: Alignment.center,
                    color: from == square ? scheme.primaryContainer : (r+c).isEven ? const Color(0xffd9e6c2) : const Color(0xff769656),
                    child: Text(glyphs[piece] ?? '', style: TextStyle(fontSize: size*0.68, color: const Color(0xff172219))),
                  )));
              }),
            )));
          }),
        ],
      ],
    ]);
  }
}
