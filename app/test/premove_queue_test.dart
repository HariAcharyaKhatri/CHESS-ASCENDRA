import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/services/premove_queue.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

QueuedPremove move(String uci) {
  final parsed = NormalMove.fromUci(uci);
  return QueuedPremove(parsed.from, parsed.to, parsed.promotion);
}

void main() {
  test('Default single, opt-in five, projected own pieces and bounded queue', () {
    final q=PremoveQueue();
    final b=Chess.initial.board;
    expect(q.enqueue(b,Side.white,move('e2e4')),isTrue);
    expect(q.enqueue(b,Side.white,move('e4e5')),isFalse);
    q.setLimit(5);
    expect(q.isEmpty,isTrue);
    for(final uci in ['e2e4','e4e5','g1f3','f3h4','h4g6']) {
      expect(q.enqueue(b,Side.white,move(uci)),isTrue,reason:uci);
    }
    expect(q.isFull,isTrue);
    expect(q.enqueue(b,Side.white,move('b1c3')),isFalse);
    final projected=q.projected(b,Side.white);
    expect(projected.pieceAt(Square.e5)?.role,Role.pawn);
    expect(projected.pieceAt(Square.g6)?.role,Role.knight);
    expect(b.pieceAt(Square.e2)?.role,Role.pawn);
    expect(b.pieceAt(Square.g1)?.role,Role.knight);
  });

  test('Exactly one premove per contiguous opponent turn; no leapfrog or stale move', () {
    final g=ChessGameController(initialFen:'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1');
    final q=PremoveQueue(limit:5);
    expect(q.enqueue(g.board,Side.white,move('e2e4')),isTrue);
    expect(q.enqueue(g.board,Side.white,move('e4e5')),isTrue);
    bool legal(QueuedPremove p)=>g.legalDestinationsFrom(p.from).contains(p.to);
    expect(g.playUci('d7d5'),isTrue);
    final first=q.takeForTurn(previousPly:0,currentPly:1,previousTurn:Side.black,
      currentTurn:Side.white,mySide:Side.white,active:true,legal:legal);
    expect(first?.uci,'e2e4');
    expect(q.moves.single.uci,'e4e5');
    expect(g.playUci(first!.uci),isTrue);
    expect(q.takeForTurn(previousPly:1,currentPly:2,previousTurn:Side.white,
      currentTurn:Side.black,mySide:Side.white,active:true,legal:legal),isNull);
    expect(q.moves.single.uci,'e4e5');
    expect(g.playUci('e7e6'),isTrue);
    final second=q.takeForTurn(previousPly:2,currentPly:3,previousTurn:Side.black,
      currentTurn:Side.white,mySide:Side.white,active:true,legal:legal);
    expect(second?.uci,'e4e5');
    expect(q.isEmpty,isTrue);
    q.enqueue(Chess.initial.board,Side.white,move('d2d4'));
    expect(q.takeForTurn(previousPly:3,currentPly:3,previousTurn:Side.black,
      currentTurn:Side.white,mySide:Side.white,active:true,legal:(_)=>true),isNull);
    expect(q.isEmpty,isTrue);
  });

  test('Illegal head cancels dependencies, terminal/disconnect clears and promotion projects', () {
    final q=PremoveQueue(limit:5);
    q.enqueue(Chess.initial.board,Side.white,move('e2e4'));
    q.enqueue(Chess.initial.board,Side.white,move('e4e5'));
    expect(q.takeForTurn(previousPly:0,currentPly:1,previousTurn:Side.black,
      currentTurn:Side.white,mySide:Side.white,active:true,legal:(_)=>false),isNull);
    expect(q.isEmpty,isTrue);
    final promo=Chess.fromSetup(Setup.parseFen('4k3/P7/8/8/8/8/8/4K3 b - - 0 1'));
    expect(q.enqueue(promo.board,Side.white,move('a7a8q')),isTrue);
    expect(q.enqueue(promo.board,Side.white,move('a8a6')),isTrue);
    expect(q.projected(promo.board,Side.white).pieceAt(Square.a6)?.role,Role.queen);
    expect(q.takeForTurn(previousPly:1,currentPly:2,previousTurn:Side.black,
      currentTurn:Side.white,mySide:Side.white,active:false,legal:(_)=>true),isNull);
    expect(q.isEmpty,isTrue);
  });

  testWidgets('Projected chain is selectable and marked distinctly; flip does not change squares',(tester) async {
    tester.view.physicalSize=const Size(390,844);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final q=PremoveQueue(limit:5);
    final b=Chess.initial.board;
    final resolver=PieceAssetResolver(availableAssets:const {});
    var flipped=false;
    late StateSetter repaint;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:Center(child:StatefulBuilder(
      builder:(context,setState) {
        repaint=setState;
        return SizedBox(width:360,height:360,child:ChessBoardWidget(
        board:b, sideToMove:Side.black,resolver:resolver,whiteArmyId:'standard',blackArmyId:'standard',
        showCoordinates:false,flipped:flipped,interactive:false,allowPremove:true,
        premoveBoard:q.projected(b,Side.white),
        premoveSquares:{for(final p in q.moves)...[p.from,p.to]},
        premoveOrder:{for(var i=0;i<q.moves.length;i++) q.moves[i].to:i+1},
        legalDestinationsFor:(_)=>{},isPromotionMove:(_,_ )=>false,
        onPremove:(a,z,p)=>setState(()=>q.enqueue(b,Side.white,QueuedPremove(a,z,p))),
      ));
      },
    )))));
    final board=find.byType(ChessBoardWidget);
    final rect=tester.getRect(board);
    final unit=(rect.width-4)/8;
    Offset at(Square s)=>Offset(rect.left+2+(s.file.value+.5)*unit,rect.top+2+(7-s.rank.value+.5)*unit);
    await tester.tapAt(at(Square.e2));await tester.pump();
    await tester.tapAt(at(Square.e4));await tester.pump();
    await tester.tapAt(at(Square.e4));await tester.pump();
    await tester.tapAt(at(Square.e5));await tester.pump();
    expect(q.moves.map((p)=>p.uci),['e2e4','e4e5']);
    expect(find.byKey(const ValueKey('premove-order-e4')),findsOneWidget);
    final marker=find.byKey(const ValueKey('premove-order-e5'));
    expect(marker,findsOneWidget);
    final before=tester.getCenter(marker);
    repaint(()=>flipped=true);
    await tester.pump();
    expect(marker,findsOneWidget);
    expect(tester.getCenter(marker),isNot(before));
    expect(q.moves.map((p)=>p.uci),['e2e4','e4e5']);
    expect(tester.takeException(),isNull);
  });
}
