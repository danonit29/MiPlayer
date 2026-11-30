using System.Text.Json.Serialization;

namespace MiPlayer.UI.Models;

public enum PlaybackState : byte
{
    Idle = 0,
    Opening = 1,
    Buffering = 2,
    Playing = 3,
    Paused = 4,
    Stopped = 5,
    Ended = 6,
    Error = 7
}

public enum RepeatMode : byte
{
    None = 0,
    One = 1,
    All = 2
}

public sealed class PlaylistItemDto
{
    [JsonPropertyName("id")]
    public ulong Id { get; set; }

    [JsonPropertyName("uri")]
    public string Uri { get; set; } = string.Empty;

    [JsonPropertyName("title")]
    public string Title { get; set; } = string.Empty;

    [JsonPropertyName("duration_ms")]
    public long DurationMs { get; set; }

    [JsonIgnore]
    public bool IsCurrent { get; set; }

    [JsonIgnore]
    public string DurationDisplay => DurationMs > 0
        ? TimeSpan.FromMilliseconds(DurationMs).ToString(DurationMs >= 3600_000 ? @"hh\:mm\:ss" : @"mm\:ss")
        : "--:--";

    [JsonIgnore]
    public string FormatBadge
    {
        get
        {
            string ext = Path.GetExtension(Uri).TrimStart('.').ToUpperInvariant();
            return string.IsNullOrWhiteSpace(ext) ? "STREAM" : ext;
        }
    }
}

public sealed class RecentMediaDto
{
    [JsonPropertyName("uri")]
    public string Uri { get; set; } = string.Empty;

    [JsonPropertyName("title")]
    public string Title { get; set; } = string.Empty;

    [JsonPropertyName("last_position_ms")]
    public long LastPositionMs { get; set; }

    [JsonPropertyName("duration_ms")]
    public long DurationMs { get; set; }

    [JsonPropertyName("last_played_epoch")]
    public ulong LastPlayedEpoch { get; set; }

    [JsonIgnore]
    public string DurationDisplay => DurationMs > 0
        ? TimeSpan.FromMilliseconds(DurationMs).ToString(DurationMs >= 3600_000 ? @"hh\:mm\:ss" : @"mm\:ss")
        : "Media";

    [JsonIgnore]
    public string DirectoryDisplay
    {
        get
        {
            if (global::System.Uri.TryCreate(Uri, UriKind.Absolute, out var u) && !u.IsFile)
                return u.Host;
            return Path.GetDirectoryName(Uri) ?? string.Empty;
        }
    }

    [JsonIgnore]
    public double ProgressPercent => DurationMs > 0 && LastPositionMs > 0
        ? Math.Clamp(LastPositionMs * 100.0 / DurationMs, 0.0, 100.0)
        : 0.0;

    [JsonIgnore]
    public bool HasProgress => DurationMs > 0 && LastPositionMs > 0;
}

public sealed class TrackInfoDto
{
    [JsonPropertyName("id")]
    public int Id { get; set; }

    [JsonPropertyName("name")]
    public string Name { get; set; } = string.Empty;
}

public sealed class MediaTracksDto
{
    [JsonPropertyName("audio_tracks")]
    public List<TrackInfoDto> AudioTracks { get; set; } = [];

    [JsonPropertyName("subtitle_tracks")]
    public List<TrackInfoDto> SubtitleTracks { get; set; } = [];

    [JsonPropertyName("current_audio_id")]
    public int CurrentAudioId { get; set; } = -1;

    [JsonPropertyName("current_spu_id")]
    public int CurrentSpuId { get; set; } = -1;
}

public sealed record OptionItem<T>(string Label, T Value)
{
    public override string ToString() => Label;
}

[JsonSourceGenerationOptions(WriteIndented = false)]
[JsonSerializable(typeof(List<PlaylistItemDto>))]
[JsonSerializable(typeof(List<RecentMediaDto>))]
[JsonSerializable(typeof(MediaTracksDto))]
internal sealed partial class MiPlayerJsonContext : JsonSerializerContext
{
}
