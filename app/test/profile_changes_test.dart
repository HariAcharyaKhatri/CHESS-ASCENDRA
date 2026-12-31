import 'package:chess_ascendra/domain/models/profile_changes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only edited fields are sent, including an intentionally cleared bio', () {
    final baseline = {'displayName': 'Hari', 'bio': 'old', 'countryCode': 'IN'};
    final patch = changedProfileFields({...baseline, 'displayName': 'New name'}, baseline);
    expect(patch, {'displayName': 'New name'});
    expect({...baseline, 'bio': 'new from web', ...patch}['bio'], 'new from web');
    expect(changedProfileFields({...baseline, 'bio': ''}, baseline), {'bio': ''});
    expect(changedProfileFields(baseline, baseline), isEmpty);
  });
}
