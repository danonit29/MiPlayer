import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../models/player_models.dart';
import '../theme/mi_theme.dart';
import 'anchored_popup.dart';

class CinemaControls extends StatefulWidget {
  const CinemaControls({
    super.key,
    required this.controller,
    required this.floatingOverlay,
    required this.compact,
  });

  final PlayerControllerBase controller;
  final bool floatingOverlay;
  final bool compact;

  @override
  State<CinemaControls> createState() => _CinemaControlsState();
}

class _CinemaControlsState extends State<CinemaControls> {
  double? _dragRatio;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final snap = c.snapshot;
    final isMini = c.displayMode == DisplayMode.mini;
    final durMs = snap.durationMs;
    final curMs = _dragRatio != null && durMs > 0
        ? (durMs * _dragRatio!).round()
        : snap.timeMs;

    final progress = _dragRatio ??
        (durMs > 0
            ? (snap.timeMs / durMs).clamp(0.0, 1.0)
            : snap.position.clamp(0.0, 1.0));

    final rightTimeText = c.showRemainingTime && durMs > 0
        ? '-${formatDurationMs((durMs - curMs).clamp(0, durMs))}'
        : formatDurationMs(durMs);

    final seekRow = Row(
      children: [
        Text(
          formatDurationMs(curMs),
          style: const TextStyle(
            color: MiColors.textPrimary,
            fontSize: 12,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _CinemaSeekBar(
            controller: c,
            progress: progress,
            durationMs: durMs,
            abStartRatio: (c.abStartMs != null && durMs > 0)
                ? (c.abStartMs! / durMs).clamp(0.0, 1.0)
                : null,
            abEndRatio: (c.abEndMs != null && durMs > 0)
                ? (c.abEndMs! / durMs).clamp(0.0, 1.0)
                : null,
            onScrubStart: (r) {
              c.beginScrubbing();
              setState(() => _dragRatio = r);
            },
            onScrubUpdate: (r) => setState(() => _dragRatio = r),
            onScrubEnd: (r) {
              setState(() => _dragRatio = null);
              c.endScrubbing(r);
            },
          ),
        ),
        const SizedBox(width: 10),
        GestureDetector(
          onTap: c.toggleRemainingTime,
          child: Tooltip(
            message: 'Nhấn để chuyển Tổng thời lượng / Còn lại',
            child: Text(
              rightTimeText,
              style: const TextStyle(
                color: MiColors.textSecondary,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );

    if (widget.floatingOverlay) {
      return MouseRegion(
        onEnter: (_) => c.setControlsHovered(true),
        onExit: (_) => c.setControlsHovered(false),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            decoration: BoxDecoration(
              color: const Color(0xEB141418),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: MiColors.borderSubtle),
              boxShadow: const [
                BoxShadow(
                  color: Color(0xCC000000),
                  blurRadius: 28,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                seekRow,
                const SizedBox(height: 6),
                Row(
                  children: [
                    _TransportIcon(
                      icon: snap.isMuted || snap.volume == 0
                          ? Icons.volume_off_rounded
                          : snap.volume < 70
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded,
                      tooltip: 'Tắt / Bật tiếng (M)',
                      onPressed: c.toggleMute,
                    ),
                    SizedBox(
                      width: 72,
                      child: _VolumeTrack(
                        volume: snap.isMuted ? 0 : snap.volume,
                        onChanged: (v) => c.setVolume(v),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${snap.isMuted ? 0 : snap.volume}%',
                      style: const TextStyle(
                        color: MiColors.textSecondary,
                        fontSize: 11,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    _TransportIcon(
                      icon: Icons.skip_previous_rounded,
                      tooltip: 'Bài trước',
                      onPressed: c.prevTrack,
                    ),
                    _TransportIcon(
                      icon: Icons.replay_10_rounded,
                      tooltip: 'Tua lùi 10 giây (←)',
                      onPressed: () => c.seekRelativeMs(-10000),
                    ),
                    const SizedBox(width: 4),
                    _PlayPauseCircleButton(
                      isPlaying: snap.state.isPlaying,
                      size: 38,
                      onTap: c.togglePlayPause,
                    ),
                    const SizedBox(width: 4),
                    _TransportIcon(
                      icon: Icons.forward_10_rounded,
                      tooltip: 'Tua tới 10 giây (→)',
                      onPressed: () => c.seekRelativeMs(10000),
                    ),
                    _TransportIcon(
                      icon: Icons.skip_next_rounded,
                      tooltip: 'Bài tiếp theo',
                      onPressed: c.nextTrack,
                    ),
                    const Spacer(),
                    _SpeedPickerPill(
                      controller: c,
                      rate: snap.rate,
                      onSelected: c.setRate,
                    ),
                    const SizedBox(width: 4),
                    _TransportIcon(
                      icon: Icons.tune_rounded,
                      tooltip: 'Cài đặt hình ảnh & âm thanh',
                      active: c.isQuickSettingsOpen,
                      onPressed: () =>
                          c.setQuickSettingsOpen(!c.isQuickSettingsOpen),
                    ),
                    _TransportIcon(
                      icon: Icons.fullscreen_exit_rounded,
                      tooltip: 'Thoát toàn màn hình (F / Esc)',
                      active: true,
                      onPressed: c.exitFullscreenOrMini,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        color: MiColors.bgPrimary,
        border: Border(
          top: BorderSide(color: MiColors.border, width: 1),
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        isMini ? 10 : 18,
        isMini ? 4 : 8,
        isMini ? 10 : 18,
        isMini ? 8 : 12,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          seekRow,
          SizedBox(height: isMini ? 4 : 8),

          // Row 2: Volume | Main Transport | Speed & View Modes
          Row(
            children: [
              // Left: Volume + Resolution pill
              if (!isMini) ...[
                _TransportIcon(
                  icon: snap.isMuted || snap.volume == 0
                      ? Icons.volume_off_rounded
                      : snap.volume < 70
                          ? Icons.volume_down_rounded
                          : Icons.volume_up_rounded,
                  tooltip: 'Tắt / Bật tiếng (M)',
                  onPressed: c.toggleMute,
                ),
                SizedBox(
                  width: widget.compact ? 70 : 104,
                  child: _VolumeTrack(
                    volume: snap.isMuted ? 0 : snap.volume,
                    onChanged: (v) => c.setVolume(v),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '${snap.isMuted ? 0 : snap.volume}%',
                  style: const TextStyle(
                    color: MiColors.textSecondary,
                    fontSize: 11.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                if (!widget.compact &&
                    snap.videoWidth > 0 &&
                    snap.videoHeight > 0) ...[
                  const SizedBox(width: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: MiColors.surface,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: MiColors.border),
                    ),
                    child: Text(
                      '${snap.videoWidth}×${snap.videoHeight}',
                      style: const TextStyle(
                        color: MiColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ],

              const Spacer(),

              // Center Transport Controls
              if (!isMini && !widget.compact)
                _TransportIcon(
                  icon: Icons.shuffle_rounded,
                  tooltip: 'Phát ngẫu nhiên',
                  active: snap.shuffle,
                  onPressed: c.toggleShuffle,
                ),
              if (!isMini)
                _TransportIcon(
                  icon: Icons.skip_previous_rounded,
                  tooltip: 'Bài trước',
                  onPressed: c.prevTrack,
                ),
              _TransportIcon(
                icon: Icons.replay_10_rounded,
                tooltip: 'Tua lùi 10 giây (←)',
                onPressed: () => c.seekRelativeMs(-10000),
              ),
              const SizedBox(width: 6),
              _PlayPauseCircleButton(
                isPlaying: snap.state.isPlaying,
                size: isMini ? 36 : 46,
                onTap: c.togglePlayPause,
              ),
              const SizedBox(width: 6),
              _TransportIcon(
                icon: Icons.forward_10_rounded,
                tooltip: 'Tua tới 10 giây (→)',
                onPressed: () => c.seekRelativeMs(10000),
              ),
              if (!isMini)
                _TransportIcon(
                  icon: Icons.skip_next_rounded,
                  tooltip: 'Bài tiếp theo',
                  onPressed: c.nextTrack,
                ),
              if (!isMini && !widget.compact)
                _TransportIcon(
                  icon: snap.repeatMode == MiRepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  tooltip: 'Chế độ lặp: ${snap.repeatMode.label}',
                  active: snap.repeatMode != MiRepeatMode.none,
                  onPressed: c.cycleRepeatMode,
                ),

              const Spacer(),

              // Right: Speed + A-B + View modes
              if (!isMini) ...[
                if (!widget.compact) ...[
                  _SpeedPickerPill(
                    controller: c,
                    rate: snap.rate,
                    onSelected: c.setRate,
                  ),
                  const SizedBox(width: 6),
                  _AbBadge(
                    hasA: c.abStartMs != null,
                    hasB: c.abEndMs != null,
                    onTap: c.cycleAbRepeat,
                  ),
                  const SizedBox(width: 4),
                  _TransportIcon(
                    icon: Icons.tune_rounded,
                    tooltip: 'Cài đặt hình ảnh & âm thanh',
                    active: c.isQuickSettingsOpen,
                    onPressed: () =>
                        c.setQuickSettingsOpen(!c.isQuickSettingsOpen),
                  ),
                  _TransportIcon(
                    icon: Icons.theaters_rounded,
                    tooltip: 'Chế độ Rạp chiếu (T)',
                    active: c.displayMode == DisplayMode.theater,
                    onPressed: () => c.toggleDisplayMode(DisplayMode.theater),
                  ),
                  _TransportIcon(
                    icon: Icons.picture_in_picture_alt_rounded,
                    tooltip: 'Cửa sổ Mini PiP',
                    active: c.displayMode == DisplayMode.mini,
                    onPressed: () => c.toggleDisplayMode(DisplayMode.mini),
                  ),
                ],
                _TransportIcon(
                  icon: c.displayMode == DisplayMode.fullscreen
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  tooltip: 'Toàn màn hình (F / F11)',
                  active: c.displayMode == DisplayMode.fullscreen,
                  onPressed: () => c.toggleDisplayMode(DisplayMode.fullscreen),
                ),
              ] else
                _TransportIcon(
                  icon: Icons.fullscreen_rounded,
                  tooltip: 'Toàn màn hình',
                  onPressed: () => c.toggleDisplayMode(DisplayMode.fullscreen),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlayPauseCircleButton extends StatefulWidget {
  const _PlayPauseCircleButton({
    required this.isPlaying,
    required this.size,
    required this.onTap,
  });

  final bool isPlaying;
  final double size;
  final VoidCallback onTap;

  @override
  State<_PlayPauseCircleButton> createState() => _PlayPauseCircleButtonState();
}

class _PlayPauseCircleButtonState extends State<_PlayPauseCircleButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.isPlaying ? 'Tạm dừng (Space)' : 'Phát tiếp (Space)',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _hovered ? 1.07 : 1.0,
            duration: const Duration(milliseconds: 120),
            child: Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _hovered ? const Color(0xFFFF3B4C) : MiColors.primaryRed,
                boxShadow: [
                  BoxShadow(
                    color: MiColors.redGlow,
                    blurRadius: _hovered ? 20 : 14,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Icon(
                widget.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                color: Colors.white,
                size: widget.size * 0.56,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CinemaSeekBar extends StatefulWidget {
  const _CinemaSeekBar({
    required this.controller,
    required this.progress,
    required this.durationMs,
    required this.abStartRatio,
    required this.abEndRatio,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  final PlayerControllerBase controller;
  final double progress;
  final int durationMs;
  final double? abStartRatio;
  final double? abEndRatio;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;

  @override
  State<_CinemaSeekBar> createState() => _CinemaSeekBarState();
}

class _CinemaSeekBarState extends State<_CinemaSeekBar> {
  final GlobalKey _hoverBadgeKey = GlobalKey();
  bool _hovered = false;
  bool _dragging = false;
  double? _hoverRatio;

  @override
  void dispose() {
    widget.controller.clearGlobalOccluder('seek_hover');
    super.dispose();
  }

  void _syncHoverBadgeOccluder() {
    if (_hoverRatio == null || widget.durationMs <= 0) {
      widget.controller.clearGlobalOccluder('seek_hover');
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _hoverBadgeKey.currentContext;
      if (ctx == null || !ctx.mounted) {
        widget.controller.clearGlobalOccluder('seek_hover');
        return;
      }
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      widget.controller.setGlobalOccluder('seek_hover', rect);
    });
  }

  double _ratioFromDx(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    _syncHoverBadgeOccluder();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final active = _hovered || _dragging;
        final trackHeight = active ? 6.5 : 4.0;
        final pct = widget.progress.clamp(0.0, 1.0);

        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) {
            setState(() {
              _hovered = false;
              _hoverRatio = null;
            });
            widget.controller.clearGlobalOccluder('seek_hover');
          },
          onHover: (e) {
            setState(() => _hoverRatio = _ratioFromDx(e.localPosition.dx, width));
          },
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              _dragging = true;
              widget.onScrubStart(_ratioFromDx(d.localPosition.dx, width));
            },
            onHorizontalDragUpdate: (d) {
              widget.onScrubUpdate(_ratioFromDx(d.localPosition.dx, width));
            },
            onHorizontalDragEnd: (_) {
              _dragging = false;
              widget.onScrubEnd(pct);
            },
            onTapDown: (d) {
              final r = _ratioFromDx(d.localPosition.dx, width);
              widget.onScrubEnd(r);
            },
            child: SizedBox(
              height: 24,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  // Base track
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 110),
                    height: trackHeight,
                    width: width,
                    decoration: BoxDecoration(
                      color: const Color(0xFF33333A),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  // Hover preview highlight
                  if (_hoverRatio != null)
                    Container(
                      height: trackHeight,
                      width: width * _hoverRatio!,
                      decoration: BoxDecoration(
                        color: const Color(0x44FFFFFF),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  // Active played red bar
                  AnimatedContainer(
                    duration: Duration(milliseconds: _dragging ? 0 : 60),
                    height: trackHeight,
                    width: width * pct,
                    decoration: BoxDecoration(
                      color: MiColors.primaryRed,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  // A-B Markers
                  if (widget.abStartRatio != null)
                    Positioned(
                      left: (width * widget.abStartRatio!).clamp(0.0, width - 3),
                      child: Container(
                        width: 3,
                        height: 12,
                        color: MiColors.warning,
                      ),
                    ),
                  if (widget.abEndRatio != null)
                    Positioned(
                      left: (width * widget.abEndRatio!).clamp(0.0, width - 3),
                      child: Container(
                        width: 3,
                        height: 12,
                        color: MiColors.warning,
                      ),
                    ),
                  // Scrubber thumb dot
                  Positioned(
                    left: (width * pct - 7).clamp(0.0, (width - 14).clamp(0, width)),
                    child: AnimatedScale(
                      scale: active ? 1.15 : 0.88,
                      duration: const Duration(milliseconds: 100),
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: active
                                  ? MiColors.redGlow
                                  : const Color(0x66000000),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Hover timestamp badge
                  if (_hoverRatio != null && widget.durationMs > 0)
                    Positioned(
                      left: (width * _hoverRatio! - 26)
                          .clamp(0.0, (width - 52).clamp(0, width)),
                      top: -26,
                      child: IgnorePointer(
                        child: Container(
                          key: _hoverBadgeKey,
                          width: 52,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: MiColors.elevated,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: MiColors.border),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            formatDurationMs(
                                (widget.durationMs * _hoverRatio!).round()),
                            style: const TextStyle(
                              color: MiColors.textPrimary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VolumeTrack extends StatefulWidget {
  const _VolumeTrack({required this.volume, required this.onChanged});

  final int volume;
  final ValueChanged<int> onChanged;

  @override
  State<_VolumeTrack> createState() => _VolumeTrackState();
}

class _VolumeTrackState extends State<_VolumeTrack> {
  final FocusNode _noFocus =
      FocusNode(skipTraversal: true, canRequestFocus: false);

  @override
  void dispose() {
    _noFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        activeTrackColor: MiColors.primaryRed,
        inactiveTrackColor: const Color(0xFF33333A),
        thumbColor: Colors.white,
        trackHeight: 3.5,
        overlayShape: SliderComponentShape.noOverlay,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      child: Slider(
        focusNode: _noFocus,
        value: widget.volume.clamp(0, 200).toDouble(),
        min: 0,
        max: 200,
        onChanged: (v) => widget.onChanged(v.round()),
      ),
    );
  }
}

class _TransportIcon extends StatefulWidget {
  const _TransportIcon({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  @override
  State<_TransportIcon> createState() => _TransportIconState();
}

class _TransportIconState extends State<_TransportIcon> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Container(
            width: 34,
            height: 34,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: _hovered ? MiColors.elevated : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              widget.icon,
              size: 19,
              color: widget.active
                  ? MiColors.primaryRed
                  : (_hovered ? Colors.white : MiColors.textPrimary),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedPickerPill extends StatelessWidget {
  const _SpeedPickerPill({
    required this.controller,
    required this.rate,
    required this.onSelected,
  });

  final PlayerControllerBase controller;
  final double rate;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final label =
        '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x';

    return AnchoredPopupMenu<double>(
      controller: controller,
      occluderId: 'speed_menu',
      tooltip: 'Tốc độ phát',
      openUpward: true,
      onSelected: onSelected,
      itemsBuilder: () => [
        for (final s in speeds)
          AnchoredMenuItem<double>(
            value: s,
            label: '${s}x',
            selected: (s - rate).abs() < 0.05,
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: MiColors.surface,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: MiColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: MiColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.keyboard_arrow_down_rounded,
                size: 16, color: MiColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _AbBadge extends StatelessWidget {
  const _AbBadge({
    required this.hasA,
    required this.hasB,
    required this.onTap,
  });

  final bool hasA;
  final bool hasB;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = hasA || hasB;
    final label = hasB
        ? 'A-B'
        : hasA
            ? 'A...'
            : 'A-B';
    return Tooltip(
      message: 'Lặp đoạn A-B (A)',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: active ? MiColors.deepRed : MiColors.surface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? MiColors.primaryRed : MiColors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? MiColors.primaryRed : MiColors.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
