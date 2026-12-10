using System.Runtime.InteropServices.WindowsRuntime;
using Inquadra.Core;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;

namespace Inquadra.App;

/// On-device OCR via Windows.Media.Ocr. No network, no account. Italian then English, then the user's
/// installed profile languages. Lines are ordered top-to-bottom by the pure OcrOrdering helper.
public static class Ocr
{
    public static async Task<string> RecognizeAsync(PixelImage image)
    {
        var engine = CreateEngine();
        if (engine == null) return "";

        var bgra = new byte[image.Rgba.Length];
        for (int i = 0; i < image.Rgba.Length; i += 4)
        {
            bgra[i] = image.Rgba[i + 2];      // B
            bgra[i + 1] = image.Rgba[i + 1];  // G
            bgra[i + 2] = image.Rgba[i];      // R
            bgra[i + 3] = image.Rgba[i + 3];  // A
        }
        using var bmp = SoftwareBitmap.CreateCopyFromBuffer(bgra.AsBuffer(), BitmapPixelFormat.Bgra8,
            image.Width, image.Height, BitmapAlphaMode.Premultiplied);

        var result = await engine.RecognizeAsync(bmp);
        var lines = result.Lines.Select(l =>
        {
            double top = l.Words.Count > 0 ? l.Words.Min(w => w.BoundingRect.Y) : 0;
            return new OcrOrdering.Line(l.Text, top);
        });
        return OcrOrdering.Order(lines);
    }

    private static OcrEngine? CreateEngine()
    {
        foreach (var tag in new[] { "it-IT", "it", "en-US", "en" })
        {
            try
            {
                var lang = new Language(tag);
                if (OcrEngine.IsLanguageSupported(lang))
                {
                    var e = OcrEngine.TryCreateFromLanguage(lang);
                    if (e != null) return e;
                }
            }
            catch { /* unsupported tag */ }
        }
        return OcrEngine.TryCreateFromUserProfileLanguages();
    }

    public static bool IsAvailable => OcrEngine.AvailableRecognizerLanguages.Count > 0;
}
