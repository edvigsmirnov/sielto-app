import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/security/app_lock.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  for (final (TargetPlatform platform, bool refusesDevicePin)
      in const <(TargetPlatform, bool)>[
        (TargetPlatform.windows, false),
        (TargetPlatform.android, true),
      ]) {
    test(
      'a passed prompt counts on ${platform.name}, and the PIN of the '
      'device is ${refusesDevicePin ? 'refused' : 'left to the system'}',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        bool? biometricOnly;
        const MethodChannel channel = MethodChannel(
          'plugins.flutter.io/local_auth',
        );
        final TestDefaultBinaryMessenger messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          biometricOnly =
              (call.arguments as Map<Object?, Object?>)['biometricOnly']!
                  as bool;
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        expect(
          await authenticateBiometric(reason: 'Unlock'),
          BiometricResult.passed,
        );
        expect(biometricOnly, refusesDevicePin);
      },
    );
  }
}
