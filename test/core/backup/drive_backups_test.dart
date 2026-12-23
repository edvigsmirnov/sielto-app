import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/core/backup/drive_backups.dart';

void main() {
  test('upload goes to the app folder and keeps the newest seven', () async {
    final List<String> files = <String>[for (int i = 0; i < 8; i++) 'f$i'];
    final List<String> deleted = <String>[];
    String? uploaded;

    final DriveBackups drive = DriveBackups(
      MockClient((http.Request request) async {
        final String path = request.url.path;
        if (request.method == 'POST') {
          uploaded = utf8.decode(request.bodyBytes, allowMalformed: true);
          files.insert(0, 'new');
          return http.Response('{"id":"new"}', 200);
        }
        if (request.method == 'DELETE') {
          deleted.add(path.split('/').last);
          return http.Response('', 204);
        }
        expect(request.url.queryParameters['spaces'], 'appDataFolder');
        return http.Response(
          jsonEncode(<String, Object>{
            'files': <Map<String, Object>>[
              for (int i = 0; i < files.length; i++)
                <String, Object>{
                  'id': files[i],
                  'createdTime': DateTime.utc(
                    2026,
                    9,
                    30 - i,
                  ).toIso8601String(),
                  'size': '1024',
                  'appProperties': <String, String>{'device': 'phone'},
                },
            ],
          }),
          200,
        );
      }),
    );

    await drive.upload(
      Uint8List.fromList(<int>[1, 2, 3]),
      DateTime.utc(2026, 9, 30),
      device: 'phone',
    );

    expect(uploaded, contains('"parents":["appDataFolder"]'));
    expect(uploaded, contains('sielto_2026-09-30T00-00-00.000Z.finbackup'));
    expect(deleted, <String>['f6', 'f7']);
  });

  /// Drive with [files] in the app folder; every call but the upload answers
  /// with [status].
  DriveBackups folder(
    List<Map<String, Object>> files,
    List<String> deleted, {
    int status = 200,
  }) => DriveBackups(
    MockClient((http.Request request) async {
      if (request.method == 'POST') return http.Response('{}', 200);
      if (request.method == 'DELETE') {
        deleted.add(request.url.pathSegments.last);
      }
      return http.Response(
        jsonEncode(<String, Object>{'files': files}),
        status,
      );
    }),
  );

  Map<String, Object> snapshot(String id, String? device) => <String, Object>{
    'id': id,
    'createdTime': '2026-09-30T00:00:00.000Z',
    if (device != null) 'appProperties': <String, String>{'device': device},
  };

  test('an upload leaves the snapshots of other devices', () async {
    final List<String> deleted = <String>[];
    await folder(
      <Map<String, Object>>[
        for (int i = 0; i < 8; i++) snapshot('laptop$i', 'laptop'),
        for (int i = 0; i < 8; i++) snapshot('phone$i', 'phone'),
        snapshot('unmarked', null),
      ],
      deleted,
    ).upload(Uint8List(1), DateTime.utc(2026, 9, 30), device: 'phone');

    expect(deleted, <String>['phone7']);
  });

  test('a failed cleanup leaves the upload done', () async {
    final DriveBackups drive = folder(
      <Map<String, Object>>[],
      <String>[],
      status: 503,
    );
    await expectLater(
      drive.upload(Uint8List(1), DateTime.utc(2026, 9, 30), device: 'phone'),
      completes,
    );
  });

  test('an HTTP error surfaces as DriveException', () async {
    final DriveBackups drive = DriveBackups(
      MockClient((_) async => http.Response('', 401)),
    );
    await expectLater(drive.list(), throwsA(isA<DriveException>()));
  });
}
