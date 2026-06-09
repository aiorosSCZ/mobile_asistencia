import 'package:flutter/material.dart';
import 'dart:async';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import '../services/api_service.dart';
import '../theme.dart';

class QuotesPage extends StatefulWidget {
  const QuotesPage({super.key});

  @override
  State<QuotesPage> createState() => _QuotesPageState();
}

class _QuotesPageState extends State<QuotesPage> with TickerProviderStateMixin {
  int? _idIncidente;
  bool _argsLoaded = false;
  final ApiService _apiService = ApiService();
  Timer? _pollingTimer;

  // Map
  GoogleMapController? _mapController;
  LatLng _clientPosition = const LatLng(-17.7833, -63.1821);
  bool _loadingLocation = true;
  final Set<Marker> _markers = {};

  // Cotizaciones
  List<Map<String, dynamic>> _cotizaciones = [];
  bool _isAccepting = false;
  int? _selectedCotizacionId;

  // Pulse animation
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _getUserLocation();

    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.8, end: 1.2).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_argsLoaded) {
      final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      if (args != null) {
        _idIncidente = args['id_incidente'];
      }
      _argsLoaded = true;
      _startPolling();
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  void _startPolling() {
    _fetchCotizaciones();
    _pollingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _fetchCotizaciones();
    });
  }

  Future<void> _fetchCotizaciones() async {
    if (_idIncidente == null) return;
    try {
      final response = await _apiService.getCotizaciones(_idIncidente!);
      if (response.statusCode == 200 && response.data is List) {
        final List<dynamic> data = response.data;
        if (mounted) {
          setState(() {
            _cotizaciones = data
                .where((c) => c['estado'] != 'Rechazada')
                .map((c) => Map<String, dynamic>.from(c))
                .toList();
            _updateMarkers();
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching cotizaciones: $e");
    }
  }

  void _updateMarkers() {
    _markers.clear();

    // Client marker
    _markers.add(
      Marker(
        markerId: const MarkerId('client'),
        position: _clientPosition,
        infoWindow: const InfoWindow(title: 'Tu ubicación'),
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
      ),
    );

    // Taller markers
    for (final cot in _cotizaciones) {
      final lat = cot['taller_latitud'];
      final lng = cot['taller_longitud'];
      final nombre = cot['taller_nombre'] ?? 'Taller';
      final idCot = cot['id_cotizacion'];

      if (lat != null && lng != null) {
        _markers.add(
          Marker(
            markerId: MarkerId('taller_$idCot'),
            position: LatLng(lat.toDouble(), lng.toDouble()),
            infoWindow: InfoWindow(
              title: nombre,
              snippet: 'Bs. ${cot['monto_estimado']} • ${cot['tiempo_estimado_minutos']} min',
            ),
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
            onTap: () {
              setState(() => _selectedCotizacionId = idCot);
            },
          ),
        );
      }
    }

    // Fit bounds if we have markers
    if (_cotizaciones.isNotEmpty && _mapController != null) {
      _fitMapBounds();
    }
  }

  void _fitMapBounds() {
    if (_markers.length <= 1) return;

    double minLat = _clientPosition.latitude;
    double maxLat = _clientPosition.latitude;
    double minLng = _clientPosition.longitude;
    double maxLng = _clientPosition.longitude;

    for (final marker in _markers) {
      if (marker.position.latitude < minLat) minLat = marker.position.latitude;
      if (marker.position.latitude > maxLat) maxLat = marker.position.latitude;
      if (marker.position.longitude < minLng) minLng = marker.position.longitude;
      if (marker.position.longitude > maxLng) maxLng = marker.position.longitude;
    }

    _mapController?.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat - 0.005, minLng - 0.005),
          northeast: LatLng(maxLat + 0.005, maxLng + 0.005),
        ),
        60,
      ),
    );
  }

  void _centerOnTaller(Map<String, dynamic> cot) {
    final lat = cot['taller_latitud'];
    final lng = cot['taller_longitud'];
    if (lat != null && lng != null) {
      _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(lat.toDouble(), lng.toDouble()), 16),
      );
      setState(() => _selectedCotizacionId = cot['id_cotizacion']);
    }
  }

  Future<void> _aceptarCotizacion(Map<String, dynamic> cot) async {
    final idCot = cot['id_cotizacion'];
    final tallerNombre = cot['taller_nombre'] ?? 'el taller';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          "¿Aceptar cotización?",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: AppTheme.textDark),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withOpacity(0.05),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Text(
                    tallerNombre,
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.textDark),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "Bs. ${cot['monto_estimado']}",
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 28, color: AppTheme.primaryBlue),
                  ),
                  Text(
                    "${cot['tiempo_estimado_minutos']} min estimados",
                    style: GoogleFonts.inter(color: AppTheme.textGray, fontSize: 14),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              "Al aceptar, este taller será notificado y asignará un técnico para atenderte.",
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Cancelar", style: GoogleFonts.inter(color: AppTheme.textGray)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.secondaryGreen,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text("Aceptar", style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isAccepting = true);

    try {
      await _apiService.aceptarCotizacion(_idIncidente!, idCot);

      // Animate camera to taller
      final lat = cot['taller_latitud'];
      final lng = cot['taller_longitud'];
      if (lat != null && lng != null) {
        await _mapController?.animateCamera(
          CameraUpdate.newLatLngZoom(LatLng(lat.toDouble(), lng.toDouble()), 16),
        );
        await Future.delayed(const Duration(milliseconds: 800));
      }

      _pollingTimer?.cancel();

      if (mounted) {
        // Show success snackbar
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.white),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    "Cotización aceptada. El taller asignará un técnico.",
                    style: GoogleFonts.inter(color: Colors.white),
                  ),
                ),
              ],
            ),
            backgroundColor: AppTheme.secondaryGreen,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );

        await Future.delayed(const Duration(seconds: 1));

        if (mounted) {
          Navigator.pushReplacementNamed(
            context,
            '/tracking',
            arguments: {'id_incidente': _idIncidente},
          );
        }
      }
    } catch (e) {
      debugPrint("Error aceptando cotización: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error al aceptar la cotización", style: GoogleFonts.inter(color: Colors.white)),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isAccepting = false);
    }
  }

  Future<void> _rechazarCotizacion(Map<String, dynamic> cot) async {
    final idCot = cot['id_cotizacion'];
    final tallerNombre = cot['taller_nombre'] ?? 'el taller';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          "¿Rechazar cotización?",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: AppTheme.textDark),
        ),
        content: Text(
          "¿Estás seguro de rechazar la propuesta de $tallerNombre?",
          style: GoogleFonts.inter(color: AppTheme.textGray),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Cancelar", style: GoogleFonts.inter(color: AppTheme.textGray)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text("Rechazar", style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await _apiService.rechazarCotizacion(_idIncidente!, idCot);

      if (mounted) {
        setState(() {
          _cotizaciones.removeWhere((c) => c['id_cotizacion'] == idCot);
          _updateMarkers();
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Cotización de $tallerNombre rechazada",
              style: GoogleFonts.inter(color: Colors.white),
            ),
            backgroundColor: const Color(0xFFEF4444),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }
    } catch (e) {
      debugPrint("Error rechazando cotización: $e");
    }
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
                  child: Text("Solicitud cancelada exitosamente", style: GoogleFonts.inter(color: Colors.white)),
                ),
              ],
            ),
            backgroundColor: AppTheme.textGray,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
        Navigator.pushReplacementNamed(context, '/main');
      }
    } catch (e) {
      debugPrint("Error cancelando solicitud: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error al cancelar la solicitud", style: GoogleFonts.inter(color: Colors.white)),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _getUserLocation() async {
    try {
      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (mounted) {
        setState(() {
          _clientPosition = LatLng(position.latitude, position.longitude);
          _loadingLocation = false;
          _updateMarkers();
        });
        _mapController?.animateCamera(
          CameraUpdate.newLatLngZoom(_clientPosition, 14),
        );
      }
    } catch (e) {
      debugPrint("Error getting location: $e");
      if (mounted) setState(() => _loadingLocation = false);
    }
  }

  double _calculateDistance(double lat, double lng) {
    final distanceInMeters = Geolocator.distanceBetween(
      _clientPosition.latitude, _clientPosition.longitude,
      lat, lng,
    );
    return distanceInMeters / 1000;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      body: Stack(
        children: [
          // ── Map ──
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: _clientPosition,
                zoom: 14.0,
              ),
              myLocationEnabled: true,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              markers: _markers,
              onMapCreated: (controller) {
                _mapController = controller;
                if (!_loadingLocation) {
                  controller.animateCamera(
                    CameraUpdate.newLatLngZoom(_clientPosition, 14),
                  );
                }
              },
            ),
          ),

          if (_loadingLocation)
            const Center(child: CircularProgressIndicator(color: AppTheme.primaryBlue)),

          // ── Back button ──
          Positioned(
            top: 50,
            left: 20,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.1), blurRadius: 8),
                ],
              ),
              child: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppTheme.textDark, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),

          // ── Title ──
          Positioned(
            top: 60,
            left: 80,
            right: 80,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 10),
                  ],
                ),
                child: Text(
                  "Cotizaciones",
                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.textDark),
                ),
              ),
            ),
          ),

          // ── Counter badge ──
          if (_cotizaciones.isNotEmpty)
            Positioned(
              top: 55,
              right: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(color: AppTheme.primaryBlue.withOpacity(0.3), blurRadius: 8),
                  ],
                ),
                child: Text(
                  "${_cotizaciones.length}",
                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
                ),
              ),
            ),

          // ── Accepting overlay ──
          if (_isAccepting)
            Container(
              color: Colors.black38,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(color: AppTheme.primaryBlue),
                      const SizedBox(height: 16),
                      Text("Confirmando...", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                    ],
                  ),
                ),
              ),
            ),

          // ── Bottom Sheet ──
          DraggableScrollableSheet(
            initialChildSize: 0.45,
            minChildSize: 0.15,
            maxChildSize: 0.85,
            builder: (context, scrollController) {
              return Container(
                decoration: const BoxDecoration(
                  color: AppTheme.bgLight,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(32),
                    topRight: Radius.circular(32),
                  ),
                  boxShadow: [
                    BoxShadow(color: Colors.black12, blurRadius: 20, offset: Offset(0, -5)),
                  ],
                ),
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.all(20),
                  children: [
                    // Handle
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
                    const SizedBox(height: 20),

                    if (_cotizaciones.isEmpty) ...[
                      // ── Waiting state ──
                      const SizedBox(height: 16),
                      Center(
                        child: AnimatedBuilder(
                          animation: _pulseAnimation,
                          builder: (context, child) {
                            return Transform.scale(
                              scale: _pulseAnimation.value,
                              child: Container(
                                width: 80,
                                height: 80,
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryBlue.withOpacity(0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.store_rounded,
                                  color: AppTheme.primaryBlue,
                                  size: 40,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        "Esperando propuestas",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 20, color: AppTheme.textDark),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "Los talleres cercanos están evaluando tu emergencia y preparando sus cotizaciones...",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(fontSize: 14, color: AppTheme.textGray),
                      ),
                      const SizedBox(height: 24),
                      // Loading dots
                      Center(
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: CircularProgressIndicator(
                            color: AppTheme.primaryBlue.withOpacity(0.5),
                            strokeWidth: 3,
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),
                      // Cancel button
                      Center(
                        child: TextButton.icon(
                          onPressed: _cancelarSolicitud,
                          icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFFEF4444)),
                          label: Text(
                            "Cancelar solicitud",
                            style: GoogleFonts.inter(color: const Color(0xFFEF4444), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ] else ...[
                      // ── Cotizaciones header ──
                      Row(
                        children: [
                          const Icon(Icons.receipt_long_rounded, color: AppTheme.primaryBlue, size: 22),
                          const SizedBox(width: 8),
                          Text(
                            "Propuestas recibidas",
                            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.textDark),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Selecciona la mejor opción para tu emergencia",
                        style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray),
                      ),
                      const SizedBox(height: 16),

                      // ── Quote cards ──
                      ..._cotizaciones.map((cot) => _buildQuoteCard(cot)),

                      const SizedBox(height: 8),
                      // Cancel button
                      Center(
                        child: TextButton.icon(
                          onPressed: _cancelarSolicitud,
                          icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFFEF4444)),
                          label: Text(
                            "Cancelar solicitud",
                            style: GoogleFonts.inter(color: const Color(0xFFEF4444), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuoteCard(Map<String, dynamic> cot) {
    final idCot = cot['id_cotizacion'];
    final nombre = cot['taller_nombre'] ?? 'Taller';
    final monto = cot['monto_estimado'] ?? 0;
    final tiempo = cot['tiempo_estimado_minutos'] ?? 0;
    final comentario = cot['comentario'] ?? '';
    final calificacion = cot['taller_calificacion'];
    final lat = cot['taller_latitud'];
    final lng = cot['taller_longitud'];
    final isSelected = _selectedCotizacionId == idCot;

    double? distancia;
    if (lat != null && lng != null) {
      distancia = _calculateDistance(lat.toDouble(), lng.toDouble());
    }

    return GestureDetector(
      onTap: () => _centerOnTaller(cot),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? AppTheme.primaryBlue : Colors.transparent,
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? AppTheme.primaryBlue.withOpacity(0.15)
                  : Colors.black.withOpacity(0.04),
              blurRadius: isSelected ? 16 : 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header: Taller name + rating ──
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.secondaryGreen.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.store_rounded, color: AppTheme.secondaryGreen, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nombre,
                        style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Row(
                        children: [
                          if (calificacion != null) ...[
                            const Icon(Icons.star_rounded, color: AppTheme.accentYellow, size: 16),
                            const SizedBox(width: 2),
                            Text(
                              calificacion.toStringAsFixed(1),
                              style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark),
                            ),
                            const SizedBox(width: 8),
                          ],
                          if (distancia != null) ...[
                            Icon(Icons.location_on_rounded, color: AppTheme.textGray.withOpacity(0.5), size: 14),
                            const SizedBox(width: 2),
                            Text(
                              "${distancia.toStringAsFixed(1)} km",
                              style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textGray),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                // Map pin icon
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isSelected ? AppTheme.primaryBlue.withOpacity(0.1) : Colors.grey.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.map_rounded,
                    color: isSelected ? AppTheme.primaryBlue : AppTheme.textGray,
                    size: 18,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // ── Price + Time row ──
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.bgLight,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.payments_rounded, color: AppTheme.primaryBlue, size: 18),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Precio", style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textGray)),
                            Text(
                              "Bs. $monto",
                              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.textDark),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Container(width: 1, height: 36, color: Colors.grey.shade200),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: AppTheme.accentYellow.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.schedule_rounded, color: AppTheme.accentYellow, size: 18),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Tiempo est.", style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textGray)),
                            Text(
                              "$tiempo min",
                              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.textDark),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // ── Comment ──
            if (comentario.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade100),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.chat_bubble_outline_rounded, size: 16, color: AppTheme.textGray.withOpacity(0.6)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        comentario,
                        style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray, fontStyle: FontStyle.italic),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),

            // ── Action buttons ──
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isAccepting ? null : () => _rechazarCotizacion(cot),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: Text("Rechazar", style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFEF4444),
                      side: const BorderSide(color: Color(0xFFEF4444)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _isAccepting ? null : () => _aceptarCotizacion(cot),
                    icon: const Icon(Icons.check_rounded, size: 18, color: Colors.white),
                    label: Text("Aceptar", style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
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
    {'icon': Icons.timer_off_rounded, 'text': 'El tiempo de espera es muy largo'},
    {'icon': Icons.build_circle_outlined, 'text': 'Ya resolví el problema por mi cuenta'},
    {'icon': Icons.person_search_rounded, 'text': 'Encontré otro servicio de asistencia'},
    {'icon': Icons.error_outline_rounded, 'text': 'Reporté la emergencia por error'},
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
              // Handle
              Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 20),

              // Header
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.cancel_rounded, color: Color(0xFFEF4444), size: 28),
              ),
              const SizedBox(height: 16),
              Text(
                "¿Por qué deseas cancelar?",
                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 20, color: AppTheme.textDark),
              ),
              const SizedBox(height: 6),
              Text(
                "Tu opinión nos ayuda a mejorar el servicio",
                style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textGray),
              ),
              const SizedBox(height: 24),

              // Reason options
              ...List.generate(_reasons.length, (index) {
                final reason = _reasons[index];
                final isSelected = _selectedIndex == index;
                return GestureDetector(
                  onTap: () => setState(() => _selectedIndex = index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: isSelected ? AppTheme.primaryBlue.withOpacity(0.05) : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected ? AppTheme.primaryBlue : Colors.grey.shade200,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          reason['icon'],
                          color: isSelected ? AppTheme.primaryBlue : AppTheme.textGray,
                          size: 22,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            reason['text'],
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                              color: isSelected ? AppTheme.primaryBlue : AppTheme.textDark,
                            ),
                          ),
                        ),
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected ? AppTheme.primaryBlue : Colors.grey.shade400,
                              width: 2,
                            ),
                            color: isSelected ? AppTheme.primaryBlue : Colors.transparent,
                          ),
                          child: isSelected
                              ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                              : null,
                        ),
                      ],
                    ),
                  ),
                );
              }),

              // Custom reason text field
              if (_selectedIndex == _reasons.length - 1) ...[
                const SizedBox(height: 4),
                TextField(
                  controller: _otherController,
                  maxLines: 2,
                  style: GoogleFonts.inter(fontSize: 14, color: AppTheme.textDark),
                  decoration: InputDecoration(
                    hintText: "Escribe tu motivo aquí...",
                    hintStyle: GoogleFonts.inter(fontSize: 14, color: AppTheme.textGray.withOpacity(0.5)),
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
                      borderSide: const BorderSide(color: AppTheme.primaryBlue, width: 2),
                    ),
                    contentPadding: const EdgeInsets.all(16),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],

              const SizedBox(height: 24),

              // Buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.textGray,
                        side: BorderSide(color: Colors.grey.shade300),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text("Volver", style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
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
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        "Confirmar cancelación",
                        style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white),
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
