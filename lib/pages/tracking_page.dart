import 'package:flutter/material.dart';
import 'dart:async';
import 'package:google_fonts/google_fonts.dart';
import '../services/api_service.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../theme.dart';

class TrackingPage extends StatefulWidget {
  const TrackingPage({super.key});

  @override
  State<TrackingPage> createState() => _TrackingPageState();
}

class _TrackingPageState extends State<TrackingPage> {
  GoogleMapController? _mapController;
  LatLng _currentPosition = const LatLng(-17.7833, -63.1821);
  LatLng _technicianPosition = const LatLng(-17.7780, -63.1750);
  bool _loadingLocation = true;
  final Set<Marker> _markers = {};
  final Set<Polyline> _polylines = {};

  // Distance & ETA
  double? _distanciaKm;
  int? _tiempoEstimadoMin;

  Timer? _pollingTimer;
  StreamSubscription<RemoteMessage>? _fcmSubscription;
  int? _idIncidente;
  int? _idOrden;
  bool _argsLoaded = false;
  String _estadoSolicitud = "Pendiente";
  String? _tipoProblema;
  String? _nivelPrioridad;
  String? _diagnosticoIA;
  String _tallerNombre = "Buscando taller...";
  String? _tecnicoNombre;
  String? _tecnicoTelefono;
  final ApiService _apiService = ApiService();
  bool _hasShownVeredicto = false;
  bool _isSelectingCourtesyOnMap = false;
  LatLng? _selectedCourtesyLatLng;
  int? _idAsistenciaParaVeredicto;
  String? _veredictoObservaciones;
  String _destinationAddressText = "";
  String _courtesyAddressText = "";
  bool _modalWasChoosingCustom = false;
  bool _modalWasChoosingCourtesy = false;

