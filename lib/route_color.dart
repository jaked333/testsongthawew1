import 'package:material_ui/material_ui.dart';

/// แปลงค่าสีของสายรถจาก Supabase (ทั้ง hex และชื่อสีภาษาไทย/อังกฤษ) ให้เป็น [Color]
/// โดยเลือกโทนที่ตัดกับพื้นแผนที่ OpenStreetMap เพื่อให้อ่านง่าย
Color? parseRouteColor(dynamic rawColor) {
  if (rawColor == null) return null;
  final text = rawColor.toString().trim();
  final hex = text.startsWith('#') ? text.substring(1) : text;
  if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) {
    return Color(int.parse('FF$hex', radix: 16));
  }
  if (RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(hex)) {
    return Color(int.parse(hex, radix: 16));
  }
  switch (text.toLowerCase()) {
    case 'red':
    case 'แดง':
      return Colors.red.shade600;
    case 'blue':
    case 'น้ำเงิน':
    case 'ฟ้า':
      return Colors.blue.shade600;
    case 'green':
    case 'เขียว':
      return Colors.green.shade600;
    case 'yellow':
    case 'เหลือง':
      return Colors.amber.shade800;
    case 'orange':
    case 'ส้ม':
      return Colors.deepOrange.shade600;
    case 'purple':
    case 'ม่วง':
      return Colors.purple.shade600;
    case 'white':
    case 'ขาว':
      return Colors.blueGrey.shade500;
    default:
      return null;
  }
}
