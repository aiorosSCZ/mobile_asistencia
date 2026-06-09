// Configuración centralizada de APIs para la App Móvil Flutter
class ApiConfig {
  // Comenta/descomenta según el entorno en el que vayas a trabajar:

  // static const String baseUrl ='http://10.0.2.2:8000'; // Desarrollo Local (Emulador Android)
  // static const String baseUrl = 'http://192.168.0.14:8000'; // Celular Físico (IP Local)
  static const String baseUrl = 'https://backend-asistencia-zv0c.onrender.com'; // Producción en Render
}
