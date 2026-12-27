using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace NtaRemoteHostSetup
{
    /// <summary>An error from NTA Remote (its own message) or from the network.</summary>
    public class ApiException : Exception
    {
        public int Status { get; private set; }
        public ApiException(string message, int status) : base(message) { Status = status; }
    }

    /// <summary>The NTA Remote manager's HTTP API: JSON in and out, Bearer tokens.</summary>
    public class Api
    {
        const int ConnectAttempts = 3, ConnectTimeout = 15000, ConnectRetryDelay = 2000, ReplyTimeout = 30000;

        public readonly string Server;
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 4 * 1024 * 1024 };

        public Api(string server)
        {
            Server = server.TrimEnd('/');
        }

        public static void EnableModernTls()
        {
            // TLS 1.2 and, where Windows offers it, 1.3 (12288; named Tls13 from .NET 4.8).
            try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
            catch (NotSupportedException) { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
        }

        public static string ToJson(object o) { return Json.Serialize(o); }

        public Dictionary<string, object> Call(string method, string path, string bearer, object body)
        {
            string text = Send(method, path, bearer, body);
            if (string.IsNullOrWhiteSpace(text)) return new Dictionary<string, object>();
            try
            {
                return Json.Deserialize<Dictionary<string, object>>(text) ?? new Dictionary<string, object>();
            }
            catch (Exception)
            {
                throw new ApiException("NTA Remote sent a reply this app does not understand.", 200);
            }
        }

        string Send(string method, string path, string bearer, object body)
        {
            byte[] data = body != null ? Encoding.UTF8.GetBytes(ToJson(body)) : null;
            for (int attempt = 1; ; attempt++)
            {
                // Only a failure to connect is tried again: once the request may have reached the
                // server, sending it twice could count as two sign-ins or make two links.
                bool connecting = data != null;
                try
                {
                    var req = NewRequest(method, path, bearer);
                    req.Accept = "application/json";
                    if (data != null)
                    {
                        req.ContentType = "application/json";
                        req.ContentLength = data.Length;
                        req.Timeout = ConnectTimeout;
                        using (var s = req.GetRequestStream()) // connects
                        {
                            connecting = false;
                            s.Write(data, 0, data.Length);
                        }
                        req.Timeout = ReplyTimeout;
                    }
                    else if (method == "POST")
                    {
                        req.ContentLength = 0;
                    }
                    using (var resp = (HttpWebResponse)req.GetResponse())
                    using (var r = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                        return r.ReadToEnd();
                }
                catch (WebException ex)
                {
                    bool notSent = ex.Status == WebExceptionStatus.ConnectFailure
                        || ex.Status == WebExceptionStatus.NameResolutionFailure
                        || (connecting && ex.Status == WebExceptionStatus.Timeout);
                    if (!notSent || attempt >= ConnectAttempts) throw Translate(ex);
                    Program.Log("Could not connect to " + Server + " (" + ex.Status + "), trying again (" + attempt + " of " + (ConnectAttempts - 1) + ")");
                    Thread.Sleep(ConnectRetryDelay);
                }
                catch (IOException ex)
                {
                    throw new ApiException("The connection to NTA Remote was lost: " + ex.Message, 0);
                }
            }
        }

        /// <summary>Downloads to a file and returns its SHA-256 (lower-case hex).</summary>
        public string Download(string path, string bearer, string file, Action<long, long> progress)
        {
            var req = NewRequest("GET", path, bearer);
            req.Timeout = 60000;
            req.ReadWriteTimeout = 60000;
            try
            {
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var input = resp.GetResponseStream())
                using (var output = File.Create(file))
                using (var sha = SHA256.Create())
                {
                    long total = resp.ContentLength, done = 0, lastReport = 0;
                    var buf = new byte[81920];
                    int n;
                    while ((n = input.Read(buf, 0, buf.Length)) > 0)
                    {
                        output.Write(buf, 0, n);
                        sha.TransformBlock(buf, 0, n, null, 0);
                        done += n;
                        if (progress != null && done - lastReport > 512 * 1024) { progress(done, total); lastReport = done; }
                    }
                    sha.TransformFinalBlock(new byte[0], 0, 0);
                    if (progress != null) progress(done, total);
                    return Hex(sha.Hash);
                }
            }
            catch (WebException ex)
            {
                throw Translate(ex);
            }
        }

        /// <summary>GET returning plain text (the enrolment script, read for its details).</summary>
        public string GetText(string path, string bearer)
        {
            return Send("GET", path, bearer, null);
        }

        HttpWebRequest NewRequest(string method, string path, string bearer)
        {
            var req = (HttpWebRequest)WebRequest.Create(Server + path);
            req.Method = method;
            req.Timeout = ReplyTimeout;
            req.ReadWriteTimeout = ReplyTimeout;
            req.UserAgent = "NTA-Remote-Host-Setup/" + Program.Version;
            req.AllowAutoRedirect = false;
            if (!string.IsNullOrEmpty(bearer)) req.Headers[HttpRequestHeader.Authorization] = "Bearer " + bearer;
            return req;
        }

        ApiException Translate(WebException ex)
        {
            var resp = ex.Response as HttpWebResponse;
            if (resp == null)
            {
                if (ex.Status == WebExceptionStatus.ConnectFailure)
                {
                    string host = new Uri(Server).Host;
                    return new ApiException("Could not connect to " + host + ". Check this computer's internet connection, and that its "
                        + "network allows HTTPS (TCP 443) to " + host + ", then try again.", 0);
                }
                string why = ex.Status == WebExceptionStatus.NameResolutionFailure ? "the server name could not be found"
                    : ex.Status == WebExceptionStatus.Timeout ? "the server did not answer in time"
                    : ex.Status == WebExceptionStatus.TrustFailure || ex.Status == WebExceptionStatus.SecureChannelFailure ? "a secure connection could not be made"
                    : ex.Message;
                return new ApiException("Could not reach NTA Remote: " + why + ".", 0);
            }
            int status = (int)resp.StatusCode;
            string text = "";
            try
            {
                using (resp)
                using (var r = new StreamReader(resp.GetResponseStream(), Encoding.UTF8)) text = r.ReadToEnd();
            }
            catch (Exception) { }
            string message = MessageFrom(text);
            if (string.IsNullOrEmpty(message))
                message = "NTA Remote answered " + status + " " + resp.StatusDescription + ".";
            return new ApiException(message, status);
        }

        /// <summary>The manager's errors: {"error": "..."} on RustDesk paths, {"detail": "..."} elsewhere.</summary>
        static string MessageFrom(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) return "";
            try
            {
                var d = Json.Deserialize<Dictionary<string, object>>(text);
                if (d == null) return "";
                foreach (var key in new[] { "error", "detail" })
                {
                    object v;
                    if (!d.TryGetValue(key, out v) || v == null) continue;
                    if (v is string) return (string)v;
                    var list = v as ArrayList;
                    if (list != null && list.Count > 0)
                    {
                        var first = list[0] as Dictionary<string, object>;
                        object msg;
                        if (first != null && first.TryGetValue("msg", out msg)) return Convert.ToString(msg);
                    }
                    return Convert.ToString(v);
                }
            }
            catch (Exception) { }
            string plain = text.Trim();
            return plain.Length <= 200 && !plain.StartsWith("<") ? plain : "";
        }

        public static string Str(Dictionary<string, object> d, string key)
        {
            object v;
            return d != null && d.TryGetValue(key, out v) && v != null ? Convert.ToString(v) : "";
        }

        public static string Hex(byte[] bytes)
        {
            var sb = new StringBuilder(bytes.Length * 2);
            foreach (byte b in bytes) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }
}
