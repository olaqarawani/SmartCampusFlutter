// screens/diagnostics/diagnostics_hub.dart
//
// شاشة رئيسية تجمع كل اختبارات التشخيص

import 'package:flutter/material.dart';
import '../../config/app_colors.dart';
import '../../config/app_constants.dart';
import '../../widgets/common/app_header.dart';
import '../../widgets/common/app_card.dart';
import 'test_1_raw_sensors.dart';
import 'test_2_step_detection.dart';
import 'test_3_wifi_scan.dart';
import 'test_4_localization_repeat.dart';
import 'test_5_magnetometer.dart';
import 'test_6_wifi_cache_period.dart';
import 'test_7_pdr_drift.dart';
import 'test_8_refresh_cache_behavior.dart';
import 'test_9_pdr_heading.dart';
import 'test_10_heading_map_calibration.dart';
import 'test_11_pdr_step_movement.dart';
import 'test_12_fusion.dart';
import 'test_13_heading_directions.dart';
import 'test_14_heading_validation.dart';

class DiagnosticsHubScreen extends StatelessWidget {
  const DiagnosticsHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const AppHeader(title: 'Diagnostics', showBackButton: true),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppConstants.screenPadding,
          8,
          AppConstants.screenPadding,
          16,
        ),
        children: [
          const Card(
            color: Color(0xFFFFF3CD),
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '📋 خطة الاختبار',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '1. شغلي Test 1 وضعي الهاتف على الطاولة لمدة 10 ثوان.\n'
                    '   → تأكدي إنه "STATIONARY"\n\n'
                    '2. في Test 1، حركي يدك مرة واحدة.\n'
                    '   → تأكدي إن peak count زاد\n\n'
                    '3. شغلي Test 2 وامشي 20 خطوة.\n'
                    '   → كم خطوة عَدَّها؟ المتوقع 17-23\n\n'
                    '4. شغلي Test 2 وحركي الهاتف عشوائياً (بدون مشي).\n'
                    '   → المتوقع 0 خطوات (أو أقل من 3)\n\n'
                    '5. شغلي Test 3 لمدة دقيقة.\n'
                    '   → كم scan طلع STALE؟\n\n'
                    '6. شغلي Test 4 في غرفة واحدة لمدة دقيقة.\n'
                    '   → تشخيص أتوماتيكي للسبب الجذري',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _testCard(
            context,
            number: '1',
            title: 'Raw Sensors Viewer',
            description: 'اعرض accelerometer / magnetometer / gyroscope خام. '
                'لاختبار: هل الحساسات تشتغل أصلاً؟ كم noise floor؟',
            color: Colors.blue,
            icon: Icons.sensors,
            target: const Test1RawSensorsScreen(),
          ),
          _testCard(
            context,
            number: '2',
            title: 'Step Detection',
            description:
                'اختبر منطق عد الخطوات. اضبطي الـ thresholds مباشرة وشوفي '
                'كل peak كيف اتعامل معاه: counted / ignored / pending.',
            color: Colors.green,
            icon: Icons.directions_walk,
            target: const Test2StepDetectionScreen(),
          ),
          _testCard(
            context,
            number: '3',
            title: 'WiFi Scan + Stale Detection',
            description: 'اعمل WiFi scans متتالية وشوف الـ signature. '
                'هل Android يرجع cached results؟ كم %؟',
            color: Colors.purple,
            icon: Icons.wifi_find,
            target: const Test3WifiScanScreen(),
          ),
          _testCard(
            context,
            number: '4',
            title: 'Localization Repeat',
            description:
                'يعمل full predict loop ويعطي تشخيص: المشكلة في WiFi cache '
                'أو GNN stuck أو SmartDecider sticky؟',
            color: Colors.deepOrange,
            icon: Icons.repeat,
            target: const Test4LocalizationRepeatScreen(),
          ),
          _testCard(
            context,
            number: '5',
            title: '🧲 Magnetometer Deep Diagnostic',
            description: 'يشخّص لماذا الـ magnetometer لا يعمل. يخبرك إذا كان '
                'الـ hardware موجود ولا، أو يحتاج calibration.',
            color: Colors.teal,
            icon: Icons.compass_calibration,
            target: const Test5MagnetometerScreen(),
          ),
          _testCard(
            context,
            number: '6',
            title: '⏱️ WiFi Cache Refresh Period',
            description: 'يقيس بالضبط: كل كم ثانية ترجع scan جديدة من Android؟ '
                'يكتشف pattern الـ throttling.',
            color: Colors.cyan,
            icon: Icons.timer,
            target: const Test6WifiCachePeriodScreen(),
          ),
          _testCard(
            context,
            number: '7',
            title: '📏 PDR Drift Measurement',
            description:
                'يقيس كم PDR ينحرف عن المسافة الحقيقية. تمشي بين waypoints '
                'معروفة، يحسب الـ error rate.',
            color: Colors.brown,
            icon: Icons.straighten,
            target: const Test7PdrDriftScreen(),
          ),
          _testCard(
            context,
            number: '8',
            title: '🔄 Refresh vs Cache Behavior',
            description:
                'يكشف إذا كان الـ refresh فعلاً يجيب بيانات جديدة أو نفس الـ cache. '
                'يحسب كم % من الـ refreshes كانت cached.',
            color: Colors.indigo,
            icon: Icons.cached,
            target: const Test8RefreshCacheBehaviorScreen(),
          ),
          _testCard(
            context,
            number: '9',
            title: '🧭 PDR Heading Diagnostic',
            description: 'يعرض الـ compass heading والـ phone orientation. '
                'يشخّص لماذا PDR أعمى عن الاتجاه وهل الـ magnetometer موثوق.',
            color: Colors.deepPurple,
            icon: Icons.explore,
            target: const Test9PdrHeadingScreen(),
          ),
          _testCard(
            context,
            number: '10',
            title: '🧭 Heading → Map Calibration',
            description:
                'عايري اتجاه البوصلة مع اتجاه الخريطة (map-north offset) واحفظيه. '
                'بعدها سهم المستخدم يوجّه صح على الخريطة. (إصلاح أساسي للاتجاه)',
            color: Colors.deepPurple,
            icon: Icons.explore,
            target: const Test10HeadingMapCalibrationScreen(),
          ),
          _testCard(
            context,
            number: '11',
            title: '👟 PDR Step Movement',
            description:
                'كل خطوة: step length، heading، Δx/Δy، حركة بالبكسل، الموقع الجديد. '
                'يبيّن هل الـ marker يتحرك بسبب PDR فعلاً.',
            color: Colors.green,
            icon: Icons.directions_walk,
            target: const Test11PdrStepMovementScreen(),
          ),
          _testCard(
            context,
            number: '12',
            title: '🔀 PDR ⊕ Wi-Fi Fusion',
            description:
                'الموقع الأولي من Wi-Fi، موقع PDR، GNN top-5، المسافة لكل باب، '
                'والغرفة المختارة ولماذا + fresh/cached.',
            color: Colors.deepOrange,
            icon: Icons.alt_route,
            target: const Test12FusionScreen(),
          ),
          _testCard(
            context,
            number: '13',
            title: '🧭 8-Direction Heading Calibration',
            description:
                'وجّهي الهاتف لكل اتجاه (Up/Down/Left/Right + الأقطار) واحفظي. '
                'يبني جدول تصحيح للبوصلة ويستخدمه في كل مكان (سهم + PDR).',
            color: Colors.deepPurple,
            icon: Icons.explore,
            target: const Test13HeadingDirectionsScreen(),
          ),
          _testCard(
            context,
            number: '14',
            title: '✅ Heading Validation',
            description: 'بعد Test 13: تحقّقي من دقة الاتجاه المصحّح لكل اتجاه '
                '(PASS/WARN/FAIL) + ملخّص وتشخيص (offset عام أو إعادة معايرة).',
            color: Colors.teal,
            icon: Icons.checklist,
            target: const Test14HeadingValidationScreen(),
          ),
          const SizedBox(height: 16),
          const Card(
            color: Color(0xFFE3F2FD),
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '💡 شو تبعتي بعد الاختبار:',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 8),
                  Text(
                    '• Screenshots من كل test (نتائج 30 ثانية على الأقل)\n'
                    '• الـ verdict من Test 4 (التشخيص الأتوماتيكي)\n'
                    '• ملاحظات: شو حصل لما حركتي يدك؟ شو حصل لما مشيتي؟\n'
                    '• الـ logcat output (لو ممكن من Android Studio)',
                    style: TextStyle(fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _testCard(
    BuildContext context, {
    required String number,
    required String title,
    required String description,
    required Color color,
    required IconData icon,
    required Widget target,
  }) {
    return AppCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.zero,
      radius: AppConstants.cardRadius,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => target),
        ),
        borderRadius: BorderRadius.circular(AppConstants.cardRadius),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(icon, color: color, size: 22),
                    Positioned(
                      top: 2,
                      right: 4,
                      child: Text(
                        number,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Test $number: $title',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }
}
