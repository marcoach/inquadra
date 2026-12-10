using System.Globalization;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows.Media.Imaging;
using Inquadra.Core;

namespace Inquadra.App;

/// On-disk library: index.json + PNG files under %USERPROFILE%\Pictures\Inquadra. Mirrors the macOS store.
public sealed class LibraryStore
{
    public string Folder { get; }
    public IReadOnlyList<CaptureItem> Items => _items;
    public event Action? Changed;

    public const int ThumbnailMaxPixel = 256;

    private readonly List<CaptureItem> _items = new();
    private readonly Dictionary<Guid, BitmapSource> _thumbCache = new();
    private string IndexPath => Path.Combine(Folder, "index.json");
    private string ImagesDir => Path.Combine(Folder, "images");

    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        WriteIndented = true,
    };

    public LibraryStore(string folder)
    {
        Folder = folder;
        LoadIndex();
    }

    public static string DefaultFolder() =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Inquadra");

    private void LoadIndex()
    {
        if (!File.Exists(IndexPath)) return;
        try
        {
            var data = File.ReadAllBytes(IndexPath);
            var items = JsonSerializer.Deserialize<List<CaptureItem>>(data, JsonOpts) ?? new();
            items.Sort((a, b) => b.CreatedAt.CompareTo(a.CreatedAt));
            _items.AddRange(items);
        }
        catch
        {
            _items.Clear();
            var stamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            var backup = Path.Combine(Folder, $"index.corrupt-{stamp}.json");
            try { if (File.Exists(backup)) File.Delete(backup); File.Move(IndexPath, backup); } catch { }
        }
    }

    private void Persist()
    {
        Directory.CreateDirectory(Folder);
        var data = JsonSerializer.SerializeToUtf8Bytes(_items, JsonOpts);
        var tmp = IndexPath + ".tmp";
        File.WriteAllBytes(tmp, data);
        if (File.Exists(IndexPath)) File.Delete(IndexPath);
        File.Move(tmp, IndexPath);
    }

    private string FileUrl(string relative) => Path.Combine(Folder, relative.Replace('/', Path.DirectorySeparatorChar));

    private static string DefaultTitle(DateTimeOffset date) =>
        "Cattura " + date.ToString("dd/MM/yyyy HH:mm:ss", CultureInfo.GetCultureInfo("it-IT"));

    public CaptureItem Add(BitmapSource image, CaptureMode mode)
    {
        Directory.CreateDirectory(ImagesDir);
        var id = Guid.NewGuid();
        var rel = $"images/{id:N}.png";
        File.WriteAllBytes(FileUrl(rel), ImageBridge.Encode(image, ExportFormat.Png));
        var now = DateTimeOffset.Now;
        var item = new CaptureItem
        {
            Id = id, CreatedAt = now, Title = DefaultTitle(now), Mode = mode,
            Width = image.PixelWidth, Height = image.PixelHeight, OriginalFile = rel,
        };
        _items.Insert(0, item);
        try { Persist(); }
        catch { _items.RemoveAll(i => i.Id == id); try { File.Delete(FileUrl(rel)); } catch { } throw; }
        Changed?.Invoke();
        return item;
    }

    public void SaveEdit(Guid id, BitmapSource rendered, byte[] annotationsData)
    {
        var item = _items.FirstOrDefault(i => i.Id == id);
        if (item == null) return;
        Directory.CreateDirectory(ImagesDir);
        var editedRel = $"images/{id:N}-edited.png";
        var annRel = $"images/{id:N}.annotations.json";
        File.WriteAllBytes(FileUrl(editedRel), ImageBridge.Encode(rendered, ExportFormat.Png));
        File.WriteAllBytes(FileUrl(annRel), annotationsData);
        item.EditedFile = editedRel;
        item.AnnotationsFile = annRel;
        _thumbCache.Remove(id);
        Persist();
        Changed?.Invoke();
    }

    public BitmapSource? OriginalImage(CaptureItem item) => ImageBridge.LoadFile(FileUrl(item.OriginalFile));

    public BitmapSource? DisplayImage(CaptureItem item)
    {
        if (item.EditedFile is string e)
        {
            var img = ImageBridge.LoadFile(FileUrl(e));
            if (img != null) return img;
        }
        return OriginalImage(item);
    }

    public byte[]? AnnotationsData(CaptureItem item)
    {
        if (item.AnnotationsFile is not string a) return null;
        try { return File.ReadAllBytes(FileUrl(a)); } catch { return null; }
    }

    public void Update(CaptureItem edited)
    {
        var item = _items.FirstOrDefault(i => i.Id == edited.Id);
        if (item == null) return;
        item.Title = edited.Title;
        item.Tags = new List<string>(edited.Tags);
        Persist();
        Changed?.Invoke();
    }

    public void Delete(Guid id)
    {
        var item = _items.FirstOrDefault(i => i.Id == id);
        if (item == null) return;
        _items.Remove(item);
        foreach (var rel in new[] { item.OriginalFile, item.EditedFile, item.AnnotationsFile })
            if (rel != null) try { File.Delete(FileUrl(rel)); } catch { }
        _thumbCache.Remove(id);
        Persist();
        Changed?.Invoke();
    }

    public string DisplayFileUrl(CaptureItem item)
    {
        if (item.EditedFile is string e && File.Exists(FileUrl(e))) return FileUrl(e);
        return FileUrl(item.OriginalFile);
    }

    public IReadOnlyList<CaptureItem> Search(string query)
    {
        var q = Fold(query.Trim());
        if (q.Length == 0) return _items;
        return _items.Where(i => Fold(i.Title).Contains(q) || i.Tags.Any(t => Fold(t).Contains(q))).ToList();
    }

    private static string Fold(string s)
    {
        var normalized = s.Normalize(NormalizationForm.FormD);
        var sb = new StringBuilder();
        foreach (var ch in normalized)
            if (CharUnicodeInfo.GetUnicodeCategory(ch) != UnicodeCategory.NonSpacingMark)
                sb.Append(ch);
        return sb.ToString().Normalize(NormalizationForm.FormC).ToLowerInvariant();
    }

    public BitmapSource? Thumbnail(CaptureItem item)
    {
        if (_thumbCache.TryGetValue(item.Id, out var cached)) return cached;
        var img = ImageBridge.LoadFile(DisplayFileUrl(item));
        if (img == null) return null;
        var t = ImageBridge.Thumbnail(img, ThumbnailMaxPixel);
        _thumbCache[item.Id] = t;
        return t;
    }
}
