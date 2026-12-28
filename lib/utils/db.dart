import 'dart:async';

import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

abstract class DatabaseHelper {
  static final _dbName = "frlite.db";
  static final _dbVersion = 7;

  static Database? _database;

  static Future<Database?> getDatabase() async {
    if (_database != null) return _database;
    String path = join(await getDatabasesPath(), _dbName);
    _database = await openDatabase(
      path,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _database;
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE sources (
        sid TEXT PRIMARY KEY,
        url TEXT NOT NULL,
        iconUrl TEXT,
        name TEXT NOT NULL,
        openTarget INTEGER NOT NULL,
        hidden INTEGER NOT NULL DEFAULT 0,
        latest INTEGER NOT NULL,
        lastTitle TEXT NOT NULL,
        lastFetched INTEGER NOT NULL DEFAULT 0,
        etag TEXT,
        lastModified TEXT,
        refreshMinutes INTEGER NOT NULL DEFAULT 10
      );
    ''');
    await db.execute('''
    CREATE TABLE items (
        iid TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        title TEXT NOT NULL,
        link TEXT NOT NULL,
        date INTEGER NOT NULL,
        content TEXT NOT NULL,
        contentText TEXT NOT NULL DEFAULT '',
        snippet TEXT NOT NULL,
        hasRead INTEGER NOT NULL,
        starred INTEGER NOT NULL,
        creator TEXT,
        thumb TEXT
      );
    ''');
    await db.execute("CREATE INDEX itemsDate ON items (date DESC);");
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute(
        "ALTER TABLE sources ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0;",
      );
    }
    if (oldVersion < 3) {
      await db.execute(
        "ALTER TABLE sources ADD COLUMN lastFetched INTEGER NOT NULL DEFAULT 0;",
      );
      await db.execute("ALTER TABLE sources ADD COLUMN etag TEXT;");
      await db.execute("ALTER TABLE sources ADD COLUMN lastModified TEXT;");
    }
    if (oldVersion < 4) {
      await db.execute(
        "ALTER TABLE sources ADD COLUMN refreshMinutes INTEGER NOT NULL DEFAULT 15;",
      );
    }
    if (oldVersion < 5) {
      // lastTitle was declared INTEGER but always stores a title string. A
      // purely numeric title (e.g. "2024") was stored as an integer and then
      // crashed RSSSource.fromMap when assigned to a String. Rebuild the table
      // with the correct type, casting existing values to TEXT.
      await db.execute('''
        CREATE TABLE sources_new (
          sid TEXT PRIMARY KEY,
          url TEXT NOT NULL,
          iconUrl TEXT,
          name TEXT NOT NULL,
          openTarget INTEGER NOT NULL,
          hidden INTEGER NOT NULL DEFAULT 0,
          latest INTEGER NOT NULL,
          lastTitle TEXT NOT NULL,
          lastFetched INTEGER NOT NULL DEFAULT 0,
          etag TEXT,
          lastModified TEXT,
          refreshMinutes INTEGER NOT NULL DEFAULT 15
        );
      ''');
      await db.execute('''
        INSERT INTO sources_new
          (sid, url, iconUrl, name, openTarget, hidden, latest, lastTitle,
           lastFetched, etag, lastModified, refreshMinutes)
        SELECT sid, url, iconUrl, name, openTarget, hidden, latest,
           CAST(lastTitle AS TEXT), lastFetched, etag, lastModified, refreshMinutes
        FROM sources;
      ''');
      await db.execute("DROP TABLE sources;");
      await db.execute("ALTER TABLE sources_new RENAME TO sources;");
    }
    if (oldVersion < 6) {
      // Full-text search used to match raw HTML, so querying "p" hit every
      // article's <p> tags. Add a plain-text column and backfill it once.
      await db.execute(
        "ALTER TABLE items ADD COLUMN contentText TEXT NOT NULL DEFAULT '';",
      );
      // Backfill in rowid pages: loading every article body into memory at
      // once could OOM on a large library during the upgrade.
      var lastRowId = 0;
      while (true) {
        final rows = await db.rawQuery(
          "SELECT rowid, iid, content FROM items WHERE rowid > ? ORDER BY rowid LIMIT 200",
          [lastRowId],
        );
        if (rows.isEmpty) break;
        final batch = db.batch();
        for (final row in rows) {
          lastRowId = row["rowid"] as int;
          batch.update(
            "items",
            {"contentText": Utils.plainText(row["content"] as String? ?? '')},
            where: "iid = ?",
            whereArgs: [row["iid"]],
          );
        }
        await batch.commit(noResult: true);
      }
    }
    if (oldVersion < 7) {
      // The default per-source fetch interval dropped from 15 to 10 minutes
      // (matches the 10-minute resume sync gate). Migrate rows still on the
      // old default so existing subscriptions refresh on the new cadence.
      await db.execute(
        "UPDATE sources SET refreshMinutes = 10 WHERE refreshMinutes = 15;",
      );
    }
  }
}
