import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'dart:convert';
import 'package:uuid/uuid.dart';

class OfflineDbService {
  static final OfflineDbService _instance = OfflineDbService._internal();
  factory OfflineDbService() => _instance;
  OfflineDbService._internal();

  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    String path = join(await getDatabasesPath(), 'offline_actions.db');
    return await openDatabase(
      path,
      version: 1,
      onCreate: (Database db, int version) async {
        await db.execute('''
          CREATE TABLE offline_actions(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            uuid_offline TEXT NOT NULL,
            url TEXT NOT NULL,
            method TEXT NOT NULL,
            body TEXT,
            headers TEXT,
            created_at TEXT NOT NULL,
            status TEXT DEFAULT 'pending'
          )
        ''');
      },
    );
  }

  String generateUuid() {
    var uuid = const Uuid();
    return uuid.v4();
  }

  Future<void> saveOfflineAction(String url, String method, dynamic body, Map<String, dynamic> headers, String uuidOffline) async {
    final dbClient = await db;
    String bodyStr = '';
    if (body != null) {
       // Si es un mapa o algo serializable:
       try {
         bodyStr = jsonEncode(body);
       } catch (e) {
         // FormData no se puede serializar directo, en este proyecto se enviara simplificado o se ignorara offline
       }
    }
    String headersStr = jsonEncode(headers);
    await dbClient.insert(
      'offline_actions',
      {
        'uuid_offline': uuidOffline,
        'url': url,
        'method': method,
        'body': bodyStr,
        'headers': headersStr,
        'created_at': DateTime.now().toIso8601String(),
        'status': 'pending'
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getPendingActions() async {
    final dbClient = await db;
    return await dbClient.query('offline_actions', where: 'status = ?', whereArgs: ['pending'], orderBy: 'created_at ASC');
  }

  Future<void> markAsCompleted(String uuidOffline) async {
    final dbClient = await db;
    await dbClient.delete('offline_actions', where: 'uuid_offline = ?', whereArgs: [uuidOffline]);
  }

  Future<void> markAsError(String uuidOffline) async {
    final dbClient = await db;
    await dbClient.update('offline_actions', {'status': 'error'}, where: 'uuid_offline = ?', whereArgs: [uuidOffline]);
  }
}
