/// 定時清掃の予定のSQLite永続化層。
///
/// 削除済みの予定（墓標）も保持する。同期で相手側の古い行が復活するのを防ぐため。
/// 画面に出すときは呼び出し側で [ScheduleEntry.deleted] を除く。
library;

import 'package:sqflite/sqflite.dart';

import '../models/schedule_entry.dart';

const _dbName = 'schedules.db';
const _dbVersion = 2;
const _table = 'schedules';

class ScheduleRepository {
  ScheduleRepository._(this._db);

  final Database _db;

  /// DBを開く。アプリ起動時に一度だけ呼ぶ。
  /// [singleInstance] を false にすると、同じパスでも別のDBとして開く
  /// （テストで複数のメモリDBを同時に使うため）。
  static Future<ScheduleRepository> open({
    DatabaseFactory? factory,
    String? path,
    bool singleInstance = true,
  }) async {
    final openDatabase = factory ?? databaseFactory;
    final db = await openDatabase.openDatabase(
      path ?? _dbName,
      options: OpenDatabaseOptions(
        version: _dbVersion,
        singleInstance: singleInstance,
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) {
            await db.execute('ALTER TABLE $_table ADD COLUMN receipt TEXT');
          }
        },
        onCreate: (db, _) => db.execute('''
          CREATE TABLE $_table (
            id       TEXT    PRIMARY KEY,
            revision INTEGER NOT NULL,
            deleted  INTEGER NOT NULL,
            enabled  INTEGER NOT NULL,
            hour     INTEGER NOT NULL,
            minute   INTEGER NOT NULL,
            weekdays TEXT    NOT NULL,
            frame_id TEXT    NOT NULL,
            receipt  TEXT,
            polygon  TEXT    NOT NULL
          )
        '''),
      ),
    );
    return ScheduleRepository._(db);
  }

  /// 墓標を含む全件を、時刻順で返す。
  Future<List<ScheduleEntry>> all() async {
    final rows = await _db.query(_table, orderBy: 'hour, minute, id');
    return rows.map(ScheduleEntry.fromMap).toList();
  }

  Future<ScheduleEntry?> get(String id) async {
    final rows = await _db.query(
      _table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : ScheduleEntry.fromMap(rows.first);
  }

  /// 同じidの行を置き換えて保存する。
  Future<void> saveAll(Iterable<ScheduleEntry> entries) async {
    final list = entries.toList();
    if (list.isEmpty) return;
    final batch = _db.batch();
    for (final entry in list) {
      batch.insert(
        _table,
        entry.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// リモート由来の行をトランザクション内で条件付き保存する。
  /// DB上の既存行がより新しい revision に進んでいれば上書きせずスキップし、
  /// 実際に保存した件数を返す。
  Future<int> saveAllIfNotOlder(Iterable<ScheduleEntry> entries) async {
    final list = entries.toList();
    if (list.isEmpty) return 0;
    return _db.transaction((txn) async {
      var stored = 0;
      for (final entry in list) {
        final rows = await txn.query(
          _table,
          where: 'id = ?',
          whereArgs: [entry.id],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final current = ScheduleEntry.fromMap(rows.first);
          if (current.revision > entry.revision) continue;
          if (current.revision == entry.revision && current == entry) continue;
        }
        await txn.insert(
          _table,
          entry.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        stored++;
      }
      return stored;
    });
  }

  /// 1件の予定をトランザクション内で読み取り・更新する（連打競合による revision 重複や墓標復活を防ぐ）。
  Future<bool> editEntry(
    String id,
    ScheduleEntry? Function(ScheduleEntry current) transform,
  ) => _db.transaction((txn) async {
    final rows = await txn.query(
      _table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    final current = ScheduleEntry.fromMap(rows.first);
    final updated = transform(current);
    if (updated == null) return false;
    await txn.insert(
      _table,
      updated.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return true;
  });

  /// 同期中に端末で編集されても、機体が受理した更新番号と表示情報だけを記録する。
  Future<void> remember(String id, ScheduleReceipt receipt) async {
    await _db.update(
      _table,
      {'receipt': receipt.encode()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> save(ScheduleEntry entry) => saveAll([entry]);

  Future<void> close() => _db.close();
}
