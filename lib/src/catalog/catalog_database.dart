import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// One connection and one operation queue for the gallery and editor.
final class CatalogDatabase {
  CatalogDatabase({this._factory, this._databasePath});

  final DatabaseFactory? _factory;
  final String? _databasePath;
  Database? _database;
  Future<void> _pending = Future<void>.value();
  Future<void>? _closing;

  static final _defaultFactory = _initializeFactory();

  static DatabaseFactory _initializeFactory() {
    sqfliteFfiInit();
    return databaseFactoryFfi;
  }

  Future<String> get path async =>
      _databasePath ?? await _defaultDatabasePath();

  Future<void> get pendingWrite => _pending;

  /// Finish the operation (including any transaction) before starting another.
  /// Nested work must use the supplied connection or transaction directly.
  Future<T> use<T>(Future<T> Function(Database) operation) {
    if (_closing != null) {
      return Future.error(StateError('The catalog is closed.'));
    }
    final result = _pending.then((_) async {
      final database = _database ??= await _open();
      return operation(database);
    });
    // Complete pending work in order and allow retries after a failed write.
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> close() => _closing ??= _pending.then((_) async {
    try {
      await _database?.close();
    } finally {
      _database = null;
    }
  });

  Future<Database> _open() async {
    return (_factory ?? _defaultFactory).openDatabase(
      await path,
      options: OpenDatabaseOptions(
        version: 10,
        singleInstance: false,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          await db.rawQuery('PRAGMA busy_timeout = 2000');
        },
        onDowngrade: (_, current, supported) => throw UnsupportedError(
          'Catalog version $current is newer than version $supported supported by this app.',
        ),
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await _createTagsSchema(db);
          if (oldVersion < 3) {
            await db.execute(
              'ALTER TABLE clips ADD COLUMN recycled_at_us INTEGER',
            );
          }
          if (oldVersion < 4) {
            await db.execute(
              'ALTER TABLE clips ADD COLUMN created_at_us INTEGER',
            );
          }
          if (oldVersion == 5) {
            await db.execute(
              'ALTER TABLE projects ADD COLUMN $_sourceMuteColumn',
            );
          }
          // Version 7 changed the layer format without changing the tables.
          if (oldVersion < 8) {
            await db.execute(
              'ALTER TABLE clips ADD COLUMN absent_since_us INTEGER',
            );
          }
          if (oldVersion < 9) {
            await _createProjectSchema(db, copyLegacy: oldVersion >= 5);
          }
          if (oldVersion < 10) {
            await db.execute('ALTER TABLE clips ADD COLUMN $_viewedColumn');
          }
        },
        onCreate: (db, _) async {
          await db.execute('''
          CREATE TABLE clips (
            id INTEGER PRIMARY KEY,
            path TEXT NOT NULL,
            path_key TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            modified_at_us INTEGER NOT NULL,
            rating INTEGER CHECK (
              rating IS NULL OR (typeof(rating) = 'integer' AND rating BETWEEN 1 AND 10)
            ),
            duration_us INTEGER NOT NULL,
            display_width INTEGER,
            display_height INTEGER,
            coded_width INTEGER,
            coded_height INTEGER,
            average_fps REAL,
            video_bitrate_bps INTEGER,
            video_codec TEXT,
            has_audio INTEGER NOT NULL CHECK (has_audio IN (0, 1)),
            rotation_degrees INTEGER NOT NULL,
            recycled_at_us INTEGER,
            created_at_us INTEGER,
            absent_since_us INTEGER,
            $_viewedColumn,
            UNIQUE (path_key, size_bytes, modified_at_us)
          )
          ''');
          await _createTagsSchema(db);
          await _createProjectSchema(db);
        },
      ),
    );
  }

  static const _viewedColumn =
      'viewed INTEGER NOT NULL DEFAULT 1 CHECK (viewed IN (0, 1))';

  static Future<void> _createTagsSchema(Database db) async {
    await db.execute('''
      CREATE TABLE tags (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        name_key TEXT NOT NULL UNIQUE
      )
    ''');
    await db.execute('''
      CREATE TABLE clip_tags (
        clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        PRIMARY KEY (clip_id, tag_id),
        UNIQUE (clip_id, position)
      )
    ''');
    await db.execute('CREATE INDEX clip_tags_by_tag ON clip_tags (tag_id)');
  }

  static const _sourceMuteColumn =
      'source_muted INTEGER NOT NULL DEFAULT 0 CHECK (source_muted IN (0, 1))';

  static Future<void> _createProjectSchema(
    Database db, {
    bool copyLegacy = false,
  }) async {
    if (copyLegacy) {
      // The old unique constraint was part of the table definition. Rebuild
      // both tables in the upgrade transaction, keeping foreign keys enabled.
      await db.execute('ALTER TABLE projects RENAME TO legacy_projects');
      await db.execute('ALTER TABLE layers RENAME TO legacy_layers');
    }
    // Projects can exist without a corresponding row in clips.
    await db.execute('''
      CREATE TABLE projects (
        project_id TEXT PRIMARY KEY NOT NULL,
        path_key TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        modified_at_us INTEGER NOT NULL,
        start_us INTEGER NOT NULL,
        end_us INTEGER,
        crop_ratio TEXT,
        crop_x REAL,
        crop_y REAL,
        updated_at_us INTEGER NOT NULL,
        $_sourceMuteColumn
      )
    ''');
    await db.execute('''
      CREATE TABLE layers (
        project_id TEXT NOT NULL REFERENCES projects(project_id) ON DELETE CASCADE,
        layer_id INTEGER NOT NULL,
        position INTEGER NOT NULL,
        kind TEXT NOT NULL,
        start_us INTEGER NOT NULL,
        end_us INTEGER NOT NULL,
        params_json TEXT NOT NULL,
        PRIMARY KEY (project_id, layer_id)
      )
    ''');
    if (copyLegacy) {
      await db.execute('''
        INSERT INTO projects
        SELECT project_id, path_key, size_bytes, modified_at_us, start_us,
               end_us, crop_ratio, crop_x, crop_y, updated_at_us, source_muted
        FROM legacy_projects
      ''');
      await db.execute('''
        INSERT INTO layers
        SELECT project_id, layer_id, position, kind, start_us, end_us, params_json
        FROM legacy_layers
      ''');
      await db.execute('DROP TABLE legacy_layers');
      await db.execute('DROP TABLE legacy_projects');
    }
    await db.execute('''
      CREATE INDEX projects_by_source ON projects (
        path_key, size_bytes, modified_at_us, updated_at_us DESC, project_id DESC
      )
    ''');
    await db.execute(
      'CREATE INDEX layers_by_position ON layers (project_id, position)',
    );
  }

  static Future<String> _defaultDatabasePath() async {
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) {
      throw const FileSystemException(
        'Local application data folder unavailable',
      );
    }
    final folder = Directory.fromUri(
      Directory(localAppData).absolute.uri.resolve('Pam%20Punk%20Studio/'),
    );
    await folder.create(recursive: true);
    return File.fromUri(folder.uri.resolve('catalog.sqlite')).path;
  }
}
