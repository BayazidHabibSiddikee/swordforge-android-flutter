import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../theme/theme.dart';
import '../../utils/file_utils.dart';
import 'file_browser_types.dart';
import 'file_browser_controller.dart';
import 'file_operations_service.dart';
import 'dialogs/file_browser_dialog_helpers.dart';

class FileBrowserKeyboardHandler {
  static bool handleKeyEvent(
    BuildContext context,
    KeyEvent event,
    FileBrowserController controller,
    FileOperationsService operations,
  ) {
    final key = event.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final alt = HardwareKeyboard.instance.isAltPressed;
    final ch = event.character;

    // Ctrl+Shift+Space: clear all marks
    if (ctrl && shift && key == LogicalKeyboardKey.space) {
      controller.clearMarks();
      return true;
    }

    if (ctrl &&
        ch != null &&
        _handleCtrlCharShortcuts(context, ch, controller, operations)) {
      return true;
    }
    if (ctrl && _handleCtrlKeyShortcuts(context, key, controller, operations)) {
      return true;
    }
    if (alt && _handleAltShortcuts(key, controller)) {
      return true;
    }
    return _handlePlainKeyShortcuts(context, key, controller, operations);
  }

  static bool _handleCtrlCharShortcuts(
    BuildContext context,
    String ch,
    FileBrowserController controller,
    FileOperationsService operations,
  ) {
    switch (ch) {
      case '\u0003': // Ctrl+C
        if (controller.selectedPaths.isNotEmpty) {
          operations.copySelected(context);
          return true;
        }
        return false;
      case '\u0018': // Ctrl+X
        if (controller.selectedPaths.isNotEmpty) {
          operations.cutSelected(context);
          return true;
        }
        return false;
      case '\u0016': // Ctrl+V
        operations.pasteToCurrent(context);
        return true;
      case '\u0001': // Ctrl+A
        controller.selectAll();
        return true;
    }
    return false;
  }

  static bool _handleCtrlKeyShortcuts(
    BuildContext context,
    LogicalKeyboardKey key,
    FileBrowserController controller,
    FileOperationsService operations,
  ) {
    switch (key) {
      case LogicalKeyboardKey.keyC:
        if (controller.selectedPaths.isNotEmpty) {
          operations.copySelected(context);
          return true;
        }
        return false;
      case LogicalKeyboardKey.keyX:
        if (controller.selectedPaths.isNotEmpty) {
          operations.cutSelected(context);
          return true;
        }
        return false;
      case LogicalKeyboardKey.keyV:
        operations.pasteToCurrent(context);
        return true;
      case LogicalKeyboardKey.keyA:
        controller.selectAll();
        return true;
      case LogicalKeyboardKey.keyL:
        FileBrowserDialogHelpers.showGoToPathDialog(
          context,
          controller.currentPath,
          (path) => controller.loadDirectory(path: path),
        );
        return true;
      case LogicalKeyboardKey.keyN:
        FileBrowserDialogHelpers.showNewFolderDialog(
          context,
          controller.currentPath,
          onCreate: (name) async {
            try {
              await FileUtils.createDirectory(
                p.join(controller.currentPath, name),
              );
              controller.loadDirectory();
              if (context.mounted) {
                PlacesRefreshNotification().dispatch(context);
              }
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text(
                      'Create folder failed -- try again later',
                    ),
                    backgroundColor: OneDarkColors.red,
                  ),
                );
              }
            }
          },
        );
        return true;
      case LogicalKeyboardKey.keyH:
        controller.toggleShowHidden();
        return true;
      case LogicalKeyboardKey.digit1:
        controller.setViewMode(ViewMode.details);
        return true;
      case LogicalKeyboardKey.digit2:
        controller.setViewMode(ViewMode.grid);
        return true;
      default:
        return false;
    }
  }

  static bool _handleAltShortcuts(
    LogicalKeyboardKey key,
    FileBrowserController controller,
  ) {
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        controller.goUp();
        return true;
      case LogicalKeyboardKey.arrowLeft:
        controller.goBack();
        return true;
      case LogicalKeyboardKey.arrowRight:
        controller.goForward();
        return true;
      default:
        return false;
    }
  }

  static bool _handlePlainKeyShortcuts(
    BuildContext context,
    LogicalKeyboardKey key,
    FileBrowserController controller,
    FileOperationsService operations,
  ) {
    switch (key) {
      case LogicalKeyboardKey.space:
        controller.toggleMarkSelection();
        return true;
      case LogicalKeyboardKey.f2:
        controller.startInPlaceRename();
        return true;
      case LogicalKeyboardKey.f5:
        controller.loadDirectory();
        return true;
      case LogicalKeyboardKey.backspace:
        controller.goUp();
        return true;
      case LogicalKeyboardKey.enter:
        if (controller.renamingIndex != null) {
          controller.finishInPlaceRename(context);
        } else if (controller.selectedPaths.length == 1) {
          final item = controller.items.firstWhere(
            (i) => controller.selectedPaths.contains(i.path),
            orElse: () => controller.items.first,
          );
          operations.openItem(context, item);
        } else if (controller.items.isNotEmpty) {
          controller.toggleSelection(controller.items.first.path);
        }
        return true;
      case LogicalKeyboardKey.delete:
        operations.deleteSelected(context);
        return true;
      case LogicalKeyboardKey.escape:
        if (controller.renamingIndex != null) {
          controller.cancelInPlaceRename();
        } else {
          controller.exitSelectMode();
        }
        return true;
      default:
        return false;
    }
  }
}
