using System.Diagnostics;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Navigation;

namespace Inquadra.App;

/// "About" dialog: app name, version, author and project link.
public sealed class AboutWindow : Window
{
    public const string Author = "Marco Actis";
    public const string ProjectUrl = "https://github.com/marcoach/inquadra";

    public AboutWindow()
    {
        Title = "Informazioni su Inquadra";
        Icon = AppIcon.Source;
        Width = 400; SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        var version = Assembly.GetExecutingAssembly().GetName().Version;
        string ver = version == null ? "1.0" : $"{version.Major}.{version.Minor}.{version.Build}";

        var root = new StackPanel { Margin = new Thickness(24), HorizontalAlignment = HorizontalAlignment.Center };

        root.Children.Add(new Image { Source = AppIcon.Source, Width = 96, Height = 96, Margin = new Thickness(0, 0, 0, 12) });
        root.Children.Add(Centered(new TextBlock { Text = "Inquadra", FontSize = 22, FontWeight = FontWeights.SemiBold }));
        root.Children.Add(Centered(new TextBlock { Text = "Versione " + ver, Foreground = Brushes.Gray, Margin = new Thickness(0, 2, 0, 10) }));
        root.Children.Add(Centered(new TextBlock
        {
            Text = "Cattura schermo per Windows — OCR e cattura on-device, senza account né rete.",
            TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, MaxWidth = 320, Margin = new Thickness(0, 0, 0, 12),
        }));
        root.Children.Add(Centered(new TextBlock { Text = "di " + Author, Margin = new Thickness(0, 0, 0, 2) }));

        var link = new Hyperlink(new Run(ProjectUrl)) { NavigateUri = new Uri(ProjectUrl) };
        link.RequestNavigate += OnNavigate;
        root.Children.Add(Centered(new TextBlock(link) { Margin = new Thickness(0, 0, 0, 16) }));

        var ok = new Button { Content = "OK", MinWidth = 90, IsDefault = true, IsCancel = true, HorizontalAlignment = HorizontalAlignment.Center };
        ok.Click += (_, _) => Close();
        root.Children.Add(ok);

        root.Children.Add(Centered(new TextBlock
        {
            Text = "© " + DateTime.Now.Year + " " + Author, FontSize = 11, Foreground = Brushes.Gray, Margin = new Thickness(0, 14, 0, 0),
        }));

        Content = root;
    }

    private static FrameworkElement Centered(FrameworkElement e) { e.HorizontalAlignment = HorizontalAlignment.Center; return e; }

    private static void OnNavigate(object sender, RequestNavigateEventArgs e)
    {
        try { Process.Start(new ProcessStartInfo(e.Uri.AbsoluteUri) { UseShellExecute = true }); } catch { }
        e.Handled = true;
    }
}
