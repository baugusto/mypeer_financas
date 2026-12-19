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

  static const _schemaVersion = 7;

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
      version: _schemaVersion,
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
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    );
    return Vault._(database);
  }

  static Future<void> _createSchema(Database db, int version) async {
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
    await _upgradeSchema(db, 1, version);
  }

  static Future<void> _upgradeSchema(Database db, int old, int version) async {
    if (old < 2 && version >= 2) await _createSyncTables(db);
    if (old < 3 && version >= 3) await _createAccountTables(db);
    if (old < 4 && version >= 4) await _createCenterTables(db);
    if (old < 5 && version >= 5) await _createCenterChanges(db);
    if (old < 6 && version >= 6) await _createEntryOptions(db);
    if (old < 7 && version >= 7) await _createEntryRevisions(db);
  }

  static Future<void> _createEntryRevisions(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE entry_revisions (
        id TEXT PRIMARY KEY NOT NULL,
        movement_id TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK(revision > 0),
        data TEXT NOT NULL,
        pending INTEGER NOT NULL CHECK(pending IN (0, 1))
      )
    ''');
    await db.execute(
      'CREATE INDEX movement_revisions ON entry_revisions(movement_id, revision, id)',
    );
  }

  static EntryRevision _decodeEntryRevision(Map<String, Object?> row) =>
      EntryRevision.fromMap(
        jsonDecode(row['data'] as String) as Map<String, Object?>,
      );

  static Future<void> _insertEntryRevision(
    DatabaseExecutor db,
    EntryRevision revision, {
    required bool pending,
  }) async {
    await db.insert('entry_revisions', {
      'id': revision.id,
      'movement_id': revision.entry.id,
      'revision': revision.revision,
      'data': jsonEncode(revision.toMap()),
      'pending': pending ? 1 : 0,
    });
  }

  Future<Ledger> readLedger() => _db.transaction((tx) async {
    final entries = (await tx.query(
      'movements',
      orderBy: 'date DESC, rowid DESC',
    )).map(Entry.fromMap).toList();
    final changes = await tx.rawQuery('''
      SELECT current.data FROM account_changes AS current
      WHERE NOT EXISTS (
        SELECT 1 FROM account_changes AS newer
        WHERE newer.account_id = current.account_id
          AND (newer.revision, newer.id) > (current.revision, current.id)
      )
    ''');
    final accounts = changes.map(_decodeAccountChange);
    final revisions = await tx.rawQuery('''
      SELECT current.data FROM entry_revisions AS current
      WHERE NOT EXISTS (
        SELECT 1 FROM entry_revisions AS newer
        WHERE newer.movement_id = current.movement_id
          AND (newer.revision, newer.id) > (current.revision, current.id)
      )
    ''');
    return Ledger(
      entries,
      entryRevisions: {
        for (final revision in revisions.map(_decodeEntryRevision))
          revision.entry.id: revision,
      },
      costCenters: await _readCenters(tx),
      categories: await _readCategories(tx),
      entryCategoryIds: {
        for (final row in await tx.query('movement_categories'))
          row['movement_id'] as String: row['category_id'] as String,
      },
      entryDefaults: await _readEntryDefaults(tx),
      accountChanges: {
        for (final change in accounts) change.account.id: change,
      },
    );
  });

  Future<void> saveCenter(CostCenter center, String? previous) =>
      _db.transaction((tx) async {
        final catalog = await _readCenters(tx);
        await _insertCenterChange(
          tx,
          catalog.revise(center, previous),
          pending: true,
        );
      });

  static Future<CenterCatalog> _readCenters(DatabaseExecutor tx) async {
    final legacy = await tx.query(
      'cost_centers',
      orderBy: 'name COLLATE NOCASE, id',
    );
    final revisions = await tx.rawQuery('''
      SELECT current.data FROM center_changes AS current
      WHERE NOT EXISTS (
        SELECT 1 FROM center_changes AS newer
        WHERE newer.center_id = current.center_id
          AND (newer.revision, newer.id) > (current.revision, current.id)
      )
      ORDER BY current.center_id
    ''');
    return CenterCatalog(
      legacy: legacy.map(CostCenter.fromMap),
      changes: {
        for (final change in revisions.map(_decodeCenterChange))
          change.center.id: change,
      },
    );
  }

  Future<void> saveAccount(FinanceAccount account, String? previous) =>
      _db.transaction((tx) async {
        final rows = await tx.query(
          'account_changes',
          columns: ['data'],
          where: 'account_id = ?',
          whereArgs: [account.id],
          orderBy: 'revision DESC, id DESC',
          limit: 1,
        );
        final latest = rows.isEmpty ? null : _decodeAccountChange(rows.single);
        if (latest?.id != previous) {
          throw const FormatException(
            'A conta mudou. Abra a configuração novamente.',
          );
        }
        final change = AccountChange(
          randomId(),
          account,
          (latest?.revision ?? 0) + 1,
        );
        await _insertAccountChange(tx, change);
        await tx.insert('account_outbox', {'id': change.id});
      });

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
          await _insertMovement(tx, entry);
          count++;
        }
        return count;
      });

  Future<void> saveEntry(Entry entry, String? categoryId) =>
      _db.transaction((tx) async {
        await _insertMovement(tx, entry);
        if (entry.type == Movement.income || entry.type == Movement.expense) {
          await _setCategory(tx, entry.id, categoryId);
          await _rememberEntry(tx, entry.center, entry.currency, entry.fx);
        }
      });

  Future<void> reviseEntry(Entry entry, String? categoryId, String? previous) =>
      _db.transaction((tx) async {
        final originals = await tx.query(
          'movements',
          where: 'id = ?',
          whereArgs: [entry.id],
        );
        if (originals.isEmpty) {
          throw const FormatException('Lançamento indisponível.');
        }
        final latest = (await tx.query(
          'entry_revisions',
          where: 'movement_id = ?',
          whereArgs: [entry.id],
          orderBy: 'revision DESC, id DESC',
          limit: 1,
        )).map(_decodeEntryRevision).firstOrNull;
        if (latest?.id != previous) {
          throw const FormatException(
            'O lançamento mudou. Abra a edição novamente.',
          );
        }
        final current = latest?.entry ?? Entry.fromMap(originals.single);
        if (jsonEncode(current.toMap()) != jsonEncode(entry.toMap())) {
          await _insertEntryRevision(
            tx,
            EntryRevision(randomId(), entry, (latest?.revision ?? 0) + 1),
            pending: true,
          );
        }
        if (entry.type == Movement.income || entry.type == Movement.expense) {
          await _setCategory(tx, entry.id, categoryId);
        }
      });

  static Future<void> _setCategory(
    DatabaseExecutor tx,
    String entryId,
    String? categoryId,
  ) async {
    final existing = await tx.query(
      'movement_categories',
      columns: ['category_id'],
      where: 'movement_id = ?',
      whereArgs: [entryId],
    );
    if (existing.firstOrNull?['category_id'] == categoryId) return;
    if (categoryId == null) {
      await tx.delete(
        'movement_categories',
        where: 'movement_id = ?',
        whereArgs: [entryId],
      );
      return;
    }
    final labels = await tx.query(
      'entry_categories',
      columns: ['id'],
      where: 'id = ? AND archived = 0',
      whereArgs: [categoryId],
    );
    if (labels.isEmpty) {
      throw const FormatException('Escolha uma categoria ativa.');
    }
    await tx.insert('movement_categories', {
      'movement_id': entryId,
      'category_id': categoryId,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _insertMovement(DatabaseExecutor tx, Entry entry) async {
    await tx.insert('movements', entry.toMap());
    await tx.insert('outbox', {
      'id': entry.id,
      'created_at': DateTime.now().toUtc().millisecondsSinceEpoch,
    });
  }

  Future<void> saveCategory(EntryCategory category) => _db.transaction((
    tx,
  ) async {
    final active = (await _readCategories(tx))
        .where((item) => !item.archived && item.id != category.id);
    if (!category.archived && active.length >= maxActiveCategories) {
      throw const FormatException('Arquive uma categoria para liberar espaço.');
    }
    if (!category.archived &&
        active.any(
          (item) => item.name.toLowerCase() == category.name.toLowerCase(),
        )) {
      throw const FormatException(
        'Já existe uma categoria ativa com esse nome.',
      );
    }
    final values = {
      'name': category.name,
      'archived': category.archived ? 1 : 0,
    };
    final updated = await tx.update(
      'entry_categories',
      values,
      where: 'id = ?',
      whereArgs: [category.id],
    );
    if (updated == 0) {
      await tx.insert('entry_categories', {'id': category.id, ...values});
    }
  });

  static Future<List<EntryCategory>> _readCategories(
    DatabaseExecutor db,
  ) async => (await db.query('entry_categories', orderBy: 'rowid'))
      .map((row) {
        return EntryCategory(
          row['id'] as String,
          row['name'] as String,
          archived: row['archived'] == 1,
        );
      })
      .toList(growable: false);

  static Future<EntryDefaults> _readEntryDefaults(DatabaseExecutor db) async {
    final values = {
      for (final row in await db.query('entry_defaults'))
        row['key'] as String: row['value'] as String,
    };
    return EntryDefaults(
      center: values['center'] ?? CostCenter.personal,
      currency: Money.values.asNameMap()[values['currency']] ?? Money.brl,
      rates: {
        for (final currency in Money.values)
          if (int.tryParse(values['fx_${currency.name}'] ?? '')
              case final int fx)
            currency: fx,
      },
    );
  }

  static Future<void> _putEntryDefault(
    DatabaseExecutor db,
    String key,
    String value,
  ) async {
    await db.insert('entry_defaults', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _rememberEntry(
    DatabaseExecutor db,
    String center,
    Money currency,
    int fx,
  ) async {
    await _putEntryDefault(db, 'center', center);
    await _putEntryDefault(db, 'currency', currency.name);
    if (currency != Money.brl) {
      await _putEntryDefault(db, 'fx_${currency.name}', fx.toString());
    }
  }

  static Future<void> _createEntryOptions(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE entry_categories (
        id TEXT PRIMARY KEY NOT NULL,
        name TEXT NOT NULL,
        archived INTEGER NOT NULL CHECK (archived IN (0, 1))
      )
    ''');
    await db.execute('''
      CREATE TABLE movement_categories (
        movement_id TEXT PRIMARY KEY NOT NULL REFERENCES movements(id),
        category_id TEXT NOT NULL REFERENCES entry_categories(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE entry_defaults (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)
    ''');
    for (final item in EntryCategory.initial) {
      await db.insert('entry_categories', {
        'id': item.id,
        'name': item.name,
        'archived': 0,
      });
    }
    // Old vaults have no explicit defaults, so seed them from saved movements.
    const manualTypes = "type IN ('income', 'expense')";
    final latest = (await db.query(
      'movements',
      columns: ['center', 'currency'],
      where: manualTypes,
      orderBy: 'rowid DESC',
      limit: 1,
    )).firstOrNull;
    if (latest == null) return;
    await _putEntryDefault(db, 'center', latest['center'] as String);
    await _putEntryDefault(db, 'currency', latest['currency'] as String);
    for (final currency in Money.values.where((item) => item != Money.brl)) {
      final recent = (await db.query(
        'movements',
        columns: ['fx'],
        where: '$manualTypes AND currency = ?',
        whereArgs: [currency.name],
        orderBy: 'rowid DESC',
        limit: 1,
      )).firstOrNull;
      if (recent != null) {
        await _putEntryDefault(
          db,
          'fx_${currency.name}',
          recent['fx'].toString(),
        );
      }
    }
  }

  Future<int> pending() async =>
      Sqflite.firstIntValue(
        await _db.rawQuery(
          'SELECT (SELECT COUNT(*) FROM outbox) + (SELECT COUNT(*) FROM account_outbox) + (SELECT COUNT(*) FROM center_outbox) + (SELECT COUNT(*) FROM center_changes WHERE pending=1) + (SELECT COUNT(*) FROM entry_revisions WHERE pending=1)',
        ),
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

  static Future<void> _createAccountTables(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE movements ADD COLUMN invoice_account TEXT');
    await db.execute('''
      CREATE TABLE account_changes (
        id TEXT PRIMARY KEY NOT NULL,
        account_id TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK (revision > 0),
        data TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX account_revisions ON account_changes(account_id, revision, id)',
    );
    await db.execute('''
      CREATE TABLE account_outbox (
        id TEXT PRIMARY KEY NOT NULL REFERENCES account_changes(id)
      )
    ''');
  }

  static Future<void> _createCenterTables(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE cost_centers (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE center_outbox (id TEXT PRIMARY KEY NOT NULL REFERENCES cost_centers(id))',
    );
  }

  static Future<void> _createCenterChanges(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE center_changes (
        id TEXT PRIMARY KEY NOT NULL,
        center_id TEXT NOT NULL,
        revision INTEGER NOT NULL CHECK (revision > 0),
        data TEXT NOT NULL,
        pending INTEGER NOT NULL CHECK (pending IN (0, 1))
      )
    ''');
    await db.execute(
      'CREATE INDEX center_revisions ON center_changes(center_id, revision, id)',
    );
  }

  static CostCenterChange _decodeCenterChange(Map<String, Object?> row) =>
      CostCenterChange.fromMap(
        jsonDecode(row['data'] as String) as Map<String, Object?>,
      );

  static Future<void> _insertCenterChange(
    DatabaseExecutor tx,
    CostCenterChange change, {
    required bool pending,
  }) async {
    await tx.insert('center_changes', {
      'id': change.id,
      'center_id': change.center.id,
      'revision': change.revision,
      'data': jsonEncode(change.toMap()),
      'pending': pending ? 1 : 0,
    });
  }

  static AccountChange _decodeAccountChange(Map<String, Object?> row) =>
      AccountChange.fromMap(
        jsonDecode(row['data'] as String) as Map<String, Object?>,
      );

  static Future<void> _insertAccountChange(
    DatabaseExecutor db,
    AccountChange change,
  ) async {
    await db.insert('account_changes', {
      'id': change.id,
      'account_id': change.account.id,
      'revision': change.revision,
      'data': jsonEncode(change.toMap()),
    });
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

  Future<List<LedgerRecord>> nextBatch() => _db.transaction((tx) async {
    final changes = await tx.rawQuery('''
      SELECT data FROM account_changes JOIN account_outbox USING(id)
      ORDER BY account_id, revision, id LIMIT 64
    ''');
    if (changes.length == 64) return changes.map(_decodeAccountChange).toList();
    final centers = await tx.rawQuery(
      'SELECT id, name FROM cost_centers JOIN center_outbox USING(id) ORDER BY id LIMIT ?',
      [64 - changes.length],
    );
    final revisions = await tx.rawQuery(
      'SELECT data FROM center_changes WHERE pending=1 ORDER BY center_id, revision, id LIMIT ?',
      [64 - changes.length - centers.length],
    );
    final entries = await tx.rawQuery(
      'SELECT movements.* FROM movements JOIN outbox USING(id) ORDER BY created_at, movements.id LIMIT ?',
      [64 - changes.length - centers.length - revisions.length],
    );
    final edits = await tx.query(
      'entry_revisions',
      columns: ['data'],
      where: 'pending = 1',
      orderBy: 'movement_id, revision, id',
      limit:
          64 -
          changes.length -
          centers.length -
          revisions.length -
          entries.length,
    );
    return [
      ...changes.map(_decodeAccountChange),
      ...centers.map(CostCenter.fromMap),
      ...revisions.map(_decodeCenterChange),
      ...entries.map(Entry.fromMap),
      ...edits.map(_decodeEntryRevision),
    ];
  });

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
      await tx.delete('account_outbox', where: 'id=?', whereArgs: [id]);
      await tx.delete('center_outbox', where: 'id=?', whereArgs: [id]);
      await tx.update(
        'center_changes',
        {'pending': 0},
        where: 'id=? AND pending=1',
        whereArgs: [id],
      );
      await _acknowledgeEntryRevision(tx, id);
    }
  });

  static Future<void> _acknowledgeEntryRevision(
    DatabaseExecutor tx,
    String id,
  ) async {
    await tx.update(
      'entry_revisions',
      {'pending': 0},
      where: 'id = ? AND pending = 1',
      whereArgs: [id],
    );
  }

  Future<void> applyRemote(List<LedgerRecord> batch) => _db.transaction((
    tx,
  ) async {
    for (final record in batch) {
      if (record is EntryRevision) {
        final rows = await tx.query(
          'entry_revisions',
          columns: ['data'],
          where: 'id = ?',
          whereArgs: [record.id],
        );
        if (rows.isEmpty) {
          await _insertEntryRevision(tx, record, pending: false);
        } else {
          if (jsonEncode(_decodeEntryRevision(rows.single).toMap()) !=
              jsonEncode(record.toMap())) {
            throw const FormatException(
              'Conflito entre revisões de lançamento.',
            );
          }
          await _acknowledgeEntryRevision(tx, record.id);
        }
        continue;
      }
      if (record is CostCenterChange) {
        final rows = await tx.query(
          'center_changes',
          columns: ['data'],
          where: 'id=?',
          whereArgs: [record.id],
        );
        if (rows.isEmpty) {
          await _insertCenterChange(tx, record, pending: false);
        } else {
          if (jsonEncode(_decodeCenterChange(rows.single).toMap()) !=
              jsonEncode(record.toMap())) {
            throw const FormatException(
              'Conflito entre revisões de centro de custo.',
            );
          }
          await tx.update(
            'center_changes',
            {'pending': 0},
            where: 'id=? AND pending=1',
            whereArgs: [record.id],
          );
        }
        continue;
      }
      if (record is CostCenter) {
        final rows = await tx.query(
          'cost_centers',
          columns: ['name'],
          where: 'id=?',
          whereArgs: [record.id],
        );
        if (rows.isEmpty) {
          await tx.insert('cost_centers', {
            'id': record.id,
            'name': record.name,
          });
        } else if (rows.single['name'] != record.name) {
          throw const FormatException('Conflito entre centros de custo.');
        }
        await tx.delete('center_outbox', where: 'id=?', whereArgs: [record.id]);
        continue;
      }
      if (record is AccountChange) {
        final rows = await tx.query(
          'account_changes',
          columns: ['data'],
          where: 'id=?',
          whereArgs: [record.id],
        );
        if (rows.isEmpty) {
          await _insertAccountChange(tx, record);
        } else if (jsonEncode(_decodeAccountChange(rows.single).toMap()) !=
            jsonEncode(record.toMap())) {
          throw const FormatException('Conflito entre revisões de conta.');
        }
        await tx.delete(
          'account_outbox',
          where: 'id=?',
          whereArgs: [record.id],
        );
        continue;
      }
      final entry = record as Entry;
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
