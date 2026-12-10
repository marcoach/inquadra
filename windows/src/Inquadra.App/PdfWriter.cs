using System.Globalization;
using System.IO;
using System.Text;
using System.Windows.Media.Imaging;

namespace Inquadra.App;

/// Minimal single-page PDF writer that embeds the image as a JPEG (DCTDecode). Dependency-free; enough for
/// the "export to PDF" feature without pulling in a PDF library.
internal static class PdfWriter
{
    public static byte[] FromImage(BitmapSource image)
    {
        int w = image.PixelWidth, h = image.PixelHeight;
        byte[] jpeg = ImageBridge.EncodeJpeg(image, 90);

        var objects = new List<byte[]>();
        void Add(string s) => objects.Add(Encoding.ASCII.GetBytes(s));

        // 1 catalog, 2 pages, 3 page, 4 contents, 5 image xobject
        Add("<< /Type /Catalog /Pages 2 0 R >>");
        Add("<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
        Add($"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w} {h}] /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>");
        string content = string.Create(CultureInfo.InvariantCulture, $"q {w} 0 0 {h} 0 0 cm /Im0 Do Q");
        Add($"<< /Length {content.Length} >>\nstream\n{content}\nendstream");

        var ms = new MemoryStream();
        void Write(string s) => ms.Write(Encoding.ASCII.GetBytes(s));
        void WriteBytes(byte[] b) => ms.Write(b, 0, b.Length);

        Write("%PDF-1.4\n%âãÏÓ\n");
        var offsets = new long[objects.Count + 2];  // index by object number (1-based); [6]=image

        for (int i = 0; i < objects.Count; i++)
        {
            offsets[i + 1] = ms.Position;
            Write($"{i + 1} 0 obj\n");
            WriteBytes(objects[i]);
            Write("\nendobj\n");
        }
        // object 5: the image XObject with the JPEG stream
        offsets[5] = ms.Position;
        Write($"5 0 obj\n<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length {jpeg.Length} >>\nstream\n");
        WriteBytes(jpeg);
        Write("\nendstream\nendobj\n");

        long xref = ms.Position;
        int count = 6; // objects 1..5 + the free object 0
        Write($"xref\n0 {count}\n");
        Write("0000000000 65535 f \n");
        for (int i = 1; i <= 5; i++)
            Write($"{offsets[i].ToString("D10", CultureInfo.InvariantCulture)} 00000 n \n");
        Write($"trailer\n<< /Size {count} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF");
        return ms.ToArray();
    }
}
