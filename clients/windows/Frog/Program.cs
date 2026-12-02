using System.Windows;
using Frog.Core;
using Frog.UI;

namespace Frog;

public static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        var model = new AppModel();
        ThemeManager.SetPreference(model.Theme);

        var app = new Application
        {
            ShutdownMode = ShutdownMode.OnMainWindowClose
        };

        var mainWindow = new MainWindow(model);
        app.Run(mainWindow);
    }
}
