import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'ledger.dart';
import 'wire.dart';

class Vault {
  Vault._(this._db);

  static const _keyName = 'fin_sqlcipher_v1';
  static const _platform = MethodChannel('br.com.mypeer.financas/vault');
  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions.biometric(
      enforceBiometrics: true,
      requireBiometricsPerOperation: true,
      resetOnError: false,
      biometricPromptTitle: 'Desbloquear Finanças',
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.passcode,
      accessControlFlags: [AccessControlFlag.userPresence],
    ),
  );
  final Database _db;

  static Future<Vault> open() async {
    final directory = await _platform.invokeMethod<String>('vaultDirectory');
    if (directory == null || directory.isEmpty) {
      throw StateError('Cofre indisponível.');
    }
    final path = '$directory/financas.db';
    var password = await _secure.read(key: _keyName);
    if (password == null) {
      if (await File(path).exists()) {
        throw StateError('A chave deste cofre está indisponível.');
      }
      final random = Random.secure();
      final candidate = base64UrlEncode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      await _secure.write(key: _keyName, value: candidate);
      password = await _secure.read(key: _keyName);
      if (password != candidate) {
        throw StateError('A proteção do aparelho não está disponível.');
      }
    }
    if (base64Url.decode(password!).length != 32) {
      throw StateError('Chave inválida.');
    }
    final database = await openDatabase(
      path,
      password: password,
      singleInstance: false,
      version: 2,
      onConfigure: (db) async {
        final cipher = await db.rawQuery('PRAGMA cipher_version');
        if (cipher.isEmpty ||
            cipher.first.values.firstOrNull?.toString().isEmpty != false) {
          throw StateError('SQLCipher indisponível.');
        }
        await db.execute('PRAGMA temp_store = MEMORY');
        await db.execute('PRAGMA foreign_keys = ON');
        await db.execute('PRAGMA cipher_memory_security = ON');
        await db.rawQuery('PRAGMA journal_mode = WAL');
        await db.execute('PRAGMA synchronous = FULL');
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE movements (
            id TEXT PRIMARY KEY NOT NULL, date TEXT NOT NULL, description TEXT NOT NULL,
            invoice TEXT, type TEXT NOT NULL, payment TEXT NOT NULL, currency TEXT NOT NULL,
            account TEXT NOT NULL, center TEXT NOT NULL, amount INTEGER NOT NULL
              CHECK (amount > 0), fx INTEGER NOT NULL CHECK (fx > 0),
            installments INTEGER NOT NULL CHECK (installments BETWEEN 1 AND 48)
          )
        ''');
        await db.execute('CREATE INDEX movements_date ON movements(date)');
        await db.execute('''
          CREATE TABLE outbox (
            id TEXT PRIMARY KEY NOT NULL REFERENCES movements(id),
            created_at INTEGER NOT NULL
          )
        ''');
        await _createSyncTables(db);
      },
      onUpgrade: (db, old, _) async {
        if (old < 2) await _createSyncTables(db);
      },
    );
    return Vault._(database);
  }

  Future<List<Entry>> readEntries() async => (await _db.query(
    'movements',
    orderBy: 'date DESC, rowid DESC',
  )).map(Entry.fromMap).toList();

  Future<int> saveAll(List<Entry> entries, {bool importing = false}) =>
      _db.transaction((tx) async {
        var count = 0;
        for (final entry in entries) {
          if (importing) {
            final exists = await tx.query(
              'movements',
              columns: ['id'],
              where: 'id = ?',
              whereArgs: [entry.id],
              limit: 1,
            );
            if (exists.isNotEmpty) continue;
          }
          await tx.insert('movements', entry.toMap());
          await tx.insert('outbox', {
            'id': entry.id,
            'created_at': DateTime.now().toUtc().millisecondsSinceEpoch,
          });
          count++;
        }
        return count;
      });

  Future<int> pending() async =>
      Sqflite.firstIntValue(
        await _db.rawQuery('SELECT COUNT(*) FROM outbox'),
      ) ??
      0;

  Future<void> close() => _db.close();

  static Future<void> _createSyncTables(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE sync_config (id INTEGER PRIMARY KEY CHECK(id=1), secret TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE wire_cache (id TEXT PRIMARY KEY NOT NULL, envelope TEXT NOT NULL)',
    );
  }

  Future<String?> recoveryKey() async {
    final rows = await _db.query('sync_config', columns: ['secret'], limit: 1);
    return rows.firstOrNull?['secret'] as String?;
  }

  Future<void> keepRecoveryKey(String key) => _db.transaction((tx) async {
    final rows = await tx.query('sync_config', columns: ['secret'], limit: 1);
    if (rows.firstOrNull?['secret'] == key) return;
    if (rows.isNotEmpty) {
      throw StateError('O aparelho já está vinculado a outra chave.');
    }
    await tx.insert('sync_config', {'id': 1, 'secret': key});
  });

  Future<List<Entry>> nextBatch() async => (await _db.rawQuery(
    'SELECT movements.* FROM movements JOIN outbox USING(id) ORDER BY created_at, movements.id LIMIT 64',
  )).map(Entry.fromMap).toList();

  Future<Envelope?> findEnvelope(String id) async {
    final rows = await _db.query(
      'wire_cache',
      columns: ['envelope'],
      where: 'id=?',
      whereArgs: [id],
    );
    final text = rows.firstOrNull?['envelope'] as String?;
    return text == null
        ? null
        : Envelope.fromJson(jsonDecode(text) as Map<String, Object?>);
  }

  Future<void> rememberEnvelope(Envelope envelope) async {
    await _db.insert('wire_cache', {
      'id': envelope.id,
      'envelope': jsonEncode(envelope.toJson()),
    });
  }

  Future<void> acknowledge(Iterable<String> ids) => _db.transaction((tx) async {
    for (final id in ids) {
      await tx.delete('outbox', where: 'id=?', whereArgs: [id]);
    }
  });

  Future<void> applyRemote(List<Entry> batch) => _db.transaction((tx) async {
    for (final entry in batch) {
      final rows = await tx.query(
        'movements',
        where: 'id=?',
        whereArgs: [entry.id],
      );
      if (rows.isEmpty) {
        await tx.insert('movements', entry.toMap());
      } else {
        final existing = Entry.fromMap(rows.single);
        if (jsonEncode(existing.toMap()) != jsonEncode(entry.toMap())) {
          throw const FormatException(
            'Conflito entre lançamentos. Nenhum valor foi sobrescrito.',
          );
        }
      }
      await tx.delete('outbox', where: 'id=?', whereArgs: [entry.id]);
    }
  });
}
