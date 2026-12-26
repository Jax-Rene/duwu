import 'dart:convert';
import 'dart:io';

import 'package:duwu_app/data/services/local_storage.dart';
import 'package:duwu_app/domain/models/item.dart';
import 'package:duwu_app/domain/models/wish.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GuardSecureStore implements SecureKeyValueStore {
  int readCalls = 0;

  @override
  Future<String?> read(String key) async {
    readCalls++;
    throw StateError('Secure store must not be read during recovery export');
  }

  @override
  Future<void> write(String key, String value) async {
    throw StateError('Unexpected secure store write');
  }

  @override
  Future<void> delete(String key) async {
    throw StateError('Unexpected secure store delete');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  group('LocalStorageService fail-closed recovery', () {
    test('absent keys allow normal first boot', () async {
      final storage = LocalStorageService();
      await storage.loadLocalData();
      final snap = await storage.loadSnapshot();
      final ops = await storage.loadPendingOps();

      expect(snap.items, isEmpty);
      expect(snap.wishes, isEmpty);
      expect(snap.archivedWishes, isEmpty);
      expect(ops, isEmpty);
    });

    test(
      'preserves legitimate older snapshot without archivedWishes',
      () async {
        final legacySnapshot = jsonEncode({
          'items': [
            {'id': 'item-1', 'name': 'Kindle', 'price': 999},
          ],
          'wishes': [
            {'id': 'wish-1', 'name': 'Chair', 'price': 600},
          ],
          'savedAmount': 120.5,
          'resistedCount': 2,
        });
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_snapshot_v1': legacySnapshot,
        });

        final storage = LocalStorageService();
        await storage.loadLocalData();
        final snap = await storage.loadSnapshot();

        expect(snap.items, hasLength(1));
        expect(snap.items.single.id, 'item-1');
        expect(snap.items.single.name, 'Kindle');
        expect(snap.wishes.single.id, 'wish-1');
        expect(snap.archivedWishes, isEmpty);
        expect(snap.savedAmount, 120.5);
        expect(snap.resistedCount, 2);
      },
    );

    test(
      'corrupted or structurally invalid snapshot fails closed and preserves original',
      () async {
        final invalidCases = <Object>[
          '{"items": [{"id": "i1"', // Truncated JSON
          '', // Present empty string
          '[]', // Wrong root type
          '{}', // Missing required lists
          42, // Wrong SharedPreferences value type
          jsonEncode({
            'items': [
              {'id': 'i1', 'name': 'Camera'},
              'corrupt-entry',
            ],
            'wishes': [],
          }),
          jsonEncode({
            'items': [
              {'id': 'i1', 'name': 'Camera'},
              {'name': 'MissingId'},
            ],
            'wishes': [],
          }),
          jsonEncode({
            'items': [],
            'wishes': [
              {'id': '   ', 'name': 'BlankId'},
            ],
          }),
          jsonEncode({
            'items': [
              {
                'id': 'i1',
                'extras': [
                  {'name': 'NoExtraId', 'amount': 50},
                ],
              },
            ],
            'wishes': [],
          }),
          jsonEncode({
            'items': [
              {'id': 'i1', 'price': 'not-a-number'},
            ],
            'wishes': [],
          }),
        ];

        for (final raw in invalidCases) {
          SharedPreferences.setMockInitialValues(<String, Object>{
            'duwu_snapshot_v1': raw,
          });
          final storage = LocalStorageService();

          await expectLater(
            storage.loadSnapshot(),
            throwsA(
              isA<LocalStorageRecoveryException>()
                  .having(
                    (e) => e.kind,
                    'kind',
                    LocalStorageFailureKind.snapshotCorrupted,
                  )
                  .having(
                    (e) => e.userMessage,
                    'redacted',
                    isNot(contains('corrupt-entry')),
                  ),
            ),
          );
          await expectLater(
            storage.loadLocalData(),
            throwsA(isA<LocalStorageRecoveryException>()),
          );

          final prefs = await SharedPreferences.getInstance();
          expect(prefs.get('duwu_snapshot_v1'), equals(raw));
        }
      },
    );

    test(
      'corrupted or mixed pending queue fails closed without dropping entries or mutating snapshot',
      () async {
        final invalidQueues = <Object>[
          '[{"id":"op1"', // Truncated JSON
          '', // Present empty string
          '{"id":"op1"}', // Non-list root
          jsonEncode([
            {
              'id': 'op1',
              'type': 'deleteItem',
              'payload': {'itemId': 'i1'},
              'createdAtMs': 1,
            },
            'malformed-entry',
          ]),
          jsonEncode([
            {
              'id': 'op1',
              'type': 'deleteItem',
              'payload': {'itemId': 'i1'},
              'createdAtMs': 1,
            },
            {
              'type': 'deleteItem',
              'payload': {'itemId': 'i2'},
              'createdAtMs': 2,
            },
          ]),
          jsonEncode([
            {
              'id': 'op1',
              'type': '',
              'payload': {'itemId': 'i1'},
              'createdAtMs': 1,
            },
          ]),
          jsonEncode([
            {
              'id': 'op1',
              'type': 'deleteItem',
              'payload': 'not-a-map',
              'createdAtMs': 1,
            },
          ]),
        ];

        for (final raw in invalidQueues) {
          SharedPreferences.setMockInitialValues(<String, Object>{
            'duwu_pending_ops_v1': raw,
          });
          final storage = LocalStorageService();

          await expectLater(
            storage.loadPendingOps(),
            throwsA(
              isA<LocalStorageRecoveryException>().having(
                (e) => e.kind,
                'kind',
                LocalStorageFailureKind.pendingOpsCorrupted,
              ),
            ),
          );
          await expectLater(
            storage.loadLocalData(),
            throwsA(isA<LocalStorageRecoveryException>()),
          );

          final prefs = await SharedPreferences.getInstance();
          expect(prefs.get('duwu_pending_ops_v1'), equals(raw));
          // Must not initialize an empty snapshot while pending queue is corrupt.
          expect(prefs.containsKey('duwu_snapshot_v1'), isFalse);
        }
      },
    );

    test(
      'never substitutes another binding inactive slot when active slot is corrupted',
      () async {
        final validOtherSlot = jsonEncode({
          'items': [
            {'id': 'other-item', 'name': 'Other Server Asset'},
          ],
          'wishes': [],
          'savedAmount': 500,
          'resistedCount': 1,
        });
        const corruptActive = '{"items": [{"id": "broken"';

        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_active_storage_slot_v1': true,
          'duwu_snapshot_v1_a': corruptActive,
          'duwu_snapshot_v1_b': validOtherSlot,
          'duwu_snapshot_v1': validOtherSlot,
        });

        final storage = LocalStorageService();
        await expectLater(
          storage.loadSnapshot(),
          throwsA(
            isA<LocalStorageRecoveryException>().having(
              (e) => e.kind,
              'kind',
              LocalStorageFailureKind.snapshotCorrupted,
            ),
          ),
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('duwu_snapshot_v1_a'), corruptActive);
        expect(prefs.getString('duwu_snapshot_v1_b'), validOtherSlot);
      },
    );

    test('corrupted active slot pointer fails closed', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'duwu_active_storage_slot_v1': 'invalid-pointer',
        'duwu_snapshot_v1': jsonEncode({'items': [], 'wishes': []}),
      });

      final storage = LocalStorageService();
      await expectLater(
        storage.loadLocalData(),
        throwsA(
          isA<LocalStorageRecoveryException>().having(
            (e) => e.kind,
            'kind',
            LocalStorageFailureKind.storageError,
          ),
        ),
      );
    });

    test(
      'migration snapshot write failure preserves original data and recovers on retry',
      () async {
        final original = jsonEncode({
          'items': [
            {'id': 'seed_demo', 'name': 'Demo'},
            {'id': 'real_1', 'name': 'MacBook', 'price': 12000},
          ],
          'wishes': [],
          'archivedWishes': [],
          'savedAmount': 0,
          'resistedCount': 0,
        });
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_snapshot_v1': original,
        });

        var failSnapshotWrite = true;
        final storage = LocalStorageService(
          prefWriter: (prefs, key, value) async {
            if (failSnapshotWrite && key == 'duwu_snapshot_v1') {
              return false;
            }
            return value is String
                ? prefs.setString(key, value)
                : prefs.setBool(key, value as bool);
          },
        );

        await expectLater(
          storage.loadSnapshot(),
          throwsA(
            isA<LocalStorageRecoveryException>().having(
              (e) => e.kind,
              'kind',
              LocalStorageFailureKind.migrationWriteFailed,
            ),
          ),
        );

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('duwu_snapshot_v1'), original);
        expect(prefs.getBool('duwu_purged_mock_v2'), isNot(isTrue));

        // Retry succeeds once storage write becomes available.
        failSnapshotWrite = false;
        final recovered = await storage.loadSnapshot();
        expect(recovered.items.map((e) => e.id).toList(), ['real_1']);
        expect(prefs.getBool('duwu_purged_mock_v2'), isTrue);
      },
    );

    test(
      'migration flag write failure preserves original snapshot and does not leak raw error',
      () async {
        final original = jsonEncode({
          'items': [
            {'id': 'real_2', 'name': 'Desk', 'price': 1800},
          ],
          'wishes': [],
          'savedAmount': 300,
          'resistedCount': 1,
        });
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_snapshot_v1': original,
        });

        var failFlagWrite = true;
        final storage = LocalStorageService(
          prefWriter: (prefs, key, value) async {
            if (failFlagWrite && key == 'duwu_purged_mock_v2') {
              throw Exception('SENSITIVE_DISK_ERR_DETAIL');
            }
            return value is String
                ? prefs.setString(key, value)
                : prefs.setBool(key, value as bool);
          },
        );

        await expectLater(
          storage.loadSnapshot(),
          throwsA(
            isA<LocalStorageRecoveryException>()
                .having(
                  (e) => e.kind,
                  'kind',
                  LocalStorageFailureKind.migrationWriteFailed,
                )
                .having(
                  (e) => e.toString(),
                  'redacted',
                  isNot(contains('SENSITIVE_DISK_ERR_DETAIL')),
                ),
          ),
        );

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('duwu_snapshot_v1'), original);

        failFlagWrite = false;
        final snap = await storage.loadSnapshot();
        expect(snap.items.single.id, 'real_2');
        expect(prefs.getBool('duwu_purged_mock_v2'), isTrue);
      },
    );

    test(
      'recovery export includes only active raw records and excludes credentials, inactive slots, and other prefs',
      () async {
        const activeRawSnapshot = '{"items":[{"id":"active-broken"';
        const activeRawQueue = '[{"id":"op-active","bad"';

        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_active_storage_slot_v1': true,
          'duwu_snapshot_v1_a': activeRawSnapshot,
          'duwu_pending_ops_v1_a': activeRawQueue,
          // Inactive slot and default slot from other bindings must be excluded.
          'duwu_snapshot_v1_b': '{"items":[{"id":"inactive-b-secret"}]}',
          'duwu_pending_ops_v1_b': '[{"id":"inactive-op-b"}]',
          'duwu_snapshot_v1': '{"items":[{"id":"default-slot-secret"}]}',
          'duwu_pending_ops_v1': '[{"id":"default-op"}]',
          // Legacy credentials must be excluded.
          'duwu_server_url': 'https://private-nas.example.com',
          'duwu_api_token': 'super-secret-bearer-token',
          'duwu_allow_insecure_lan_http': true,
          // Unrelated preferences must be excluded.
          'duwu_custom_categories_v1': <String>['私人藏品'],
          'duwu_reminder_settings_v1': '{"enabled":false}',
          'duwu_widget_prefs_v1': '{"theme":"dark"}',
          'duwu_theme_mode': 'dark',
        });

        final secureGuard = _GuardSecureStore();
        final storage = LocalStorageService(secureStore: secureGuard);
        final exported = await storage.buildRecoveryBackupJson(
          now: DateTime.utc(2026, 12, 26, 12, 0, 0),
        );

        expect(secureGuard.readCalls, 0);

        final parsed = jsonDecode(exported) as Map<String, dynamic>;
        expect(parsed['format'], 'duwu_local_recovery_v1');
        expect(parsed['activeSlot'], 'a');
        expect(parsed['snapshot'], {'present': true, 'raw': activeRawSnapshot});
        expect(parsed['pendingOps'], {'present': true, 'raw': activeRawQueue});
        expect(parsed.keys.toSet(), {
          'format',
          'exportedAt',
          'activeSlot',
          'snapshot',
          'pendingOps',
        });

        for (final forbidden in [
          'super-secret-bearer-token',
          'private-nas.example.com',
          'inactive-b-secret',
          'inactive-op-b',
          'default-slot-secret',
          'default-op',
          '私人藏品',
          'duwu_reminder_settings_v1',
          'duwu_widget_prefs_v1',
          'duwu_theme_mode',
        ]) {
          expect(exported, isNot(contains(forbidden)));
        }
      },
    );

    test(
      'saveLocalData commits snapshot and queue atomically, rolls back on failure, and supersedes legacy keys',
      () async {
        const legacySnap = DuwuSnapshot(
          items: [
            AssetItem(
              id: 'it_legacy',
              name: 'Legacy Camera',
              brand: 'Sony',
              category: '摄影',
              price: 3000,
              purchaseDate: '2025-01-01',
              status: ItemStatus.active,
              room: '书房',
              container: '桌面',
            ),
          ],
          wishes: [],
          archivedWishes: [],
          savedAmount: 50,
          resistedCount: 1,
        );
        const legacyOp = PendingSyncOp(
          id: 'op_legacy',
          type: 'deleteItem',
          payload: {'itemId': 'it_old'},
          createdAtMs: 10,
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_snapshot_v1': jsonEncode(legacySnap.toJson()),
          'duwu_pending_ops_v1': jsonEncode([legacyOp.toJson()]),
        });

        var failWrites = true;
        final storage = LocalStorageService(
          prefWriter: (prefs, key, value) async {
            if (failWrites) return false;
            return value is String
                ? prefs.setString(key, value)
                : prefs.setBool(key, value as bool);
          },
        );

        const nextSnap = DuwuSnapshot(
          items: [],
          wishes: [],
          archivedWishes: [],
          savedAmount: 100,
          resistedCount: 2,
        );
        const nextOp = PendingSyncOp(
          id: 'op_next',
          type: 'deleteItem',
          payload: {'itemId': 'it_legacy'},
          createdAtMs: 20,
        );

        // Failing atomic commit leaves legacy snapshot and queue completely intact.
        await expectLater(
          storage.saveLocalData(nextSnap, const [legacyOp, nextOp]),
          throwsA(isA<FileSystemException>()),
        );
        final afterFail = await LocalStorageService().loadLocalData();
        expect(afterFail.snapshot.items.single.id, 'it_legacy');
        expect(afterFail.pendingOps.single.id, 'op_legacy');

        // Successful atomic commit writes single combined key and supersedes legacy keys.
        failWrites = false;
        await storage.saveLocalData(nextSnap, const [legacyOp, nextOp]);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('duwu_local_state_v1'), isTrue);
        expect(prefs.containsKey('duwu_snapshot_v1'), isFalse);
        expect(prefs.containsKey('duwu_pending_ops_v1'), isFalse);

        // Even if stale legacy keys somehow lingered, combined key takes precedence on restart.
        await prefs.setString(
          'duwu_snapshot_v1',
          jsonEncode(legacySnap.toJson()),
        );
        final restarted = await LocalStorageService().loadLocalData();
        expect(restarted.snapshot.items, isEmpty);
        expect(restarted.snapshot.savedAmount, 100);
        expect(restarted.pendingOps.map((e) => e.id).toList(), [
          'op_legacy',
          'op_next',
        ]);

        // Subsequent failure preserves the previously committed combined record with zero split.
        failWrites = true;
        await expectLater(
          storage.saveLocalData(legacySnap, const []),
          throwsA(isA<FileSystemException>()),
        );
        final afterSecondFail = await LocalStorageService().loadLocalData();
        expect(afterSecondFail.snapshot.items, isEmpty);
        expect(afterSecondFail.pendingOps.map((e) => e.id).toList(), [
          'op_legacy',
          'op_next',
        ]);
      },
    );

    test(
      'corrupted combined local state fails closed and recovery export preserves active raw data without leaking secrets or inactive slots',
      () async {
        const corruptCombined = '{"v":1,"snapshot":{"items":[{"id":"broken"';
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_active_storage_slot_v1': true,
          'duwu_local_state_v1_a': corruptCombined,
          'duwu_local_state_v1_b': jsonEncode({
            'v': 1,
            'snapshot': {
              'items': [
                {'id': 'inactive-secret'},
              ],
              'wishes': [],
            },
            'pendingOps': [],
          }),
          'duwu_api_token': 'secret-token-xyz',
          'duwu_theme_mode': 'dark',
        });

        final secureGuard = _GuardSecureStore();
        final storage = LocalStorageService(secureStore: secureGuard);

        await expectLater(
          storage.loadLocalData(),
          throwsA(
            isA<LocalStorageRecoveryException>().having(
              (e) => e.kind,
              'kind',
              LocalStorageFailureKind.snapshotCorrupted,
            ),
          ),
        );

        final exported = await storage.buildRecoveryBackupJson(
          now: DateTime.utc(2026, 12, 26, 12, 0, 0),
        );
        expect(secureGuard.readCalls, 0);
        final parsed = jsonDecode(exported) as Map<String, dynamic>;
        expect(parsed['activeSlot'], 'a');
        expect(parsed['localState'], {'present': true, 'raw': corruptCombined});
        expect(exported, isNot(contains('inactive-secret')));
        expect(exported, isNot(contains('secret-token-xyz')));
        expect(exported, isNot(contains('duwu_theme_mode')));

        // Combined record with corrupt pendingOps fails closed with pendingOpsCorrupted
        // while export still exposes the intact snapshot and verbatim combined state.
        final badQueueCombined = jsonEncode({
          'v': 1,
          'snapshot': {
            'items': [
              {'id': 'it_ok', 'name': 'Intact Camera'},
            ],
            'wishes': [],
          },
          'pendingOps': 'corrupt-queue',
        });
        SharedPreferences.setMockInitialValues(<String, Object>{
          'duwu_active_storage_slot_v1': false,
          'duwu_local_state_v1_b': badQueueCombined,
        });
        await expectLater(
          storage.loadLocalData(),
          throwsA(
            isA<LocalStorageRecoveryException>().having(
              (e) => e.kind,
              'kind',
              LocalStorageFailureKind.pendingOpsCorrupted,
            ),
          ),
        );
        final exportedBadQueue =
            jsonDecode(
                  await storage.buildRecoveryBackupJson(
                    now: DateTime.utc(2026, 12, 26, 12, 0, 0),
                  ),
                )
                as Map<String, dynamic>;
        expect(exportedBadQueue['activeSlot'], 'b');
        expect(exportedBadQueue['snapshot']['present'], isTrue);
        expect(exportedBadQueue['snapshot']['raw'], contains('Intact Camera'));
        expect(exportedBadQueue['pendingOps'], {
          'present': true,
          'raw': 'corrupt-queue',
        });
        expect(exportedBadQueue['localState'], {
          'present': true,
          'raw': badQueueCombined,
        });
      },
    );
  });
}
