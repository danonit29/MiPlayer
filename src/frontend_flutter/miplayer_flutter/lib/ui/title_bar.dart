import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../models/player_models.dart';
import '../theme/mi_theme.dart';

class MiTitleBar extends StatelessWidget {
  const MiTitleBar({
    super.key,
    required this.controller,
    required this.onOpenUrlDialog,
    required this.compact,
  });

  final PlayerControllerBase controller;
  final VoidCallback onOpenUrlDialog;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final snap = controller.snapshot;
    final isMini = controller.displayMode == DisplayMode.mini;
    final showTitleSuffix =
        controller.hasActiveMedia && controller.currentTitle != 'MiPlayer';

    return Container(
      height: isMini ? 36 : 48,
      decoration: const BoxDecoration(
        color: MiColors.bgPrimary,
        border: Border(
          bottom: BorderSide(color: MiColors.border, width: 1),
        ),
      ),
      padding: EdgeInsets.only(left: isMini ? 10 : 14, right: 4),
      child: Row(
        children: [
          // Drag region covering logo + title + empty spacer
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => controller.startWindowDrag(),
              onDoubleTap: controller.toggleMaximizeWindow,
              child: Row(
                children: [
                  Container(
                    width: isMini ? 20 : 26,
                    height: isMini ? 20 : 26,
                    decoration: BoxDecoration(
                      color: MiColors.primaryRed,
                      borderRadius: BorderRadius.circular(isMini ? 5 : 7),
                      boxShadow: const [
                        BoxShadow(
                          color: MiColors.redGlow,
                          blurRadius: 10,
                          spreadRadius: 0,
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: isMini ? 14 : 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'MiPlayer',
                    style: TextStyle(
                      color: MiColors.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: isMini ? 12.5 : 14,
                      letterSpacing: 0.2,
                    ),
                  ),
                  if (showTitleSuffix && !isMini) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '/',
                        style: TextStyle(
                          color: MiColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        controller.currentTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: MiColors.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ] else
                    const Spacer(),
                ],
              ),
            ),
          ),

          if (!isMini) ...[
            _BarIconButton(
              icon: Icons.folder_open_rounded,
              tooltip: 'Mở file video / âm thanh',
              onPressed: controller.pickAndOpenMedia,
            ),
            if (!compact) ...[
              _BarIconButton(
                icon: Icons.link_rounded,
                tooltip: 'Mở đường dẫn URL / Stream',
                onPressed: onOpenUrlDialog,
              ),
              _BarIconButton(
                icon: Icons.subtitles_rounded,
                tooltip: 'Nạp file phụ đề (.srt, .ass, .vtt)',
                onPressed: controller.pickAndLoadSubtitle,
              ),
              _BarIconButton(
                icon: Icons.camera_alt_rounded,
                tooltip: 'Chụp ảnh khung hình (S)',
                onPressed: snap.state.isActiveSession
                    ? controller.captureSnapshot
                    : null,
              ),
            ],
            _BarIconButton(
              icon: Icons.push_pin_rounded,
              tooltip: 'Ghim luôn nổi trên cùng',
              active: controller.isAlwaysOnTop,
              onPressed: controller.toggleAlwaysOnTop,
            ),
            _BarIconButton(
              icon: Icons.queue_music_rounded,
              tooltip: 'Hiện / Ẩn Danh sách phát (P)',
              active: controller.isPlaylistOpen,
              onPressed: controller.togglePlaylist,
            ),
            _BarIconButton(
              icon: Icons.more_vert_rounded,
              tooltip: 'Cài đặt hình ảnh & âm thanh',
              active: controller.isQuickSettingsOpen,
              onPressed: () => controller
                  .setQuickSettingsOpen(!controller.isQuickSettingsOpen),
            ),
            Container(
              width: 1,
              height: 18,
              margin: const EdgeInsets.symmetric(horizontal: 6),
              color: MiColors.border,
            ),
          ] else
            _BarIconButton(
              icon: Icons.open_in_full_rounded,
              tooltip: 'Quay về kích thước chuẩn',
              onPressed: controller.exitFullscreenOrMini,
            ),

          _WindowControlButton(
            icon: Icons.minimize_rounded,
            tooltip: 'Thu nhỏ',
            onPressed: controller.minimizeWindow,
          ),
          if (!isMini)
            _WindowControlButton(
              icon: Icons.crop_square_rounded,
              tooltip: 'Phóng to / Khôi phục',
              iconSize: 15,
              onPressed: controller.toggleMaximizeWindow,
            ),
          _WindowControlButton(
            icon: Icons.close_rounded,
            tooltip: 'Đóng MiPlayer',
            isClose: true,
            onPressed: controller.closeApplication,
          ),
        ],
      ),
    );
  }
}

class _BarIconButton extends StatefulWidget {
  const _BarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;

  @override
  State<_BarIconButton> createState() => _BarIconButtonState();
}

class _BarIconButtonState extends State<_BarIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final fgColor = !enabled
        ? MiColors.textMuted
        : widget.active
            ? MiColors.primaryRed
            : (_hovered ? MiColors.textPrimary : MiColors.textSecondary);

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Container(
            width: 34,
            height: 32,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: widget.active
                  ? MiColors.deepRed
                  : (_hovered && enabled ? MiColors.elevated : Colors.transparent),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(widget.icon, size: 17, color: fgColor),
          ),
        ),
      ),
    );
  }
}

class _WindowControlButton extends StatefulWidget {
  const _WindowControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isClose = false,
    this.iconSize = 17,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isClose;
  final double iconSize;

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Container(
            width: 42,
            height: 40,
            decoration: BoxDecoration(
              color: _hovered
                  ? (widget.isClose ? MiColors.secondaryRed : MiColors.elevated)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: _hovered && widget.isClose
                  ? Colors.white
                  : MiColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
