import 'package:flutter_test/flutter_test.dart';

import 'package:songthaew_test/main.dart';

void main() {
  testWidgets('Shows configuration prompt when Supabase keys are placeholders', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const SongthaewTestApp(
        initError: 'ยังไม่ได้ตั้งค่า SUPABASE_URL และ SUPABASE_ANON_KEY',
      ),
    );

    expect(find.text('ไม่สามารถดึงข้อมูลได้'), findsOneWidget);
  });
}
