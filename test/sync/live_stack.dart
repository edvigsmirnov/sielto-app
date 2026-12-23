import 'dart:io';

import 'package:supabase/supabase.dart';

/// The local stack of `npx supabase start`, as `npx supabase status` prints
/// it: API URL, publishable key and secret key.
final String? liveUrl = Platform.environment['SIELTO_SUPABASE_TEST_URL'];
final String? liveKey = Platform.environment['SIELTO_SUPABASE_TEST_KEY'];
final String? liveSecret = Platform.environment['SIELTO_SUPABASE_TEST_SECRET'];

/// The skip reason of a live test; null when the stack is configured.
/// [needsSecret] also asks for the secret key.
String? liveSkip({bool needsSecret = false}) =>
    liveUrl == null || liveKey == null || (needsSecret && liveSecret == null)
    ? 'no local Supabase configured'
    : null;

/// A client of the local stack with a session of its own.
SupabaseClient liveClient() => SupabaseClient(
  liveUrl!,
  liveKey!,
  authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
);
