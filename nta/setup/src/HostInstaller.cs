using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.ServiceProcess;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace NtaRemoteHostSetup
{
    /// <summary>A one-use (or Add hosts) enrolment link and what the server will install with it.</summary>
    public class EnrolLink
    {
        public string Token;
        public string Group;
        public string Product;
        public string Version;
        public string Sha256;
    }

    public enum StepState { Waiting, Running, Done, Skipped, Warning, Failed }

    public class StepFailedException : Exception
    {
        public int Step { get; private set; }
        public string Output { get; private set; }
        public StepFailedException(int step, string message, string output) : base(message)
        {
            Step = step;
            Output = output ?? "";
        }
    }

    /// <summary>
    /// Installs NTA Remote Host and enrols the computer: the same steps as the manager's PowerShell
    /// enrolment script (manager/deploy_api.py WINDOWS_SCRIPT), done natively. Steps can be resumed
    /// from the one that failed, keeping the ID already read.
    /// </summary>
    public class HostInstaller
    {
        public const string Product = "NTA Remote Host";
        public const string ServiceName = "NTA-Remote-Host";
        public const string OfficialService = "RustDesk";
        public const string AddressBook = "NTA Remote";

        public static readonly string[] StepNames =
        {
            "Get an enrolment link",
            "Remove the official RustDesk app",
            "Download NTA Remote Host",
            "Install NTA Remote Host",
            "Start the NTA Remote Host service",
            "Read the computer's ID",
            "Add the computer to NTA Remote",
            "Wait for the unattended password",
        };

        public const int StepLink = 0, StepRemoveOfficial = 1, StepDownload = 2, StepInstall = 3, StepService = 4,
            StepId = 5, StepAssign = 6, StepFinish = 7;

        public event Action<int, StepState, string> StepChanged;
        public Action<string> Log = delegate { };

        readonly Api api;
        readonly Func<EnrolLink> getLink;
        readonly string computerName;

        public EnrolLink Link { get; private set; }
        public string Id { get; private set; }
        public string FinalName { get; private set; }

        public static string InstalledExe
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "NTA-Remote-Host", "NTA-Remote-Host.exe"); }
        }

        static string OfficialExe
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "RustDesk", "rustdesk.exe"); }
        }

        public HostInstaller(Api api, Func<EnrolLink> getLink, string computerName)
        {
            this.api = api;
            this.getLink = getLink;
            this.computerName = computerName;
        }

        /// <summary>Runs the steps from <paramref name="from"/> to the end. Throws StepFailedException.</summary>
        public void Run(int from)
        {
            for (int i = from; i < StepNames.Length; i++)
            {
                Report(i, StepState.Running, "");
                Log("Step: " + StepNames[i]);
                string detail;
                StepState result;
                try
                {
                    result = RunStep(i, out detail);
                }
                catch (StepFailedException ex)
                {
                    Log("Failed: " + StepNames[i] + ": " + ex.Message + (ex.Output.Length > 0 ? " | output: " + ex.Output : ""));
                    Report(i, StepState.Failed, ex.Message);
                    throw;
                }
                catch (Exception ex)
                {
                    string message = ex is ApiException ? ex.Message : ex.GetType().Name + ": " + ex.Message;
                    Log("Failed: " + StepNames[i] + ": " + message);
                    Report(i, StepState.Failed, message);
                    throw new StepFailedException(i, message, "");
                }
                Log((result == StepState.Warning ? "Warning: " : "OK: ") + StepNames[i] + (detail.Length > 0 ? " (" + detail + ")" : ""));
                Report(i, result, detail);
            }
            // The server has it now: drop this app's reference (a .NET string cannot be wiped in place).
        }

        void Report(int step, StepState state, string detail)
        {
            var h = StepChanged;
            if (h != null) h(step, state, Program.Redact(detail));
        }

        StepState RunStep(int step, out string detail)
        {
            detail = "";
            switch (step)
            {
                case StepLink:
                    Link = getLink();
                    Program.AddSecret(Link.Token);
                    if (!string.Equals(Link.Product, Product, StringComparison.OrdinalIgnoreCase))
                        throw new StepFailedException(step, "This server installs " + (Link.Product.Length > 0 ? Link.Product : "another app")
                            + ", not " + Product + ". Put the NTA Remote Host build on the server (nta-remote fetch-clients), then try again.", "");
                    if (!Regex.IsMatch(Link.Sha256 ?? "", "^[0-9a-f]{64}$"))
                        throw new StepFailedException(step, "NTA Remote did not send the checksum of the app to install.", "");
                    detail = Link.Group + (Link.Version.Length > 0 ? ", " + Product + " " + Link.Version : "");
                    return StepState.Done;

                case StepRemoveOfficial:
                    return RemoveOfficial(out detail);

                case StepDownload:
                {
                    string file = SetupFile;
                    TryDelete(file);
                    string hash = api.Download("/enrol/host.exe", Link.Token, file, (done, total) =>
                        Report(step, StepState.Running, total > 0 ? string.Format("{0:0} of {1:0} MB", done / 1048576.0, total / 1048576.0) : string.Format("{0:0} MB", done / 1048576.0)));
                    if (hash != Link.Sha256)
                    {
                        TryDelete(file);
                        throw new StepFailedException(step, "The download failed its checksum (" + hash + "). Nothing was installed.", "");
                    }
                    detail = "checksum verified";
                    return StepState.Done;
                }

                case StepInstall:
                    Install(step);
                    detail = File.Exists(InstalledExe) ? FileVersionInfo.GetVersionInfo(InstalledExe).FileVersion ?? "" : "";
                    return StepState.Done;

                case StepService:
                    WaitForService(step);
                    TryDelete(SetupFile);
                    detail = "running";
                    return StepState.Done;

                case StepId:
                {
                    string output = "";
                    for (int i = 0; i < 30; i++)
                    {
                        output = RunHost(step, 30000, "--get-id");
                        var m = Regex.Match(output, @"\b\d{6,12}\b");
                        if (m.Success) { Id = m.Value; break; }
                        Thread.Sleep(2000);
                    }
                    if (string.IsNullOrEmpty(Id))
                        throw new StepFailedException(step, Product + " did not report an ID. Is the " + ServiceName + " service running?", output);
                    detail = FormatId(Id);
                    return StepState.Done;
                }

                case StepAssign:
                {
                    string output = RunHost(step, 120000, "--assign", "--token", Link.Token, "--device_name", computerName,
                        "--address_book_name", AddressBook);
                    if (!output.Contains("Done!"))
                        throw new StepFailedException(step, "Adding the computer to NTA Remote failed.", output);
                    detail = Link.Group;
                    return StepState.Done;
                }

                case StepFinish:
                {
                    // NTA Remote Host sets its own unattended password and sends it to NTA Remote, signed with
                    // its device key. Store the name and wait (the server waits up to 25 s per call) until
                    // NTA Remote has the password.
                    var body = new Dictionary<string, object> { { "id", Id }, { "name", computerName } };
                    string why = "", reason = "";
                    for (int attempt = 0; attempt < 8; attempt++)
                    {
                        var fin = api.Call("POST", "/enrol/finish", Link.Token, body);
                        FinalName = Api.Str(fin, "name");
                        if (FinalName.Length == 0) FinalName = computerName;
                        object stored;
                        if (fin.TryGetValue("password_stored", out stored) && stored is bool && (bool)stored)
                            return StepState.Done;
                        // NTA Remote says why (e.g. the ID server is not reached: blocked ports).
                        why = Api.Str(fin, "detail");
                        reason = Api.Str(fin, "reason");
                        if ((reason == "id_server" || reason == "identity") && attempt >= 2) break;
                        Report(step, StepState.Running, "waiting for " + Product + " to send it");
                    }
                    if (why.Length > 0)
                        throw new StepFailedException(step, why, "");
                    throw new StepFailedException(step, Product + " has not sent its unattended password to NTA Remote yet. "
                        + "Check that this computer can reach " + api.Server + ", then Retry.", "");
                }
            }
            throw new InvalidOperationException("Unknown step " + step);
        }

        static string SetupFile
        {
            // Same name as the PowerShell script uses: the packed installer reads its own file name.
            get { return Path.Combine(Path.GetTempPath(), "nta-remote-host-setup.exe"); }
        }

        StepState RemoveOfficial(out string detail)
        {
            string exe = OfficialExe;
            if (!File.Exists(exe))
            {
                detail = "not installed";
                return StepState.Skipped;
            }
            RunProcess(StepRemoveOfficial, exe, 300000, false, "--uninstall");
            for (int i = 0; i < 30 && ServiceExists(OfficialService); i++) Thread.Sleep(2000);
            if (ServiceExists(OfficialService))
            {
                detail = "its service is still there; uninstall RustDesk from Settings > Apps afterwards";
                return StepState.Warning;
            }
            detail = "removed";
            return StepState.Done;
        }

        void Install(int step)
        {
            string exe = InstalledExe;
            DateTime? before = File.Exists(exe) ? File.GetLastWriteTimeUtc(exe) : (DateTime?)null;
            Log(before == null ? "Installing " + Product : "Updating " + Product + " in place");
            // Do not wait for the setup program itself: after installing it starts the app, which keeps
            // running. Wait for the installed program to appear (or change) instead.
            var psi = new ProcessStartInfo(SetupFile, "--silent-install") { UseShellExecute = false, CreateNoWindow = true };
            Process.Start(psi);
            // The installer hands over to further processes and Windows (SmartScreen / Defender) may hold
            // an unsigned installer for a while before it runs, so the setup program exiting says nothing
            // about whether the install is done. Wait for the installed program itself, up to 6 minutes.
            DateTime started = DateTime.UtcNow, deadline = started.AddMinutes(6);
            bool fresh = false;
            while (true)
            {
                Thread.Sleep(3000);
                fresh = File.Exists(exe) && (before == null || File.GetLastWriteTimeUtc(exe) != before.Value);
                if (fresh || DateTime.UtcNow >= deadline) break;
                int secs = (int)(DateTime.UtcNow - started).TotalSeconds;
                if (secs >= 30)
                    Report(step, StepState.Running, "waiting for Windows to finish checking the installer (" + secs + " s)");
            }
            if (fresh)
                return;
            if (before != null && File.Exists(exe))
            {
                Log("The installed program did not change; keeping the version already installed.");
                return;
            }
            throw new StepFailedException(step, Product + " did not finish installing within 6 minutes. "
                + "Windows Defender or another antivirus may be holding the installer; check its log, then Retry.", "");
        }

        void WaitForService(int step)
        {
            bool running = false;
            for (int i = 0; i < 40 && !running; i++)
            {
                Thread.Sleep(3000);
                try
                {
                    using (var sc = new ServiceController(ServiceName))
                    {
                        var status = sc.Status;
                        if (status != ServiceControllerStatus.Running && i >= 5 && status == ServiceControllerStatus.Stopped)
                        {
                            Log("Starting the " + ServiceName + " service");
                            try { sc.Start(); } catch (Exception ex) { Log("Start: " + ex.Message); }
                        }
                        sc.Refresh();
                        running = sc.Status == ServiceControllerStatus.Running;
                    }
                }
                catch (InvalidOperationException)
                {
                    // not registered yet
                }
            }
            if (!running)
                throw new StepFailedException(step, "The " + ServiceName + " service did not start. Open Services, start '" + ServiceName + "', then press Retry.", "");
        }

        static bool ServiceExists(string name)
        {
            try
            {
                using (var sc = new ServiceController(name))
                {
                    var unused = sc.Status;
                    return true;
                }
            }
            catch (InvalidOperationException)
            {
                return false;
            }
        }

        string RunHost(int step, int timeoutMs, params string[] args)
        {
            return RunProcess(step, InstalledExe, timeoutMs, true, args);
        }

        /// <summary>Runs a program and returns its output (stdout + stderr), with secrets hidden.</summary>
        string RunProcess(int step, string exe, int timeoutMs, bool capture, params string[] args)
        {
            var cmd = new StringBuilder();
            foreach (var a in args) { if (cmd.Length > 0) cmd.Append(' '); cmd.Append(QuoteArg(a)); }
            var psi = new ProcessStartInfo(exe, cmd.ToString())
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = capture,
                RedirectStandardError = capture,
            };
            if (capture)
            {
                psi.StandardOutputEncoding = Encoding.UTF8;
                psi.StandardErrorEncoding = Encoding.UTF8;
            }
            Log("Run: " + Path.GetFileName(exe) + " " + args[0]);
            using (var p = Process.Start(psi))
            {
                var stdout = capture ? p.StandardOutput.ReadToEndAsync() : null;
                var stderr = capture ? p.StandardError.ReadToEndAsync() : null;
                if (!p.WaitForExit(timeoutMs))
                {
                    try { p.Kill(); } catch (Exception) { }
                    throw new StepFailedException(step, Path.GetFileName(exe) + " " + args[0] + " did not finish within " + timeoutMs / 1000 + " seconds.", "");
                }
                if (!capture) return "";
                // The output pipes can stay open if the program left a child running; do not hang on them.
                string text = (stdout.Wait(10000) ? stdout.Result : "") + (stderr.Wait(2000) ? stderr.Result : "");
                return Program.Redact(text.Trim());
            }
        }

        /// <summary>Quotes one argument for the MSVC / CommandLineToArgvW rules.</summary>
        public static string QuoteArg(string a)
        {
            if (a.Length > 0 && a.IndexOfAny(new[] { ' ', '\t', '\n', '\v', '"' }) < 0) return a;
            var sb = new StringBuilder("\"");
            for (int i = 0; i < a.Length; i++)
            {
                int slashes = 0;
                while (i < a.Length && a[i] == '\\') { slashes++; i++; }
                if (i == a.Length) { sb.Append('\\', slashes * 2); break; }
                if (a[i] == '"') sb.Append('\\', slashes * 2 + 1).Append('"');
                else sb.Append('\\', slashes).Append(a[i]);
            }
            return sb.Append('"').ToString();
        }

        /// <summary>Letters and digits without look-alikes, uniformly chosen (no modulo bias).</summary>
        public static string RandomPassword(int length)
        {
            const string chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
            int limit = 256 - 256 % chars.Length;
            var sb = new StringBuilder(length);
            var one = new byte[1];
            using (var rng = RandomNumberGenerator.Create())
            {
                while (sb.Length < length)
                {
                    rng.GetBytes(one);
                    if (one[0] < limit) sb.Append(chars[one[0] % chars.Length]);
                }
            }
            return sb.ToString();
        }

        public static string FormatId(string id)
        {
            if (string.IsNullOrEmpty(id)) return "";
            var sb = new StringBuilder();
            for (int i = 0; i < id.Length; i++)
            {
                if (i > 0 && i % 3 == 0) sb.Append(' ');
                sb.Append(id[i]);
            }
            return sb.ToString();
        }

        static void TryDelete(string file)
        {
            try { if (File.Exists(file)) File.Delete(file); } catch (Exception) { }
        }
    }
}
