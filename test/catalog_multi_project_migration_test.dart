import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/catalog/catalog_database.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/layer_record.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'version eight keeps projects and layers when the source becomes shared',
    () async {
      final folder = await Directory.systemTemp.createTemp('studio-projects-');
      addTearDown(() => folder.delete(recursive: true));
      final path = File.fromUri(folder.uri.resolve('catalog.sqlite')).path;
      CatalogDatabase open() {
        final catalog = CatalogDatabase(databasePath: path);
        addTearDown(catalog.close);
        return catalog;
      }

      const project = {
        'project_id': 'first',
        'path_key': 'recording.mp4',
        'size_bytes': 123,
        'modified_at_us': 1000,
        'start_us': 500000,
        'end_us': 9000000,
        'crop_ratio': '9:16',
        'crop_x': .25,
        'crop_y': .75,
        'updated_at_us': 2000,
        'source_muted': 1,
      };
      final other = {...project, 'project_id': 'other', 'size_bytes': 456};
      final second = {
        ...project,
        'project_id': 'second',
        'updated_at_us': 3000,
      };
      const layer = Caption(
        id: 1,
        text: 'Title',
        start: Duration(seconds: 1),
        end: Duration(seconds: 2),
      );
      final layers = [
        encodeLayer('first', 0, layer),
        encodeLayer('first', 1, layer.copyWith(id: 2, text: 'Subtitle')),
      ];
      final legacy = open();
      await legacy.use((db) async {
        // Only the empty projects table differs from the version eight schema.
        await db.execute('DROP TABLE projects');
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
          source_muted INTEGER NOT NULL DEFAULT 0 CHECK (source_muted IN (0, 1)),
          UNIQUE (path_key, size_bytes, modified_at_us)
        )
      ''');
        await db.insert('projects', project);
        await db.insert('projects', other);
        for (final row in layers) {
          await db.insert('layers', row);
        }
        await expectLater(
          db.insert('projects', second),
          throwsA(isA<DatabaseException>()),
        );
        await db.setVersion(8);
      });
      await legacy.close();

      final upgraded = open();
      final newLayer = encodeLayer(
        'second',
        0,
        layer.copyWith(text: 'New title'),
      );
      await upgraded.use((db) async {
        expect(await db.getVersion(), 9);
        expect(await db.query('projects', orderBy: 'project_id'), [
          project,
          other,
        ]);
        expect(await db.query('layers', orderBy: 'position'), layers);
        await db.insert('projects', second);
        await db.insert('layers', newLayer);
      });
      await upgraded.close();

      await open().use((db) async {
        expect(await db.getVersion(), 9);
        expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        expect(await db.query('projects', orderBy: 'project_id'), [
          project,
          other,
          second,
        ]);
        expect(await db.query('layers', orderBy: 'project_id, position'), [
          ...layers,
          newLayer,
        ]);
        await db.delete(
          'projects',
          where: 'project_id = ?',
          whereArgs: ['first'],
        );
        expect(await db.query('layers'), [newLayer]);
      });
    },
  );
}
