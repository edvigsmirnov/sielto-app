import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sielto/core/settings/local_settings.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/update/update_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fully offline mode downloads no update', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'fully_offline': true,
    });
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(await LocalSettings.load()),
      ],
    );
    addTearDown(container.dispose);
    final List<Uri> requests = <Uri>[];

    final bool installed = await http.runWithClient(
      () => container.read(updateDownloadProvider.notifier).install((
        version: Version(9, 0, 0),
        notes: '',
        page: Uri.parse('https://example.com'),
        apk: Uri.parse('https://example.com/a.apk'),
      )),
      () => MockClient((http.Request request) async {
        requests.add(request.url);
        return http.Response('', 200);
      }),
    );

    expect(installed, isFalse);
    expect(requests, isEmpty);
  });
}
