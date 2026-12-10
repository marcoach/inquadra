namespace Inquadra.Core;

public enum CaptureMode { Area, Window, FullScreen, Scrolling }

public static class CaptureModeExtensions
{
    public static string DisplayName(this CaptureMode m) => m switch
    {
        CaptureMode.Area => "Area",
        CaptureMode.Window => "Finestra",
        CaptureMode.FullScreen => "Schermo intero",
        CaptureMode.Scrolling => "Scorrimento",
        _ => m.ToString(),
    };

    /// Stable lowercase token used in the JSON index (matches the macOS rawValue casing).
    public static string Token(this CaptureMode m) => m switch
    {
        CaptureMode.Area => "area",
        CaptureMode.Window => "window",
        CaptureMode.FullScreen => "fullScreen",
        CaptureMode.Scrolling => "scrolling",
        _ => "area",
    };

    public static CaptureMode ParseMode(string token) => token switch
    {
        "area" => CaptureMode.Area,
        "window" => CaptureMode.Window,
        "fullScreen" => CaptureMode.FullScreen,
        "scrolling" => CaptureMode.Scrolling,
        _ => CaptureMode.Area,
    };
}

public enum ExportFormat { Png, Jpeg, Pdf }

public static class ExportFormatExtensions
{
    public static string FileExtension(this ExportFormat f) => f switch
    {
        ExportFormat.Png => "png",
        ExportFormat.Jpeg => "jpg",
        ExportFormat.Pdf => "pdf",
        _ => "png",
    };
}

/// Pure stitching contract: frames are consecutive vertical-scroll snapshots of the same region, top to bottom.
public interface IImageStitching
{
    PixelImage? Stitch(IReadOnlyList<PixelImage> frames);
}
