import 'package:chess_ascendra/shared/widgets/chess_waiting_skeleton.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('waiting placeholder has fixed size and honors reduced motion',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ChessWaitingSkeleton(reducedMotion: true),
          ),
        ),
      ),
    );
    final skeleton = find.byType(ChessWaitingSkeleton);
    expect(tester.getSize(skeleton).width, 132);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact placeholder does not animate indefinitely', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: ChessWaitingSkeleton(compact: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(ChessWaitingSkeleton)), const Size(24, 24));
    expect(tester.takeException(), isNull);
  });
}
