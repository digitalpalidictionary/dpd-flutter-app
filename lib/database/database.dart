import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:drift/native.dart';

import 'tables.dart';
export 'dao.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    DpdHeadwords,
    Lookup,
    DpdRoots,
    DbInfo,
    InflectionTemplates,
    FamilyRoot,
    FamilyWord,
    FamilyCompound,
    FamilyIdiom,
    FamilySet,
    SuttaInfo,
    DictMeta,
    DictEntries,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Bump when the Drift schema changes and a matching DB export is required.
  /// The exported DB must set `db_schema_version` in the `db_info` table to
  /// the same value. When the on-device DB has a lower value, the app forces
  /// a blocking re-download before any queries run.
  static const requiredDbSchemaVersion = 7;

  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      // DB is replaced wholesale on update; migration is a safety no-op.
    },
    beforeOpen: (details) async {
      // A newer DB (from a background update) may have a higher user_version
      // than the current app expects. Reset it so Drift doesn't choke on a
      // "downgrade" next time the DB is opened.
      if (details.versionNow != schemaVersion) {
        await customStatement('PRAGMA user_version = $schemaVersion');
      }
      await repairMissingColumns();
    },
  );

  /// Adds any column the app expects but the on-device DB lacks. This keeps an
  /// app that is ahead of its DB (the update has not downloaded yet, for
  /// example offline) working instead of crashing on the first lookup.
  /// Added columns are empty. A column SQLite cannot add (NOT NULL with no
  /// default) or a missing table is left alone; `isDatabaseUsable` then sends
  /// the user to a re-download.
  Future<void> repairMissingColumns() async {
    final migrator = createMigrator();
    for (final table in allTables) {
      final info = await customSelect(
        'PRAGMA table_info("${table.actualTableName}")',
      ).get();
      if (info.isEmpty) continue;
      final existing = {for (final row in info) row.read<String>('name')};
      for (final column in table.$columns) {
        if (existing.contains(column.$name)) continue;
        try {
          await migrator.addColumn(table, column);
        } catch (_) {}
      }
    }
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFile = await resolveDbPath();
    return NativeDatabase.createInBackground(
      dbFile,
    ).interceptWith(SchemaErrorInterceptor());
  });
}

final _schemaErrors = StreamController<void>.broadcast();

/// Fires when a read fails because the on-device DB lacks a column or table
/// the app expects, i.e. the DB is older than the app.
Stream<void> get schemaErrors => _schemaErrors.stream;

class SchemaErrorInterceptor extends QueryInterceptor {
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    try {
      return await executor.runSelect(statement, args);
    } catch (e) {
      final message = e.toString();
      if (message.contains('no such column') ||
          message.contains('no such table')) {
        _schemaErrors.add(null);
      }
      rethrow;
    }
  }
}

Future<File> resolveDbPath() async {
  // DB lives in app-specific external storage (no permissions required).
  // Dev: push via `just push-mobile-db`.
  // Production: downloaded on first launch.
  if (Platform.isAndroid) {
    final extDir = await getExternalStorageDirectory();
    return File(p.join(extDir!.path, 'dpd-mobile.db'));
  }
  final docsDir = await getApplicationDocumentsDirectory();
  return File(p.join(docsDir.path, 'dpd-mobile.db'));
}
