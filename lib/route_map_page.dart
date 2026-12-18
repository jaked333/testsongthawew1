import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:songthaew_test/route_color.dart';

/// หน้าจอแผนที่ OpenStreetMap แบบ Realtime แสดงจุดจอด, รถสองแถวจำลอง, ETA และปุ่มรอรถ
class RouteMapPage extends StatefulWidget {
  const RouteMapPage({super.key, required this.route});

  final Map<String, dynamic> route;

  @override
  State<RouteMapPage> createState() => _RouteMapPageState();
}

class _RouteMapPageState extends State<RouteMapPage> {
  static const LatLng _chiangMaiCenter = LatLng(18.7883, 98.9853);
  static const Distance _distance = Distance();
  static const int _stepsPerSegment = 5;
  static const double _assumedSpeedKmh = 25.0;

  late final MapController _mapController;
  late final Stream<List<Map<String, dynamic>>> _stopsStream;
  late final Stream<List<Map<String, dynamic>>> _vehiclesStream;

  StreamSubscription<List<Map<String, dynamic>>>? _stopsSub;
  StreamSubscription<List<Map<String, dynamic>>>? _vehiclesSub;
  Timer? _autoMoveTimer;

  bool _isMapReady = false;
  bool _hasFittedInitialCamera = false;

  bool _isLoadingStops = true;
  String? _stopsError;
  List<_RouteStop> _stops = [];

  String? _vehiclesError;
  List<_RouteVehicle> _vehicles = [];

  int? _selectedStopId;
  final Set<int> _waitingStopIds = <int>{};
  bool _isUpdatingWait = false;

  bool _isAutoMoving = false;
  bool _isUpdatingVehicle = false;
  bool _hasInitializedSimProgress = false;
  int _simSegmentIndex = 0;
  int _simSubStep = 0;

  @override
  void initState() {
    super.initState();
    _mapController = MapController();

    final routeId = widget.route['id'];
    if (routeId == null) {
      _isLoadingStops = false;
      _stopsError = 'ไม่พบรหัสสายรถ (route id)';
      _stopsStream = const Stream.empty();
      _vehiclesStream = const Stream.empty();
      return;
    }

    final client = Supabase.instance.client;
    _stopsStream = client
        .from('stops')
        .stream(primaryKey: ['id'])
        .eq('route_id', routeId);
    _vehiclesStream = client
        .from('vehicles')
        .stream(primaryKey: ['id'])
        .eq('route_id', routeId);

    _subscribeStreams();
  }

