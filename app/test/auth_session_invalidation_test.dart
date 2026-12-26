import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('expired current session is erased from cache and secure storage', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = AscendraApiClient();
    await api.saveToken('old-token');
    final revision = api.authRevision;
    expect(await api.clearTokenIfCurrent('old-token', revision), isTrue);
    expect(await api.loadToken(), isNull);
    expect(await AscendraApiClient().loadToken(), isNull);
  });

  test('a late unauthorized response cannot erase a newer login', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = AscendraApiClient();
    await api.saveToken('old-token');
    final oldRevision = api.authRevision;
    await api.saveToken('new-token');
    expect(await api.clearTokenIfCurrent('old-token', oldRevision), isFalse);
    expect(await api.loadToken(), 'new-token');
    expect(await AscendraApiClient().loadToken(), 'new-token');
  });

  test('concurrent clear and login leave newest token persisted', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = AscendraApiClient();
    await api.saveToken('expired');
    final clearing = api.clearTokenIfCurrent('expired', api.authRevision);
    final login = api.saveToken('new-token');
    expect(await clearing, isFalse);
    await login;
    expect(await AscendraApiClient().loadToken(), 'new-token');
  });
}
