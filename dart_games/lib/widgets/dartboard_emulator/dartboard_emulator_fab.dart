import 'package:material_ui/material_ui.dart';
import 'package:dart_games/constants/test_keys.dart';
import 'dartboard_emulator_controller.dart';
import 'dartboard_emulator_config.dart';

class DartboardEmulatorFAB extends StatelessWidget {
  final DartboardEmulatorController controller;
  /// When true, the FAB is hidden (real dartboard handles input).
  /// Pass `!dartboardProvider.isEmulator` so the FAB only shows
  /// when the user explicitly chose emulator mode.
  final bool isConnected;
  final DartboardFABConfig config;
  final VoidCallback? onCancelAutoPlay;

  const DartboardEmulatorFAB({
    super.key,
    required this.controller,
    required this.isConnected,
    required this.config,
    this.onCancelAutoPlay,
  });

  @override
  Widget build(BuildContext context) {
    if (isConnected) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        if (controller.isAutoPlaying) {
          return FloatingActionButton.extended(
            key: DartboardEmulatorKeys.toggleFAB,
            onPressed: onCancelAutoPlay,
            backgroundColor: Colors.red[700],
            icon: const Icon(Icons.stop, color: Colors.white),
            label: Text(
              'Cancel Auto-Play',
              style: config.textStyle.copyWith(color: Colors.white),
            ),
          );
        }

        return FloatingActionButton.extended(
          key: DartboardEmulatorKeys.toggleFAB,
          onPressed: controller.toggle,
          backgroundColor: config.backgroundColor,
          icon: Icon(
            controller.isVisible ? Icons.visibility_off : Icons.visibility,
            color: config.iconColor,
          ),
          label: Text(
            controller.isVisible ? config.hideText : config.showText,
            style: config.textStyle.copyWith(color: config.textColor),
          ),
        );
      },
    );
  }
}
