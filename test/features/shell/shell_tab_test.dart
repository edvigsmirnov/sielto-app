import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/shell/shell_tab.dart';

void main() {
  test('the app opens on the Dashboard', () {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);

    expect(shellTabs[container.read(shellTabProvider)].$3, 'nav.dashboard');
  });
}
