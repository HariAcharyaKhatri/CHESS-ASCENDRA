import 'package:chess_ascendra/shared/widgets/matchmaking_waiting_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('narrow matchmaking shows accurate themed empty board and cancel',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var cancelled = false;
    Widget lobby({bool connected = true, bool unavailable = false}) => MaterialApp(
      home: MatchmakingWaitingScreen(
        lightSquare: const Color(0xFFF5D1A0),
        darkSquare: const Color(0xFF694331),
        accent: const Color(0xFFE7A341),
        boardBorder: const Color(0xFF754E37),
        reducedMotion: true,
        connected: connected,
        preparing: false,
        unavailable: unavailable,
        connectionStatus: 'Reconnecting…',
        playerName: 'test-player',
        playerAvatar: const SizedBox(width: 45, height: 45),
        relic: const Icon(Icons.diamond_outlined, size: 18),
        onCancel: () => cancelled = true,
        onRetry: () {},
      ),
    );
    await tester.pumpWidget(lobby());
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Finding an opponent'), findsOneWidget);
    expect(find.text('test-player'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('a'), findsOneWidget);
    expect(find.text('h'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    for (var row = 0; row < 8; row++) {
      for (var col = 0; col < 8; col++) {
        final square = tester.widget<ColoredBox>(find.byKey(ValueKey('waiting-square-$row-$col')));
        expect(square.color, (row + col).isEven ? const Color(0xFFF5D1A0) : const Color(0xFF694331));
      }
    }
    expect(find.byType(ShaderMask), findsNothing);
    await tester.tap(find.text('Cancel search'));
    expect(cancelled, isTrue);
    await tester.pumpWidget(lobby(connected: false));
    expect(find.text('Connecting to game server'), findsOneWidget);
    expect(find.text('Retry connection'), findsOneWidget);
    await tester.pumpWidget(lobby(unavailable: true));
    expect(find.text('Match unavailable'), findsOneWidget);
    expect(find.text('Retry search'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
