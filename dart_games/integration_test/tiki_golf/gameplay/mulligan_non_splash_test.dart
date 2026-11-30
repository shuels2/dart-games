import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../shared/ui_test_helpers.dart';
import '../../shared/provider_helpers.dart';
import '../../shared/element_finders.dart';
import '_helpers.dart';

/// Mulligan is offered on EVERY hole, whatever the score, until spent.
///
/// Alice pars hole 1 → the mulligan modal (titled "PAR!") appears; she
/// declines with NEXT PLAYER. Bob birdies → he is offered his too, and
/// declines. On hole 2 Alice pars again and this time USES it: the modal
/// closes, her hole score is cleared, and she re-throws. Her re-throw
/// birdie ends the turn and — mulligan spent — the standard remove-darts
/// modal shows instead of the mulligan modal.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Gameplay: Mulligan ON offers the mulligan after a par or birdie, not just a Splash',
      (WidgetTester tester) async {
    await UITestHelpers.resetServerState();
    await setupAndStartGame(tester,
        maxStrokes: 3,
        mulliganEnabled: true,
        playerNames: ['Alice', 'Bob']);

    final provider = ProviderHelpers.getTikiGolfProvider(tester);
    final aliceId = ProviderHelpers.getTikiGolfCurrentPlayerId(tester)!;

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pump();
    }

    // ── Hole 1: Alice pars → offered → declines ───────────────────────────
    await throwMissViaMock(tester);
    await throwTargetDart(tester);
    await settle();

    expect(provider.currentGame!.playerHoleScores[aliceId]![0], 2,
        reason: 'Alice should have a par (2 strokes) on hole 1');
    expect(ElementFinders.getTikiGolfUseMulliganButton(), findsOneWidget,
        reason: 'USE MULLIGAN should be offered after a PAR, not just a Splash');
    expect(find.text('PAR!'), findsOneWidget,
        reason: 'Mulligan modal title should name the score');

    await tester.tap(ElementFinders.getTikiGolfNextPlayerButton());
    await settle();

    expect(ProviderHelpers.isTikiGolfMulliganAvailable(tester, aliceId), isTrue,
        reason: 'Declining with NEXT PLAYER keeps the mulligan');
    expect(provider.currentGame!.playerHoleScores[aliceId]![0], 2,
        reason: 'Declining locks in the par');

    // ── Hole 1: Bob birdies → offered too (even a birdie) → declines ─────
    final bobId = ProviderHelpers.getTikiGolfCurrentPlayerId(tester)!;
    expect(bobId, isNot(aliceId));
    await throwTargetDart(tester);
    await settle();

    expect(ElementFinders.getTikiGolfUseMulliganButton(), findsOneWidget,
        reason: 'USE MULLIGAN should be offered even after a BIRDIE');
    expect(find.text('BIRDIE!'), findsOneWidget);
    await tester.tap(ElementFinders.getTikiGolfNextPlayerButton());
    await settle();

    // ── Hole 2: Alice pars again → USES the mulligan ─────────────────────
    expect(provider.currentGame!.currentHole, 2);
    expect(ProviderHelpers.getTikiGolfCurrentPlayerId(tester), aliceId);
    await throwMissViaMock(tester);
    await throwTargetDart(tester);
    await settle();

    expect(ElementFinders.getTikiGolfUseMulliganButton(), findsOneWidget,
        reason: 'Unused mulligan is still offered on hole 2');
    await tester.tap(ElementFinders.getTikiGolfUseMulliganButton());
    await settle();

    expect(ElementFinders.getTikiGolfUseMulliganButton(), findsNothing,
        reason: 'Modal closes after USE MULLIGAN');
    expect(ProviderHelpers.isTikiGolfMulliganAvailable(tester, aliceId),
        isFalse,
        reason: 'Mulligan is spent');
    expect(provider.currentGame!.playerHoleScores[aliceId]![1], isNull,
        reason: 'The par is cleared for the re-throw');
    expect(ProviderHelpers.getTikiGolfCurrentPlayerId(tester), aliceId,
        reason: 'Alice re-throws — the turn does not advance');

    // Re-throw: birdie. Mulligan spent → standard remove-darts modal.
    await throwTargetDart(tester);
    await settle();

    expect(provider.currentGame!.playerHoleScores[aliceId]![1], 1,
        reason: 'The re-throw score replaces the original');
    expect(ElementFinders.getTikiGolfUseMulliganButton(), findsNothing,
        reason: 'A spent mulligan is never offered again');
  });
}
