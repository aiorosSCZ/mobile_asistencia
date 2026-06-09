import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../theme.dart';
import '../services/api_service.dart';
import 'package:url_launcher/url_launcher.dart';

class MechanicJobDetailsPage extends StatefulWidget {
  const MechanicJobDetailsPage({super.key});

  @override
  State<MechanicJobDetailsPage> createState() => _MechanicJobDetailsPageState();
}

class _MechanicJobDetailsPageState extends State<MechanicJobDetailsPage> {
  LatLng _clientPosition = const LatLng(-16.5000, -68.1500); // Simulada
  bool _loadingLocation = true;
  String _currentState = "Asignado"; // Asignado, En camino, Atendiendo, Finalizado
  final ApiService _apiService = ApiService();
  bool _argsLoaded = false;
  StreamSubscription<RemoteMessage>? _fcmSubscription;
  String? _observaciones;

  GoogleMapController? _mapController;
  LatLng? _technicianPosition;
  LatLng? _courtesyPosition;
  StreamSubscription<Position>? _positionStreamSubscription;
  final Set<Polyline> _polylines = {};
  double? _routeDistanceKm;
  int? _routeDurationMin;

  @override
  void initState() {
    super.initState();
    // Escuchar notificaciones en primer plano para actualizar en tiempo real
    _fcmSubscription = FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint("Notificación push recibida (Técnico Detalle) - Actualizando estado de trabajo...");
      final Map<String, dynamic>? args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      final int? idIncInt = args?['id_incidente'];
      if (idIncInt != null) {
        _fetchLatestJobState(idIncInt);
      }
    });
    _requestLocationPermissions();
  }

  @override
  void dispose() {
    _fcmSubscription?.cancel();
    _positionStreamSubscription?.cancel();
    super.dispose();
  }

  Future<void> _fetchLatestJobState(int? idIncidente) async {
    if (idIncidente != null) {
      try {
        final response = await _apiService.getIncidenteTracking(idIncidente);
        if (response.statusCode == 200) {
          final data = response.data;
          if (mounted) {
            setState(() {
              _currentState = data['estado'] ?? 'Asignado';
              if (_currentState == "Aceptado") {
                _currentState = "Asignado";
              }
              _observaciones = data['observaciones_tecnico'];
            });
            _updateCourtesyPositionAndRoute();
          }
        }
      } catch (e) {
        debugPrint("Error fetching latest job state: $e");
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_argsLoaded) {
      final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      if (args != null) {
        final double? lat = args['lat'];
        final double? lng = args['lng'];
        if (lat != null && lng != null) {
          _clientPosition = LatLng(lat, lng);
        }
        if (args['estado'] != null) {
          _currentState = args['estado'] == "Aceptado" ? "Asignado" : args['estado'];
        }
        _observaciones = args['observaciones_tecnico'] ?? args['observaciones'];
        _updateCourtesyPositionAndRoute();
        final int? idIncInt = args['id_incidente'];
        if (idIncInt != null) {
          _fetchLatestJobState(idIncInt);
        }
      }
      _argsLoaded = true;
      _getUserLocation();
    }
  }

  Future<void> _getUserLocation() async {
    try {
      if (_clientPosition.latitude == -16.5000) {
        Position position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        );
        if (mounted) {
          setState(() {
            _clientPosition = LatLng(position.latitude + 0.01, position.longitude + 0.01);
            _loadingLocation = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _loadingLocation = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingLocation = false);
      }
    }
  }

  LatLng? _extractLatLng(String? text) {
    if (text == null) return null;
    final regex = RegExp(r'https://maps\.google\.com/\?q=(-?\d+\.\d+),(-?\d+\.\d+)');
    final match = regex.firstMatch(text);
    if (match != null && match.groupCount >= 2) {
      final lat = double.tryParse(match.group(1) ?? '');
      final lng = double.tryParse(match.group(2) ?? '');
      if (lat != null && lng != null) {
        return LatLng(lat, lng);
      }
    }
    return null;
  }

  void _updateCourtesyPositionAndRoute() {
    if (_observaciones != null) {
      final latLng = _extractLatLng(_observaciones);
      if (latLng != null) {
        setState(() {
          _courtesyPosition = latLng;
        });
        _calculateRoute();
      }
    }
  }

  Future<void> _requestLocationPermissions() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
      _startGpsTracking();
    }
  }

  void _startGpsTracking() {
    _positionStreamSubscription = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,
      ),
    ).listen((Position position) {
      if (mounted) {
        setState(() {
          _technicianPosition = LatLng(position.latitude, position.longitude);
        });
        _updateRouteAndLocationOnServer(position);
      }
    });
  }

  Future<void> _updateRouteAndLocationOnServer(Position position) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final idTecnico = prefs.getInt('user_id');
      if (idTecnico != null) {
        await _apiService.actualizarUbicacionTecnico(
          idTecnico,
          position.latitude,
          position.longitude,
        );
      }
    } catch (e) {
      debugPrint("Error updating technician location on server: $e");
    }
    _calculateRoute();
  }

  void _calculateRoute() {
    if (_technicianPosition == null) return;
    LatLng target = _courtesyPosition ?? _clientPosition;
    _fetchRoute(_technicianPosition!, target);
  }

  Future<void> _fetchRoute(LatLng start, LatLng end) async {
    try {
      final url = Uri.parse(
        'http://router.project-osrm.org/route/v1/driving/${start.longitude},${start.latitude};${end.longitude},${end.latitude}?overview=full&geometries=geojson'
      );
      final response = await http.get(url);
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final routes = data['routes'] as List;
        if (routes.isNotEmpty) {
          final route = routes[0];
          final geometry = route['geometry'];
          final coordinates = geometry['coordinates'] as List;
          
          final distance = (route['distance'] as num).toDouble() / 1000.0;
          final duration = (route['duration'] as num).toDouble() / 60.0;
          
          final List<LatLng> points = coordinates.map((coord) {
            final lng = (coord[0] as num).toDouble();
            final lat = (coord[1] as num).toDouble();
            return LatLng(lat, lng);
          }).toList();
          
          if (mounted) {
            setState(() {
              _routeDistanceKm = distance;
              _routeDurationMin = duration.round();
              _polylines.clear();
              _polylines.add(
                Polyline(
                  polylineId: const PolylineId('route'),
                  points: points,
                  color: AppTheme.primaryBlue,
                  width: 5,
                ),
              );
            });
            _fitRouteBounds(start, end);
          }
        }
      }
    } catch (e) {
      debugPrint("Error fetching route from OSRM: $e");
      if (mounted) {
        setState(() {
          _routeDistanceKm = Geolocator.distanceBetween(start.latitude, start.longitude, end.latitude, end.longitude) / 1000.0;
          _routeDurationMin = ((_routeDistanceKm! / 30.0) * 60.0).round();
          _polylines.clear();
          _polylines.add(
            Polyline(
              polylineId: const PolylineId('route'),
              points: [start, end],
              color: AppTheme.primaryBlue,
              width: 5,
            ),
          );
        });
      }
    }
  }

  void _fitRouteBounds(LatLng start, LatLng end) {
    if (_mapController == null) return;
    double minLat = start.latitude < end.latitude ? start.latitude : end.latitude;
    double maxLat = start.latitude > end.latitude ? start.latitude : end.latitude;
    double minLng = start.longitude < end.longitude ? start.longitude : end.longitude;
    double maxLng = start.longitude > end.longitude ? start.longitude : end.longitude;
    
    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        60.0,
      ),
    );
  }

  void _updateState(int? idIncidente) async {
    if (_currentState == "Completado") {
      if (mounted) Navigator.pop(context);
      return;
    }

    setState(() => _loadingLocation = true);

    if (_currentState == "Por Pagar") {
      // Validar si el cliente ya pagó
      try {
        if (idIncidente != null) {
          final trackResp = await _apiService.getIncidenteTracking(idIncidente);
          if (trackResp.statusCode == 200) {
            final data = trackResp.data;
            bool pagoHecho = data['pago_completado'] ?? false;
            if (!pagoHecho) {
              if (!mounted) return;
              setState(() => _loadingLocation = false);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text("⚠️ Pago Pendiente: El cliente aún no ha pagado. Pídele que realice el pago en su app móvil."),
                  backgroundColor: Colors.orangeAccent,
                )
              );
              return; // Bloquear la finalización
            }
          }
        }
      } catch (e) {
        debugPrint("Error validando pago: $e");
      }
    }

    String nuevoEstado = "Asignado";
    if (_currentState == "Asignado") {
      nuevoEstado = "En Camino";
    } else if (_currentState == "En Camino" || _currentState == "En camino") {
      nuevoEstado = "Atendido";
    } else if (_currentState == "Atendido") {
      nuevoEstado = "Por Pagar";
    } else if (_currentState == "Por Pagar") {
      nuevoEstado = "Completado";
    }

    try {
      if (idIncidente != null) {
        if (_currentState == "Asignado") {
          await _apiService.tecnicoAceptaServicio(idIncidente);
        } else {
          await _apiService.actualizarEstadoIncidente(idIncidente, nuevoEstado);
        }
      }
    } catch (e) {
      debugPrint("Error al actualizar estado en el backend: $e");
    }

    if (!mounted) return;

    setState(() {
      _currentState = nuevoEstado;
      _loadingLocation = false;
    });

    if (_currentState == "Completado") {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Servicio finalizado exitosamente."),
          backgroundColor: AppTheme.secondaryGreen,
        )
      );
      Navigator.pop(context);
    }
  }

  String? _extractMapUrl(String? text) {
    if (text == null) return null;
    final regex = RegExp(r'(https://maps\.google\.com/\?q=[^\s)]+)');
    final match = regex.firstMatch(text);
    return match?.group(0);
  }

  Set<Marker> _buildMarkers(String cliente) {
    final Set<Marker> markers = {};
    markers.add(
      Marker(
        markerId: const MarkerId('cliente_pos'),
        position: _clientPosition,
        infoWindow: InfoWindow(title: "Cliente: $cliente"),
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
      ),
    );

    if (_technicianPosition != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('technician_pos'),
          position: _technicianPosition!,
          infoWindow: const InfoWindow(title: "Mi Ubicación (Técnico)"),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueBlue),
        ),
      );
    }

    if (_courtesyPosition != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('courtesy_pos'),
          position: _courtesyPosition!,
          infoWindow: const InfoWindow(title: "Destino de Cortesía"),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
        ),
      );
    }

    return markers;
  }

  @override
  Widget build(BuildContext context) {
    // Obtener argumentos si se pasaron
    final Map<String, dynamic>? args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
    final cliente = args?['cliente'] ?? "Carlos Mendoza";
    final vehiculo = args?['vehiculo'] ?? "Toyota Corolla (Blanco)";
    final problema = args?['problema'] ?? "Batería muerta / No arranca";
    final idIncidente = args?['id'] ?? "INC-104";
    final int? idIncInt = args?['id_incidente'];
    final int? idAsistencia = args?['id_asistencia'];

    return Scaffold(
      body: Stack(
        children: [
          // Mapa
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: _clientPosition,
                zoom: 14.0,
              ),
              myLocationEnabled: true,
              zoomControlsEnabled: false,
              markers: _buildMarkers(cliente),
              polylines: _polylines,
              onMapCreated: (controller) {
                _mapController = controller;
              },
            ),
          ),

          if (_routeDistanceKm != null && _routeDurationMin != null)
            Positioned(
              top: 110,
              left: 20,
              right: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [
                    BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 4))
                  ],
                  border: Border.all(color: AppTheme.primaryBlue.withOpacity(0.15)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryBlue.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.navigation_rounded, color: AppTheme.primaryBlue),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _courtesyPosition != null ? "Ruta a Destino de Cortesía" : "Ruta al Cliente",
                            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "Distancia: ${_routeDistanceKm!.toStringAsFixed(1)} km  •  ETA: $_routeDurationMin min",
                            style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          if (_loadingLocation)
            const Center(child: CircularProgressIndicator(color: AppTheme.primaryBlue)),

          // Back Button
          Positioned(
            top: 50,
            left: 20,
            child: Container(
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppTheme.textDark),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),

          // Tarjeta inferior de gestión deslizable (Estilo Yango/Uber)
          DraggableScrollableSheet(
            initialChildSize: 0.35,
            minChildSize: 0.15,
            maxChildSize: 0.85,
            builder: (BuildContext context, ScrollController scrollController) {
              return Container(
                decoration: const BoxDecoration(
                  color: AppTheme.bgLight,
                  borderRadius: BorderRadius.only(topLeft: Radius.circular(32), topRight: Radius.circular(32)),
                  boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 20, offset: Offset(0, -5))],
                ),
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  children: [
                    // Indicador de deslizamiento (Grab Handle)
                    Center(
                      child: Container(
                        width: 40,
                        height: 5,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          idIncidente,
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.primaryBlue),
                        ),
                        _buildStatusBadge(),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(cliente, style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.bold)),
                    Text(vehiculo, style: GoogleFonts.inter(fontSize: 14, color: AppTheme.textGray)),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: AppTheme.emergencyRed),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(problema, style: GoogleFonts.inter(fontSize: 14, color: AppTheme.textDark)),
                          )
                        ],
                      ),
                    ),
                    if (_observaciones != null && _observaciones!.contains("Destino seleccionado")) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlue.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.2)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.pin_drop_rounded, color: AppTheme.primaryBlue),
                                const SizedBox(width: 8),
                                Text(
                                  "Destino de Traslado / Cortesía:",
                                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _observaciones!.substring(_observaciones!.indexOf("Destino seleccionado")),
                              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textDark),
                            ),
                            Builder(
                              builder: (context) {
                                final mapUrl = _extractMapUrl(_observaciones);
                                if (mapUrl != null) {
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: ElevatedButton.icon(
                                      onPressed: () {
                                        _calculateRoute();
                                        if (_technicianPosition != null) {
                                          _fitRouteBounds(_technicianPosition!, _courtesyPosition ?? _clientPosition);
                                        } else {
                                          _mapController?.animateCamera(
                                            CameraUpdate.newLatLngZoom(_courtesyPosition ?? _clientPosition, 15),
                                          );
                                        }
                                      },
                                      icon: const Icon(Icons.navigation_rounded, size: 16),
                                      label: const Text("Centrar Navegación Interna"),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.primaryBlue,
                                        foregroundColor: Colors.white,
                                        minimumSize: const Size(double.infinity, 36),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      ),
                                    ),
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    _buildActionButton(idIncInt, idAsistencia),
                  ],
                ),
              );
            },
          )
        ],
      ),
    );
  }

  Widget _buildStatusBadge() {
    Color bgColor;
    Color textColor;
    if (_currentState == "Asignado") {
      bgColor = AppTheme.primaryBlue.withValues(alpha: 0.1);
      textColor = AppTheme.primaryBlue;
    } else if (_currentState == "En camino" || _currentState == "En Camino") {
      bgColor = AppTheme.accentYellow.withValues(alpha: 0.1);
      textColor = AppTheme.accentYellow;
    } else if (_currentState == "Atendido" || _currentState == "Atendiendo") {
      bgColor = Colors.teal.withValues(alpha: 0.1);
      textColor = Colors.teal;
    } else if (_currentState == "Requiere Traslado") {
      bgColor = Colors.orange.withValues(alpha: 0.1);
      textColor = Colors.orange.shade800;
    } else if (_currentState == "En Remolque" || _currentState == "En Remolque al Taller") {
      bgColor = Colors.deepPurple.withValues(alpha: 0.1);
      textColor = Colors.deepPurple;
    } else if (_currentState == "Ingresado a Taller") {
      bgColor = Colors.blueGrey.withValues(alpha: 0.1);
      textColor = Colors.blueGrey;
    } else {
      bgColor = AppTheme.secondaryGreen.withValues(alpha: 0.1);
      textColor = AppTheme.secondaryGreen;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(12)),
      child: Text(
        _currentState,
        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: textColor),
      ),
    );
  }

  void _mostrarDiagnosticoDialog(int? idAsistencia, int? idIncidente) {
    if (idAsistencia == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("⚠️ Error: No se encontró el ID de la asistencia en este trabajo."),
          backgroundColor: Colors.redAccent,
        )
      );
      return;
    }

    final diagnosticoController = TextEditingController();
    final motivoController = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          "Solicitar Remolque / Grúa",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Por favor, ingresa el diagnóstico técnico para el conductor:",
              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: diagnosticoController,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: "¿Qué problema técnico encontró?",
                labelStyle: GoogleFonts.inter(fontSize: 14),
                hintText: "Ej. Carbonilla en el motor, el vehículo no va a arrancar.",
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: motivoController,
              decoration: InputDecoration(
                labelText: "¿Por qué no se puede reparar aquí?",
                labelStyle: GoogleFonts.inter(fontSize: 14),
                hintText: "Ej. Requiere desarmado y herramientas especiales del taller.",
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text("Cancelar", style: GoogleFonts.outfit(color: AppTheme.textGray)),
          ),
          ElevatedButton(
            onPressed: () async {
              final diag = diagnosticoController.text.trim();
              final mot = motivoController.text.trim();
              if (diag.isEmpty || mot.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("Por favor complete todos los campos requeridos.")),
                );
                return;
              }
              Navigator.pop(ctx);

              setState(() => _loadingLocation = true);
              try {
                await _apiService.registrarVeredictoTraslado(idAsistencia, diag, mot);
                if (!mounted) return;
                setState(() {
                  _currentState = "Requiere Traslado";
                  _loadingLocation = false;
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text("Veredicto enviado. Esperando decisión del conductor sobre el destino."),
                    backgroundColor: AppTheme.primaryBlue,
                  )
                );
              } catch (e) {
                if (!mounted) return;
                setState(() => _loadingLocation = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text("Error al registrar veredicto: $e"), backgroundColor: Colors.red),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text("Enviar al Conductor", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white)),
          )
        ],
      ),
    );
  }

  void _showSolicitarPagoDialog(int? idIncInt, int? idAsistencia) {
    if (idAsistencia == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("⚠️ Error: No se encontró el ID de la asistencia."),
          backgroundColor: Colors.redAccent,
        )
      );
      return;
    }

    final montoController = TextEditingController();
    final motivoController = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          "Solicitar Pago al Cliente",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Si realizaste alguna reparación extra o compraste algún repuesto no contemplado en la cotización, puedes registrar el recargo aquí:",
              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: montoController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: "Monto Adicional (Bs.)",
                labelStyle: GoogleFonts.inter(fontSize: 14),
                hintText: "Ej. 50.00 (Dejar vacío o 0 si no hay extras)",
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: motivoController,
              decoration: InputDecoration(
                labelText: "Motivo / Concepto",
                labelStyle: GoogleFonts.inter(fontSize: 14),
                hintText: "Ej. Compra de fusible principal",
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text("Cancelar", style: GoogleFonts.outfit(color: AppTheme.textGray)),
          ),
          ElevatedButton(
            onPressed: () async {
              final montoStr = montoController.text.trim();
              final motivo = motivoController.text.trim();

              double montoExtra = 0.0;
              if (montoStr.isNotEmpty) {
                montoExtra = double.tryParse(montoStr) ?? 0.0;
              }

              if (montoExtra > 0 && motivo.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text("Debes ingresar un motivo para el cobro adicional.")),
                );
                return;
              }

              Navigator.pop(ctx);
              setState(() => _loadingLocation = true);

              try {
                if (montoExtra > 0) {
                  await _apiService.ajustarCostoAsistencia(idAsistencia, montoExtra, motivo);
                }
                _updateState(idIncInt);
              } catch (e) {
                if (!mounted) return;
                setState(() => _loadingLocation = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text("Error al solicitar pago: $e"), backgroundColor: Colors.red),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.secondaryGreen,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text("Solicitar Pago", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white)),
          )
        ],
      ),
    );
  }

  Widget _buildActionButton(int? idIncInt, int? idAsistencia) {
    if (_currentState == "Asignado") {
      return ElevatedButton.icon(
        onPressed: () => _updateState(idIncInt),
        icon: const Icon(Icons.directions_car_rounded),
        label: Text("Confirmar / En camino", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primaryBlue,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 54),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );
    }

    if (_currentState == "En Camino" || _currentState == "En camino") {
      return ElevatedButton.icon(
        onPressed: () => _updateState(idIncInt),
        icon: const Icon(Icons.build_circle_rounded),
        label: Text("Llegué / Atendiendo", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.accentYellow,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 54),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );
    }

    if (_currentState == "Atendido" || _currentState == "Atendiendo") {
      return Column(
        children: [
          ElevatedButton.icon(
            onPressed: () => _showSolicitarPagoDialog(idIncInt, idAsistencia),
            icon: const Icon(Icons.payment_rounded),
            label: Text("Problema Resuelto / Solicitar Pago", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: () => _mostrarDiagnosticoDialog(idAsistencia, idIncInt),
            icon: const Icon(Icons.local_shipping_rounded),
            label: Text("No reparable / Solicitar Remolque", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade800,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
        ],
      );
    }

    if (_currentState == "Requiere Traslado") {
      return Column(
        children: [
          const Center(child: CircularProgressIndicator(color: AppTheme.primaryBlue)),
          const SizedBox(height: 12),
          Text(
            "Esperando que el cliente seleccione el destino...",
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray, fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () async {
              if (idIncInt == null) return;
              try {
                final trackResp = await _apiService.getIncidenteTracking(idIncInt);
                if (!mounted) return;
                 if (trackResp.statusCode == 200) {
                  final state = trackResp.data['estado'] ?? "Requiere Traslado";
                  final mappedState = state == "Aceptado" ? "Asignado" : state;
                  if (mappedState != "Requiere Traslado") {
                    setState(() => _currentState = mappedState);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text("Nuevo estado detectado: $mappedState"), backgroundColor: AppTheme.secondaryGreen),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("Aún sin respuesta del conductor.")),
                    );
                  }
                }
              } catch (e) {
                debugPrint("Error recargando estado: $e");
              }
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text("Actualizar Estado"),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          )
        ],
      );
    }

    if (_currentState == "En Remolque") {
      return ElevatedButton.icon(
        onPressed: () async {
          if (idAsistencia == null) return;
          setState(() => _loadingLocation = true);
          try {
            await _apiService.finalizarEnCasa(idAsistencia);
            if (!mounted) return;
            setState(() {
              _currentState = "Por Pagar";
              _loadingLocation = false;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text("Entrega en destino confirmada exitosamente. Esperando pago del cliente."),
                backgroundColor: AppTheme.secondaryGreen,
              )
            );
          } catch (e) {
            if (!mounted) return;
            setState(() => _loadingLocation = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text("Error al confirmar entrega: $e"), backgroundColor: Colors.red),
            );
          }
        },
        icon: const Icon(Icons.check_circle_rounded),
        label: Text("Confirmar Entrega en Destino", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.secondaryGreen,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 54),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );
    }

    if (_currentState == "En Remolque al Taller") {
      return Column(
        children: [
          const Center(child: CircularProgressIndicator(color: AppTheme.primaryBlue)),
          const SizedBox(height: 12),
          Text(
            "Vehículo en ruta de remolque al taller.\nEl ingreso físico debe ser confirmado por el taller en su panel web.",
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textDark, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () async {
              if (idIncInt == null) return;
              try {
                final trackResp = await _apiService.getIncidenteTracking(idIncInt);
                if (!mounted) return;
                if (trackResp.statusCode == 200) {
                  final state = trackResp.data['estado'] ?? "En Remolque al Taller";
                  if (state != "En Remolque al Taller") {
                    setState(() => _currentState = state);
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("El taller aún no ha confirmado el ingreso del vehículo.")),
                    );
                  }
                }
              } catch (e) {
                debugPrint("Error recargando estado: $e");
              }
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text("Actualizar Estado"),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          )
        ],
      );
    }

    if (_currentState == "Ingresado a Taller") {
      return Column(
        children: [
          Text(
            "¡Vehículo ingresado al taller! 🏭",
            style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.secondaryGreen),
          ),
          const SizedBox(height: 8),
          Text(
            "Esperando que el cliente realice el pago del servicio de remolque en su aplicación móvil.",
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textGray),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () async {
              if (idIncInt == null) return;
              try {
                final trackResp = await _apiService.getIncidenteTracking(idIncInt);
                if (!mounted) return;
                if (trackResp.statusCode == 200) {
                  bool pago = trackResp.data['pago_completado'] ?? false;
                  final state = trackResp.data['estado'];
                  if (pago || state == "Completado") {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("Servicio pagado correctamente. Finalizando."), backgroundColor: AppTheme.secondaryGreen),
                    );
                    Navigator.pop(context);
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("El cliente aún no ha pagado.")),
                    );
                  }
                }
              } catch (e) {
                debugPrint("Error al verificar: $e");
              }
            },
            icon: const Icon(Icons.payment_rounded),
            label: const Text("Verificar Pago"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          )
        ],
      );
    }

    if (_currentState == "Completado") {
      return ElevatedButton.icon(
        onPressed: () => Navigator.pop(context),
        icon: const Icon(Icons.check_circle_rounded),
        label: Text("Servicio Completado - Cerrar", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.secondaryGreen,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 54),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );
    }

    // Por Pagar
    return Column(
      children: [
        const Center(child: CircularProgressIndicator(color: AppTheme.primaryBlue)),
        const SizedBox(height: 12),
        Text(
          "Esperando pago del cliente...",
          style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
        ),
        const SizedBox(height: 6),
        Text(
          "Pídele al cliente que realice el pago desde su aplicación móvil. El servicio finalizará en cuanto el pago sea verificado.",
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textGray),
        ),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: () => _updateState(idIncInt),
          icon: const Icon(Icons.refresh_rounded),
          label: Text("Verificar Pago", style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.teal,
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
      ],
    );
  }
}
