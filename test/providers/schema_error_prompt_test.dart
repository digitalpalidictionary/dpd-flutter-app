import 'package:dpd_flutter_app/database/database.dart';
import 'package:dpd_flutter_app/providers/database_provider.dart';
import 'package:dpd_flutter_app/providers/database_update_provider.dart';
import 'package:dpd_flutter_app/providers/settings_provider.dart';
import 'package:dpd_flutter_app/services/database_update_service.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _release = ReleaseInfo(
  tagName: 'v2',
  downloadUrl: 'https://example.com/dpd-mobile-db.zip',
  size: 42,
);

void main() {
  late SharedPreferences prefs;
  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(SchemaErrorInterceptor()),
    );
  });

  tearDown(() => db.close());

  Future<ProviderContainer> readyContainer(_FakeService service) async {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseUpdateServiceProvider.overrideWithValue(service),
        databaseProvider.overrideWithValue(db),
        daoProvider.overrideWithValue(_FakeDao(db)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(dbUpdateProvider.notifier).checkForUpdates();
    expect(container.read(dbUpdateProvider).status, DbStatus.ready);
    return container;
  }

  Future<void> breakLookup() async {
    await db.customStatement('DROP TABLE IF EXISTS dpd_roots');
    await db.select(db.dpdRoots).get().catchError((_) => <DpdRoot>[]);
    await pumpEventQueue();
  }

  test('a failed lookup on an old database prompts for the update once', () async {
    final service = _FakeService(release: _release);
    final container = await readyContainer(service);

    await breakLookup();
    final state = container.read(dbUpdateProvider);
    expect(state.shouldPromptForDownload, isTrue);
    expect(state.releaseInfo?.tagName, 'v2');

    container.read(dbUpdateProvider.notifier).dismissInitialDownloadPrompt();
    await breakLookup();
    expect(container.read(dbUpdateProvider).shouldPromptForDownload, isFalse);
    expect(service.fetchCalls, 1);
  });

  test('no prompt when the installed database is already the latest', () async {
    await prefs.setString('dpd_installed_release_tag', 'v2');
    final service = _FakeService(release: _release);
    final container = await readyContainer(service);

    await breakLookup();
    expect(container.read(dbUpdateProvider).shouldPromptForDownload, isFalse);
  });

  test('a failed release fetch is not retried on every failing lookup', () async {
    final service = _FakeService(release: _release, failFetch: true);
    final container = await readyContainer(service);

    await breakLookup();
    await breakLookup();
    await breakLookup();
    expect(container.read(dbUpdateProvider).shouldPromptForDownload, isFalse);
    expect(service.fetchCalls, 1);
  });
}

class _FakeService extends DatabaseUpdateService {
  _FakeService({required this.release, this.failFetch = false});

  final ReleaseInfo release;
  final bool failFetch;
  int fetchCalls = 0;

  @override
  Future<bool> databaseExists() async => true;

  @override
  Future<ReleaseInfo?> fetchLatestRelease() async {
    fetchCalls += 1;
    if (failFetch) throw Exception('offline');
    return release;
  }

  @override
  Future<bool> isSchemaCompatible(AppDatabase db) async => true;

  @override
  Future<bool> isDatabaseUsable(AppDatabase db) async => true;
}

class _FakeDao extends DpdDao {
  _FakeDao(super.db);

  @override
  Future<String?> getDbValue(String key) async => 'v1';
}
