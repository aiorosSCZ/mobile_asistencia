// Configuración centralizada de APIs para la App Móvil Flutter
class ApiConfig {
  // Comenta/descomenta según el entorno en el que vayas a trabajar:

  //static const String baseUrl ='http://10.0.2.2:8000'; // Desarrollo Local (Emulador Android)
  static const String baseUrl =
      'http://192.168.0.14:8000'; // Celular Físico (Reemplazar XX por la IP de tu PC en la red Wi-Fi local)
  // static const String baseUrl = 'https://backend-fastapi-su7t.onrender.com'; // Producción en Render
}
