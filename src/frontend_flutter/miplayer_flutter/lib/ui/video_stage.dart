import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../models/player_models.dart';
import '../theme/mi_theme.dart';
import 'welcome_view.dart';

/// Hosts the native D3D11 hardware video surface (via Win32 HWND + HRGN cutout)
/// while compositing Rich OSD, Live Subtitles, and Quick Settings cleanly on top.
class VideoStage extends StatefulWidget {
  const VideoStage({
    super.key,
    required this.controller,
    this.floatingControls,
  });

  final PlayerControllerBase controller;
  final Widget? floatingControls;

  @override
  State<VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends State<VideoStage> {
  final GlobalKey _stageKey = GlobalKey();
  final GlobalKey _errorKey = GlobalKey();
  final GlobalKey _bufferingKey = GlobalKey();
  final GlobalKey _subtitleKey = GlobalKey();
  final GlobalKey _osdKey = GlobalKey();
  final GlobalKey _quickSettingsKey = GlobalKey();
  final GlobalKey _floatingControlsKey = GlobalKey();

  void _syncViewportAfterFrame() {
    final stageCtx = _stageKey.currentContext;
    if (stageCtx == null || !stageCtx.mounted) return;
    final stageBox = stageCtx.findRenderObject() as RenderBox?;
    if (stageBox == null || !stageBox.hasSize) return;

    final stageOrigin = stageBox.localToGlobal(Offset.zero);
    final stageRect = stageOrigin & stageBox.size;

    final overlays = <Rect>[];
    void collect(GlobalKey key) {
      final ctx = key.currentContext;
      if (ctx == null || !ctx.mounted) return;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final globalTopLeft = box.localToGlobal(Offset.zero);
      final localTopLeft = globalTopLeft - stageOrigin;
      final r = localTopLeft & box.size;
      if (r.width > 1 && r.height > 1) {
        overlays.add(r);
      }
    }

    collect(_errorKey);
    collect(_bufferingKey);
    collect(_subtitleKey);
    collect(_osdKey);
    collect(_quickSettingsKey);
    if (widget.floatingControls != null && widget.controller.isHudVisible) {
      collect(_floatingControlsKey);
    }

    widget.controller.syncVideoViewport(stageRect, overlays);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncViewportAfterFrame();
    });

    final controller = widget.controller;
    final snap = controller.snapshot;
    final hasActive = controller.hasActiveMedia;
    final isFullscreen = controller.displayMode == DisplayMode.fullscreen;
    final hideCursor = isFullscreen && !controller.isHudVisible;

    return MouseRegion(
      key: _stageKey,
      onHover: (_) => controller.notifyPointerActivity(),
      onExit: (_) => controller.notifyMouseExitedViewport(),
      cursor: hideCursor ? SystemMouseCursors.none : SystemMouseCursors.basic,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Video Canvas / Welcome Card
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: hasActive ? controller.togglePlayPause : null,
            onDoubleTap: () =>
                controller.toggleDisplayMode(DisplayMode.fullscreen),
            child: Container(
              color: MiColors.bgPureBlack,
              child: !hasActive
                  ? WelcomeView(controller: controller)
                  : _buildVideoSurface(snap),
            ),
          ),

