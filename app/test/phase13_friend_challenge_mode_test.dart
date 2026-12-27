import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:chess_ascendra/shared/widgets/friend_challenge_mode.dart';

void main() {
  testWidgets('new challenge dialog defaults to Rated and supports explicit Casual', (tester) async {
    String? chosen;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () async => chosen = await chooseFriendChallengeMode(context),
        child: const Text('Challenge'),
      ),
    ))));
    await tester.tap(find.text('Challenge'));
    await tester.pumpAndSettle();
    expect(defaultFriendChallengeMode,'ranked');
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip,'Rated')).selected,isTrue);
    expect(find.text('Send rated'),findsOneWidget);
    await tester.tap(find.text('Casual'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip,'Casual')).selected,isTrue);
    await tester.tap(find.text('Send casual'));
    await tester.pumpAndSettle();
    expect(chosen,'casual');
  });
}
