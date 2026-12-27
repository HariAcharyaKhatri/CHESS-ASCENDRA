import 'package:chess_ascendra/shared/widgets/overall_rating_card.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('server account date is canonical, not installation date', () {
    final joined = parseServerJoinDate('2026-12-24T05:22:11.000Z');
    expect(joined, DateTime.utc(2026, 12, 24, 5, 22, 11));
    expect(parseServerJoinDate(null), isNull);
    expect(parseServerJoinDate('invalid'), isNull);
    expect(parseServerJoinDate(joined!.toIso8601String()), joined);
  });

  test('category and side stats preserve independent game counts', () {
    final entries = readStatsByCategory({
      'bullet': {'games': 8, 'wins': 5, 'draws': 1, 'losses': 2},
      'rapid': {'games': 0, 'wins': 0, 'draws': 0, 'losses': 0},
    });
    expect(entries['bullet']!['games'], 8);
    expect(entries['rapid']!['games'], 0);
    expect(entries['blitz'], isNull);
    final bySide = readStatsBySide({'white': {'games': 5}, 'black': {'games': 3}});
    expect(bySide['white']!['games'], 5);
    expect(bySide['black']!['games'], 3);
  });

  testWidgets('mobile ratings show all four actual pools with individual navigation', (tester) async {
    String? selected;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CompetitiveRatingGrid(
      ratings: const {'bullet': 1100, 'blitz': 1250, 'rapid': 1500, 'classical': 1400},
      peaks: const {'bullet': 1120, 'blitz': 1280, 'rapid': 1530, 'classical': 1440},
      onCategory: (value) => selected = value,
    ))));
    for (final item in {'bullet':'1100','blitz':'1250','rapid':'1500','classical':'1400'}.entries) {
      expect(find.byKey(ValueKey('rating-${item.key}')), findsOneWidget);
      expect(find.text(item.value), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('rating-blitz')));
    expect(selected, 'blitz');
    expect(tester.takeException(), isNull);
  });

  testWidgets('online record tiles show aggregate only and unknown is not zero', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: OnlineRecordCard(
      stats: {'games': 8, 'wins': 5, 'draws': 1, 'losses': 2},
      byCategory: {'bullet': {'games': 8, 'wins': 5, 'draws': 1, 'losses': 2}},
    ))));
    expect(find.text('8'), findsOneWidget);
    expect(find.text('62.5%'), findsNWidgets(2));
    final row = find.byKey(const ValueKey('record-row-Bullet'));
    for (final count in ['5', '1', '2', '62.5%']) {
      expect(find.descendant(of: row, matching: find.text(count)), findsOneWidget);
    }
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: OnlineRecordCard(stats: {}))));
    expect(find.text('Statistics unavailable — refresh when connected.'), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });
}
