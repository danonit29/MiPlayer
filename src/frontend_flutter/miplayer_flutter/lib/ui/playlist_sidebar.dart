import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../models/player_models.dart';
import '../theme/mi_theme.dart';
import 'anchored_popup.dart';

class PlaylistSidebar extends StatelessWidget {
  const PlaylistSidebar({super.key, required this.controller});

  final PlayerControllerBase controller;

  @override
  Widget build(BuildContext context) {
    final fullList = controller.playlist;
    final filtered = controller.filteredPlaylist;
    final snap = controller.snapshot;

    return Container(
      width: 300,
      decoration: const BoxDecoration(
        color: MiColors.surface,
        border: Border(
          left: BorderSide(color: MiColors.border, width: 1),
        ),
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: MiColors.primaryRed, width: 1.5),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.playlist_play_rounded,
                    color: MiColors.primaryRed, size: 20),
                const SizedBox(width: 8),
                const Flexible(
                  child: Text(
                    'Danh sách phát',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: MiColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${fullList.length}',
                  style: const TextStyle(
                    color: MiColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Thu gọn danh sách (P)',
                  onPressed: controller.togglePlaylist,
                  icon: const Icon(Icons.chevron_right_rounded,
                      color: MiColors.textSecondary, size: 20),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 28),
                ),
              ],
            ),
          ),

          // Action buttons + Search box
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _ActionButton(
                        label: '+ Thêm file',
                        accent: true,
                        onTap: controller.pickAndAddPlaylistFiles,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ActionButton(
                        label: '+ M3U',
                        onTap: controller.pickAndLoadM3u,
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnchoredPopupMenu<String>(
                      controller: controller,
                      occluderId: 'playlist_more_menu',
                      tooltip: 'Tùy chọn danh sách',
                      openUpward: false,
                      onSelected: (v) {
                        if (v == 'save') controller.savePlaylistM3u();
                        if (v == 'clear') controller.clearPlaylist();
                      },
                      itemsBuilder: () => const [
                        AnchoredMenuItem<String>(
                          value: 'save',
                          label: 'Lưu danh sách (.m3u8)',
                        ),
                        AnchoredMenuItem<String>(
                          value: 'clear',
                          label: 'Xóa toàn bộ danh sách',
                          accentColor: MiColors.primaryRed,
                        ),
                      ],
                      child: Container(
                        width: 34,
                        height: 32,
                        decoration: BoxDecoration(
                          color: MiColors.elevated,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: MiColors.border),
                        ),
                        child: const Icon(Icons.more_horiz_rounded,
                            size: 16, color: MiColors.textSecondary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  onChanged: controller.setSearchQuery,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                  onTapOutside: (_) => FocusScope.of(context).unfocus(),
                  style: const TextStyle(
                      color: MiColors.textPrimary, fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Tìm kiếm trong danh sách phát...',
                    hintStyle: const TextStyle(
                        color: MiColors.textMuted, fontSize: 12),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 9),
                    filled: true,
                    fillColor: MiColors.bgPrimary,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: MiColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide:
                          const BorderSide(color: MiColors.primaryRed),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Playlist items list
          Expanded(
            child: filtered.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Chưa có media nào trong danh sách phát.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: MiColors.textMuted,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final item = filtered[idx];
                      final rawIdx =
                          fullList.indexWhere((x) => x.id == item.id);
                      return _PlaylistCard(
                        item: item,
                        onPlay: () {
                          if (rawIdx >= 0) {
                            controller.playPlaylistIndex(rawIdx);
                          }
                        },
                        onRemove: () {
                          if (rawIdx >= 0) {
                            controller.removePlaylistIndex(rawIdx);
                          }
                        },
                      );
                    },
                  ),
          ),

          // Bottom quick controls (Shuffle / Repeat / Sort)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: MiColors.border)),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _FooterChip(
                  label: snap.shuffle ? 'Ngẫu nhiên' : 'Tuần tự',
                  active: snap.shuffle,
                  onTap: controller.toggleShuffle,
                ),
                _FooterChip(
                  label: snap.repeatMode.label,
                  active: snap.repeatMode != MiRepeatMode.none,
                  onTap: controller.cycleRepeatMode,
                ),
                AnchoredPopupMenu<PlaylistSortMode>(
                  controller: controller,
                  occluderId: 'playlist_sort_menu',
                  tooltip: 'Sắp xếp danh sách',
                  openUpward: true,
                  onSelected: controller.setSortMode,
                  itemsBuilder: () => [
                    for (final m in PlaylistSortMode.values)
                      AnchoredMenuItem<PlaylistSortMode>(
                        value: m,
                        label: m.label,
                        selected: m == controller.sortMode,
                      ),
                  ],
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: MiColors.elevated,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: MiColors.border),
                    ),
                    child: const Text(
                      'Sắp xếp',
                      style: TextStyle(
                        color: MiColors.textPrimary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.item,
    required this.onPlay,
    required this.onRemove,
  });

  final PlaylistItem item;
  final VoidCallback onPlay;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final active = item.isActive;
    final durStr = item.durationMs > 0
        ? formatDurationMs(item.durationMs)
        : '--:--';

    return GestureDetector(
      onTap: onPlay,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: active ? MiColors.deepRed : MiColors.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? MiColors.primaryRed : MiColors.border,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 28,
              decoration: BoxDecoration(
                color: active ? MiColors.primaryRed : MiColors.surface,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                size: 18,
                color: active ? Colors.white : MiColors.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: MiColors.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    active ? 'Đang phát • $durStr' : durStr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active
                          ? const Color(0xFFFF8893)
                          : MiColors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Xóa khỏi danh sách',
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded,
                  size: 15, color: MiColors.textSecondary),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.onTap,
    this.accent = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        decoration: BoxDecoration(
          color: accent ? const Color(0x33450D16) : MiColors.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: accent ? MiColors.secondaryRed : MiColors.border,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: accent ? const Color(0xFFFF6B79) : MiColors.textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _FooterChip extends StatelessWidget {
  const _FooterChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? MiColors.deepRed : MiColors.elevated,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: active ? MiColors.primaryRed : MiColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : MiColors.textSecondary,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
