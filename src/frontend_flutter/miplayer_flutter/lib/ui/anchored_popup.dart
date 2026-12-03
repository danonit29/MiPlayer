import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../theme/mi_theme.dart';

class AnchoredMenuItem<T> {
  const AnchoredMenuItem({
    required this.value,
    required this.label,
    this.selected = false,
    this.accentColor,
  });

  final T value;
  final String label;
  final bool selected;
  final Color? accentColor;
}

/// Drop-in replacement for [PopupMenuButton] that reports its live screen bounds
/// as a global occluder so the native D3D11 child HWND punches out a hole for it.
class AnchoredPopupMenu<T> extends StatefulWidget {
  const AnchoredPopupMenu({
    super.key,
    required this.controller,
    required this.occluderId,
    required this.itemsBuilder,
    required this.onSelected,
    required this.child,
    this.tooltip,
    this.openUpward = true,
  });

  final PlayerControllerBase controller;
  final String occluderId;
  final List<AnchoredMenuItem<T>> Function() itemsBuilder;
  final ValueChanged<T> onSelected;
  final Widget child;
  final String? tooltip;
  final bool openUpward;

  @override
  State<AnchoredPopupMenu<T>> createState() => _AnchoredPopupMenuState<T>();
}

class _AnchoredPopupMenuState<T> extends State<AnchoredPopupMenu<T>> {
  final GlobalKey _anchorKey = GlobalKey();
  OverlayEntry? _entry;

  @override
  void dispose() {
    _closeMenu();
    super.dispose();
  }

  void _closeMenu() {
    _entry?.remove();
    _entry = null;
    widget.controller.clearGlobalOccluder(widget.occluderId);
  }

  void _toggleMenu() {
    if (_entry != null) {
      _closeMenu();
      return;
    }

    final anchorBox =
        _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (anchorBox == null || !anchorBox.hasSize) return;
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    if (overlayBox == null || !overlayBox.hasSize) return;

    final anchorTopLeft =
        anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox);
    final anchorRect = anchorTopLeft & anchorBox.size;
    final overlaySize = overlayBox.size;
    final items = widget.itemsBuilder();

    final menuKey = GlobalKey();

    _entry = OverlayEntry(
      builder: (ctx) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final menuCtx = menuKey.currentContext;
          if (menuCtx == null || !menuCtx.mounted) return;
          final menuBox = menuCtx.findRenderObject() as RenderBox?;
          if (menuBox == null || !menuBox.hasSize) return;
          final globalRect = menuBox.localToGlobal(Offset.zero) & menuBox.size;
          widget.controller.setGlobalOccluder(widget.occluderId, globalRect);
        });

        final alignRight = (overlaySize.width - anchorRect.right)
            .clamp(8.0, overlaySize.width - 140.0);

        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _closeMenu,
                onSecondaryTap: _closeMenu,
              ),
            ),
            Positioned(
              right: alignRight,
              bottom: widget.openUpward
                  ? (overlaySize.height - anchorRect.top + 6)
                      .clamp(8.0, overlaySize.height - 80.0)
                  : null,
              top: widget.openUpward
                  ? null
                  : (anchorRect.bottom + 6)
                      .clamp(8.0, overlaySize.height - 80.0),
              child: Material(
                key: menuKey,
                color: Colors.transparent,
                child: Container(
                  constraints: const BoxConstraints(
                    minWidth: 112,
                    maxWidth: 240,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: MiColors.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: MiColors.border),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0xCC000000),
                        blurRadius: 20,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in items)
                        _MenuRow<T>(
                          item: item,
                          onTap: () {
                            final val = item.value;
                            _closeMenu();
                            widget.onSelected(val);
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );

    overlay.insert(_entry!);
  }

  @override
  Widget build(BuildContext context) {
    final child = GestureDetector(
      key: _anchorKey,
      behavior: HitTestBehavior.opaque,
      onTap: _toggleMenu,
      child: widget.child,
    );
    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return Tooltip(message: widget.tooltip!, child: child);
    }
    return child;
  }
}

class _MenuRow<T> extends StatefulWidget {
  const _MenuRow({required this.item, required this.onTap});

  final AnchoredMenuItem<T> item;
  final VoidCallback onTap;

  @override
  State<_MenuRow<T>> createState() => _MenuRowState<T>();
}

class _MenuRowState<T> extends State<_MenuRow<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.item.accentColor ??
        (widget.item.selected ? MiColors.primaryRed : MiColors.textPrimary);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          color: _hovered ? MiColors.hover : Colors.transparent,
          child: Text(
            widget.item.label,
            style: TextStyle(
              color: textColor,
              fontSize: 13,
              fontWeight:
                  widget.item.selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
