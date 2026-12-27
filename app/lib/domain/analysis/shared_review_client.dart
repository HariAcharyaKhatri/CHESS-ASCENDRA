import 'dart:async';
import '../../data/network/api_client.dart';
import 'game_review_service.dart';

/// Both participants request the same canonical server-engine job. The server
/// never trusts an opponent's uploaded evals; failure falls back to own device.
Future<Map<String, dynamic>?> requestSharedReview(
  AscendraApiClient api, String matchId, {
  required bool Function() isCurrent,
  String level = 'normal',
  Duration maxWait = const Duration(seconds: 35),
  void Function(int done, int total)? onProgress,
}) async {
  final watch = Stopwatch()..start();
  try {
    while (isCurrent() && watch.elapsed < maxWait) {
      final response = await api.postJson('/matches/$matchId/review/shared',
        {'analysisLevel': level}).timeout(const Duration(seconds: 5));
      if (!isCurrent()) return null;
      final review = response['review'];
      if (response['status'] == 'ready' && review is Map &&
          review['verificationStatus'] == 'verified' &&
          review['accuracyFormulaVersion'] == GameReviewService.accuracyFormulaVersion &&
          review['provenance'] == 'server_worker' &&
          review['executionEnv'] == 'server_stockfish_v1' &&
          review['matchId'] == matchId && review['analysisLevel'] == level) {
        return Map<String,dynamic>.from(review);
      }
      if (response['status'] != 'queued' && response['status'] != 'processing') return null;
      final done = response['done'], total = response['total'];
      if (done is int && total is int && total > 0 && done >= 0 && done <= total) {
        onProgress?.call(done,total);
      }
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    }
  } catch (_) { /* offline, older server, busy: local review remains available */ }
  return null;
}
