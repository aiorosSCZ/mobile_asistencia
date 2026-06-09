import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';

class User {
  final int id;
  final String email;
  final String name;
  final String? token;

  User({required this.id, required this.email, required this.name, this.token});
}

class AuthProvider with ChangeNotifier {
  final ApiService _apiService = ApiService();
  User? _user;
  bool _isLoading = false;
  String? _persistedRole;

  User? get user => _user;
  bool get isLoading => _isLoading;
  bool get isAuthenticated => _user != null;
  String? get persistedRole => _persistedRole;

  Future<void> tryAutoLogin(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey('token')) return;

    final token = prefs.getString('token');
    final userId = prefs.getInt('user_id');
    final email = prefs.getString('user_email');
    final name = prefs.getString('user_name');
    final role = prefs.getString('role');

    if (token != null && userId != null && email != null && name != null && role != null) {
      ApiService.setToken(token);
      _persistedRole = role;
      if (role == 'conductor') {
        _user = User(
          id: userId,
          email: email,
          name: name,
          token: token,
        );
        // Configurar Token Push (FCM) en auto-login
        try {
          FirebaseMessaging.instance.getToken().then((fcmToken) {
            if (fcmToken != null) {
              _apiService.actualizarFcmTokenCliente(userId, fcmToken);
              debugPrint("Token FCM enviado en auto-login: $fcmToken");
            }
          });
        } catch (fcmError) {
          debugPrint("Error obteniendo FCM Token en auto-login: $fcmError");
        }
      }
      notifyListeners();
    }
  }

  Future<bool> login(String email, String password) async {
    _isLoading = true;
    notifyListeners();

    try {
      final response = await _apiService.loginCliente(email, password);
      if (response.statusCode == 200) {
        final data = response.data;
        _user = User(
          id: data['user_id'],
          email: email,
          name: data['user_name'],
          token: data['access_token'],
        );
        ApiService.setToken(data['access_token']);
        
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('token', data['access_token']);
        await prefs.setInt('user_id', data['user_id']);
        await prefs.setString('user_email', email);
        await prefs.setString('user_name', data['user_name']);
        await prefs.setString('role', 'conductor');
        _persistedRole = 'conductor';

        // Configurar Token Push (FCM)
        try {
          final fcmToken = await FirebaseMessaging.instance.getToken();
          if (fcmToken != null) {
            await _apiService.actualizarFcmTokenCliente(_user!.id, fcmToken);
            debugPrint("Token FCM enviado: $fcmToken");
          }
        } catch (fcmError) {
          debugPrint("Error obteniendo FCM Token: $fcmError");
        }

        _isLoading = false;
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint("Login error detailed: $e");
    }

    _isLoading = false;
    notifyListeners();
    return false;
  }

  Future<void> persistTecnicoSession(int id, String email, String name, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', token);
    await prefs.setInt('user_id', id);
    await prefs.setString('user_email', email);
    await prefs.setString('user_name', name);
    await prefs.setString('role', 'tecnico');
    _persistedRole = 'tecnico';
    notifyListeners();
  }

  Future<void> logout() async {
    _user = null;
    _persistedRole = null;
    ApiService.clearToken();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    notifyListeners();
  }

  Future<bool> register({
    required String name,
    required String lastName,
    required String ciDni,
    required String email,
    required String password,
    required String phone,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final response = await _apiService.registerCliente(
        nombres: name,
        apellidos: lastName,
        ciDni: ciDni,
        telefono: phone,
        correo: email,
        password: password,
      );

      if (response.statusCode == 200) {
        _isLoading = false;
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint("Register error: $e");
    }
    
    _isLoading = false;
    notifyListeners();
    return false;
  }
}
