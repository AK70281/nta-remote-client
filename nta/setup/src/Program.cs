using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

[assembly: AssemblyTitle("NTA Remote Host Setup")]
[assembly: AssemblyProduct("NTA Remote")]
[assembly: AssemblyCompany("National Technology Associates")]
[assembly: AssemblyCopyright("National Technology Associates")]

[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8", FrameworkDisplayName = ".NET Framework 4.8")]

namespace NtaRemoteHostSetup
{
    /// <summary>
    /// NTA Remote Host Setup: installs NTA Remote Host on this PC and enrols it into an NTA Remote group.
    ///
    ///   NTARemoteHostSetup-x64.exe                         sign in, choose the group and name, install
    ///   NTARemoteHostSetup-x64.exe --silent --token nre_... [--name NAME]
    ///                                                      mass deployment with an Add hosts link
    ///   --server URL                                       another NTA Remote server (testing)
    ///
    /// Silent exit codes: 0 done, 1 bad arguments, 2 not run as administrator,
    /// 10 + step number when a step fails (10 link ... 17 waiting for the unattended password), 99 unexpected error.
    /// Log: %ProgramData%\NTA Remote\setup.log (never contains the password or tokens).
    /// </summary>
    public static class Program
    {
        public const string DefaultServer = "https://remote.ntechassoc.com";
        public const string Title = "NTA Remote Host Setup";

        public static string Version
        {
            get
            {
                var v = Assembly.GetExecutingAssembly().GetName().Version;
                return v.Major + "." + v.Minor + "." + v.Build;
            }
        }

        /// <summary>The NTA version people see on every NTA app, "V0.40.1" ("dev" for local builds).</summary>
        public static string VersionLabel
        {
            get
            {
                var a = (AssemblyInformationalVersionAttribute)Attribute.GetCustomAttribute(
                    Assembly.GetExecutingAssembly(), typeof(AssemblyInformationalVersionAttribute));
                return a == null || a.InformationalVersion.Length == 0 ? "dev" : a.InformationalVersion;
            }
        }

        static readonly object logLock = new object();
        static readonly List<string> secrets = new List<string>();
        static string logFile;
        static bool toConsole;

        [STAThread]
        static int Main(string[] args)
        {
            // Modern WinForms accessibility (screen readers, UI Automation ids = control names). Must run before any
            // WinForms type is touched; a single-file exe has no App.config to carry these switches.
            AppContext.SetSwitch("Switch.UseLegacyAccessibilityFeatures", false);
            AppContext.SetSwitch("Switch.UseLegacyAccessibilityFeatures.2", false);
            AppContext.SetSwitch("Switch.UseLegacyAccessibilityFeatures.3", false);
            AppContext.SetSwitch("Switch.System.Windows.Forms.UseLegacyToolTipDisplay", false);
            Api.EnableModernTls();
            string server = DefaultServer, token = null, name = null, error = null;
            bool silent = false, help = false;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                Func<string> next = () => i + 1 < args.Length ? args[++i] : null;
                switch (a.ToLowerInvariant())
                {
                    case "--server": server = next(); break;
                    case "--silent": silent = true; break;
                    case "--token": token = next(); break;
                    case "--name": name = next(); break;
                    case "--help": case "-h": case "/?": help = true; break;
                    default: error = "Unknown option: " + a; break;
                }
                if (error == null && (a == "--server" || a == "--token" || a == "--name") && args[i] == a)
                    error = a + " needs a value.";
            }
            if (token != null) AddSecret(token);
            if (error == null) error = CheckServer(server);
            if (error == null && silent && string.IsNullOrEmpty(token)) error = "--silent needs --token with an Add hosts link (nre_...).";
            if (error == null && !silent && token != null) error = "--token is only used with --silent.";
            if (error == null && name != null) error = CheckName(name);

            if (silent)
            {
                // Print to the console it was started from (or to redirected output).
                try { AttachConsole(-1); } catch (Exception) { }
                toConsole = true;
                if (help || error != null)
                {
                    if (error != null) Say("Error: " + error);
                    Say(Usage);
                    return help && error == null ? 0 : 1;
                }
                return RunSilent(server, token, string.IsNullOrEmpty(name) ? Environment.MachineName : name.Trim());
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (help || error != null)
            {
                MessageBox.Show((error != null ? error + "\n\n" : "") + Usage, Title, MessageBoxButtons.OK,
                    error != null ? MessageBoxIcon.Warning : MessageBoxIcon.Information);
                return error != null ? 1 : 0;
            }
            OpenLog();
            Log(Title + " " + VersionLabel + " (" + Version + ") started (interactive), server " + server);
            if (!IsAdministrator())
            {
                MessageBox.Show("Run " + Title + " as administrator.", Title, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 2;
            }
            // Anything unexpected in the window is logged and explained instead of showing .NET's crash dialog.
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += (sender, e) =>
            {
                Log("Unexpected error: " + e.Exception);
                MessageBox.Show("Something went wrong: " + Redact(e.Exception.Message) + "\n\nClose " + Title + " and run it again. "
                    + "Details are in %ProgramData%\\NTA Remote\\setup.log.", Title, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            };
            Application.Run(new SetupForm(new Api(server), server != DefaultServer));
            return 0;
        }

        const string Usage =
            "Usage:\n" +
            "  NTARemoteHostSetup-x64.exe\n" +
            "      Sign in, choose the group and the computer's name, install.\n" +
            "  NTARemoteHostSetup-x64.exe --silent --token <Add hosts link> [--name <name>]\n" +
            "      Install and enrol without questions (mass deployment). Exit code 0 when done.\n" +
            "  --server <url>   use another NTA Remote server (testing)\n" +
            "Log: %ProgramData%\\NTA Remote\\setup.log";

        static int RunSilent(string server, string token, string name)
        {
            OpenLog();
            Log(Title + " " + VersionLabel + " (" + Version + ") started (silent), server " + server + ", name " + name);
            if (!IsAdministrator())
            {
                Say("Error: run as administrator.");
                return 2;
            }
            var api = new Api(server);
            var installer = new HostInstaller(api, () => LinkFromScript(api, token), name);
            installer.Log = Log;
            installer.StepChanged += (step, state, detail) =>
            {
                if (state != StepState.Running)
                    Print(string.Format("[{0}] {1}{2}", state, HostInstaller.StepNames[step], detail.Length > 0 ? ": " + detail : ""));
            };
            try
            {
                installer.Run(0);
                Say(string.Format("Done. {0} is in NTA Remote under {1} (ID {2}).", installer.FinalName, installer.Link.Group, HostInstaller.FormatId(installer.Id)));
                return 0;
            }
            catch (StepFailedException ex)
            {
                Say("Failed at \"" + HostInstaller.StepNames[ex.Step] + "\": " + Redact(ex.Message));
                if (ex.Output.Length > 0) Say("Output: " + Redact(ex.Output));
                return 10 + ex.Step;
            }
            catch (Exception ex)
            {
                Say("Unexpected error: " + Redact(ex.ToString()));
                return 99;
            }
        }

        /// <summary>
        /// The details of an Add hosts link, read from the enrolment script the server makes for it
        /// (the same script the PowerShell one-liner runs): product, version, group and SHA-256.
        /// Reading the script does not use up the link.
        /// </summary>
        static EnrolLink LinkFromScript(Api api, string token)
        {
            string script = api.GetText("/enrol/windows.ps1", token);
            var head = Regex.Match(script, "^# NTA Remote: install (.+) (\\S+) as an unattended host and enrol it into \"(.*)\"\\.\\s*$", RegexOptions.Multiline);
            var sha = Regex.Match(script, "\\$hash -ne '([0-9a-f]{64})'");
            if (!head.Success || !sha.Success)
                throw new ApiException("NTA Remote sent enrolment details this app does not understand. Update " + Title + ".", 200);
            return new EnrolLink
            {
                Token = token,
                Product = head.Groups[1].Value,
                Version = head.Groups[2].Value,
                Group = head.Groups[3].Value.Replace("''", "'"),
                Sha256 = sha.Groups[1].Value,
            };
        }

        public static string CheckServer(string server)
        {
            Uri u;
            if (string.IsNullOrEmpty(server) || !Uri.TryCreate(server, UriKind.Absolute, out u))
                return "--server needs a URL such as https://remote.example.com";
            if (u.Scheme == "https") return null;
            if (u.Scheme == "http" && u.IsLoopback) return null; // local tests only
            return "The server must use https:// (http:// only for 127.0.0.1 tests).";
        }

        public static string CheckName(string name)
        {
            string n = (name ?? "").Trim();
            if (n.Length == 0) return "Enter a name for this computer.";
            if (n.Length > 80) return "The name can be at most 80 characters.";
            foreach (char c in n) if (char.IsControl(c)) return "The name cannot contain control characters.";
            return null;
        }

        public static bool IsAdministrator()
        {
            using (var id = WindowsIdentity.GetCurrent())
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }

        // ------------------------------------------------------------------ secrets and log
        public static void AddSecret(string s)
        {
            if (string.IsNullOrEmpty(s) || s.Length < 6) return;
            lock (logLock) if (!secrets.Contains(s)) secrets.Add(s);
        }

        public static void ForgetSecret(string s)
        {
            lock (logLock) secrets.Remove(s);
        }

        public static string Redact(string text)
        {
            if (string.IsNullOrEmpty(text)) return text ?? "";
            lock (logLock)
                foreach (var s in secrets) text = text.Replace(s, "[hidden]");
            // Any other enrolment link or session token that might show up.
            return Regex.Replace(text, @"\bnre_[A-Za-z0-9_\-]{8,}", "nre_[hidden]");
        }

        static void OpenLog()
        {
            try
            {
                string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "NTA Remote");
                Directory.CreateDirectory(dir);
                logFile = Path.Combine(dir, "setup.log");
                var fi = new FileInfo(logFile);
                if (fi.Exists && fi.Length > 2 * 1024 * 1024) File.Delete(logFile);
            }
            catch (Exception)
            {
                logFile = null;
            }
        }

        public static string LogFile { get { return logFile; } }

        public static void Log(string line)
        {
            if (logFile == null) return;
            string text = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + Redact(line) + Environment.NewLine;
            lock (logLock)
            {
                try { File.AppendAllText(logFile, text, Encoding.UTF8); } catch (Exception) { }
            }
        }

        static void Say(string line)
        {
            Log(line);
            if (toConsole)
            {
                try { Console.WriteLine(Redact(line)); } catch (Exception) { }
            }
        }

        /// <summary>Console only: the installer already writes each step to the log.</summary>
        static void Print(string line)
        {
            if (!toConsole) return;
            try { Console.WriteLine(Redact(line)); } catch (Exception) { }
        }

        [DllImport("kernel32.dll")]
        static extern bool AttachConsole(int processId);
    }
}
