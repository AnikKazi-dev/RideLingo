import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:ridelingo/ride_settings.dart';
import 'package:ridelingo/sentence_library.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test(
    'deduplicates within a bank and clears only the selected combination',
    () async {
      final library = SqliteSentenceLibrary(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await library.open();

      const englishGermanA1 = RideSettings(
        sourceCode: 'en-US',
        targetCode: 'de-DE',
        level: 'A1-A2',
      );
      const germanEnglishA1 = RideSettings(
        sourceCode: 'de-DE',
        targetCode: 'en-US',
        level: 'A1-A2',
      );
      const englishGermanB1 = RideSettings(
        sourceCode: 'en-US',
        targetCode: 'de-DE',
        level: 'B1-B2',
      );
      const hello = SentencePair(source: 'Hello there', target: 'Hallo');

      try {
        expect(
          await library.insertBatch(englishGermanA1, const [
            hello,
            SentencePair(
              source: '  HELLO   THERE ',
              target: 'Hallo noch einmal',
            ),
            SentencePair(source: 'Good morning', target: 'Guten Morgen'),
          ]),
          2,
        );
        await library.insertBatch(germanEnglishA1, const [
          SentencePair(source: 'Guten Morgen', target: 'Good morning'),
        ]);
        await library.insertBatch(englishGermanB1, const [
          SentencePair(
            source: 'Although it rained',
            target: 'Obwohl es regnete',
          ),
        ]);

        expect(await library.countFor(englishGermanA1), 2);
        expect(await library.countFor(germanEnglishA1), 1);
        expect(await library.countFor(englishGermanB1), 1);

        expect(await library.clearFor(englishGermanA1), 2);
        expect(await library.countFor(englishGermanA1), 0);
        expect(await library.countFor(germanEnglishA1), 1);
        expect(await library.countFor(englishGermanB1), 1);
      } finally {
        await library.close();
      }
    },
  );

  test('each additional batch appends to the selected bank', () async {
    final library = SqliteSentenceLibrary(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    await library.open();
    const settings = RideSettings();
    final firstBatch = List.generate(
      50,
      (index) => SentencePair(
        source: 'First batch sentence $index',
        target: 'First batch translation $index',
      ),
    );
    final secondBatch = List.generate(
      50,
      (index) => SentencePair(
        source: 'Second batch sentence $index',
        target: 'Second batch translation $index',
      ),
    );

    try {
      expect(await library.insertBatch(settings, firstBatch), 50);
      expect(await library.insertBatch(settings, secondBatch), 50);
      expect(await library.countFor(settings), 100);
      expect(await library.readFor(settings), hasLength(100));
    } finally {
      await library.close();
    }
  });

  test('saved pairs remain available after reopening the database', () async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'ridelingo-sentence-bank-',
    );
    final databasePath = path.join(temporaryDirectory.path, 'library.db');
    const settings = RideSettings();
    final firstOpen = SqliteSentenceLibrary(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
    );
    SqliteSentenceLibrary? secondOpen;

    try {
      await firstOpen.open();
      await firstOpen.insertBatch(settings, const [
        SentencePair(source: 'Good evening', target: 'Guten Abend'),
      ]);
      await firstOpen.close();

      secondOpen = SqliteSentenceLibrary(
        factory: databaseFactoryFfi,
        databasePath: databasePath,
      );
      await secondOpen.open();
      expect(await secondOpen.countFor(settings), 1);
      expect(
        (await secondOpen.readFor(settings)).single.source,
        'Good evening',
      );
    } finally {
      await firstOpen.close();
      await secondOpen?.close();
      await temporaryDirectory.delete(recursive: true);
    }
  });
}
