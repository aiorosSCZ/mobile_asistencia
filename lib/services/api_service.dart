import 'package:dio/dio.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'offline_db_service.dart';
import '../config/api_config.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;

  static String? _token;

  static void setToken(String token) {
    _token = token;
  }

  static void clearToken() {
    _token = null;
  }

  final Dio _dio = Dio(BaseOptions(
    baseUrl: ApiConfig.baseUrl, 
    connectTimeout: const Duration(seconds: 45),
    receiveTimeout: const Duration(seconds: 45),
  ));

  ApiService._internal() {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (_token != null) {
          options.headers['Authorization'] = 'Bearer $_token';
        }
        final connectivityResult = await Connectivity().checkConnectivity();
        bool isOffline = connectivityResult.contains(ConnectivityResult.none);
        
        if (isOffline && ['POST', 'PUT', 'PATCH', 'DELETE'].contains(options.method)) {
          final offlineDb = OfflineDbService();
          String uuidOffline = offlineDb.generateUuid();
          
          dynamic bodyData = options.data;
          dynamic dbBody = bodyData;
          if (bodyData is Map<String, dynamic>) {
             bodyData['uuid_offline'] = uuidOffline;
             options.data = bodyData;
             dbBody = bodyData;
          } else if (bodyData is FormData) {
             bodyData.fields.add(MapEntry('uuid_offline', uuidOffline));
             Map<String, dynamic> simplifiedBody = {};
             for (var field in bodyData.fields) {
               simplifiedBody[field.key] = field.value;
             }
             dbBody = simplifiedBody;
          }
          
          await offlineDb.saveOfflineAction(
            options.path, 
            options.method, 
            dbBody, 
            options.headers, 
            uuidOffline
          );
          
          return handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'detail': 'Guardado offline', 'uuid_offline': uuidOffline},
          ));
        }
        return handler.next(options);
      },
      onError: (DioException e, handler) async {
        if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.unknown) {
           if (['POST', 'PUT', 'PATCH', 'DELETE'].contains(e.requestOptions.method)) {
             final offlineDb = OfflineDbService();
             String uuidOffline = offlineDb.generateUuid();
             
             dynamic bodyData = e.requestOptions.data;
             dynamic dbBody = bodyData;
             if (bodyData is Map<String, dynamic>) {
               bodyData['uuid_offline'] = uuidOffline;
               dbBody = bodyData;
             } else if (bodyData is FormData) {
               Map<String, dynamic> simplifiedBody = {};
               for (var field in bodyData.fields) {
                 simplifiedBody[field.key] = field.value;
               }
               simplifiedBody['uuid_offline'] = uuidOffline;
               dbBody = simplifiedBody;
             }
             
             await offlineDb.saveOfflineAction(
               e.requestOptions.path, 
               e.requestOptions.method, 
               dbBody, 
               e.requestOptions.headers, 
               uuidOffline
             );
             
             return handler.resolve(Response(
               requestOptions: e.requestOptions,
               statusCode: 200,
               data: {'detail': 'Guardado offline', 'uuid_offline': uuidOffline},
             ));
           }
        }
        return handler.next(e);
      }
    ));
  }

  // --- Clientes ---

  Future<Response> actualizarFcmTokenCliente(int idCliente, String token) async {
    return await _dio.post('/api/clientes/$idCliente/fcm-token', data: {
      'fcm_token': token
    });
  }

  Future<Response> actualizarFcmTokenTecnico(int idTecnico, String token) async {
    return await _dio.post('/api/talleres/tecnicos/$idTecnico/fcm-token', data: {
      'fcm_token': token
    });
  }

  Future<Response> loginCliente(String correo, String password) async {
    return await _dio.post('/api/clientes/login', data: {
      'correo': correo,
      'password': password,
    });
  }

  Future<Response> registerCliente({
    required String nombres,
    required String apellidos,
    required String ciDni,
    required String telefono,
    required String correo,
    required String password,
  }) async {
    return await _dio.post('/api/clientes/', data: {
      'nombres': nombres,
      'apellidos': apellidos,
      'ci_dni': ciDni,
      'telefono': telefono,
      'correo': correo,
      'password': password,
    });
  }

  // --- Talleres ---

  Future<Response> loginTaller(String correo, String password) async {
    return await _dio.post('/api/talleres/login', data: {
      'correo': correo,
      'password': password,
    });
  }

  Future<Response> registerTaller(Map<String, dynamic> data) async {
    return await _dio.post('/api/talleres/', data: data);
  }

  Future<Response> loginTecnico(String correo, String password) async {
    return await _dio.post('/api/talleres/tecnicos/login', data: {
      'correo': correo,
      'password': password,
    });
  }
  Future<Response> reportarIncidente({
    required int idCliente,
    required int idVehiculo,
    required double latitud,
    required double longitud,
    String? descripcion,
    String? audioPath,
    String? fotoPath,
  }) async {
    FormData formData = FormData.fromMap({
      'id_cliente': idCliente,
      'id_vehiculo': idVehiculo,
      'ubicacion_latitud': latitud,
      'ubicacion_longitud': longitud,
      'descripcion_manual': descripcion ?? '',
    });

    if (audioPath != null && audioPath.isNotEmpty) {
      formData.files.add(MapEntry(
        'audio',
        await MultipartFile.fromFile(audioPath, filename: 'audio.m4a'),
      ));
    }

    if (fotoPath != null && fotoPath.isNotEmpty) {
      formData.files.add(MapEntry(
        'foto',
        await MultipartFile.fromFile(fotoPath, filename: 'foto.jpg'),
      ));
    }

    return await _dio.post('/api/incidentes/reportar', data: formData);
  }
  Future<Response> cambiarPasswordTecnico(int idTecnico, String newPassword) async {
    return await _dio.post('/api/talleres/tecnicos/$idTecnico/cambiar-password', data: {
      'new_password': newPassword,
    });
  }

  Future<Response> getIncidente(int idIncidente) async {
    return await _dio.get('/api/incidentes/$idIncidente');
  }

  // --- Recuperación de Contraseña ---

  Future<Response> recuperarPassword(String correo) async {
    return await _dio.post('/api/auth/forgot-password', data: {
      'correo': correo,
    });
  }

  Future<Response> verificarToken(String correo, String token) async {
    return await _dio.post('/api/auth/verify-token', data: {
      'correo': correo,
      'token': token,
    });
  }

  Future<Response> resetPassword(String correo, String token, String nuevaPassword) async {
    return await _dio.post('/api/auth/reset-password', data: {
      'correo': correo,
      'token': token,
      'nueva_password': nuevaPassword,
    });
  }

  Future<Response> calificarAsistencia(int idIncidente, int puntuacion, String? comentario) async {
    return await _dio.post('/api/incidentes/$idIncidente/calificar', data: {
      'puntuacion': puntuacion,
      'comentario': comentario ?? '',
    });
  }

  Future<Response> getTecnicoTrabajos(int idTecnico) async {
    return await _dio.get('/api/talleres/tecnicos/$idTecnico/trabajos');
  }

  Future<Response> getTecnicoPerfil(int idTecnico) async {
    return await _dio.get('/api/talleres/tecnicos/$idTecnico');
  }

  Future<Response> actualizarUbicacionTecnico(int idTecnico, double lat, double lng) async {
    return await _dio.post('/api/talleres/tecnicos/$idTecnico/ubicacion', data: {
      'latitud': lat,
      'longitud': lng,
    });
  }

  Future<Response> actualizarEstadoIncidente(int idIncidente, String estado) async {
    return await _dio.post('/api/incidentes/$idIncidente/estado', data: {
      'estado': estado,
    });
  }

  Future<Response> ajustarCostoAsistencia(int idAsistencia, double montoAdicional, String motivoAdicional) async {
    return await _dio.post('/api/incidentes/asistencias/$idAsistencia/ajustar-costo', data: {
      'monto_adicional': montoAdicional,
      'motivo_adicional': motivoAdicional,
    });
  }

  Future<Response> tecnicoAceptaServicio(int idIncidente) async {
    return await _dio.post('/api/incidentes/$idIncidente/tecnico-acepta');
  }

  Future<Response> getIncidenteTracking(int idIncidente) async {
    return await _dio.get('/api/incidentes/$idIncidente/tracking');
  }

  Future<Response> getVehiculos(int idCliente) async {
    return await _dio.get('/api/clientes/$idCliente/vehiculos');
  }

  Future<Response> registrarVehiculo(int idCliente, Map<String, dynamic> vehiculo) async {
    return await _dio.post('/api/clientes/$idCliente/vehiculos', data: vehiculo);
  }

  Future<Response> getHistorialPagos(int idCliente) async {
    return await _dio.get('/api/pagos/cliente/$idCliente');
  }

  // --- Cotizaciones ---

  Future<Response> getCotizaciones(int idIncidente) async {
    return await _dio.get('/api/incidentes/$idIncidente/cotizaciones');
  }

  Future<Response> aceptarCotizacion(int idIncidente, int idCotizacion) async {
    return await _dio.post('/api/incidentes/$idIncidente/cotizaciones/$idCotizacion/aceptar');
  }

  Future<Response> rechazarCotizacion(int idIncidente, int idCotizacion) async {
    return await _dio.post('/api/incidentes/$idIncidente/cotizaciones/$idCotizacion/rechazar');
  }

  Future<Response> cancelarIncidente(int idIncidente, String motivo) async {
    return await _dio.post('/api/incidentes/$idIncidente/cancelar', data: {
      'motivo_cancelacion': motivo,
    });
  }

  Future<Response> getIncidentes() async {
    return await _dio.get('/api/incidentes/');
  }

  // --- Traslados y Remolques ---

  Future<Response> registrarVeredictoTraslado(int idAsistencia, String diagnostico, String motivo) async {
    return await _dio.post('/api/incidentes/asistencias/$idAsistencia/veredicto-traslado', data: {
      'diagnostico': diagnostico,
      'motivo': motivo,
    });
  }

  Future<Response> seleccionarDestino(int idAsistencia, String destino, String? direccionDestino) async {
    return await _dio.post('/api/incidentes/asistencias/$idAsistencia/destino', data: {
      'destino': destino,
      'direccion_destino': direccionDestino ?? '',
    });
  }

  Future<Response> finalizarEnCasa(int idAsistencia) async {
    return await _dio.post('/api/incidentes/asistencias/$idAsistencia/finalizar-en-casa');
  }

  Future<Response> finalizarEnTaller(int idAsistencia) async {
    return await _dio.post('/api/incidentes/asistencias/$idAsistencia/finalizar-en-taller');
  }

  // --- Reparaciones Físicas en Taller (Fase 3) ---

  Future<Response> getOrdenesTaller() async {
    return await _dio.get('/api/reparaciones/ordenes');
  }

  Future<Response> getOrdenTaller(int idOrden) async {
    return await _dio.get('/api/reparaciones/ordenes/$idOrden');
  }

  Future<Response> getPresupuestosOrden(int idOrden) async {
    return await _dio.get('/api/reparaciones/ordenes/$idOrden/presupuestos');
  }

  Future<Response> aprobarPresupuesto(int idPresupuesto, List<Map<String, dynamic>> grupos) async {
    return await _dio.put('/api/reparaciones/presupuestos/$idPresupuesto/aprobar', data: {
      'grupos': grupos,
    });
  }

  Future<Response> getBitacoraOrden(int idOrden) async {
    return await _dio.get('/api/reparaciones/ordenes/$idOrden/bitacora');
  }

  Future<Response> pagarReparacion(int idOrden, String metodoPago) async {
    return await _dio.post('/api/pagos/reparacion', data: {
      'id_orden': idOrden,
      'metodo_pago': metodoPago,
    });
  }

  Future<Response> crearIntentoPago(int idIncidente, int monto) async {
    return await _dio.post('/api/pagos/crear-intento', data: {
      'id_incidente': idIncidente,
      'monto': monto,
    });
  }

  Future<Response> confirmarPago(int idIncidente, String paymentIntentId) async {
    return await _dio.post('/api/pagos/confirmar-pago', data: {
      'id_incidente': idIncidente,
      'payment_intent_id': paymentIntentId,
    });
  }
}
