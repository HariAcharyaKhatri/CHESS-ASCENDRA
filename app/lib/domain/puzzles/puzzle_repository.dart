class PuzzleItem {
  final String id;
  final String title;
  final String category; // 'daily' | 'tactic' | 'mate' | 'endgame' | 'opening'
  final String fen;
  final List<String> solutionUci;
  final int rating;
  final String description;
  final String licenseSource;

  const PuzzleItem({
    required this.id,
    required this.title,
    required this.category,
    required this.fen,
    required this.solutionUci,
    required this.rating,
    required this.description,
    required this.licenseSource,
  });
}

class TutorialLesson {
  final String id;
  final String title;
  final String summary;
  final String sampleFen;

  const TutorialLesson({
    required this.id,
    required this.title,
    required this.summary,
    required this.sampleFen,
  });
}

/// Curated tactical puzzles verified mathematically against `dartchess` rules in unit tests.
class PuzzleRepository {
  static const List<PuzzleItem> puzzles = [
    PuzzleItem(
      id: 'pz_back_rank_001',
      title: 'Back-Rank Mate in 1',
      category: 'daily',
      fen: '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1',
      solutionUci: ['a1a8'],
      rating: 650,
      description: 'White to move. Deliver checkmate along the open back rank.',
      licenseSource: 'Original classic chess motif (Public Domain)',
    ),
    PuzzleItem(
      id: 'pz_smothered_setup_002',
      title: 'Queen & Rook Mate in 1',
      category: 'mate',
      fen: '6k1/5ppp/6q1/8/8/8/5PPP/3Q2K1 w - - 0 1',
      solutionUci: ['d1d8'],
      rating: 700,
      description: 'Exploit the trapped black king behind its own pawns.',
      licenseSource: 'Original classic chess motif (Public Domain)',
    ),
    PuzzleItem(
      id: 'pz_scholars_defense_003',
      title: 'Mate on f7',
      category: 'tactic',
      fen: 'r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4',
      solutionUci: ['h5f7'],
      rating: 600,
      description: 'White to move. Strike the undefended f7 square.',
      licenseSource: 'Classic Scholar\'s Mate motif (Public Domain)',
    ),
    PuzzleItem(
      id: 'pz_ladder_endgame_004',
      title: 'King & Rook Mate in 1',
      category: 'endgame',
      fen: '5k2/R7/5K2/8/8/8/8/8 w - - 0 1',
      solutionUci: ['a7a8'],
      rating: 750,
      description: 'Use the king opposition on f6 to deliver checkmate with the rook.',
      licenseSource: 'Elementary endgame study (Public Domain)',
    ),
    PuzzleItem(
      id: 'pz_fork_005',
      title: 'Knight Royal Fork',
      category: 'tactic',
      fen: '2q1k3/8/8/8/4N3/8/8/4K3 w - - 0 1',
      solutionUci: ['e4d6'],
      rating: 850,
      description: 'Jump the knight to fork both the Black king on e8 and queen on c8.',
      licenseSource: 'Original tactical exercise (Public Domain)',
    ),
  ];

  static const List<TutorialLesson> beginnerTutorials = [
    TutorialLesson(
      id: 'tut_01',
      title: 'Controlling the Center',
      summary: 'Occupy or attack e4, d4, e5, and d5 early to maximize piece mobility.',
      sampleFen: 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1',
    ),
    TutorialLesson(
      id: 'tut_02',
      title: 'King Safety & Castling',
      summary: 'Develop knights and bishops quickly so you can castle before opening the center.',
      sampleFen: 'r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4',
    ),
    TutorialLesson(
      id: 'tut_03',
      title: 'Special Moves: En Passant & Underpromotion',
      summary: 'Know when a pawn may capture en passant or promote to a knight to avoid stalemate.',
      sampleFen: 'rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2',
    ),
  ];
}
