namespace Inquadra.Core;

/// Pure part of the OCR flow: order recognized lines top-to-bottom and join them. The actual recognition
/// (Windows.Media.Ocr) lives in the app; this keeps the ordering rule testable headlessly.
public static class OcrOrdering
{
    public readonly record struct Line(string Text, double Top);

    /// Orders lines from the top of the image downward (Windows uses a top-left origin: smaller Top is higher)
    /// and joins them with newlines.
    public static string Order(IEnumerable<Line> lines) =>
        string.Join("\n", lines.OrderBy(l => l.Top).Select(l => l.Text));
}
