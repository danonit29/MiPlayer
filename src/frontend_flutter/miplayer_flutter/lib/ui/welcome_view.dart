import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../models/player_models.dart';
import '../theme/mi_theme.dart';

/// Unified Welcome Card featuring only the MiPlayer glow badge and Recent Media list.
class WelcomeView extends StatelessWidget {
  const WelcomeView({super.key, required this.controller});

  final PlayerControllerBase controller;

  @override
  Widget build(BuildContext context) {
    final recent = controller.recentMedia.take(4).toList();

    return Container(
      color: MiColors.bgPrimary,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: MiColors.border),
            gradient: const RadialGradient(
              center: Alignment(0, -0.65),
              radius: 1.15,
              colors: [
                Color(0x28FF2638),
                MiColors.surface,
              ],
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 32,
                offset: Offset(0, 14),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Red circular MiPlayer logo with glow
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: MiColors.primaryRed,
                  border: Border.all(
                    color: const Color(0x44FF2638),
                    width: 6,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: MiColors.redGlow,
                      blurRadius: 28,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 36,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'MiPlayer',
                style: TextStyle(
                  color: MiColors.textPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 20),
              const Divider(color: MiColors.border, height: 1),
              const SizedBox(height: 16),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Đã xem gần đây',
                  style: TextStyle(
                    color: MiColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (recent.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 16,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x660D0D0F),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: MiColors.border),
                  ),
                  child: const Text(
                    'Chưa có lịch sử phát gần đây. Kéo thả file vào cửa sổ hoặc chọn biểu tượng Mở file trên thanh tiêu đề.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: MiColors.textSecondary,
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                )
              else
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in recent) ...[
                      _RecentRow(
                        item: item,
                        onTap: () => controller.playRecent(item),
                      ),
                      if (item != recent.last) const SizedBox(height: 8),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentRow extends StatefulWidget {
  const _RecentRow({required this.item, required this.onTap});

  final RecentMediaItem item;
  final VoidCallback onTap;

  @override
  State<_RecentRow> createState() => _RecentRowState();
}

class _RecentRowState extends State<_RecentRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final progressText = widget.item.lastPositionMs > 0
        ? ' • Đã xem ${formatDurationMs(widget.item.lastPositionMs)}'
        : '';

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _hovered ? MiColors.elevated : const Color(0xB3121215),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered ? MiColors.primaryRed : MiColors.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 28,
                decoration: BoxDecoration(
                  color: MiColors.deepRed,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: MiColors.primaryRed,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.item.title.isEmpty
                          ? widget.item.uri
                          : widget.item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: MiColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${widget.item.uri}$progressText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: MiColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _hovered ? MiColors.primaryRed : MiColors.elevated,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 16,
                  color: _hovered ? Colors.white : MiColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
