import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:dpd_flutter_app/database/database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late int signals;
  late StreamSubscription<void> sub;

  setUp(() {
    db = AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(SchemaErrorInterceptor()),
    );
    signals = 0;
    sub = schemaErrors.listen((_) => signals++);
  });

  tearDown(() async {
    await sub.cancel();
    await db.close();
  });

  test('a read of a missing column signals an outdated database', () async {
    await db.customStatement('ALTER TABLE dpd_headwords DROP COLUMN derivative');
    await expectLater(db.select(db.dpdHeadwords).get(), completes);
    await expectLater(
      (db.selectOnly(db.dpdHeadwords)
            ..addColumns(db.dpdHeadwords.$columns))
          .get(),
      throwsA(anything),
    );
    await pumpEventQueue();
    expect(signals, 1);
  });

  test('a read of a missing table signals an outdated database', () async {
    await db.customStatement('DROP TABLE dpd_roots');
    await expectLater(db.select(db.dpdRoots).get(), throwsA(anything));
    await pumpEventQueue();
    expect(signals, 1);
  });

  test('a normal read does not signal', () async {
    await db.select(db.dpdHeadwords).get();
    await pumpEventQueue();
    expect(signals, 0);
  });

  test('the signal survives the real background-thread connection', () async {
    final dir = Directory.systemTemp.createTempSync('schema_error_signal');
    addTearDown(() => dir.deleteSync(recursive: true));
    final real = AppDatabase.forTesting(
      NativeDatabase.createInBackground(
        File('${dir.path}/t.db'),
      ).interceptWith(SchemaErrorInterceptor()),
    );
    addTearDown(real.close);

    await real.customStatement('ALTER TABLE dpd_headwords DROP COLUMN derivative');
    await expectLater(
      (real.selectOnly(real.dpdHeadwords)
            ..addColumns(real.dpdHeadwords.$columns))
          .get(),
      throwsA(anything),
    );
    await pumpEventQueue();
    expect(signals, 1);
  });
}
