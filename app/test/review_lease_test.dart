import 'package:chess_ascendra/domain/analysis/review_lease.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server time defines lease independently of device clock', () {
    final serverTime = DateTime.utc(2020).millisecondsSinceEpoch;
    final expires = DateTime.fromMillisecondsSinceEpoch(
        serverTime + 600000, isUtc: true).toIso8601String();
    expect(reviewLeaseBudgetMs(600000, serverTime, expires), 600000);
    expect(reviewLeaseBudgetMs(180000, serverTime, expires), 180000);
    expect(reviewLeaseBudgetMs(600000, null, expires), 600000);
    expect(reviewLeaseBudgetMs(600000, serverTime + 600001, expires), 0);
    expect(reviewLeaseBudgetMs(600000, serverTime, 'bad'), 0);
  });
}
