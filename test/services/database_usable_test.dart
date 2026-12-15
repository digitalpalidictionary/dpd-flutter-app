import 'package:drift/native.dart';
import 'package:dpd_flutter_app/database/database.dart';
import 'package:dpd_flutter_app/services/database_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a database with every column the app queries is usable', () async {
    expect(await DatabaseUpdateService().isDatabaseUsable(db), isTrue);
  });

  test('a database missing a headword column is not usable', () async {
    await db.customStatement('ALTER TABLE dpd_headwords DROP COLUMN derivative');
    expect(await DatabaseUpdateService().isDatabaseUsable(db), isFalse);
  });

  test('repair adds the missing column so the database is usable', () async {
    await db.customStatement('ALTER TABLE dpd_headwords DROP COLUMN derivative');
    await db.repairMissingColumns();
    expect(await DatabaseUpdateService().isDatabaseUsable(db), isTrue);
  });

  test('a column SQLite cannot add back leaves the database unusable', () async {
    // SQLite adds a NOT NULL column without a default only to an empty table.
    final columns = await db
        .customSelect('PRAGMA table_info(dpd_headwords)')
        .get();
    final names = columns.map((c) => '"${c.read<String>('name')}"').join(',');
    final values = columns
        .map((c) => c.read<String>('type') == 'TEXT' ? "''" : '0')
        .join(',');
    await db.customStatement(
      'INSERT INTO dpd_headwords ($names) VALUES ($values)',
    );
    await db.customStatement('ALTER TABLE dpd_headwords DROP COLUMN lemma_1');
    await db.repairMissingColumns();
    expect(await DatabaseUpdateService().isDatabaseUsable(db), isFalse);
  });
}