  void _subscribeStreams() {
    _stopsSub = _stopsStream.listen(
      (rows) {
        final parsed = <_RouteStop>[];
        for (final row in rows) {
          final stop = _RouteStop.fromMap(row);
          if (stop != null) {
            parsed.add(stop);
          }
        }
        parsed.sort((a, b) => a.stopOrder.compareTo(b.stopOrder));

        if (!mounted) return;
        setState(() {
          _stops = parsed;
          _isLoadingStops = false;
          _stopsError = null;
          if (_stops.isEmpty) {
            _selectedStopId = null;
          } else if (_selectedStopId == null ||
              !_stops.any((s) => s.id == _selectedStopId)) {
            _selectedStopId = _stops.first.id;
          }
        });

        _tryFitInitialCamera();
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _isLoadingStops = false;
          _stopsError = 'ไม่สามารถรับข้อมูลจุดจอดแบบ Realtime ได้: $error';
        });
      },
    );

    _vehiclesSub = _vehiclesStream.listen(
      (rows) {
        final parsed = <_RouteVehicle>[];
        for (final row in rows) {
          final vehicle = _RouteVehicle.fromMap(row);
          if (vehicle != null) {
            parsed.add(vehicle);
          }
        }
        parsed.sort((a, b) => a.label.compareTo(b.label));

        if (!mounted) return;
        setState(() {
          _vehicles = parsed;
          _vehiclesError = null;
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _vehiclesError = 'ไม่สามารถรับตำแหน่งรถแบบ Realtime ได้: $error';
        });
      },
    );
  }

  @override
  void dispose() {
    _autoMoveTimer?.cancel();
    _stopsSub?.cancel();
    _vehiclesSub?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  void _tryFitInitialCamera() {
    if (_hasFittedInitialCamera || !_isMapReady || _stops.isEmpty) return;

    final points = _stops.map((s) => s.point).toList();
    _hasFittedInitialCamera = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (points.length >= 2) {
        final bounds = LatLngBounds.fromPoints(points);
        final hasArea =
            bounds.south != bounds.north || bounds.west != bounds.east;
        if (hasArea) {
          _mapController.fitCamera(
            CameraFit.bounds(
              bounds: bounds,
              padding: const EdgeInsets.fromLTRB(48, 120, 48, 48),
              maxZoom: 16,
            ),
          );
          return;
        }
      }
      _mapController.move(points.first, 15);
    });
  }

  _RouteStop? get _selectedStop {
    if (_stops.isEmpty) return null;
    if (_selectedStopId == null) return _stops.first;
    for (final stop in _stops) {
      if (stop.id == _selectedStopId) return stop;
    }
    return _stops.first;
  }

  _RouteVehicle? get _primaryVehicle =>
      _vehicles.isNotEmpty ? _vehicles.first : null;

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? Colors.red.shade700 : null,
        ),
      );
  }

  Future<void> _toggleWaitForStop(_RouteStop stop) async {
    if (_isUpdatingWait) return;

    final isWaiting = _waitingStopIds.contains(stop.id);
    final fnName = isWaiting
        ? 'decrement_stop_waiting'
        : 'increment_stop_waiting';

    setState(() {
      _isUpdatingWait = true;
    });

    try {
      await Supabase.instance.client.rpc<void>(
        fnName,
        params: {'p_stop_id': stop.id},
      );

      if (!mounted) return;
      setState(() {
        if (isWaiting) {
          _waitingStopIds.remove(stop.id);
        } else {
          _waitingStopIds.add(stop.id);
        }
      });
    } on PostgrestException catch (e) {
      _showSnackBar(
        'อัปเดตสถานะรอรถไม่สำเร็จ (${e.code ?? 'error'}): ${e.message}',
        isError: true,
      );
    } catch (e) {
      _showSnackBar('อัปเดตสถานะรอรถไม่สำเร็จ: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isUpdatingWait = false;
        });
      }
    }
  }

  void _initSimulationIndexIfNeeded(LatLng currentVehiclePoint) {
    if (_hasInitializedSimProgress || _stops.length < 2) return;

    var nearestIndex = 0;
    var minMeters = double.infinity;
    for (var i = 0; i < _stops.length; i++) {
      final meters = _distance.as(
        LengthUnit.Meter,
        currentVehiclePoint,
        _stops[i].point,
      );
      if (meters < minMeters) {
        minMeters = meters;
        nearestIndex = i;
      }
    }

    _simSegmentIndex = nearestIndex;
    _simSubStep = 0;
    _hasInitializedSimProgress = true;
  }

  LatLng _computeNextVehiclePosition(_RouteVehicle vehicle) {
    _initSimulationIndexIfNeeded(vehicle.point);

    final totalStops = _stops.length;
    if (_simSegmentIndex >= totalStops) {
      _simSegmentIndex = 0;
      _simSubStep = 0;
    }

    final start = _stops[_simSegmentIndex].point;
    final end = _stops[(_simSegmentIndex + 1) % totalStops].point;

    _simSubStep += 1;
    final t = _simSubStep / _stepsPerSegment;
    final nextLat = start.latitude + (end.latitude - start.latitude) * t;
    final nextLng = start.longitude + (end.longitude - start.longitude) * t;

    if (_simSubStep >= _stepsPerSegment) {
      _simSegmentIndex = (_simSegmentIndex + 1) % totalStops;
      _simSubStep = 0;
    }

    return LatLng(nextLat, nextLng);
  }

  Future<void> _moveVehicleOneStep() async {
    if (_isUpdatingVehicle) return;

    final vehicle = _primaryVehicle;
    if (vehicle == null) {
      _stopAutoMove();
      _showSnackBar('ไม่พบข้อมูลรถในตาราง vehicles สำหรับสายนี้', isError: true);
      return;
    }

    if (_stops.length < 2) {
      _stopAutoMove();
      _showSnackBar('ต้องมีจุดจอดอย่างน้อย 2 จุดเพื่อจำลองการวิ่ง', isError: true);
      return;
    }

    final nextPoint = _computeNextVehiclePosition(vehicle);

    setState(() {
      _isUpdatingVehicle = true;
    });

    try {
      await Supabase.instance.client
          .from('vehicles')
          .update({
            'lat': nextPoint.latitude,
            'lng': nextPoint.longitude,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', vehicle.id);
    } on PostgrestException catch (e) {
      _showSnackBar(
        'อัปเดตตำแหน่งรถไม่สำเร็จ (${e.code ?? 'error'}): ${e.message}',
        isError: true,
      );
    } catch (e) {
      _showSnackBar('อัปเดตตำแหน่งรถไม่สำเร็จ: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isUpdatingVehicle = false;
        });
      }
    }
  }

  void _toggleAutoMove() {
    if (_isAutoMoving) {
      _stopAutoMove();
      return;
    }

    if (_primaryVehicle == null || _stops.length < 2) {
      _showSnackBar(
        'ต้องมีรถในตาราง vehicles และจุดจอดอย่างน้อย 2 จุด',
        isError: true,
      );
      return;
    }

    setState(() {
      _isAutoMoving = true;
    });

    _moveVehicleOneStep();
    _autoMoveTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _moveVehicleOneStep(),
    );
  }

  void _stopAutoMove() {
    _autoMoveTimer?.cancel();
    _autoMoveTimer = null;
    if (mounted && _isAutoMoving) {
      setState(() {
        _isAutoMoving = false;
      });
    }
  }

  String _formatEtaText(_RouteVehicle? vehicle, _RouteStop? stop) {
    if (vehicle == null) {
      return 'ยังไม่มีตำแหน่งรถในสายนี้';
    }
    if (stop == null) {
      return 'ยังไม่ได้เลือกจุดจอด';
    }

    final meters = _distance.as(LengthUnit.Meter, vehicle.point, stop.point);
    if (meters < 100) {
      return 'รถใกล้ถึงแล้ว (< 1 นาที)';
    }

    final km = meters / 1000.0;
    final metersPerMinute = (_assumedSpeedKmh * 1000.0) / 60.0;
    final minutes = math.max(1, (meters / metersPerMinute).ceil());
    return 'ห่าง ${km.toStringAsFixed(1)} กม. • อีกประมาณ $minutes นาทีถึง';
  }

  void _onStopTapped(_RouteStop initialStop, Color routeColor) {
    setState(() {
      _selectedStopId = initialStop.id;
    });

    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final currentStop = _stops.firstWhere(
              (s) => s.id == initialStop.id,
              orElse: () => initialStop,
            );
            final isWaiting = _waitingStopIds.contains(currentStop.id);
            final etaText = _formatEtaText(_primaryVehicle, currentStop);

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: routeColor,
                          foregroundColor: Colors.white,
                          child: Text(
                            '${currentStop.stopOrder}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'จุดจอดที่ ${currentStop.stopOrder}',
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                              Text(
                                currentStop.name,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                        Chip(
                          avatar: const Icon(Icons.people, size: 16),
                          label: Text('รอ ${currentStop.waitingCount} คน'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      etaText,
                      style: TextStyle(
                        color: routeColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ETA โดยประมาณ (เส้นตรง ~25 กม./ชม.)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _isUpdatingWait
                          ? null
                          : () async {
                              setSheetState(() {});
                              await _toggleWaitForStop(currentStop);
                              if (sheetContext.mounted) {
                                setSheetState(() {});
                              }
                            },
                      style: isWaiting
                          ? FilledButton.styleFrom(
                              backgroundColor: Colors.grey.shade700,
                            )
                          : null,
                      icon: Icon(
                        isWaiting
                            ? Icons.cancel_outlined
                            : Icons.pan_tool_alt_outlined,
                      ),
                      label: Text(
                        isWaiting ? 'ยกเลิกการรอ' : 'รอรถที่จุดนี้',
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final routeName = widget.route['name']?.toString() ?? '(ไม่มีชื่อสาย)';
    final colorText = widget.route['color']?.toString() ?? '-';
    final fare = widget.route['fare']?.toString() ?? '-';
    final routeColor =
        parseRouteColor(widget.route['color']) ??
        Theme.of(context).colorScheme.primary;
    final selectedStop = _selectedStop;
    final primaryVehicle = _primaryVehicle;

    return Scaffold(
      appBar: AppBar(
        title: Text(routeName),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Column(
        children: [
          _RouteSummaryBar(
            routeName: routeName,
            colorText: colorText,
            fare: fare,
            stopCount: _isLoadingStops ? null : _stops.length,
            routeColor: routeColor,
          ),
          if (_vehiclesError != null)
            MaterialBanner(
              content: Text(_vehiclesError!),
              backgroundColor: Colors.red.shade50,
              actions: const [SizedBox.shrink()],
            ),
          Expanded(
            child: Stack(
              children: [
                _buildMapArea(routeColor, selectedStop),
                if (!_isLoadingStops &&
                    _stopsError == null &&
                    selectedStop != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 12,
                    child: _SelectedStopEtaCard(
                      stop: selectedStop,
                      routeColor: routeColor,
                      etaText: _formatEtaText(primaryVehicle, selectedStop),
                      isWaiting: _waitingStopIds.contains(selectedStop.id),
                      isUpdatingWait: _isUpdatingWait,
                      onToggleWait: () => _toggleWaitForStop(selectedStop),
                    ),
                  ),
              ],
            ),
          ),
          _SimulationControlBar(
            vehicle: primaryVehicle,
            hasEnoughStops: _stops.length >= 2,
            isAutoMoving: _isAutoMoving,
            isUpdatingVehicle: _isUpdatingVehicle,
            onMoveOneStep: _moveVehicleOneStep,
            onToggleAutoMove: _toggleAutoMove,
          ),
        ],
      ),
    );
  }

  Widget _buildMapArea(Color routeColor, _RouteStop? selectedStop) {
    if (_isLoadingStops) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('กำลังเชื่อมต่อข้อมูล Realtime ของสายรถ...'),
          ],
        ),
      );
    }

    if (_stopsError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 12),
              const Text(
                'ไม่สามารถดึงข้อมูลจุดจอดได้',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _stopsError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ],
          ),
        ),
      );
    }

    if (_stops.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.location_off_outlined, color: Colors.orange, size: 48),
              SizedBox(height: 12),
              Text(
                'ไม่พบจุดจอดสำหรับสายรถนี้',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 8),
              Text(
                'กรุณาตรวจสอบข้อมูลในตาราง stops, การเปิด Realtime Replication '
                'และ RLS (Row Level Security) Policy ใน Supabase ว่าอนุญาตให้ SELECT แล้วหรือยัง',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final stopPoints = _stops.map((s) => s.point).toList();

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: _chiangMaiCenter,
        initialZoom: 13.5,
        onMapReady: () {
          _isMapReady = true;
          _tryFitInitialCamera();
        },
      ),
      children: [
        // หมายเหตุ: OpenStreetMap public tile server เหมาะสำหรับทดสอบและพัฒนาเท่านั้น
        // สำหรับระบบใช้งานจริง (Production) ควรใช้ Tile provider หรือโฮสต์ Tile server เอง
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.songthaew.chiangmai.test',
        ),
        if (stopPoints.length >= 2)
          PolylineLayer(
            polylines: [
              Polyline(
                points: stopPoints,
                color: routeColor,
                strokeWidth: 5,
                borderColor: Colors.white,
                borderStrokeWidth: 1.5,
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            ..._stops.map(
              (stop) => _buildStopMarker(
                stop: stop,
                routeColor: routeColor,
                isSelected: selectedStop?.id == stop.id,
              ),
            ),
            ..._vehicles.map(
              (vehicle) => _buildVehicleMarker(
                vehicle: vehicle,
                routeColor: routeColor,
              ),
            ),
          ],
        ),
        SafeArea(
          child: SimpleAttributionLayer.singleLink(
            text: '© OpenStreetMap contributors',
          ),
        ),
      ],
    );
  }

  Marker _buildStopMarker({
    required _RouteStop stop,
    required Color routeColor,
    required bool isSelected,
  }) {
    return Marker(
      point: stop.point,
      width: 50,
      height: 50,
      child: GestureDetector(
        onTap: () => _onStopTapped(stop, routeColor),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Container(
              width: isSelected ? 38 : 34,
              height: isSelected ? 38 : 34,
              decoration: BoxDecoration(
                color: routeColor,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? Colors.black87 : Colors.white,
                  width: isSelected ? 3 : 2.5,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                '${stop.stopOrder}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
            if (stop.waitingCount > 0)
              Positioned(
                right: 0,
                top: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.deepOrange,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: Text(
                    '${stop.waitingCount}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Marker _buildVehicleMarker({
    required _RouteVehicle vehicle,
    required Color routeColor,
  }) {
    return Marker(
      point: vehicle.point,
      width: 120,
      height: 62,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              vehicle.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: routeColor, width: 3),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 5,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              Icons.directions_bus_filled,
              color: routeColor,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteSummaryBar extends StatelessWidget {
  const _RouteSummaryBar({
    required this.routeName,
    required this.colorText,
    required this.fare,
    required this.stopCount,
    required this.routeColor,
  });

  final String routeName;
  final String colorText;
  final String fare;
  final int? stopCount;
  final Color routeColor;

  @override
  Widget build(BuildContext context) {
    final stopsLabel = stopCount == null ? 'กำลังโหลด...' : '$stopCount จุดจอด';
    return Material(
      elevation: 2,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: routeColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black26),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$routeName • สี: $colorText • $stopsLabel',
                style: const TextStyle(fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: routeColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$fare บาท',
                style: TextStyle(
                  color: routeColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectedStopEtaCard extends StatelessWidget {
  const _SelectedStopEtaCard({
    required this.stop,
    required this.routeColor,
    required this.etaText,
    required this.isWaiting,
    required this.isUpdatingWait,
    required this.onToggleWait,
  });

  final _RouteStop stop;
  final Color routeColor;
  final String etaText;
  final bool isWaiting;
  final bool isUpdatingWait;
  final VoidCallback onToggleWait;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 4,
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.96),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: routeColor,
                  foregroundColor: Colors.white,
                  child: Text(
                    '${stop.stopOrder}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'จุดจอดที่ ${stop.stopOrder}: ${stop.name}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.deepOrange.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'รอ ${stop.waitingCount} คน',
                    style: TextStyle(
                      color: Colors.deepOrange.shade800,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        etaText,
                        style: TextStyle(
                          color: routeColor,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        'ETA โดยประมาณ (เส้นตรง ~25 กม./ชม.)',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: isUpdatingWait ? null : onToggleWait,
                  style: isWaiting
                      ? FilledButton.styleFrom(
                          backgroundColor: Colors.grey.shade700,
                        )
                      : null,
                  icon: Icon(
                    isWaiting
                        ? Icons.cancel_outlined
                        : Icons.pan_tool_alt_outlined,
                    size: 18,
                  ),
                  label: Text(isWaiting ? 'ยกเลิกการรอ' : 'รอรถที่จุดนี้'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SimulationControlBar extends StatelessWidget {
  const _SimulationControlBar({
    required this.vehicle,
    required this.hasEnoughStops,
    required this.isAutoMoving,
    required this.isUpdatingVehicle,
    required this.onMoveOneStep,
    required this.onToggleAutoMove,
  });

  final _RouteVehicle? vehicle;
  final bool hasEnoughStops;
  final bool isAutoMoving;
  final bool isUpdatingVehicle;
  final VoidCallback onMoveOneStep;
  final VoidCallback onToggleAutoMove;

  @override
  Widget build(BuildContext context) {
    final currentVehicle = vehicle;
    final canSimulate = currentVehicle != null && hasEnoughStops;

    return Material(
      elevation: 6,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade700,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'โหมดทดสอบ',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      currentVehicle != null
                          ? 'จำลองรถวิ่ง Realtime: ${currentVehicle.label}'
                          : 'ไม่พบข้อมูลรถในตาราง vehicles สำหรับสายนี้',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: canSimulate && !isUpdatingVehicle
                          ? onMoveOneStep
                          : null,
                      icon: const Icon(Icons.skip_next),
                      label: const Text('ขยับรถ 1 สเต็ป'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: canSimulate ? onToggleAutoMove : null,
                      style: isAutoMoving
                          ? FilledButton.styleFrom(
                              backgroundColor: Colors.red.shade600,
                            )
                          : null,
                      icon: Icon(isAutoMoving ? Icons.stop : Icons.play_arrow),
                      label: Text(isAutoMoving ? 'หยุด' : 'วิ่งอัตโนมัติ'),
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

class _RouteStop {
  const _RouteStop({
    required this.id,
    required this.stopOrder,
    required this.name,
    required this.point,
    required this.waitingCount,
  });

  final int id;
  final int stopOrder;
  final String name;
  final LatLng point;
  final int waitingCount;

  static _RouteStop? fromMap(Map<String, dynamic> map) {
    final id = _toInt(map['id']);
    final lat = _toDouble(map['lat']);
    final lng = _toDouble(map['lng']);
    if (id == null || lat == null || lng == null) return null;

    return _RouteStop(
      id: id,
      stopOrder: _toInt(map['stop_order']) ?? 0,
      name: map['name']?.toString() ?? '(ไม่มีชื่อจุดจอด)',
      point: LatLng(lat, lng),
      waitingCount: _toInt(map['waiting_count']) ?? 0,
    );
  }
}

class _RouteVehicle {
  const _RouteVehicle({
    required this.id,
    required this.label,
    required this.point,
    this.updatedAt,
  });

  final dynamic id;
  final String label;
  final LatLng point;
  final String? updatedAt;

  static _RouteVehicle? fromMap(Map<String, dynamic> map) {
    final id = map['id'];
    final lat = _toDouble(map['lat']);
    final lng = _toDouble(map['lng']);
    if (id == null || lat == null || lng == null) return null;

    return _RouteVehicle(
      id: id,
      label: map['label']?.toString() ?? 'รถสองแถว',
      point: LatLng(lat, lng),
      updatedAt: map['updated_at']?.toString(),
    );
  }
}

double? _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value == null) return null;
  return double.tryParse(value.toString());
}

int? _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value == null) return null;
  return int.tryParse(value.toString());
}
