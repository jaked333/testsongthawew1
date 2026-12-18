import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:songthaew_test/route_color.dart';
import 'package:songthaew_test/route_map_page.dart';

// ============================================================================
// จุดตั้งค่าการเชื่อมต่อ Supabase (แก้เฉพาะ 2 ค่านี้ หรือส่งผ่าน --dart-define)
// ใช้เฉพาะ Project URL และ Client/Publishable Key (หรือ anon key) เท่านั้น
// ห้ามใช้ service_role / secret key ในแอปฝั่ง Client เด็ดขาด
// ============================================================================
const String supabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://tovwvbpxqyatqrjijyrg.supabase.co',
);

const String supabasePublishableKey = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
  defaultValue: String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'sb_publishable_VoTzYPvbw_uSTqwgVR19Ag_fcdzlgU7',
  ),
);

bool get _isSupabaseConfigured =>
    supabaseUrl.isNotEmpty && supabasePublishableKey.isNotEmpty;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? initError;
  if (_isSupabaseConfigured) {
    try {
      await Supabase.initialize(
        url: supabaseUrl,
        publishableKey: supabasePublishableKey,
      );
    } catch (e) {
      initError = 'เริ่มต้นการเชื่อมต่อ Supabase ไม่สำเร็จ: $e';
    }
  } else {
    initError =
        'ยังไม่ได้ตั้งค่า SUPABASE_URL และ SUPABASE_PUBLISHABLE_KEY\n'
        'กรุณาใส่ค่าใน lib/main.dart หรือส่งผ่าน --dart-define';
  }

  runApp(SongthaewTestApp(initError: initError));
}

class SongthaewTestApp extends StatelessWidget {
  const SongthaewTestApp({super.key, this.initError});

  final String? initError;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Songthaew Routes Test',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: RoutesTestPage(initError: initError),
    );
  }
}

class RoutesTestPage extends StatefulWidget {
  const RoutesTestPage({super.key, this.initError});

  final String? initError;

  @override
  State<RoutesTestPage> createState() => _RoutesTestPageState();
}

class _RoutesTestPageState extends State<RoutesTestPage> {
  bool _isLoading = false;
  String? _errorMessage;
  List<Map<String, dynamic>> _routes = [];

  @override
  void initState() {
    super.initState();
    if (widget.initError != null) {
      _errorMessage = widget.initError;
    } else {
      _fetchRoutes();
    }
  }

  Future<void> _fetchRoutes() async {
    if (!_isSupabaseConfigured) {
      setState(() {
        _isLoading = false;
        _errorMessage =
            'ยังไม่ได้ตั้งค่า SUPABASE_URL และ SUPABASE_PUBLISHABLE_KEY\n'
            'กรุณาใส่ค่าใน lib/main.dart หรือส่งผ่าน --dart-define';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final data = await Supabase.instance.client
          .from('routes')
          .select('id, name, color, fare');

      if (!mounted) return;
      setState(() {
        _routes = List<Map<String, dynamic>>.from(data);
        _isLoading = false;
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Supabase Error (${e.code ?? 'unknown'}): ${e.message}';
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'เกิดข้อผิดพลาดในการเชื่อมต่อ: $e';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ทดสอบเชื่อมต่อ Supabase: routes'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _fetchRoutes,
            icon: const Icon(Icons.refresh),
            tooltip: 'โหลดข้อมูลใหม่',
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('กำลังดึงข้อมูลจากตาราง routes...'),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 12),
              const Text(
                'ไม่สามารถดึงข้อมูลได้',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.redAccent),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: widget.initError == null ? _fetchRoutes : null,
                icon: const Icon(Icons.refresh),
                label: const Text('ลองใหม่'),
              ),
            ],
          ),
        ),
      );
    }

    if (_routes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.inbox_outlined, color: Colors.orange, size: 48),
              const SizedBox(height: 12),
              const Text(
                'ไม่พบข้อมูลในตาราง routes',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'หากเพิ่มข้อมูลในตารางแล้วแต่ยังไม่ขึ้น กรุณาตรวจสอบการตั้งค่า RLS '
                '(Row Level Security) Policy ใน Supabase ว่าอนุญาตให้ SELECT สำหรับ anon/public แล้วหรือยัง',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _fetchRoutes,
                icon: const Icon(Icons.refresh),
                label: const Text('โหลดใหม่'),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetchRoutes,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _routes.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final route = _routes[index];
          final id = route['id']?.toString() ?? '-';
          final name = route['name']?.toString() ?? '(ไม่มีชื่อสาย)';
          final colorText = route['color']?.toString() ?? '-';
          final fare = route['fare']?.toString() ?? '-';
          final parsedColor = parseRouteColor(route['color']);

          return ListTile(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => RouteMapPage(route: route),
                ),
              );
            },
            leading: CircleAvatar(
              backgroundColor: parsedColor ?? Theme.of(context).colorScheme.primaryContainer,
              child: Icon(
                Icons.directions_bus,
                color: parsedColor != null ? Colors.white : null,
              ),
            ),
            title: Text(name),
            subtitle: Text('ID: $id • สีรถ: $colorText'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$fare บาท',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right),
              ],
            ),
          );
        },
      ),
    );
  }
}
