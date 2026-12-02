import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../shared/ui_test_helpers.dart';
import '../../shared/element_finders.dart';
import '../../shared/settings_helpers.dart';
import '_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Test 3: Toggle Include Bullseye ON',
      (WidgetTester tester) async {
    await UITestHelpers.resetServerState();
    await UITestHelpers.navigateToGameMenu(tester, config);

    await SettingsHelpers.toggleClockworkQuestIncludeBullseye(tester);

    final bullseyeSwitch = tester.widget<Switch>(
      ElementFinders.getClockworkQuestIncludeBullseyeCheckbox(),
    );
    expect(bullseyeSwitch.value, isTrue);
  });
}
