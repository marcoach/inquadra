using System.Text.Json;
using System.Text.Json.Serialization;

namespace Inquadra.Core;

/// One library entry. File names are relative to the library folder. Mirrors the macOS CaptureItem schema.
public sealed class CaptureItem
{
    [JsonPropertyName("id")] public Guid Id { get; set; } = Guid.NewGuid();
    [JsonPropertyName("createdAt")] public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.Now;
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("mode")][JsonConverter(typeof(CaptureModeJsonConverter))] public CaptureMode Mode { get; set; } = CaptureMode.Area;
    [JsonPropertyName("width")] public int Width { get; set; }
    [JsonPropertyName("height")] public int Height { get; set; }
    [JsonPropertyName("tags")] public List<string> Tags { get; set; } = new();
    [JsonPropertyName("originalFile")] public string OriginalFile { get; set; } = "";
    [JsonPropertyName("editedFile")] public string? EditedFile { get; set; }
    [JsonPropertyName("annotationsFile")] public string? AnnotationsFile { get; set; }

    public CaptureItem Clone() => new()
    {
        Id = Id, CreatedAt = CreatedAt, Title = Title, Mode = Mode, Width = Width, Height = Height,
        Tags = new List<string>(Tags), OriginalFile = OriginalFile, EditedFile = EditedFile,
        AnnotationsFile = AnnotationsFile,
    };
}

public sealed class CaptureModeJsonConverter : JsonConverter<CaptureMode>
{
    public override CaptureMode Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        => CaptureModeExtensions.ParseMode(reader.GetString() ?? "area");

    public override void Write(Utf8JsonWriter writer, CaptureMode value, JsonSerializerOptions options)
        => writer.WriteStringValue(value.Token());
}
