import 'package:flutter/material.dart';
import 'dart:async';
import 'package:google_fonts/google_fonts.dart';
import '../services/api_service.dart';
import '../theme.dart';

class WorkshopOrderDetailsPage extends StatefulWidget {
  const WorkshopOrderDetailsPage({super.key});

  @override
  State<WorkshopOrderDetailsPage> createState() =>
      _WorkshopOrderDetailsPageState();
}

class _WorkshopOrderDetailsPageState extends State<WorkshopOrderDetailsPage>
    with SingleTickerProviderStateMixin {
  final ApiService _api = ApiService();

  bool _argsLoaded = false;
  int? _idOrden;
  bool _isLoading = true;
  String? _errorMsg;

  // Orden
  Map<String, dynamic>? _orden;

  // Presupuesto (usamos el último o el más reciente)
  Map<String, dynamic>? _presupuesto;

  // Grupos de falla con sus items
  // { grupoFalla: { critico: bool, items: [...], subtotal: double, aprobado: bool } }
  final Map<String, _GrupoFalla> _gruposFalla = {};

  // Bitácora / Timeline
  List<Map<String, dynamic>> _bitacora = [];

  // Tab controller
  late TabController _tabController;

  // Payment state
  bool _isProcessingPayment = false;
  bool _isApprovingBudget = false;
  String _selectedPaymentMethod = 'Tarjeta';

  Timer? _pollingTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_argsLoaded) {
      final args =
          ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;
      if (args != null) {
        _idOrden = args['id_orden'];
      }
      _argsLoaded = true;
      _loadAll();
      _startPolling();
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  void _startPolling() {
    _pollingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      _loadAll(silent: true);
    });
  }

  Future<void> _loadAll({bool silent = false}) async {
    if (_idOrden == null) return;
    if (!silent && mounted) setState(() => _isLoading = true);

    try {
      final resOrden = await _api.getOrdenTaller(_idOrden!);
      final resPresupuestos = await _api.getPresupuestosOrden(_idOrden!);
      final resBitacora = await _api.getBitacoraOrden(_idOrden!);

      if (!mounted) return;

      final ordenData = resOrden.data as Map<String, dynamic>;
      List presupuestosList = resPresupuestos.data ?? [];
      List bitacoraList = resBitacora.data ?? [];

      Map<String, dynamic>? presupuesto;
      if (presupuestosList.isNotEmpty) {
        presupuesto =
            Map<String, dynamic>.from(presupuestosList.last as Map);
      }

      // Construir grupos de falla a partir del presupuesto
      final Map<String, _GrupoFalla> grupos = {};
      if (presupuesto != null && presupuesto['detalles'] != null) {
        for (var detalle in presupuesto['detalles']) {
          final d = Map<String, dynamic>.from(detalle as Map);
          final gf = d['grupo_falla'] ?? 'General';
          if (!grupos.containsKey(gf)) {
            grupos[gf] = _GrupoFalla(
              nombre: gf,
              esCritico: d['es_critico'] == true,
              items: [],
              aprobado: d['es_critico'] == true, // Críticos empiezan aprobados
            );
          }
          grupos[gf]!.items.add(d);
          // Si cualquier ítem del grupo es critico, el grupo completo es critico
          if (d['es_critico'] == true) {
            grupos[gf]!.esCritico = true;
            grupos[gf]!.aprobado = true;
          }
          // Si los detalles ya tienen estado_item, respetar
          if (d['estado_item'] == 'Aprobado') {
            grupos[gf]!.aprobado = true;
          } else if (d['estado_item'] == 'Rechazado') {
            if (!grupos[gf]!.esCritico) {
              grupos[gf]!.aprobado = false;
            }
          }
        }
      }

      setState(() {
        _orden = ordenData;
        _presupuesto = presupuesto;
        _gruposFalla.clear();
        _gruposFalla.addAll(grupos);
        _bitacora = bitacoraList
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _isLoading = false;
        _errorMsg = null;
      });
    } catch (e) {
      debugPrint("Error cargando orden de taller: $e");
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMsg = "Error al cargar los datos. Intenta de nuevo.";
        });
      }
    }
  }

  // --- Aprobar Presupuesto ---
  Future<void> _aprobarPresupuesto() async {
    if (_presupuesto == null) return;
    final idPresupuesto = _presupuesto!['id_presupuesto'];
    if (idPresupuesto == null) return;

    setState(() => _isApprovingBudget = true);

    try {
      final List<Map<String, dynamic>> gruposPayload = [];
      for (var entry in _gruposFalla.entries) {
        gruposPayload.add({
          'grupo_falla': entry.key,
          'aprobado': entry.value.aprobado,
        });
      }

      await _api.aprobarPresupuesto(idPresupuesto, gruposPayload);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "¡Presupuesto enviado exitosamente!",
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppTheme.secondaryGreen,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
        await _loadAll();
      }
    } catch (e) {
      debugPrint("Error aprobando presupuesto: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error al enviar aprobación: $e"),
            backgroundColor: AppTheme.emergencyRed,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isApprovingBudget = false);
    }
  }

  // --- Pagar Reparación ---
  Future<void> _pagarReparacion() async {
    if (_idOrden == null) return;
    setState(() => _isProcessingPayment = true);

    try {
      await _api.pagarReparacion(_idOrden!, _selectedPaymentMethod);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "¡Pago realizado exitosamente!",
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppTheme.secondaryGreen,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
        await _loadAll();
      }
    } catch (e) {
      debugPrint("Error pagando reparación: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error al procesar pago: $e"),
            backgroundColor: AppTheme.emergencyRed,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessingPayment = false);
    }
  }

  // ======================================================================
  //  HELPERS
  // ======================================================================

  String _estadoLabel(String estado) {
    switch (estado) {
      case 'Diagnóstico':
        return '🔍 Diagnóstico';
      case 'Presupuestado':
        return '📋 Presupuestado';
      case 'En Reparación':
        return '🔧 En Reparación';
      case 'Listo para Entrega':
        return '✅ Listo para Entrega';
      case 'Completado':
        return '🏁 Completado';
      case 'Entregado':
        return '🏁 Entregado';
      default:
        return estado;
    }
  }

  Color _estadoColor(String estado) {
    switch (estado) {
      case 'Diagnóstico':
        return const Color(0xFFFF9500);
      case 'Presupuestado':
        return AppTheme.primaryBlue;
      case 'En Reparación':
        return const Color(0xFF5856D6);
      case 'Listo para Entrega':
        return AppTheme.secondaryGreen;
      case 'Completado':
      case 'Entregado':
        return const Color(0xFF34C759);
      default:
        return AppTheme.textGray;
    }
  }

  double get _totalAprobado {
    double total = 0;
    for (var gf in _gruposFalla.values) {
      if (gf.aprobado) {
        for (var item in gf.items) {
          total += (item['subtotal'] ?? 0).toDouble();
        }
      }
    }
    return total;
  }

  double get _totalGeneral {
    double total = 0;
    for (var gf in _gruposFalla.values) {
      for (var item in gf.items) {
        total += (item['subtotal'] ?? 0).toDouble();
      }
    }
    return total;
  }

  bool get _presupuestoYaRespondido {
    if (_presupuesto == null) return false;
    final estado = _presupuesto!['estado'] ?? '';
    return estado == 'Aprobado' ||
        estado == 'Aprobado Parcial' ||
        estado == 'Rechazado';
  }

  bool get _isListoParaEntrega {
    return (_orden?['estado_trabajo'] ?? '') == 'Listo para Entrega';
  }

  bool get _isCompletado {
    final estado = _orden?['estado_trabajo'] ?? '';
    return estado == 'Completado' || estado == 'Entregado';
  }

  // ======================================================================
  //  BUILD
  // ======================================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      appBar: _buildAppBar(),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryBlue))
          : _errorMsg != null
              ? _buildError()
              : _buildBody(),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final estadoTrabajo = _orden?['estado_trabajo'] ?? 'Cargando...';
    return AppBar(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0.5,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        color: AppTheme.textDark,
        onPressed: () => Navigator.pop(context),
      ),
      title: Column(
        children: [
          Text(
            "Orden #${_idOrden ?? '--'}",
            style: GoogleFonts.outfit(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppTheme.textDark,
            ),
          ),
          if (!_isLoading)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              decoration: BoxDecoration(
                color: _estadoColor(estadoTrabajo).withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _estadoLabel(estadoTrabajo),
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: _estadoColor(estadoTrabajo),
                ),
              ),
            ),
        ],
      ),
      centerTitle: true,
      bottom: TabBar(
        controller: _tabController,
        labelColor: AppTheme.primaryBlue,
        unselectedLabelColor: AppTheme.textGray,
        indicatorColor: AppTheme.primaryBlue,
        indicatorWeight: 3,
        labelStyle:
            GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle: GoogleFonts.inter(fontSize: 13),
        tabs: const [
          Tab(icon: Icon(Icons.receipt_long_rounded, size: 20), text: "Presupuesto"),
          Tab(icon: Icon(Icons.timeline_rounded, size: 20), text: "Bitácora"),
          Tab(icon: Icon(Icons.payment_rounded, size: 20), text: "Pago"),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                size: 64, color: AppTheme.emergencyRed.withOpacity(0.6)),
            const SizedBox(height: 16),
            Text(
              _errorMsg!,
              style: GoogleFonts.inter(
                  fontSize: 15, color: AppTheme.textGray),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _loadAll,
              icon: const Icon(Icons.refresh_rounded, size: 20),
              label: const Text("Reintentar"),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(180, 48),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    return TabBarView(
      controller: _tabController,
      children: [
        _buildPresupuestoTab(),
        _buildBitacoraTab(),
        _buildPagoTab(),
      ],
    );
  }

  // ======================================================================
  //  TAB 1: PRESUPUESTO
  // ======================================================================

  Widget _buildPresupuestoTab() {
    if (_presupuesto == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.hourglass_top_rounded,
                  size: 64, color: AppTheme.accentYellow.withOpacity(0.7)),
              const SizedBox(height: 16),
              Text(
                "Tu vehículo está en diagnóstico",
                style: GoogleFonts.outfit(
                    fontSize: 18, fontWeight: FontWeight.bold,
                    color: AppTheme.textDark),
              ),
              const SizedBox(height: 8),
              Text(
                "El taller aún no ha subido un presupuesto.\nTe notificaremos cuando esté listo.",
                style: GoogleFonts.inter(
                    fontSize: 14, color: AppTheme.textGray),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadAll,
      color: AppTheme.primaryBlue,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Resumen header
          _buildBudgetSummaryCard(),
          const SizedBox(height: 20),

          // Grupos de falla
          ..._gruposFalla.entries.map((entry) {
            return _buildGrupoFallaCard(entry.key, entry.value);
          }),

          const SizedBox(height: 16),

          // Total dinámico
          _buildTotalCard(),

          const SizedBox(height: 24),

          // Botón de aprobación
          if (!_presupuestoYaRespondido) ...[
            _isApprovingBudget
                ? const Center(
                    child: CircularProgressIndicator(
                        color: AppTheme.primaryBlue))
                : ElevatedButton.icon(
                    onPressed: _aprobarPresupuesto,
                    icon: const Icon(Icons.check_circle_outline_rounded,
                        size: 22),
                    label: Text(
                      "Confirmar Selección",
                      style: GoogleFonts.outfit(
                          fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.secondaryGreen,
                      minimumSize: const Size(double.infinity, 56),
                    ),
                  ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.secondaryGreen.withOpacity(0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: AppTheme.secondaryGreen.withOpacity(0.3)),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded,
                      color: AppTheme.secondaryGreen, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      "Presupuesto ${_presupuesto!['estado'] ?? ''}",
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.secondaryGreen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildBudgetSummaryCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.primaryBlue,
            AppTheme.primaryBlue.withOpacity(0.85),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryBlue.withOpacity(0.3),
            blurRadius: 15,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Presupuesto",
                style: GoogleFonts.outfit(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  "v${_presupuesto!['version'] ?? '1'}",
                  style: GoogleFonts.inter(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (_presupuesto!['descripcion_general'] != null &&
              _presupuesto!['descripcion_general'].isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _presupuesto!['descripcion_general'],
              style: GoogleFonts.inter(
                  color: Colors.white.withOpacity(0.85), fontSize: 13),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _buildMiniStat(
                  "Grupos", _gruposFalla.length.toString(), Icons.layers_rounded),
              const SizedBox(width: 16),
              _buildMiniStat(
                "Críticos",
                _gruposFalla.values
                    .where((g) => g.esCritico)
                    .length
                    .toString(),
                Icons.warning_amber_rounded,
              ),
              const SizedBox(width: 16),
              _buildMiniStat("Total",
                  "Bs. ${_totalGeneral.toStringAsFixed(0)}", Icons.attach_money_rounded),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniStat(String label, String value, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(height: 4),
            Text(value,
                style: GoogleFonts.outfit(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold)),
            Text(label,
                style: GoogleFonts.inter(
                    color: Colors.white70, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _buildGrupoFallaCard(String nombreGrupo, _GrupoFalla grupo) {
    double subtotalGrupo = 0;
    for (var item in grupo.items) {
      subtotalGrupo += (item['subtotal'] ?? 0).toDouble();
    }

    final bool canToggle = !grupo.esCritico && !_presupuestoYaRespondido;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: grupo.esCritico
              ? AppTheme.emergencyRed.withOpacity(0.3)
              : (grupo.aprobado
                  ? AppTheme.secondaryGreen.withOpacity(0.3)
                  : Colors.grey.withOpacity(0.15)),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          // Header del grupo
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: grupo.esCritico
                  ? AppTheme.emergencyRed.withOpacity(0.05)
                  : (grupo.aprobado
                      ? AppTheme.secondaryGreen.withOpacity(0.05)
                      : Colors.grey.withOpacity(0.03)),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(19)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: grupo.esCritico
                        ? AppTheme.emergencyRed.withOpacity(0.1)
                        : AppTheme.primaryBlue.withOpacity(0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    grupo.esCritico
                        ? Icons.warning_rounded
                        : Icons.build_circle_rounded,
                    color: grupo.esCritico
                        ? AppTheme.emergencyRed
                        : AppTheme.primaryBlue,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nombreGrupo,
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (grupo.esCritico)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.emergencyRed.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                "OBLIGATORIO",
                                style: GoogleFonts.inter(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.emergencyRed,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                "OPCIONAL",
                                style: GoogleFonts.inter(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryBlue,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          const Spacer(),
                          Text(
                            "Bs. ${subtotalGrupo.toStringAsFixed(2)}",
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textDark,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Switch de aprobación
                Switch.adaptive(
                  value: grupo.aprobado,
                  onChanged: canToggle
                      ? (val) {
                          setState(() {
                            grupo.aprobado = val;
                          });
                        }
                      : null,
                  activeColor: grupo.esCritico
                      ? AppTheme.emergencyRed
                      : AppTheme.secondaryGreen,
                  inactiveThumbColor: Colors.grey.shade400,
                ),
              ],
            ),
          ),

          // Items del grupo
          ...grupo.items.map((item) => _buildItemRow(item)),
        ],
      ),
    );
  }

  Widget _buildItemRow(Map<String, dynamic> item) {
    final tipo = item['tipo_item'] ?? 'Repuesto';
    final isManoObra = tipo == 'Mano de Obra';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.grey.withOpacity(0.1)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isManoObra
                ? Icons.engineering_rounded
                : Icons.inventory_2_outlined,
            size: 18,
            color: isManoObra
                ? const Color(0xFF5856D6)
                : AppTheme.accentYellow,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item['item_descripcion'] ?? '',
                  style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppTheme.textDark,
                      fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 2),
                Text(
                  "${item['cantidad'] ?? 1}x — $tipo",
                  style: GoogleFonts.inter(
                      fontSize: 11, color: AppTheme.textGray),
                ),
              ],
            ),
          ),
          Text(
            "Bs. ${(item['subtotal'] ?? 0).toStringAsFixed(2)}",
            style: GoogleFonts.outfit(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textDark),
          ),
        ],
      ),
    );
  }

  Widget _buildTotalCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("Total general:",
                  style: GoogleFonts.inter(
                      fontSize: 13, color: AppTheme.textGray)),
              Text("Bs. ${_totalGeneral.toStringAsFixed(2)}",
                  style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppTheme.textGray,
                      decoration: _totalAprobado != _totalGeneral
                          ? TextDecoration.lineThrough
                          : null)),
            ],
          ),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("Total aprobado:",
                  style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textDark)),
              Text(
                "Bs. ${_totalAprobado.toStringAsFixed(2)}",
                style: GoogleFonts.outfit(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.secondaryGreen,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ======================================================================
  //  TAB 2: BITÁCORA / TIMELINE
  // ======================================================================

  Widget _buildBitacoraTab() {
    if (_bitacora.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timeline_rounded,
                  size: 64, color: AppTheme.primaryBlue.withOpacity(0.3)),
              const SizedBox(height: 16),
              Text(
                "Sin eventos en la bitácora",
                style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textDark),
              ),
              const SizedBox(height: 8),
              Text(
                "Aquí aparecerán los avances de tu reparación.",
                style: GoogleFonts.inter(
                    fontSize: 14, color: AppTheme.textGray),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadAll,
      color: AppTheme.primaryBlue,
      child: ListView.builder(
        padding: const EdgeInsets.all(20),
        itemCount: _bitacora.length,
        itemBuilder: (ctx, i) {
          final entry = _bitacora[i];
          final isLast = i == _bitacora.length - 1;
          return _buildTimelineEntry(entry, isLast, i);
        },
      ),
    );
  }

  Widget _buildTimelineEntry(
      Map<String, dynamic> entry, bool isLast, int index) {
    final nuevoEstado = entry['nuevo_estado'] ?? '';
    final comentario = entry['comentario'] ?? '';
    final fecha = entry['fecha_cambio'] ?? '';
    String fechaFormatted = '';
    if (fecha.isNotEmpty) {
      try {
        final dt = DateTime.parse(fecha);
        fechaFormatted =
            "${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}";
      } catch (_) {
        fechaFormatted = fecha;
      }
    }

    final color = _estadoColor(nuevoEstado);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Timeline line + dot
          SizedBox(
            width: 32,
            child: Column(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: color.withOpacity(0.4),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: isLast
                      ? const Icon(Icons.circle, color: Colors.white, size: 8)
                      : null,
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: color.withOpacity(0.2),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Content card
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border:
                    Border.all(color: color.withOpacity(0.15), width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.03),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: color.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _estadoLabel(nuevoEstado),
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: color,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        fechaFormatted,
                        style: GoogleFonts.inter(
                            fontSize: 10, color: AppTheme.textGray),
                      ),
                    ],
                  ),
                  if (comentario.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      comentario,
                      style: GoogleFonts.inter(
                          fontSize: 13, color: AppTheme.textDark, height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ======================================================================
  //  TAB 3: PAGO
  // ======================================================================

  Widget _buildPagoTab() {
    if (_isCompletado) {
      return _buildPaymentSuccess();
    }

    if (!_isListoParaEntrega) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue.withOpacity(0.06),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.access_time_rounded,
                    size: 56, color: AppTheme.primaryBlue.withOpacity(0.5)),
              ),
              const SizedBox(height: 24),
              Text(
                "Pago no disponible aún",
                style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textDark),
              ),
              const SizedBox(height: 8),
              Text(
                "El pago se habilitará cuando el taller marque tu vehículo como \"Listo para Entrega\".",
                style: GoogleFonts.inter(
                    fontSize: 14, color: AppTheme.textGray, height: 1.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              // Progress indicator
              _buildStatusProgress(),
            ],
          ),
        ),
      );
    }

    // Sección de checkout
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Total card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppTheme.secondaryGreen, Color(0xFF059669)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.secondaryGreen.withOpacity(0.3),
                  blurRadius: 15,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              children: [
                Icon(Icons.check_circle_outline_rounded,
                    color: Colors.white.withOpacity(0.7), size: 36),
                const SizedBox(height: 8),
                Text(
                  "¡Tu vehículo está listo!",
                  style: GoogleFonts.outfit(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  "Realiza el pago para retirarlo",
                  style: GoogleFonts.inter(
                      color: Colors.white.withOpacity(0.8), fontSize: 13),
                ),
                const SizedBox(height: 20),
                Text(
                  "Bs. ${_totalAprobado.toStringAsFixed(2)}",
                  style: GoogleFonts.outfit(
                    color: Colors.white,
                    fontSize: 40,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          // Método de pago
          Text(
            "Método de Pago",
            style: GoogleFonts.outfit(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppTheme.textDark),
          ),
          const SizedBox(height: 16),

          _buildPaymentOption(
              "Tarjeta", Icons.credit_card_rounded, "Visa / Mastercard"),
          const SizedBox(height: 10),
          _buildPaymentOption("QR", Icons.qr_code_rounded, "Código QR"),
          const SizedBox(height: 10),
          _buildPaymentOption(
              "Transferencia", Icons.account_balance_rounded, "Banco"),

          const SizedBox(height: 32),

          // Botón pagar
          if (_isProcessingPayment)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(
                    color: AppTheme.primaryBlue),
              ),
            )
          else
            ElevatedButton.icon(
              onPressed: _pagarReparacion,
              icon: const Icon(Icons.lock_rounded, size: 20),
              label: Text(
                "Pagar Bs. ${_totalAprobado.toStringAsFixed(2)}",
                style: GoogleFonts.outfit(
                    fontSize: 16, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 60),
              ),
            ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              "Pagos procesados de forma segura",
              style: GoogleFonts.inter(
                  fontSize: 12, color: AppTheme.textGray),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildPaymentOption(
      String method, IconData icon, String subtitle) {
    final isSelected = _selectedPaymentMethod == method;
    return GestureDetector(
      onTap: () => setState(() => _selectedPaymentMethod = method),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.primaryBlue.withOpacity(0.06)
              : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? AppTheme.primaryBlue
                : Colors.grey.withOpacity(0.15),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: [
            if (isSelected)
              BoxShadow(
                color: AppTheme.primaryBlue.withOpacity(0.08),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppTheme.primaryBlue.withOpacity(0.1)
                    : Colors.grey.withOpacity(0.06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon,
                  color: isSelected
                      ? AppTheme.primaryBlue
                      : AppTheme.textGray,
                  size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(method,
                      style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                  Text(subtitle,
                      style: GoogleFonts.inter(
                          fontSize: 12, color: AppTheme.textGray)),
                ],
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_circle_rounded,
                  color: AppTheme.primaryBlue, size: 24)
            else
              Icon(Icons.circle_outlined,
                  color: Colors.grey.withOpacity(0.3), size: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusProgress() {
    final estados = [
      'Diagnóstico',
      'Presupuestado',
      'En Reparación',
      'Listo para Entrega'
    ];
    final currentEstado = _orden?['estado_trabajo'] ?? '';
    final currentIdx = estados.indexOf(currentEstado);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: estados.asMap().entries.map((entry) {
          final idx = entry.key;
          final estado = entry.value;
          final isDone = idx <= currentIdx;
          final isCurrent = idx == currentIdx;

          return Padding(
            padding: EdgeInsets.only(
                bottom: idx < estados.length - 1 ? 12 : 0),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: isDone
                        ? _estadoColor(estado)
                        : Colors.grey.withOpacity(0.15),
                    shape: BoxShape.circle,
                    boxShadow: isCurrent
                        ? [
                            BoxShadow(
                              color:
                                  _estadoColor(estado).withOpacity(0.4),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: isDone
                      ? const Icon(Icons.check_rounded,
                          color: Colors.white, size: 16)
                      : Text(
                          "${idx + 1}",
                          style: GoogleFonts.inter(
                              color: Colors.grey, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                ),
                const SizedBox(width: 12),
                Text(
                  _estadoLabel(estado),
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w400,
                    color: isCurrent
                        ? AppTheme.textDark
                        : AppTheme.textGray,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPaymentSuccess() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppTheme.secondaryGreen.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.celebration_rounded,
                  size: 56, color: AppTheme.secondaryGreen),
            ),
            const SizedBox(height: 24),
            Text(
              "¡Reparación Completada!",
              style: GoogleFonts.outfit(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textDark),
            ),
            const SizedBox(height: 8),
            Text(
              "El pago ha sido procesado exitosamente.\nPuedes pasar a retirar tu vehículo.",
              style: GoogleFonts.inter(
                  fontSize: 14, color: AppTheme.textGray, height: 1.5),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.home_rounded, size: 20),
              label: const Text("Volver al Inicio"),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(200, 52),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ======================================================================
//  MODELO INTERNO
// ======================================================================

class _GrupoFalla {
  String nombre;
  bool esCritico;
  List<Map<String, dynamic>> items;
  bool aprobado;

  _GrupoFalla({
    required this.nombre,
    required this.esCritico,
    required this.items,
    required this.aprobado,
  });
}