  @override
  void initState() {
    super.initState();
    _getUserLocation();
    _loadTrackData();
    _startTechnicianPolling();

    // Escuchar notificaciones en primer plano para actualizar en tiempo real
    _fcmSubscription = FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint("Notificación push recibida (Cliente) - Actualizando tracking...");
      _fetchTechnicianLocation();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_argsLoaded) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      if (args != null) {
        _idIncidente = args['id_incidente'];
        _fetchTechnicianLocation();
      }
      _argsLoaded = true;
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _fcmSubscription?.cancel();
    super.dispose();
  }

  void _startTechnicianPolling() {
    _pollingTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      _fetchTechnicianLocation();
    });
  }

  Future<void> _fetchTechnicianLocation() async {
    if (_idIncidente != null) {
      try {
        final response = await _apiService.getIncidenteTracking(_idIncidente!);
        if (response.statusCode == 200) {
          final data = response.data;
          if (mounted) {
            setState(() {
              _estadoSolicitud = data['estado'] ?? 'Pendiente';
              _tipoProblema = data['tipo_problema'];
              _nivelPrioridad = data['nivel_prioridad'];
              _diagnosticoIA = data['diagnostico_ia'];
              _tallerNombre = data['taller_nombre'] ?? 'Taller Asiscar';
              _tecnicoNombre = data['tecnico_nombre'];
              _tecnicoTelefono = data['tecnico_telefono'];
              _idOrden = data['id_orden'];
              _currentPosition = LatLng(
                data['lat_cliente'] ?? _currentPosition.latitude,
                data['lng_cliente'] ?? _currentPosition.longitude,
              );
              _technicianPosition = LatLng(
                data['lat_tecnico'] ?? _technicianPosition.latitude,
                data['lng_tecnico'] ?? _technicianPosition.longitude,
              );
            });

            _loadTrackData();

            if (_estadoSolicitud == 'Ingresado a Taller' || _estadoSolicitud == 'Por Pagar') {
              _pollingTimer?.cancel();
              Navigator.pushReplacementNamed(
                context,
                '/checkout',
                arguments: {'id_incidente': _idIncidente},
              );
            }

            if (_estadoSolicitud == 'Completado') {
              _pollingTimer?.cancel();
              _showAsistenciaRealizadaDialog();
            }

            if (_estadoSolicitud == 'Requiere Traslado' && !_hasShownVeredicto) {
              _hasShownVeredicto = true;
              _idAsistenciaParaVeredicto = data['id_asistencia'];
              _veredictoObservaciones = data['observaciones_tecnico'];
              _showVeredictoDialog(_idAsistenciaParaVeredicto, _veredictoObservaciones);
            }
          }
        }
      } catch (e) {
        debugPrint("Error consultando tracking del incidente: $e");
      }
    }
  }

  void _showAsistenciaRealizadaDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          "¡Asistencia Realizada!",
          textAlign: TextAlign.center,
          style: GoogleFonts.outfit(
            fontWeight: FontWeight.bold,
            color: Colors.green,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.check_circle_rounded,
              color: Colors.green,
              size: 64,
            ),
            const SizedBox(height: 16),
            Text(
              "Muchas gracias por confiar en nosotros. Tu vehículo está listo.",
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 14, color: AppTheme.textDark),
            ),
          ],
        ),
        actions: [
          Center(
            child: ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.pushReplacementNamed(
                  context,
                  '/rating',
                  arguments: {'id_incidente': _idIncidente},
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text("Calificar Servicio"),
            ),
          ),
        ],
      ),
    );
  }

  void _showVeredictoDialog(int? idAsistencia, String? veredicto) {
    if (idAsistencia == null) return;
    
    final destinationController = TextEditingController(text: _destinationAddressText);
    final courtesyController = TextEditingController(text: _courtesyAddressText);
    bool choosingCustom = _modalWasChoosingCustom;
    bool choosingCourtesy = _modalWasChoosingCourtesy;
    
    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (BuildContext modalContext, StateSetter setModalState) {
            return Container(
              padding: EdgeInsets.only(
                left: 24,
                right: 24,
                top: 24,
                bottom: MediaQuery.of(modalContext).viewInsets.bottom + 24,
              ),
              decoration: const BoxDecoration(
                color: AppTheme.bgLight,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(32),
                  topRight: Radius.circular(32),
                ),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 28),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            "Veredicto Técnico 🚛",
                            style: GoogleFonts.outfit(
                              fontWeight: FontWeight.bold,
                              fontSize: 20,
                              color: AppTheme.textDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.grey.shade200),
                      ),
                      child: Text(
                        veredicto ?? "El técnico indica que el vehículo no puede ser reparado en carretera y requiere traslado.",
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          color: AppTheme.textDark,
                          height: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    
                    if (choosingCourtesy) ...[
                      Text(
                        "Dirección de Cortesía 🚗",
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: AppTheme.textDark,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "Tu vehículo irá al taller. Indícanos a dónde deseas que te lleve el técnico de cortesía (opcional):",
                        style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: courtesyController,
                        onChanged: (val) => _courtesyAddressText = val,
                        decoration: InputDecoration(
                          labelText: "Dirección de cortesía",
                          hintText: "Ej. Mi casa, Av. Busch #123",
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.map_rounded, color: AppTheme.primaryBlue),
                            onPressed: () {
                              _modalWasChoosingCourtesy = true;
                              _modalWasChoosingCustom = false;
                              Navigator.pop(ctx);
                              setState(() {
                                _isSelectingCourtesyOnMap = true;
                              });
                            },
                            tooltip: "Seleccionar en el mapa",
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () async {
                          final dir = courtesyController.text.trim();
                          Navigator.pop(ctx);
                          // Limpiar estados
                          _destinationAddressText = "";
                          _courtesyAddressText = "";
                          _modalWasChoosingCustom = false;
                          _modalWasChoosingCourtesy = false;
                          _selectedCourtesyLatLng = null;
                          try {
                            await _apiService.seleccionarDestino(idAsistencia, "Taller", dir.isNotEmpty ? dir : null);
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(dir.isNotEmpty 
                                  ? "Destino: Taller. Dirección de cortesía registrada: $dir." 
                                  : "Destino seleccionado: Taller ($_tallerNombre). Coordinando remolque..."),
                                backgroundColor: AppTheme.secondaryGreen,
                              ),
                            );
                          } catch (e) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text("Error al enviar destino: $e"), backgroundColor: Colors.red),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryBlue,
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: Text("Confirmar y Remolcar", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () {
                          _modalWasChoosingCourtesy = false;
                          setModalState(() {
                            choosingCourtesy = false;
                          });
                        },
                        child: const Center(child: Text("Volver")),
                      )
                    ] else if (!choosingCustom) ...[
                      Text(
                        "¿A dónde deseas remolcar tu vehículo?",
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: AppTheme.textDark,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () {
                          _modalWasChoosingCourtesy = true;
                          setModalState(() {
                            choosingCourtesy = true;
                          });
                        },
                        icon: const Icon(Icons.store_rounded),
                        label: Text(
                          "Remolcar al Taller ($_tallerNombre)",
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryBlue,
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: () {
                          _modalWasChoosingCustom = true;
                          setModalState(() {
                            choosingCustom = true;
                          });
                        },
                        icon: const Icon(Icons.home_rounded),
                        label: const Text("Remolcar a otro destino (Casa, etc.)"),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: AppTheme.primaryBlue,
                          side: const BorderSide(color: AppTheme.primaryBlue),
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ] else ...[
                      Text(
                        "Dirección de Destino Alternativo:",
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: AppTheme.textDark,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: destinationController,
                        onChanged: (val) => _destinationAddressText = val,
                        decoration: InputDecoration(
                          labelText: "Dirección exacta",
                          hintText: "Ej. Calle Florida #342",
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.map_rounded, color: AppTheme.primaryBlue),
                            onPressed: () {
                              _modalWasChoosingCourtesy = false;
                              _modalWasChoosingCustom = true;
                              Navigator.pop(ctx);
                              setState(() {
                                _isSelectingCourtesyOnMap = true;
                              });
                            },
                            tooltip: "Seleccionar en el mapa",
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () async {
                          final dir = destinationController.text.trim();
                          if (dir.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Por favor, ingresa una dirección")),
                            );
                            return;
                          }
                          Navigator.pop(ctx);
                          // Limpiar estados
                          _destinationAddressText = "";
                          _courtesyAddressText = "";
                          _modalWasChoosingCustom = false;
                          _modalWasChoosingCourtesy = false;
                          _selectedCourtesyLatLng = null;
                          try {
                            await _apiService.seleccionarDestino(idAsistencia, "Casa", dir);
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text("Destino seleccionado: Casa ($dir). Coordinando remolque..."),
                                backgroundColor: AppTheme.secondaryGreen,
                              ),
                            );
                          } catch (e) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text("Error al enviar destino: $e"), backgroundColor: Colors.red),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange.shade800,
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: Text("Confirmar Destino Alternativo", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () {
                          _modalWasChoosingCustom = false;
                          setModalState(() {
                            choosingCustom = false;
                          });
                        },
                        child: const Center(child: Text("Volver a opciones")),
                      )
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _cancelarSolicitud() async {
    final motivo = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _CancelReasonSheet(),
    );

    if (motivo == null || _idIncidente == null) return;

    try {
      await _apiService.cancelarIncidente(_idIncidente!, motivo);
      _pollingTimer?.cancel();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.info_rounded, color: Colors.white),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "Solicitud cancelada exitosamente",
                    style: GoogleFonts.inter(color: Colors.white),
                  ),
                ),
              ],
            ),
            backgroundColor: AppTheme.textGray,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
        Navigator.pushReplacementNamed(context, '/main');
      }
    } catch (e) {
      debugPrint("Error cancelando solicitud: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Error al cancelar",
              style: GoogleFonts.inter(color: Colors.white),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _loadTrackData() {
    _markers.clear();
    _polylines.clear();

    // Marcador del Cliente
    _markers.add(
      Marker(
        markerId: const MarkerId('client'),
        position: _currentPosition,
        infoWindow: const InfoWindow(title: 'Tu ubicación'),
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
      ),
    );

    if (_selectedCourtesyLatLng != null) {
      _markers.add(
        Marker(
          markerId: const MarkerId('courtesy_dest'),
          position: _selectedCourtesyLatLng!,
          infoWindow: const InfoWindow(title: 'Destino de Cortesía'),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
        ),
      );
    }

    // Solo añadir técnico si hay un incidente activo y está en camino o en atención o posterior
    final bool isEnCamino = _estadoSolicitud == 'En Camino' || _estadoSolicitud == 'En camino';
    final bool isAtendido = _estadoSolicitud == 'Atendido' || _estadoSolicitud == 'Atendiendo';
    final bool isTrasladoOrRemolque = _estadoSolicitud == 'Requiere Traslado' ||
        _estadoSolicitud == 'En Remolque' ||
        _estadoSolicitud == 'En Remolque al Taller' ||
        _estadoSolicitud == 'Ingresado a Taller';
    final bool isCompletado = _estadoSolicitud == 'Completado';

    if (_idIncidente != null && (isEnCamino || isAtendido || isTrasladoOrRemolque || isCompletado)) {
      _markers.add(
        Marker(
          markerId: const MarkerId('technician'),
          position: _technicianPosition,
          infoWindow: InfoWindow(title: _tecnicoNombre != null ? 'Técnico: $_tecnicoNombre' : 'Técnico en camino'),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
        ),
      );

      // Calcular distancia y tiempo estimado
      _calculateDistanceAndETA();
    }
  }

  void _calculateDistanceAndETA() {
    final distanceInMeters = Geolocator.distanceBetween(
      _technicianPosition.latitude,
      _technicianPosition.longitude,
      _currentPosition.latitude,
      _currentPosition.longitude,
    );
    setState(() {
      _distanciaKm = distanceInMeters / 1000;
      // Estimado: velocidad promedio urbana ~30 km/h
      _tiempoEstimadoMin = ((_distanciaKm! / 30) * 60).ceil();
      if (_tiempoEstimadoMin! < 1) _tiempoEstimadoMin = 1;
    });
  }

  Future<void> _getUserLocation() async {
    try {
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (mounted) {
        setState(() {
          _currentPosition = LatLng(position.latitude, position.longitude);
          _loadingLocation = false;
        });
        _loadTrackData();
        _mapController?.animateCamera(
          CameraUpdate.newLatLngZoom(_currentPosition, 15),
        );
      }
    } catch (e) {
      debugPrint("Error obteniendo ubicación: $e");
      if (mounted) {
        setState(() => _loadingLocation = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      body: Stack(
        children: [
          // Mapa a Pantalla Completa
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: _currentPosition,
                zoom: 15.0,
              ),
              myLocationEnabled: true,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              markers: _markers,
              polylines: _polylines,
              onMapCreated: (controller) {
                _mapController = controller;
                if (!_loadingLocation) {
                  controller.animateCamera(
                    CameraUpdate.newLatLngZoom(_currentPosition, 15),
                  );
                }
              },
              onTap: _isSelectingCourtesyOnMap
                  ? (latLng) {
                      setState(() {
                        _selectedCourtesyLatLng = latLng;
                        _isSelectingCourtesyOnMap = false;
                        if (_modalWasChoosingCourtesy) {
                          _courtesyAddressText = "Ubicación en el mapa (${latLng.latitude.toStringAsFixed(4)}, ${latLng.longitude.toStringAsFixed(4)}) (Mapa: https://maps.google.com/?q=${latLng.latitude},${latLng.longitude})";
                        } else if (_modalWasChoosingCustom) {
                          _destinationAddressText = "Ubicación en el mapa (${latLng.latitude.toStringAsFixed(4)}, ${latLng.longitude.toStringAsFixed(4)}) (Mapa: https://maps.google.com/?q=${latLng.latitude},${latLng.longitude})";
                        }
                      });
                      _loadTrackData();
                      _showVeredictoDialog(_idAsistenciaParaVeredicto, _veredictoObservaciones);
                    }
                  : null,
            ),
          ),

          if (_loadingLocation)
            const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryBlue),
            ),

          if (_isSelectingCourtesyOnMap)
            Positioned(
              top: 110,
              left: 20,
              right: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 10,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(Icons.pin_drop_rounded, color: Colors.white),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        "Toca el mapa para fijar el destino",
                        style: GoogleFonts.inter(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () {
                        setState(() {
                          _isSelectingCourtesyOnMap = false;
                        });
                        _showVeredictoDialog(_idAsistenciaParaVeredicto, _veredictoObservaciones);
                      },
                    ),
                  ],
                ),
              ),
            ),

          // Header Flotante / Back Button
          Positioned(
            top: 50,
            left: 20,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 8,
                  ),
                ],
              ),
              child: IconButton(
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: AppTheme.textDark,
                  size: 20,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),

          // Título Central Superior
          Positioned(
            top: 60,
            left: 80,
            right: 80,
            child: Center(
              child: Text(
                "Seguimiento",
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                  color: AppTheme.textDark,
                ),
              ),
            ),
          ),

          // Draggable Bottom Sheet
          if (!_isSelectingCourtesyOnMap)
            DraggableScrollableSheet(
            initialChildSize: 0.6,
            minChildSize: 0.2,
            maxChildSize: 0.9,
            builder: (BuildContext context, ScrollController scrollController) {
              return Container(
                decoration: const BoxDecoration(
                  color: AppTheme.bgLight,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(32),
                    topRight: Radius.circular(32),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 20,
                      offset: Offset(0, -5),
                    ),
                  ],
                ),
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(24),
                  children: _idIncidente == null
                      ? [
                          const SizedBox(height: 40),
                          Center(
                            child: Icon(
                              Icons.location_off_rounded,
                              size: 64,
                              color: Colors.grey.shade400,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Center(
                            child: Text(
                              "Sin asistencias activas",
                              style: GoogleFonts.outfit(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: AppTheme.textDark,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: Text(
                              "Aquí podrás ver el progreso de tu auxilio vial en tiempo real una vez que lo solicites.",
                              textAlign: TextAlign.center,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: AppTheme.textGray,
                              ),
                            ),
                          ),
                        ]
                      : [
                          Center(
                            child: Container(
                              width: 40,
                              height: 5,
                              decoration: BoxDecoration(
                                color: Colors.grey.shade300,
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          if (_diagnosticoIA != null)
                            Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue.withOpacity(0.05),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppTheme.primaryBlue.withOpacity(0.1),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.auto_awesome_rounded,
                                        color: AppTheme.primaryBlue,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        "Diagnóstico IA (${_tipoProblema ?? 'Procesando'})",
                                        style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.textDark,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _diagnosticoIA!,
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: AppTheme.textGray,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          // Distance & ETA card
                          if (_distanciaKm != null &&
                              _tiempoEstimadoMin != null &&
                              (_estadoSolicitud == 'En Camino' ||
                                  _estadoSolicitud == 'En camino' ||
                                  _estadoSolicitud == 'Atendido' ||
                                  _estadoSolicitud == 'Atendiendo'))
                            Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    AppTheme.primaryBlue.withOpacity(0.08),
                                    AppTheme.primaryBlue.withOpacity(0.03),
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppTheme.primaryBlue.withOpacity(0.15),
                                ),
                              ),
                              child: Row(
                                children: [
                                  // Distance
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: AppTheme.primaryBlue
                                                .withOpacity(0.1),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.straighten_rounded,
                                            color: AppTheme.primaryBlue,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              "Distancia",
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                color: AppTheme.textGray,
                                              ),
                                            ),
                                            Text(
                                              "${_distanciaKm!.toStringAsFixed(1)} km",
                                              style: GoogleFonts.outfit(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 18,
                                                color: AppTheme.textDark,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    width: 1,
                                    height: 40,
                                    color: AppTheme.primaryBlue.withOpacity(
                                      0.15,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  // ETA
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: AppTheme.accentYellow
                                                .withOpacity(0.1),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.schedule_rounded,
                                            color: AppTheme.accentYellow,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              "Llegada est.",
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                color: AppTheme.textGray,
                                              ),
                                            ),
                                            Text(
                                              "~$_tiempoEstimadoMin min",
                                              style: GoogleFonts.outfit(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 18,
                                                color: AppTheme.textDark,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Builder(
                              builder: (context) {
                                final bool isPendiente = _estadoSolicitud == 'Pendiente';
                                final bool isCotizacionAceptada = _estadoSolicitud == 'Cotización Aceptada';
                                final bool isTallerAsignado = _estadoSolicitud == 'Aceptado' || _estadoSolicitud == 'taller asignado';
                                final bool isEnCamino = _estadoSolicitud == 'En Camino' || _estadoSolicitud == 'En camino';
                                final bool isAtendido = _estadoSolicitud == 'Atendido' || _estadoSolicitud == 'Atendiendo';
                                final bool isTrasladoOrRemolque = _estadoSolicitud == 'Requiere Traslado' ||
                                    _estadoSolicitud == 'En Remolque' ||
                                    _estadoSolicitud == 'En Remolque al Taller' ||
                                    _estadoSolicitud == 'Ingresado a Taller';
                                final bool isCompletado = _estadoSolicitud == 'Completado';

                                return Column(
                                  children: [
                                    Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isPendiente
                                              ? Colors.blue.withOpacity(0.1)
                                              : (isCompletado
                                                    ? Colors.green.withOpacity(0.1)
                                                    : (isTrasladoOrRemolque
                                                          ? Colors.orange.withOpacity(0.1)
                                                          : (isEnCamino
                                                                ? Colors.purple.withOpacity(0.1)
                                                                : const Color(0xFFFFFBEB)))),
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          isPendiente
                                              ? "Buscando Taller..."
                                              : (isCotizacionAceptada
                                                    ? "Esperando Técnico..."
                                                    : (isTallerAsignado
                                                          ? "Taller Asignado"
                                                          : (isEnCamino
                                                                ? "Mecánico en Camino"
                                                                : (isAtendido
                                                                      ? "En Atención"
                                                                      : (isTrasladoOrRemolque
                                                                            ? "Veredicto: Requiere Traslado"
                                                                            : "Finalizado"))))),
                                          style: GoogleFonts.inter(
                                            color: isPendiente
                                                ? Colors.blue
                                                : (isCompletado
                                                      ? Colors.green
                                                      : (isTrasladoOrRemolque
                                                            ? Colors.orange.shade800
                                                            : (isEnCamino
                                                                  ? Colors.purple
                                                                  : AppTheme.accentYellow))),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),

                                    const SizedBox(height: 24),

                                    Stack(
                                      children: [
                                        Container(
                                          height: 6,
                                          width: double.infinity,
                                          decoration: BoxDecoration(
                                            color: Colors.grey.shade100,
                                            borderRadius: BorderRadius.circular(3),
                                          ),
                                        ),
                                        Container(
                                          height: 6,
                                          width:
                                              MediaQuery.of(context).size.width *
                                              (isPendiente
                                                  ? 0.15
                                                  : (isCotizacionAceptada
                                                      ? 0.25
                                                      : (isTallerAsignado
                                                          ? 0.35
                                                          : (isEnCamino
                                                              ? 0.50
                                                              : (isAtendido
                                                                  ? 0.65
                                                                  : (isTrasladoOrRemolque
                                                                      ? 0.80
                                                                      : 1.0)))))),
                                          decoration: BoxDecoration(
                                            color: AppTheme.primaryBlue,
                                            borderRadius: BorderRadius.circular(3),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 32),

                                    _buildStep(
                                      Icons.check_rounded,
                                      "Buscando taller",
                                      true,
                                      true,
                                      isPendiente,
                                    ),
                                    _buildStep(
                                      Icons.check_rounded,
                                      "Taller asignado",
                                      !isPendiente,
                                      true,
                                      isCotizacionAceptada || isTallerAsignado,
                                    ),

                                    _buildStep(
                                      Icons.check_rounded,
                                      "En camino",
                                      !isPendiente && !isCotizacionAceptada && !isTallerAsignado,
                                      true,
                                      isEnCamino,
                                    ),
                                    _buildStep(
                                      Icons.build_circle_rounded,
                                      "En atención",
                                      !isPendiente && !isCotizacionAceptada && !isTallerAsignado && !isEnCamino,
                                      !isTrasladoOrRemolque,
                                      isAtendido,
                                    ),
                                    if (isTrasladoOrRemolque)
                                      _buildStep(
                                        Icons.local_shipping_rounded,
                                        _estadoSolicitud == 'Requiere Traslado'
                                            ? "Veredicto"
                                            : (_estadoSolicitud.contains('Taller')
                                                ? "Remolque al Taller"
                                                : "Remolque"),
                                        true,
                                        true,
                                        true,
                                      ),
                                    _buildStep(
                                      Icons.star_rounded,
                                      "Finalizada",
                                      isCompletado,
                                      false,
                                      isCompletado,
                                    ),
                                  ],
                                );
                              }
                            ),
                          ),

                          const SizedBox(height: 24),

                          Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "Taller asignado",
                                  style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 18,
                                    color: AppTheme.textGray,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Container(
                                      width: 50,
                                      height: 50,
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryBlue.withOpacity(
                                          0.05,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: const Icon(
                                        Icons.handyman_rounded,
                                        color: AppTheme.primaryBlue,
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _tallerNombre,
                                            style: GoogleFonts.outfit(
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.textDark,
                                            ),
                                          ),

                                          Text(
                                            "A 1.5 km de tu posición",
                                            style: GoogleFonts.inter(
                                              color: AppTheme.textGray,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.star_rounded,
                                          color: AppTheme.accentYellow,
                                          size: 18,
                                        ),
                                        Text(
                                          " 4.8",
                                          style: GoogleFonts.inter(
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.textDark,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                if (_tecnicoNombre != null) ...[
                                  const SizedBox(height: 16),
                                  const Divider(),
                                  const SizedBox(height: 16),
                                  Text(
                                    "Técnico asignado",
                                    style: GoogleFonts.outfit(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: AppTheme.textGray,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Container(
                                        width: 50,
                                        height: 50,
                                        decoration: BoxDecoration(
                                          color: AppTheme.secondaryGreen.withOpacity(0.05),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: const Icon(
                                          Icons.person_rounded,
                                          color: AppTheme.secondaryGreen,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _tecnicoNombre!,
                                              style: GoogleFonts.outfit(
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.textDark,
                                              ),
                                            ),
                                            if (_tecnicoTelefono != null)
                                              Text(
                                                "Teléfono: $_tecnicoTelefono",
                                                style: GoogleFonts.inter(
                                                  color: AppTheme.textGray,
                                                  fontSize: 12,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 24),
                                ElevatedButton(
                                  onPressed: (_estadoSolicitud == 'Por Pagar' ||
                                          _estadoSolicitud == 'Ingresado a Taller')
                                      ? () => Navigator.pushReplacementNamed(
                                          context,
                                          '/checkout',
                                          arguments: {
                                            'id_incidente': _idIncidente,
                                          },
                                        )
                                      : (_estadoSolicitud == 'Completado' &&
                                              _idOrden != null)
                                          ? () {
                                              _pollingTimer?.cancel();
                                              Navigator.pushReplacementNamed(
                                                context,
                                                '/workshop_order',
                                                arguments: {
                                                  'id_orden': _idOrden,
                                                },
                                              );
                                            }
                                          : null,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: (_estadoSolicitud == 'Por Pagar' ||
                                            _estadoSolicitud == 'Ingresado a Taller' ||
                                            (_estadoSolicitud == 'Completado' &&
                                                _idOrden != null))
                                        ? AppTheme.primaryBlue
                                        : Colors.grey.shade200,
                                    foregroundColor: (_estadoSolicitud == 'Por Pagar' ||
                                            _estadoSolicitud == 'Ingresado a Taller' ||
                                            (_estadoSolicitud == 'Completado' &&
                                                _idOrden != null))
                                        ? Colors.white
                                        : Colors.grey.shade500,
                                    elevation: 0,
                                    minimumSize: const Size(
                                      double.infinity,
                                      50,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                  child: Text(
                                    (_estadoSolicitud == 'Por Pagar' ||
                                            _estadoSolicitud == 'Ingresado a Taller')
                                        ? "Proceder al Pago"
                                        : (_estadoSolicitud == 'Completado' &&
                                                _idOrden != null)
                                            ? "Ver Orden de Taller"
                                            : (_estadoSolicitud == 'Atendido'
                                                ? "Técnico trabajando..."
                                                : "Esperando asistencia..."),
                                  ),
                                ),
                                // Cancel button - only show before the technician starts working
                                if (_estadoSolicitud != 'Atendido' &&
                                    _estadoSolicitud != 'Por Pagar' &&
                                    _estadoSolicitud != 'Completado')
                                  Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Center(
                                      child: TextButton.icon(
                                        onPressed: _cancelarSolicitud,
                                        icon: const Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: Color(0xFFEF4444),
                                        ),
                                        label: Text(
                                          "Cancelar solicitud",
                                          style: GoogleFonts.inter(
                                            color: const Color(0xFFEF4444),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStep(
    IconData icon,
    String title,
    bool isCompleted,
    bool showLine,
    bool isCurrent,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              margin: const EdgeInsets.only(top: 2),
              decoration: BoxDecoration(
                color: isCompleted
                    ? AppTheme.primaryBlue
                    : Colors.grey.shade200,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                color: isCompleted ? Colors.white : Colors.grey.shade400,
                size: 20,
              ),
            ),
            if (showLine)
              Container(
                width: 2,
                height: 35,
                color: isCompleted
                    ? AppTheme.primaryBlue
                    : Colors.grey.shade200,
              ),
          ],
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: isCurrent
                      ? AppTheme.primaryBlue
                      : (isCompleted ? AppTheme.textDark : AppTheme.textGray),
                ),
              ),
              if (isCurrent)
                Text(
                  "En progreso...",
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppTheme.textGray,
                  ),
                ),
            ],
          ),
        ),
        if (isCompleted && !isCurrent)
          const Icon(
            Icons.check_circle_outline_rounded,
            color: AppTheme.secondaryGreen,
            size: 24,
          ),
      ],
    );
  }
}

// ── Cancel Reason Bottom Sheet ──
class _CancelReasonSheet extends StatefulWidget {
  @override
  State<_CancelReasonSheet> createState() => _CancelReasonSheetState();
}

class _CancelReasonSheetState extends State<_CancelReasonSheet> {
  static const List<Map<String, dynamic>> _reasons = [
    {'icon': Icons.money_off_rounded, 'text': 'Las cotizaciones son muy caras'},
    {
      'icon': Icons.timer_off_rounded,
      'text': 'El tiempo de espera es muy largo',
    },
    {
      'icon': Icons.build_circle_outlined,
      'text': 'Ya resolví el problema por mi cuenta',
    },
    {
      'icon': Icons.person_search_rounded,
      'text': 'Encontré otro servicio de asistencia',
    },
    {
      'icon': Icons.error_outline_rounded,
      'text': 'Reporté la emergencia por error',
    },
    {'icon': Icons.edit_note_rounded, 'text': 'Otro motivo'},
  ];

  int? _selectedIndex;
  final TextEditingController _otherController = TextEditingController();

  @override
  void dispose() {
    _otherController.dispose();
    super.dispose();
  }

  String? get _selectedMotivo {
    if (_selectedIndex == null) return null;
    if (_selectedIndex == _reasons.length - 1) {
      final custom = _otherController.text.trim();
      return custom.isNotEmpty ? custom : null;
    }
    return _reasons[_selectedIndex!]['text'];
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(28),
          topRight: Radius.circular(28),
        ),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 20),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.cancel_rounded,
                  color: Color(0xFFEF4444),
                  size: 28,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                "¿Por qué deseas cancelar?",
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                  color: AppTheme.textDark,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                "Tu opinión nos ayuda a mejorar el servicio",
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppTheme.textGray,
                ),
              ),
              const SizedBox(height: 24),
              ...List.generate(_reasons.length, (index) {
                final reason = _reasons[index];
                final isSelected = _selectedIndex == index;
                return GestureDetector(
                  onTap: () => setState(() => _selectedIndex = index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppTheme.primaryBlue.withOpacity(0.05)
                          : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected
                            ? AppTheme.primaryBlue
                            : Colors.grey.shade200,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          reason['icon'],
                          color: isSelected
                              ? AppTheme.primaryBlue
                              : AppTheme.textGray,
                          size: 22,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            reason['text'],
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: isSelected
                                  ? AppTheme.primaryBlue
                                  : AppTheme.textDark,
                            ),
                          ),
                        ),
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? AppTheme.primaryBlue
                                  : Colors.grey.shade400,
                              width: 2,
                            ),
                            color: isSelected
                                ? AppTheme.primaryBlue
                                : Colors.transparent,
                          ),
                          child: isSelected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 14,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                );
              }),
              if (_selectedIndex == _reasons.length - 1) ...[
                const SizedBox(height: 4),
                TextField(
                  controller: _otherController,
                  maxLines: 2,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppTheme.textDark,
                  ),
                  decoration: InputDecoration(
                    hintText: "Escribe tu motivo aquí...",
                    hintStyle: GoogleFonts.inter(
                      fontSize: 14,
                      color: AppTheme.textGray.withOpacity(0.5),
                    ),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.grey.shade200),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.grey.shade200),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(
                        color: AppTheme.primaryBlue,
                        width: 2,
                      ),
                    ),
                    contentPadding: const EdgeInsets.all(16),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.textGray,
                        side: BorderSide(color: Colors.grey.shade300),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        "Volver",
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: _selectedMotivo != null
                          ? () => Navigator.pop(context, _selectedMotivo)
                          : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFEF4444),
                        disabledBackgroundColor: Colors.grey.shade200,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        "Confirmar cancelación",
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
