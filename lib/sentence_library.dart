import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'ride_settings.dart';

abstract interface class SentenceLibrary {
  Future<void> open();
  Future<int> countFor(RideSettings settings);
  Future<List<SentencePair>> readFor(RideSettings settings);
  Future<List<String>> recentSourcesFor(
    RideSettings settings, {
    int limit = 20,
  });
  Future<int> insertBatch(RideSettings settings, List<SentencePair> pairs);
  Future<int> clearFor(RideSettings settings);
  Future<void> close();
}

class SqliteSentenceLibrary implements SentenceLibrary {
  SqliteSentenceLibrary({DatabaseFactory? factory, String? databasePath})
    : _databaseFactory = factory ?? databaseFactory,
      _databasePath = databasePath;

  final DatabaseFactory _databaseFactory;
  final String? _databasePath;
  Database? _database;

  @override
  Future<void> open() async {
    if (_database != null) return;
    final dbPath =
        _databasePath ??
        path.join(await getDatabasesPath(), 'ridelingo_sentence_library.db');
    _database = await _databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE sentence_pairs (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              source_code TEXT NOT NULL,
              target_code TEXT NOT NULL,
              difficulty TEXT NOT NULL,
              source TEXT NOT NULL,
              target TEXT NOT NULL,
              source_normalized TEXT NOT NULL,
              created_at TEXT NOT NULL,
              UNIQUE (source_code, target_code, difficulty, source_normalized)
            )
          ''');
          await db.execute('''
            CREATE INDEX sentence_pairs_combination
            ON sentence_pairs (source_code, target_code, difficulty, id)
          ''');
        },
      ),
    );
  }

  @override
  Future<int> countFor(RideSettings settings) async {
    final database = _requireDatabase();
    final rows = await database.rawQuery('''
      SELECT COUNT(*) AS sentence_count
      FROM sentence_pairs
      WHERE source_code = ? AND target_code = ? AND difficulty = ?
      ''', _combination(settings));
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  @override
  Future<List<SentencePair>> readFor(RideSettings settings) async {
    final rows = await _requireDatabase().query(
      'sentence_pairs',
      columns: const ['source', 'target'],
      where: 'source_code = ? AND target_code = ? AND difficulty = ?',
      whereArgs: _combination(settings),
      orderBy: 'id ASC',
    );
    return rows
        .map(
          (row) => SentencePair(
            source: row['source']! as String,
            target: row['target']! as String,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<List<String>> recentSourcesFor(
    RideSettings settings, {
    int limit = 20,
  }) async {
    final rows = await _requireDatabase().query(
      'sentence_pairs',
      columns: const ['source'],
      where: 'source_code = ? AND target_code = ? AND difficulty = ?',
      whereArgs: _combination(settings),
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows.map((row) => row['source']! as String).toList();
  }

  @override
  Future<int> insertBatch(
    RideSettings settings,
    List<SentencePair> pairs,
  ) async {
    final database = _requireDatabase();
    return database.transaction((transaction) async {
      final before =
          Sqflite.firstIntValue(
            await transaction.rawQuery('''
            SELECT COUNT(*) AS sentence_count
            FROM sentence_pairs
            WHERE source_code = ? AND target_code = ? AND difficulty = ?
            ''', _combination(settings)),
          ) ??
          0;
      for (final pair in pairs) {
        await transaction.insert('sentence_pairs', {
          'source_code': settings.sourceCode,
          'target_code': settings.targetCode,
          'difficulty': settings.level,
          'source': pair.source.trim(),
          'target': pair.target.trim(),
          'source_normalized': _normalize(pair.source),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      final after =
          Sqflite.firstIntValue(
            await transaction.rawQuery('''
            SELECT COUNT(*) AS sentence_count
            FROM sentence_pairs
            WHERE source_code = ? AND target_code = ? AND difficulty = ?
            ''', _combination(settings)),
          ) ??
          0;
      return after - before;
    });
  }

  @override
  Future<int> clearFor(RideSettings settings) => _requireDatabase().delete(
    'sentence_pairs',
    where: 'source_code = ? AND target_code = ? AND difficulty = ?',
    whereArgs: _combination(settings),
  );

  List<Object> _combination(RideSettings settings) => [
    settings.sourceCode,
    settings.targetCode,
    settings.level,
  ];

  String _normalize(String source) =>
      source.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Database _requireDatabase() {
    final database = _database;
    if (database == null) {
      throw StateError('Sentence library must be opened before it is used.');
    }
    return database;
  }

  @override
  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}