          // 2. Engine warning banner if LibVLC missing
          if (!controller.engineReady && controller.statusError.isNotEmpty)
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: _ErrorBanner(
                key: _errorKey,
                message: controller.statusError,
              ),
            ),

          // 3. Buffering indicator
          if (hasActive && snap.state == PlaybackState.buffering)
            Center(
              child: Container(
                key: _bufferingKey,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: MiColors.osdSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: MiColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: MiColors.primaryRed,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Đang tải đệm ${snap.bufferingPct.toStringAsFixed(0)}%',
                      style: const TextStyle(
                        color: MiColors.textPrimary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 4. Live Subtitle Overlay (rendered cleanly above floating HUD)
          if (hasActive && controller.liveSubtitleText.isNotEmpty)
            Positioned(
              left: 36,
              right: 36,
              bottom: (isFullscreen && controller.isHudVisible) ? 108 : 26,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    key: _subtitleKey,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xCC000000),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      controller.liveSubtitleText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                        shadows: [
                          Shadow(
                            color: Colors.black,
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // 5. Rich OSD Card (top-left glass toast)
          if (controller.activeOsd != null)
            Positioned(
              top: 16,
              left: 16,
              child: IgnorePointer(
                child: _OsdCard(
                  key: _osdKey,
                  payload: controller.activeOsd!,
                ),
              ),
            ),

          // 6. Quick Settings Flyout
          if (controller.isQuickSettingsOpen)
            Positioned(
              top: 12,
              right: 12,
              bottom: isFullscreen ? 104 : 12,
              child: _QuickSettingsPanel(
                key: _quickSettingsKey,
                controller: controller,
              ),
            ),

          // 7. Floating Fullscreen HUD controls
          if (widget.floatingControls != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 200),
                offset: controller.isHudVisible
                    ? Offset.zero
                    : const Offset(0, 0.25),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: controller.isHudVisible ? 1.0 : 0.0,
                  child: IgnorePointer(
                    ignoring: !controller.isHudVisible,
                    child: KeyedSubtree(
                      key: _floatingControlsKey,
                      child: widget.floatingControls!,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVideoSurface(PlayerSnapshot snap) {
    final controller = widget.controller;
    if (controller.textureId >= 0) {
      final ratio = (snap.videoWidth > 0 && snap.videoHeight > 0)
          ? snap.videoWidth / snap.videoHeight
          : 16 / 9;
      return Center(
        child: AspectRatio(
          aspectRatio: ratio,
          child: Texture(
            textureId: controller.textureId,
            filterQuality: FilterQuality.medium,
          ),
        ),
      );
    }

    // Native D3D11 HWND renders hardware-accelerated video directly over this black stage.
    return const SizedBox.expand();
  }
}

class _OsdCard extends StatelessWidget {
  const _OsdCard({super.key, required this.payload});

  final OsdPayload payload;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 180, maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: MiColors.osdSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MiColors.borderSubtle),
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(payload.icon, color: MiColors.primaryRed, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  payload.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: MiColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (payload.subtitle != null && payload.subtitle!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              payload.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: MiColors.textSecondary,
                fontSize: 11.5,
              ),
            ),
          ],
          if (payload.progress != null) ...[
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: payload.progress!.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: MiColors.elevated,
                valueColor: const AlwaysStoppedAnimation(MiColors.primaryRed),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: MiColors.deepRed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: MiColors.primaryRed),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: MiColors.primaryRed, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: MiColors.textPrimary,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickSettingsPanel extends StatefulWidget {
  const _QuickSettingsPanel({super.key, required this.controller});

  final PlayerControllerBase controller;

  @override
  State<_QuickSettingsPanel> createState() => _QuickSettingsPanelState();
}

class _QuickSettingsPanelState extends State<_QuickSettingsPanel> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Material(
      color: Colors.transparent,
      child: Container(
        width: 320,
        decoration: BoxDecoration(
          color: const Color(0xF5161618),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: MiColors.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0xAA000000),
              blurRadius: 24,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.tune_rounded,
                      color: MiColors.primaryRed, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'Cài đặt nhanh',
                    style: TextStyle(
                      color: MiColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded,
                        size: 18, color: MiColors.textSecondary),
                    onPressed: () => c.setQuickSettingsOpen(false),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 28, minHeight: 28),
                  ),
                ],
              ),
            ),

            // Segmented Tabs
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: MiColors.bgPrimary,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: MiColors.border),
                ),
                child: Row(
                  children: [
                    _TabPill(
                      label: 'Hình ảnh',
                      selected: _tab == 0,
                      onTap: () => setState(() => _tab = 0),
                    ),
                    _TabPill(
                      label: 'Âm thanh',
                      selected: _tab == 1,
                      onTap: () => setState(() => _tab = 1),
                    ),
                    _TabPill(
                      label: 'Phụ đề',
                      selected: _tab == 2,
                      onTap: () => setState(() => _tab = 2),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Tab body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                child: switch (_tab) {
                  0 => _buildVideoTab(c),
                  1 => _buildAudioTab(c),
                  _ => _buildSubtitleTab(c),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVideoTab(PlayerControllerBase c) {
    const ratios = [
      ('', 'Tự động'),
      ('16:9', '16:9'),
      ('4:3', '4:3'),
      ('21:9', '21:9'),
      ('16:10', '16:10'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Tỷ lệ khung hình',
          style: TextStyle(
              color: MiColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (code, label) in ratios)
              _ChoiceChip(
                label: label,
                selected: c.selectedAspectRatio == code,
                onTap: () => c.setAspectRatio(code),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            const Text(
              'Hiệu chỉnh màu sắc',
              style: TextStyle(
                  color: MiColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            Switch(
              value: c.isAdjustEnabled,
              activeThumbColor: MiColors.primaryRed,
              onChanged: (v) => c.updateVideoAdjust(enabled: v),
            ),
          ],
        ),
        _AdjustSlider(
          label: 'Độ sáng',
          value: c.brightness,
          min: 0.5,
          max: 1.8,
          onChanged: (v) =>
              c.updateVideoAdjust(enabled: true, brightness: v),
        ),
        _AdjustSlider(
          label: 'Tương phản',
          value: c.contrast,
          min: 0.5,
          max: 1.8,
          onChanged: (v) => c.updateVideoAdjust(enabled: true, contrast: v),
        ),
        _AdjustSlider(
          label: 'Độ bão hòa',
          value: c.saturation,
          min: 0.0,
          max: 2.0,
          onChanged: (v) =>
              c.updateVideoAdjust(enabled: true, saturation: v),
        ),
        _AdjustSlider(
          label: 'Gamma',
          value: c.gamma,
          min: 0.5,
          max: 2.2,
          onChanged: (v) => c.updateVideoAdjust(enabled: true, gamma: v),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: c.resetVideoAdjust,
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: MiColors.border),
              foregroundColor: MiColors.textPrimary,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Đặt lại thông số gốc'),
          ),
        ),
      ],
    );
  }

  Widget _buildAudioTab(PlayerControllerBase c) {
    const eqPresets = [
      (-1, 'Tắt EQ'),
      (0, 'Flat'),
      (1, 'Classical'),
      (4, 'Full Bass'),
      (9, 'Pop'),
      (11, 'Rock'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Bộ cân bằng (Equalizer)',
          style: TextStyle(
              color: MiColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (idx, label) in eqPresets)
              _ChoiceChip(
                label: label,
                selected: c.selectedEqPreset == idx,
                onTap: () => c.setEqualizerPreset(idx),
              ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Kênh âm thanh (Audio Tracks)',
          style: TextStyle(
              color: MiColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (c.tracks.audioTracks.isEmpty)
          const Text(
            'Không có track âm thanh bổ sung.',
            style: TextStyle(color: MiColors.textMuted, fontSize: 12),
          )
        else
          for (final t in c.tracks.audioTracks)
            _TrackTile(
              title: t.name,
              selected: c.selectedAudioTrackId == t.id,
              onTap: () => c.selectAudioTrack(t.id),
            ),
      ],
    );
  }

  Widget _buildSubtitleTab(PlayerControllerBase c) {
    final delayMs = c.snapshot.subtitleDelayMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: c.pickAndLoadSubtitle,
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: MiColors.secondaryRed),
              foregroundColor: MiColors.textPrimary,
            ),
            icon: const Icon(Icons.upload_file_rounded,
                size: 16, color: MiColors.primaryRed),
            label: const Text('Nạp file phụ đề (.srt, .ass, .vtt)'),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Đồng bộ độ trễ (G / H)',
          style: TextStyle(
              color: MiColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _SmallStepBtn(
              label: '-100ms',
              onTap: () => c.adjustSubtitleDelay(-100),
            ),
            Expanded(
              child: Center(
                child: Text(
                  '${delayMs >= 0 ? '+' : ''}${delayMs}ms',
                  style: const TextStyle(
                    color: MiColors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            _SmallStepBtn(
              label: '+100ms',
              onTap: () => c.adjustSubtitleDelay(100),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          'Kênh phụ đề nhúng',
          style: TextStyle(
              color: MiColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (c.tracks.subtitleTracks.isEmpty)
          const Text(
            'Chưa có track phụ đề.',
            style: TextStyle(color: MiColors.textMuted, fontSize: 12),
          )
        else
          for (final t in c.tracks.subtitleTracks)
            _TrackTile(
              title: t.name,
              selected: c.selectedSpuTrackId == t.id,
              onTap: () => c.selectSpuTrack(t.id),
            ),
      ],
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: selected ? MiColors.deepRed : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: selected ? Border.all(color: MiColors.primaryRed) : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : MiColors.textSecondary,
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? MiColors.deepRed : MiColors.elevated,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: selected ? MiColors.primaryRed : MiColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : MiColors.textPrimary,
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _AdjustSlider extends StatelessWidget {
  const _AdjustSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style:
                  const TextStyle(color: MiColors.textPrimary, fontSize: 12),
            ),
            const Spacer(),
            Text(
              value.toStringAsFixed(2),
              style: const TextStyle(
                  color: MiColors.textSecondary, fontSize: 11.5),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: MiColors.primaryRed,
            inactiveTrackColor: MiColors.elevated,
            thumbColor: Colors.white,
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? MiColors.deepRed : MiColors.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? MiColors.primaryRed : MiColors.border,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 15,
              color: selected ? MiColors.primaryRed : MiColors.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: MiColors.textPrimary,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallStepBtn extends StatelessWidget {
  const _SmallStepBtn({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: MiColors.elevated,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: MiColors.border),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: MiColors.textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
