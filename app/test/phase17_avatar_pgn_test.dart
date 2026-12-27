import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/models/game_history_entry.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureApi extends AscendraApiClient {
  _FixtureApi():super(baseUrl: 'http://127.0.0.1:3000');
  @override
  String? get authenticatedUserId => 'me';
}

void main() {
  test('Own uploaded photo supersedes stale match photo and removed photo stays removed', () {
    final api = _FixtureApi();
    expect(api.participantAvatarUrl(userId:'me', avatarVersion:2, isCurrentPlayer:true),
      endsWith('/me/avatar?size=thumb&v=2'));
    api.cachedAvatarVersion = 9;
    expect(api.participantAvatarUrl(userId:'me', avatarUrl:'/old', avatarVersion:2, isCurrentPlayer:true),
      endsWith('/me/avatar?size=thumb&v=9'));
    expect(api.participantAvatarUrl(userId:'other', avatarVersion:3),
      endsWith('/other/avatar?size=thumb&v=3'));
    expect(api.participantAvatarUrl(userId:'bot', avatarVersion:3, isAi:true), isNull);
    api.cachedAvatarVersion = 0;
    expect(api.participantAvatarUrl(userId:'me', avatarVersion:2, isCurrentPlayer:true), isNull);
  });

  test('History PGN preserves legal annotated moves and repairs known metadata', () {
    final entry=GameHistoryEntry.fromServer({
      'id':'fixture', 'status':'completed', 'mode':'ranked_online',
      'whiteUserId':'me','blackUserId':'other',
      'outcome':'black_win','terminationReason':'resignation',
      'createdAt':'2026-12-25T23:59:00Z','completedAt':'2026-12-26T00:04:00Z',
      'initialSeconds':180,'incrementSeconds':2,'totalPlies':2,
      'initialFen':Chess.initial.fen,
      'participants':{
        'white':{'id':'me','displayName':'Player One','avatarVersion':7},
        'black':{'id':'other','displayName':'Player Two','avatarUrl':'/photo','avatarVersion':3},
      },
      'pgn':'[White "?"]\n[Black "?"]\n[Date "????.??.??"]\n[Result "*"]\n\n1. e4 {A comment} d5 *',
      'moves':[{'uci':'e2e4'},{'uci':'d7d5'}],
    },'me')!;
    final pgn=entry.exportPgn!;
    final parsed=PgnGame.parsePgn(pgn);
    expect(parsed.headers['White'],'Player One');
    expect(parsed.headers['Black'],'Player Two');
    expect(parsed.headers['Date'],'2026.12.25');
    expect(parsed.headers['Result'],'0-1');
    expect(parsed.headers['TimeControl'],'180+2');
    expect(pgn.trim().endsWith('0-1'),isTrue);
    expect(pgn,contains('A comment'));
    expect(ChessGameController.fromPgn(pgn).uciMoves,['e2e4','d7d5']);
    expect(entry.avatarFor(Side.white).version,7);
    expect(entry.avatarFor(Side.black).url,'/photo');
  });

  test('Missing PGN can be generated only from a complete recorded legal move list', () {
    final match=StoredMatchSummary(id:'local', mode:'Bot Practice',
      whiteName:'White Player',blackName:'Black Player',result:'win',
      terminationReason:'Resignation',pgn:'',initialFen:Chess.initial.fen,finalFen:'',
      uciMoves:const ['e2e4','d7d5'],playedAt:DateTime.utc(2026,12,26));
    final entry=GameHistoryEntry(match,playerSide:Side.black);
    final parsed=PgnGame.parsePgn(entry.exportPgn!);
    expect(parsed.headers['Result'],'0-1');
    expect(parsed.headers['Date'],'2026.12.26');
    expect(GameHistoryEntry(match,metadata:{'totalPlies':3},playerSide:Side.black).exportPgn,isNull);
    final illegal=StoredMatchSummary.fromJson({...match.toJson(),'uciMoves':['e2e5']});
    expect(GameHistoryEntry(illegal,playerSide:Side.black).exportPgn,isNull);
  });

  test('Custom black-to-move PGN keeps FEN and fullmove number', () {
    const fen='4k3/8/8/8/8/8/4P3/4K3 b - - 0 42';
    final game=ChessGameController(initialFen:fen)..playUci('e8f7');
    final match=StoredMatchSummary(id:'custom',mode:'Pass & Play',whiteName:'A',blackName:'B',
      result:'1/2-1/2',terminationReason:'Draw by agreement',pgn:'',
      initialFen:fen,finalFen:game.fen,uciMoves:game.uciMoves,playedAt:DateTime.utc(2026,12,26));
    final pgn=GameHistoryEntry(match).exportPgn!;
    expect(pgn,contains('[FEN "$fen"]'));
    expect(pgn,contains('42...'));
    expect(pgn.trim().endsWith('1/2-1/2'),isTrue);
  });
}
