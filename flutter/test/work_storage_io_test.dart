import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:fieldwork_app/services/work_storage_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  databaseFactory = databaseFactorySqflitePlugin;

  test('database open can recover and uses Android query API for busy timeout',
      () async {
    const channel = MethodChannel('com.tekartik.sqflite');
    var opens = 0;
    var configuredTimeout = false;
    final saved = {'id': 10, 'punch_in_time': '2026-10-27T03:30:00Z'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case 'getDatabasesPath':
          return 'C:/test-databases';
        case 'openDatabase':
          opens++;
          if (opens == 1) {
            throw PlatformException(
                code: 'sqlite_error', message: 'open failed');
          }
          return {'id': 1};
        case 'execute':
          if (args?['sql'] == 'PRAGMA busy_timeout = 5000') {
            // Android execSQL cannot execute a statement returning a row.
            throw PlatformException(
                code: 'sqlite_error',
                message:
                    'Queries can be performed using query or rawQuery methods only.');
          }
          return null;
        case 'query':
          final sql = args?['sql'] as String;
          if (sql == 'PRAGMA busy_timeout = 5000') {
            configuredTimeout = true;
            return {
              'columns': ['timeout'],
              'rows': [
                [5000]
              ]
            };
          }
          if (sql.toLowerCase().contains('user_version')) {
            return {
              'columns': ['user_version'],
              'rows': [
                [1]
              ]
            };
          }
          return {
            'columns': ['payload'],
            'rows': [
              [jsonEncode(saved)]
            ]
          };
        case 'closeDatabase':
          return null;
        default:
          throw StateError('Unexpected database call: ${call.method}');
      }
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final store = SqliteWorkStorage();
    await expectLater(
        store.get(1, 'session', 'active'), throwsA(isA<DatabaseException>()));
    expect(await store.get(1, 'session', 'active'), saved);
    expect(opens, 2);
    expect(configuredTimeout, isTrue);
    final db = await openDatabase(
        '${await getDatabasesPath()}/fieldwork_fieldwork.db');
    await db.close();
  });
}
