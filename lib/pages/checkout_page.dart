import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../theme.dart';
import '../config/api_config.dart';
import '../services/api_service.dart';

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key});

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  final _cardNumber = TextEditingController();
  final _expiryDate = TextEditingController();
  final _cvc = TextEditingController();
  final ApiService _apiService = ApiService();

  bool _isProcessing = false;
  bool _argsLoaded = false;
  int? _idIncidente;

  String _tipoProblema = "Auxilio Vial";
  String _tallerNombre = "Taller Asignado";
  double _montoPago = 50.0;
  double _montoBase = 50.0;
  double _montoAdicional = 0.0;
  String? _motivoAdicional;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_argsLoaded) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      if (args != null) {
        _idIncidente = args['id_incidente'];
        _fetchIncidenteDetalles();
      }
      _argsLoaded = true;
    }
  }

  Future<void> _fetchIncidenteDetalles() async {
    if (_idIncidente == null) return;
    try {
      final response = await _apiService.getIncidenteTracking(_idIncidente!);
      if (response.statusCode == 200) {
        final data = response.data;
        if (mounted) {
          setState(() {
            _tipoProblema = data['tipo_problema'] ?? "Auxilio Vial";
            _tallerNombre = data['taller_nombre'] ?? "Taller Asiscar";
            _montoPago = (data['monto_pago'] != null)
                ? (data['monto_pago'] as num).toDouble()
                : 50.0;
            _montoBase = (data['monto_base'] != null)
                ? (data['monto_base'] as num).toDouble()
                : _montoPago;
            _montoAdicional = (data['monto_adicional'] != null)
                ? (data['monto_adicional'] as num).toDouble()
                : 0.0;
            _motivoAdicional = data['motivo_adicional'];
          });
        }
      }
    } catch (e) {
      debugPrint("Error cargando detalles de cobro: $e");
    }
  }

  void _showError(String message) {
    if (mounted) {
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _processPayment() async {
    if (_cardNumber.text.trim().length < 16 ||
        _expiryDate.text.trim().isEmpty ||
        _cvc.text.trim().length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Por favor, ingresa datos de tarjeta válidos."),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isProcessing = true);

    try {
      final response = await _apiService.crearIntentoPago(
        _idIncidente ?? 1,
        (_montoPago * 100).toInt(),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final resData = response.data;
        final paymentIntentId = resData['paymentIntentId'];

        if (paymentIntentId == null) {
          _showError("No se recibió el ID de intención de pago de Stripe.");
          return;
        }

        final confirmResponse = await _apiService.confirmarPago(
          _idIncidente ?? 1,
          paymentIntentId,
        );

        if (confirmResponse.statusCode == 200 || confirmResponse.statusCode == 201) {
          if (mounted) {
            setState(() => _isProcessing = false);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text("¡Pago aprobado por Stripe!"),
                backgroundColor: AppTheme.secondaryGreen,
              ),
            );
            Navigator.pushReplacementNamed(
              context,
              '/tracking',
              arguments: {'id_incidente': _idIncidente ?? 1},
            );
          }
        } else {
          String errorMsg = "Error confirmando el pago en el servidor.";
          try {
            final errorData = confirmResponse.data;
            errorMsg = errorData['detail'] ?? errorMsg;
          } catch (_) {}
          _showError(errorMsg);
        }
      } else {
        String errorMsg = "Error registrando intención de pago.";
        try {
          final errorData = response.data;
          errorMsg = errorData['detail'] ?? errorMsg;
        } catch (_) {}
        _showError(errorMsg);
      }
    } catch (e) {
      debugPrint("Error procesando pago: $e");
      _showError("Error de conexión al procesar el pago.");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      appBar: AppBar(
        title: Text(
          "Pagar Servicio",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 20),
        ),
        automaticallyImplyLeading: false, // El usuario no debe escapar del pago
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppTheme.primaryBlue, Color(0xFF0056B3)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                children: [
                  Text(
                    "Total a Pagar",
                    style: GoogleFonts.inter(
                      color: Colors.white70,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "Bs. ${_montoPago.toStringAsFixed(2)}",
                    style: GoogleFonts.outfit(
                      color: Colors.white,
                      fontSize: 40,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_montoAdicional > 0) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text("Cotización base:", style: GoogleFonts.inter(color: Colors.white70, fontSize: 13)),
                        Text("Bs. ${_montoBase.toStringAsFixed(2)}", style: GoogleFonts.inter(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text("Adicional (${_motivoAdicional ?? 'Repuestos'}):", style: GoogleFonts.inter(color: Colors.white70, fontSize: 13), overflow: TextOverflow.ellipsis),
                        ),
                        Text("Bs. ${_montoAdicional.toStringAsFixed(2)}", style: GoogleFonts.inter(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const Divider(color: Colors.white24, height: 20, thickness: 1),
                  ],
                  Text(
                    "Servicio: $_tallerNombre",
                    style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
                  ),
                  Text(
                    _tipoProblema,
                    style: GoogleFonts.inter(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 40),

            Text(
              "Detalles de la Tarjeta",
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.bold,
                fontSize: 18,
                color: AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 16),

            TextField(
              controller: _cardNumber,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                hintText: "Número de Tarjeta",
                prefixIcon: Icon(
                  Icons.credit_card_rounded,
                  color: AppTheme.textGray,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _expiryDate,
                    keyboardType: TextInputType.datetime,
                    decoration: const InputDecoration(hintText: "MM/AA"),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: _cvc,
                    keyboardType: TextInputType.number,
                    obscureText: true,
                    decoration: const InputDecoration(hintText: "CVC"),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 48),

            if (_isProcessing)
              const Center(
                child: CircularProgressIndicator(color: AppTheme.primaryBlue),
              )
            else
              ElevatedButton.icon(
                onPressed: _processPayment,
                icon: const Icon(Icons.lock_rounded, size: 20),
                label: const Text("Pagar seguro con Stripe"),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 60),
                ),
              ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                "Pagos procesados de forma segura con Stripe",
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppTheme.textGray,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
