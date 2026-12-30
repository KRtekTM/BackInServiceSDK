// What the player starts: a program that can be signed, instead of a .bat file.
// It only starts Python that lies next to it, with src\start.pyw or start.pyw.
// publish-release.ps1 builds it with the compiler that every Windows has, which knows only C# 5.
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

static class Starter
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int MessageBoxW(IntPtr window, string text, string title, uint type);

    // In the language of Windows. Written here, because the files with texts are among the missing ones.
    static string Missing(string language)
    {
        switch (language)
        {
            case "cs": case "sk":
                return "Vedle tohoto programu chybí další soubory SDK. Rozbal celý ZIP do složky a spusť ho odtud.";
            case "de":
                return "Neben diesem Programm fehlen weitere Dateien des SDK. Entpacke das ganze ZIP in einen Ordner und starte es von dort.";
            case "ru":
                return "Рядом с этой программой нет остальных файлов SDK. Распакуйте весь ZIP в папку и запустите программу оттуда.";
            case "uk":
                return "Поруч із цією програмою немає інших файлів SDK. Розпакуйте весь ZIP у папку та запустіть програму звідти.";
            default:
                return "Other files of the SDK are missing next to this program. Extract the whole ZIP to a folder and start it from there.";
        }
    }

    static int Main(string[] arguments)
    {
        string here = AppDomain.CurrentDomain.BaseDirectory;
        try
        {
            string python = Path.Combine(here, "runtime", "pythonw.exe"), script = Path.Combine(here, "src", "start.pyw");
            if (!File.Exists(python))
            {
                // The lasting folder, see place.py. A version that only waits for its turn is an inner object.
                string current = Regex.Replace(File.ReadAllText(Path.Combine(here, "current.json")), "(?<=.)\\{[^{}]*\\}", "");
                string name = Regex.Match(current, "\"python\": \"([0-9A-Za-z.\\-]{1,40})\"").Groups[1].Value;
                python = Path.Combine(here, "python", name, "pythonw.exe");
                script = Path.Combine(here, "start.pyw");
            }
            if (!File.Exists(python) || !File.Exists(script)) throw new FileNotFoundException();
            string line = string.Join(" ", new[] { script }.Concat(arguments).Select(part => "\"" + part + "\""));
            using (Process.Start(new ProcessStartInfo(python, line) { UseShellExecute = false, WorkingDirectory = here })) { }
            return 0;
        }
        catch (Exception error)
        {
            if (arguments.Contains("--background")) return 1;
            string text = error is IOException ? Missing(CultureInfo.CurrentUICulture.TwoLetterISOLanguageName) : error.Message;
            MessageBoxW(IntPtr.Zero, text, "Back in Service SDK", 0x10);
            return 1;
        }
    }
}
