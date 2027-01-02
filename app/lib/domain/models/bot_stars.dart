/// Local practice achievements, separate from Elo and Kingdom progression.
int earnedBotStars({required bool won, required int hints, required int takebacks}) {
  if (!won) return 0;
  final assistance = hints + takebacks;
  return assistance == 0 ? 3 : assistance <= 3 ? 2 : 1;
}
