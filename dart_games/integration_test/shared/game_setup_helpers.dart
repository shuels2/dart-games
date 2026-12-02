import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_test_helpers.dart';
import 'settings_helpers.dart';
import 'pump_sequences.dart';
import 'provider_helpers.dart';
import 'game_ui_config.dart';

class GameSetupHelpers {
  // ===== Treasure Divide =====

  static Future<void> setupAndStartTreasureDivide(
    WidgetTester tester,
    GameUIConfig config, {
    int numberOfRounds = 9,
    bool quarterItEnabled = false,
    bool customTargetsEnabled = false,
    bool teamMode = false,
    bool manualAssignment = false,
    int? teamCount,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (teamMode) {
      await SettingsHelpers.setTreasureDivideGameModeTeam(tester);
      await PumpSequences.fullRebuild(tester);
      if (manualAssignment) {
        await SettingsHelpers.setTreasureDivideAssignmentManual(tester);
        await PumpSequences.fullRebuild(tester);
      }
    }
    if (numberOfRounds != 9) {
      await SettingsHelpers.selectTreasureDivideRounds(tester, numberOfRounds);
    }
    if (quarterItEnabled) {
      await SettingsHelpers.toggleTreasureDivideQuarterIt(tester);
    }
    if (customTargetsEnabled) {
      await SettingsHelpers.toggleTreasureDivideCustomTargets(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Tiki Golf =====

  static Future<void> setupAndStartTikiGolf(
    WidgetTester tester,
    GameUIConfig config, {
    int maxStrokes = 3,
    bool mulliganEnabled = false,
    bool teamMode = false,
    bool manualAssignment = false,
    int? teamCount,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (teamMode) {
      await SettingsHelpers.setTikiGolfGameModeTeam(tester);
      await PumpSequences.fullRebuild(tester);
      if (manualAssignment) {
        await SettingsHelpers.setTikiGolfAssignmentManual(tester);
        await PumpSequences.fullRebuild(tester);
      }
    }
    if (maxStrokes != 3) {
      await SettingsHelpers.setTikiGolfMaxStrokes(tester, maxStrokes);
    }
    if (mulliganEnabled) {
      await SettingsHelpers.toggleTikiGolfMulligan(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Gladiator Arena =====

  static Future<void> setupAndStartGladiatorArena(
    WidgetTester tester,
    GameUIConfig config, {
    int targetScore = 200,
    bool doubleFinishEnabled = true,
    bool shieldRoundEnabled = false,
    bool speedPlayEnabled = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (targetScore != 200) {
      await SettingsHelpers.setGladiatorArenaTargetScore(tester, targetScore);
    }
    if (!doubleFinishEnabled) {
      await SettingsHelpers.toggleGladiatorArenaDoubleFinish(tester);
    }
    if (shieldRoundEnabled) {
      await SettingsHelpers.toggleGladiatorArenaShieldRound(tester);
    }
    if (speedPlayEnabled) {
      await SettingsHelpers.toggleGladiatorArenaSpeedPlay(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Pirate's Grid =====

  static Future<void> setupAndStartPiratesGrid(
    WidgetTester tester,
    GameUIConfig config, {
    String difficulty = 'Easy',
    String bestOf = '1',
    bool stealMode = false,
    bool speedPlay = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (difficulty != 'Easy') {
      await SettingsHelpers.setPiratesGridDifficulty(tester, difficulty);
    }
    if (bestOf != '1') {
      await SettingsHelpers.setPiratesGridBestOf(tester, bestOf);
    }
    if (stealMode) {
      await SettingsHelpers.togglePiratesGridStealMode(tester);
    }
    if (speedPlay) {
      await SettingsHelpers.togglePiratesGridSpeedPlay(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Lunar Lander =====

  static Future<void> setupAndStartLunarLander(
    WidgetTester tester,
    GameUIConfig config, {
    int altitude = 200,
    bool hardLanding = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (altitude != 200) {
      await SettingsHelpers.setLunarLanderAltitude(tester, altitude);
    }
    if (hardLanding) {
      await SettingsHelpers.setLunarLanderHardLanding(tester, enabled: true);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Clockwork Quest =====

  static Future<void> setupAndStartClockworkQuest(
    WidgetTester tester,
    GameUIConfig config, {
    bool includeBullseye = false,
    bool speedMode = false,
    int laps = 1,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (includeBullseye) {
      await SettingsHelpers.toggleClockworkQuestIncludeBullseye(tester);
    }
    if (speedMode) {
      await SettingsHelpers.toggleClockworkQuestSpeedMode(tester);
    }
    if (laps > 1) {
      await SettingsHelpers.selectClockworkQuestLaps(tester, laps);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Target Tag =====

  static Future<void> setupAndStartTargetTag(
    WidgetTester tester,
    GameUIConfig config, {
    int? shieldMax,
    bool teamMode = false,
    bool heroBonus = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (shieldMax != null) {
      await SettingsHelpers.setTargetTagShieldMax(tester, shieldMax);
    }
    if (teamMode) {
      await SettingsHelpers.toggleTargetTagTeamMode(tester);
      await PumpSequences.fullRebuild(tester);
    }
    if (heroBonus) {
      await SettingsHelpers.toggleTargetTagHeroBonus(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Carnival Derby =====

  static Future<void> setupAndStartCarnivalDerby(
    WidgetTester tester,
    GameUIConfig config, {
    int? targetScore,
    bool perfectFinish = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (targetScore != null) {
      await setCarnivalDerbyTargetScoreSlider(tester, targetScore);
    }
    if (perfectFinish) {
      await SettingsHelpers.toggleCarnivalDerbyPerfectFinish(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Monster Mash =====

  static Future<void> setupAndStartMonsterMash(
    WidgetTester tester,
    GameUIConfig config, {
    int? healthMax,
    int? roundLimit,
    bool bonusBuffs = false,
    bool speedPlay = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (healthMax != null) {
      await SettingsHelpers.setMonsterMashHealthMax(tester, healthMax);
    }
    if (roundLimit != null) {
      await SettingsHelpers.setMonsterMashRoundLimit(tester, roundLimit);
    }
    if (bonusBuffs) {
      await SettingsHelpers.toggleMonsterMashBonusBuffs(tester);
    }
    if (speedPlay) {
      await SettingsHelpers.toggleMonsterMashSpeedPlay(tester);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Reef Royale =====

  static Future<void> setupAndStartReefRoyale(
    WidgetTester tester,
    GameUIConfig config, {
    bool easyClaim = false,
    bool neighborNumbers = false,
    bool cursedTide = false,
    bool bonusBuffs = false,
    bool speedPlay = false,
    int? roundLimit,
    bool randomReefs = false,
    bool includeBull = false,
    List<String>? playerNames,
  }) async {
    await UITestHelpers.navigateToGameMenu(tester, config);

    if (cursedTide) {
      await SettingsHelpers.setReefRoyaleGameMode(tester, 'Cursed Tide');
    }
    if (easyClaim) {
      await SettingsHelpers.toggleReefRoyaleEasyClaim(tester);
    }
    if (neighborNumbers) {
      await SettingsHelpers.toggleReefRoyaleNeighborNumbers(tester);
    }
    if (randomReefs) {
      await SettingsHelpers.toggleReefRoyaleRandomReefs(tester);
    }
    // Include Bull must be toggled AFTER Random Reefs — the menu
    // disables the Include Bull switch while Random Reefs is OFF.
    if (includeBull) {
      await SettingsHelpers.toggleReefRoyaleIncludeBull(tester);
    }
    if (bonusBuffs) {
      await SettingsHelpers.toggleReefRoyaleBonusBuffs(tester);
    }
    if (speedPlay) {
      await SettingsHelpers.toggleReefRoyaleSpeedPlay(tester);
    }
    if (roundLimit != null) {
      await SettingsHelpers.setReefRoyaleRoundLimit(tester, roundLimit);
    }

    final names = playerNames ?? ['Player A', 'Player B'];
    for (final name in names) {
      await UITestHelpers.addPlayer(tester, name, config);
    }

    await UITestHelpers.startGame(tester, config);
  }

  // ===== Carnival Derby =====

  static Future<void> setCarnivalDerbyTargetScoreSlider(
    WidgetTester tester,
    int targetScore,
  ) async {
    final sliderFinder = find.byType(Slider);
    expect(sliderFinder, findsOneWidget);

    Slider sliderWidget = tester.widget<Slider>(sliderFinder);
    final currentValue = sliderWidget.value.toInt();

    if (currentValue == targetScore) return;

    if (sliderWidget.onChanged != null) {
      sliderWidget.onChanged!(targetScore.toDouble());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump();
    }

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
  }

  // ===== Target Tag =====

  static int getCurrentPlayerTargetNumber(WidgetTester tester) {
    final currentPlayerId =
        ProviderHelpers.getTargetTagCurrentPlayerId(tester);
    if (currentPlayerId == null) return 20;
    final targetNumber =
        ProviderHelpers.getTargetTagPlayerTarget(tester, currentPlayerId);
    return targetNumber ?? 20;
  }

  static Future<void> enableTargetTagTeamMode(WidgetTester tester) async {
    await SettingsHelpers.toggleTargetTagTeamMode(tester);
    await PumpSequences.fullRebuild(tester);
  }
}
