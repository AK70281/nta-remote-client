using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace NtaRemoteHostSetup
{
    /// <summary>Colours of the NTA Remote manager (manager/static/style.css).</summary>
    static class Theme
    {
        public static readonly Color Accent = Color.FromArgb(0xB5, 0x09, 0x37);
        public static readonly Color AccentHover = Color.FromArgb(0xC4, 0x35, 0x5C);
        public static readonly Color AccentWash = Color.FromArgb(0x3A, 0x12, 0x22);
        public static readonly Color Bg = Color.FromArgb(0x0B, 0x11, 0x19);
        public static readonly Color Panel = Color.FromArgb(0x12, 0x1C, 0x28);
        public static readonly Color PanelAlt = Color.FromArgb(0x17, 0x24, 0x34);
        public static readonly Color Control = Color.FromArgb(0x0E, 0x18, 0x23);
        public static readonly Color Border = Color.FromArgb(0x26, 0x34, 0x46);
        public static readonly Color BorderStrong = Color.FromArgb(0x3A, 0x4B, 0x61);
        public static readonly Color Ink = Color.FromArgb(0xEE, 0xF3, 0xF9);
        public static readonly Color Muted = Color.FromArgb(0x98, 0xA9, 0xBC);
        public static readonly Color Ok = Color.FromArgb(0x37, 0xC6, 0x93);
        public static readonly Color Warn = Color.FromArgb(0xE7, 0xB0, 0x4A);
        public static readonly Color Danger = Color.FromArgb(0xE0, 0x56, 0x6D);
    }

    public class SetupForm : Form
    {
        readonly Api api;
        readonly float scale;
        readonly Font baseFont = new Font("Segoe UI", 10f);
        readonly Font labelFont = new Font("Segoe UI", 8.75f, FontStyle.Bold);
        readonly Font titleFont = new Font("Segoe UI", 14f, FontStyle.Bold);
        readonly Font smallFont = new Font("Segoe UI", 8.75f);

        // session
        string accessToken, userEmail, tfaSecret;
        List<KeyValuePair<string, string>> groups = new List<KeyValuePair<string, string>>();
        string chosenGroupId, chosenGroupPath, chosenName;
        HostInstaller installer;
        int failedStep = -1;
        bool busy;

        // pages
        Panel content, pageSignIn, pageChoose, pageProgress, pageDone;
        Button primary, secondary;
        Label footerNote;

        TextBox email, password, code;
        Panel codeBox;
        Label signInError;

        TextBox search, computerName;
        ListBox groupList;
        Label chooseError;

        Label progressTitle;
        readonly List<Label> stepIcons = new List<Label>();
        readonly List<Label> stepTexts = new List<Label>();
        TextBox errorBox;

        Label doneText, doneSub;

        public SetupForm(Api api, bool customServer)
        {
            this.api = api;
            using (var g = Graphics.FromHwnd(IntPtr.Zero)) scale = g.DpiX / 96f;

            Text = Program.Title;
            Font = baseFont;
            BackColor = Theme.Bg;
            ForeColor = Theme.Ink;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            AutoScaleMode = AutoScaleMode.None;
            ClientSize = new Size(S(560), S(680));
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch (Exception) { }

            BuildHeader();
            BuildFooter(customServer);
            content = new Panel { Location = new Point(0, S(86)), Size = new Size(ClientSize.Width, ClientSize.Height - S(86) - S(68)), BackColor = Theme.Bg };
            Controls.Add(content);
            BuildSignIn();
            BuildChoose();
            BuildProgress();
            BuildDone();
            TagForAutomation(this);
            ShowSignIn();
        }

        // .NET Framework WinForms reports window handles as UI Automation ids, so expose each named control's
        // name as its help text (AccessibleDescription) for automated testing and remote-support tooling.
        static void TagForAutomation(Control parent)
        {
            foreach (Control c in parent.Controls)
            {
                if (!string.IsNullOrEmpty(c.Name) && c.AccessibleDescription == null) c.AccessibleDescription = c.Name;
                TagForAutomation(c);
            }
        }

        int S(int px) { return (int)Math.Round(px * scale); }

        // ------------------------------------------------------------------ layout
        void BuildHeader()
        {
            var header = new Panel { Location = Point.Empty, Size = new Size(ClientSize.Width, S(83)), BackColor = Theme.Panel };
            var logo = new PictureBox { SizeMode = PictureBoxSizeMode.Zoom, Location = new Point(S(26), S(22)), Size = new Size(S(100), S(40)), BackColor = Color.Transparent };
            try
            {
                using (var s = typeof(SetupForm).Assembly.GetManifestResourceStream("NTA.Logo.png"))
                    if (s != null) logo.Image = Image.FromStream(s);
            }
            catch (Exception) { }
            var sep = new Panel { Location = new Point(S(140), S(24)), Size = new Size(Math.Max(1, S(1)), S(36)), BackColor = Theme.BorderStrong };
            var title = new Label { Text = "Remote Host Setup", Font = titleFont, ForeColor = Theme.Ink, AutoSize = true, Location = new Point(S(154), S(18)), BackColor = Color.Transparent };
            var sub = new Label { Text = "Install NTA Remote Host and add this computer to NTA Remote", Font = smallFont, ForeColor = Theme.Muted, AutoSize = true, Location = new Point(S(156), S(48)), BackColor = Color.Transparent };
            header.Controls.AddRange(new Control[] { logo, sep, title, sub });
            var line = new Panel { Location = new Point(0, S(83)), Size = new Size(ClientSize.Width, S(3)), BackColor = Theme.Accent };
            Controls.Add(header);
            Controls.Add(line);
        }

        void BuildFooter(bool customServer)
        {
            var footer = new Panel { Location = new Point(0, ClientSize.Height - S(68)), Size = new Size(ClientSize.Width, S(68)), BackColor = Theme.Panel };
            footerNote = new Label
            {
                Text = (customServer ? "Server: " + api.Server + "   " : "") + Program.VersionLabel,
                Font = smallFont, ForeColor = customServer ? Theme.Warn : Theme.Muted, AutoSize = false,
                Location = new Point(S(26), S(24)), Size = new Size(S(240), S(22)), AutoEllipsis = true,
            };
            primary = MakeButton(true);
            primary.Name = "primaryButton";
            primary.Location = new Point(ClientSize.Width - S(26) - S(150), S(14));
            secondary = MakeButton(false);
            secondary.Name = "secondaryButton";
            secondary.Location = new Point(primary.Left - S(10) - S(110), S(14));
            secondary.Width = S(110);
            primary.Click += (s, e) => OnPrimary();
            secondary.Click += (s, e) => OnSecondary();
            footer.Controls.AddRange(new Control[] { footerNote, secondary, primary });
            Controls.Add(footer);
        }

        Button MakeButton(bool isPrimary)
        {
            var b = new Button
            {
                FlatStyle = FlatStyle.Flat,
                Size = new Size(S(150), S(40)),
                Font = new Font("Segoe UI", 10f, FontStyle.Bold),
                Cursor = Cursors.Hand,
                BackColor = isPrimary ? Theme.Accent : Theme.Panel,
                ForeColor = isPrimary ? Color.White : Theme.Ink,
                UseVisualStyleBackColor = false,
            };
            b.FlatAppearance.BorderColor = isPrimary ? Theme.Accent : Theme.BorderStrong;
            b.FlatAppearance.MouseOverBackColor = isPrimary ? Theme.AccentHover : Theme.PanelAlt;
            b.FlatAppearance.MouseDownBackColor = isPrimary ? Theme.AccentHover : Theme.PanelAlt;
            b.EnabledChanged += (s, e) =>
            {
                b.BackColor = b.Enabled ? (isPrimary ? Theme.Accent : Theme.Panel) : Theme.PanelAlt;
                b.ForeColor = b.Enabled ? (isPrimary ? Color.White : Theme.Ink) : Theme.Muted;
                b.FlatAppearance.BorderColor = b.Enabled && isPrimary ? Theme.Accent : Theme.BorderStrong;
            };
            return b;
        }

        Panel NewPage()
        {
            var p = new Panel { Dock = DockStyle.Fill, BackColor = Theme.Bg, Visible = false, Padding = new Padding(S(28)) };
            content.Controls.Add(p);
            return p;
        }

        Label AddLabel(Panel page, string text, int y, Font font = null, Color? color = null, int height = 0)
        {
            var l = new Label
            {
                Text = text, Font = font ?? labelFont, ForeColor = color ?? Theme.Muted, BackColor = Color.Transparent,
                Location = new Point(S(28), y), AutoSize = height == 0,
            };
            if (height > 0) l.Size = new Size(content.Width - S(56), height);
            page.Controls.Add(l);
            return l;
        }

        /// <summary>A borderless TextBox in a panel that draws the manager's input border.</summary>
        TextBox AddField(Panel page, string name, int y, bool secret = false, int maxLength = 200)
        {
            var box = new Panel { Location = new Point(S(28), y), Size = new Size(content.Width - S(56), S(40)), BackColor = Theme.Control, Padding = new Padding(S(11), S(10), S(11), S(6)) };
            var tb = new TextBox
            {
                Name = name, BorderStyle = BorderStyle.None, BackColor = Theme.Control, ForeColor = Theme.Ink,
                Dock = DockStyle.Fill, Font = baseFont, UseSystemPasswordChar = secret, MaxLength = maxLength,
            };
            box.Controls.Add(tb);
            box.Paint += (s, e) =>
            {
                var c = tb.Focused ? Theme.Accent : Theme.Border;
                using (var pen = new Pen(c, Math.Max(1, S(1)))) e.Graphics.DrawRectangle(pen, 0, 0, box.Width - 1, box.Height - 1);
            };
            tb.GotFocus += (s, e) => box.Invalidate();
            tb.LostFocus += (s, e) => box.Invalidate();
            box.Click += (s, e) => tb.Focus();
            page.Controls.Add(box);
            return tb;
        }

        void BuildSignIn()
        {
            pageSignIn = NewPage();
            AddLabel(pageSignIn, "Sign in", S(24), titleFont, Theme.Ink);
            AddLabel(pageSignIn, "Use your NTA Remote account. You need Manage rights on the group this computer goes into.", S(60), smallFont, Theme.Muted, S(40));
            AddLabel(pageSignIn, "EMAIL", S(112));
            email = AddField(pageSignIn, "email", S(134), false, 200);
            AddLabel(pageSignIn, "PASSWORD", S(188));
            password = AddField(pageSignIn, "password", S(210), true, 200);

            codeBox = new Panel { Location = new Point(0, S(262)), Size = new Size(content.Width, S(100)), BackColor = Theme.Bg, Visible = false };
            var codeLabel = new Label { Text = "TWO-FACTOR CODE", Font = labelFont, ForeColor = Theme.Muted, AutoSize = true, Location = new Point(S(28), S(4)) };
            codeBox.Controls.Add(codeLabel);
            var codeField = new Panel { Location = new Point(S(28), S(26)), Size = new Size(S(200), S(40)), BackColor = Theme.Control, Padding = new Padding(S(11), S(10), S(11), S(6)) };
            code = new TextBox { Name = "code", BorderStyle = BorderStyle.None, BackColor = Theme.Control, ForeColor = Theme.Ink, Dock = DockStyle.Fill, Font = new Font("Consolas", 12f), MaxLength = 12 };
            codeField.Controls.Add(code);
            codeField.Paint += (s, e) =>
            {
                using (var pen = new Pen(code.Focused ? Theme.Accent : Theme.Border, Math.Max(1, S(1)))) e.Graphics.DrawRectangle(pen, 0, 0, codeField.Width - 1, codeField.Height - 1);
            };
            code.GotFocus += (s, e) => codeField.Invalidate();
            code.LostFocus += (s, e) => codeField.Invalidate();
            codeBox.Controls.Add(codeField);
            codeBox.Controls.Add(new Label { Text = "From your authenticator app.", Font = smallFont, ForeColor = Theme.Muted, AutoSize = true, Location = new Point(S(28), S(72)) });
            pageSignIn.Controls.Add(codeBox);

            signInError = AddLabel(pageSignIn, "", S(372), baseFont, Theme.Danger, S(80));
            signInError.Name = "signInError";
        }

        void BuildChoose()
        {
            pageChoose = NewPage();
            AddLabel(pageChoose, "Where does this computer go?", S(24), titleFont, Theme.Ink);
            AddLabel(pageChoose, "GROUP", S(66));
            search = AddField(pageChoose, "search", S(88), false, 100);
            try { SendMessage(search.Handle, 0x1501 /* EM_SETCUEBANNER */, (IntPtr)1, "Search groups"); } catch (Exception) { }
            groupList = new ListBox
            {
                Name = "groups", Location = new Point(S(28), S(134)), Size = new Size(content.Width - S(56), S(200)),
                BackColor = Theme.Control, ForeColor = Theme.Ink, BorderStyle = BorderStyle.FixedSingle,
                DrawMode = DrawMode.OwnerDrawFixed, ItemHeight = S(30), IntegralHeight = false, Font = baseFont,
            };
            groupList.DrawItem += DrawGroup;
            groupList.SelectedIndexChanged += (s, e) => { chooseError.Text = ""; UpdateChooseButton(); };
            groupList.DoubleClick += (s, e) => { if (groupList.SelectedIndex >= 0) computerName.Focus(); };
            pageChoose.Controls.Add(groupList);
            search.TextChanged += (s, e) => FillGroups();

            AddLabel(pageChoose, "COMPUTER NAME", S(350));
            computerName = AddField(pageChoose, "computerName", S(372), false, 80);
            computerName.Text = Environment.MachineName;
            computerName.TextChanged += (s, e) => { chooseError.Text = ""; UpdateChooseButton(); };
            AddLabel(pageChoose, "How it is listed in NTA Remote, up to 80 characters. It can differ from the Windows name (" + Environment.MachineName + ").",
                S(418), smallFont, Theme.Muted, S(40));
            chooseError = AddLabel(pageChoose, "", S(458), baseFont, Theme.Danger, S(30));
            chooseError.Name = "chooseError";
        }

        void DrawGroup(object sender, DrawItemEventArgs e)
        {
            if (e.Index < 0) return;
            var item = (GroupItem)groupList.Items[e.Index];
            bool selected = (e.State & DrawItemState.Selected) != 0;
            using (var bg = new SolidBrush(selected ? Theme.Accent : Theme.Control)) e.Graphics.FillRectangle(bg, e.Bounds);
            int cut = item.Path.LastIndexOf(" / ", StringComparison.Ordinal);
            string parent = cut >= 0 ? item.Path.Substring(0, cut + 2) : "";
            string leaf = cut >= 0 ? item.Path.Substring(cut + 3) : item.Path;
            var flags = TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding;
            var r = new Rectangle(e.Bounds.X + S(10), e.Bounds.Y, e.Bounds.Width - S(20), e.Bounds.Height);
            int w = parent.Length > 0 ? TextRenderer.MeasureText(e.Graphics, parent, baseFont, r.Size, flags).Width : 0;
            if (w > r.Width * 2 / 3) w = r.Width * 2 / 3;
            if (w > 0) TextRenderer.DrawText(e.Graphics, parent, baseFont, new Rectangle(r.X, r.Y, w, r.Height), selected ? Color.FromArgb(0xF3, 0xC7, 0xD3) : Theme.Muted, flags | TextFormatFlags.EndEllipsis);
            if (w > 0) w += S(5);
            TextRenderer.DrawText(e.Graphics, leaf, baseFont, new Rectangle(r.X + w, r.Y, r.Width - w, r.Height), selected ? Color.White : Theme.Ink, flags | TextFormatFlags.EndEllipsis);
        }

        class GroupItem
        {
            public string Id, Path;
            public override string ToString() { return Path; }
        }

        void BuildProgress()
        {
            pageProgress = NewPage();
            progressTitle = AddLabel(pageProgress, "Installing", S(24), titleFont, Theme.Ink, S(34));
            progressTitle.AutoEllipsis = true;
            for (int i = 0; i < HostInstaller.StepNames.Length; i++)
            {
                int y = S(72) + i * S(30);
                var icon = new Label { Location = new Point(S(28), y), Size = new Size(S(24), S(26)), Font = new Font("Segoe UI Symbol", 11f, FontStyle.Bold), ForeColor = Theme.Muted, TextAlign = ContentAlignment.MiddleCenter };
                var text = new Label { Name = "step" + i, Location = new Point(S(58), y), Size = new Size(content.Width - S(86), S(26)), ForeColor = Theme.Muted, TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, UseMnemonic = false };
                stepIcons.Add(icon);
                stepTexts.Add(text);
                pageProgress.Controls.Add(icon);
                pageProgress.Controls.Add(text);
            }
            errorBox = new TextBox
            {
                Name = "errorBox", Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, Visible = false,
                Location = new Point(S(28), S(72) + HostInstaller.StepNames.Length * S(30) + S(8)),
                Size = new Size(content.Width - S(56), S(128)), BackColor = Theme.Control, ForeColor = Theme.Ink,
                BorderStyle = BorderStyle.FixedSingle, Font = smallFont,
            };
            pageProgress.Controls.Add(errorBox);
        }

        void BuildDone()
        {
            pageDone = NewPage();
            var check = new Label { Text = "✔", Font = new Font("Segoe UI Symbol", 40f), ForeColor = Theme.Ok, AutoSize = true, Location = new Point(S(24), S(40)) };
            pageDone.Controls.Add(check);
            AddLabel(pageDone, "All set", S(130), titleFont, Theme.Ink);
            doneText = AddLabel(pageDone, "", S(170), new Font("Segoe UI", 11f), Theme.Ink, S(80));
            doneText.Name = "doneText";
            doneText.UseMnemonic = false;
            doneSub = AddLabel(pageDone, "", S(260), smallFont, Theme.Muted, S(60));
        }

        // ------------------------------------------------------------------ pages
        enum Page { SignIn, Choose, Progress, Done }
        Page page;

        void Show(Page p)
        {
            page = p;
            pageSignIn.Visible = p == Page.SignIn;
            pageChoose.Visible = p == Page.Choose;
            pageProgress.Visible = p == Page.Progress;
            pageDone.Visible = p == Page.Done;
            AcceptButton = primary;
        }

        void ShowSignIn()
        {
            Show(Page.SignIn);
            tfaSecret = null;
            codeBox.Visible = false;
            signInError.Top = S(268);
            code.Text = "";
            email.Enabled = password.Enabled = true;
            primary.Text = "Sign in";
            secondary.Text = "Cancel";
            primary.Enabled = secondary.Enabled = true;
            if (email.Text.Length == 0) email.Focus(); else password.Focus();
        }

        void ShowChoose()
        {
            Show(Page.Choose);
            primary.Text = "Install";
            secondary.Text = "Sign out";
            secondary.Enabled = true;
            FillGroups();
            UpdateChooseButton();
            if (groupList.Items.Count > 8) search.Focus(); else groupList.Focus();
        }

        void FillGroups()
        {
            string q = search.Text.Trim();
            string keep = chosenGroupId;
            var sel = groupList.SelectedItem as GroupItem;
            if (sel != null) keep = sel.Id;
            groupList.BeginUpdate();
            groupList.Items.Clear();
            foreach (var g in groups)
                if (q.Length == 0 || g.Value.IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0)
                    groupList.Items.Add(new GroupItem { Id = g.Key, Path = g.Value });
            for (int i = 0; i < groupList.Items.Count; i++)
                if (((GroupItem)groupList.Items[i]).Id == keep) groupList.SelectedIndex = i;
            if (groupList.SelectedIndex < 0 && groupList.Items.Count == 1) groupList.SelectedIndex = 0;
            groupList.EndUpdate();
            UpdateChooseButton();
        }

        void UpdateChooseButton()
        {
            if (page == Page.Choose) primary.Enabled = !busy && groupList.SelectedIndex >= 0 && computerName.Text.Trim().Length > 0;
        }

        // ------------------------------------------------------------------ actions
        void OnPrimary()
        {
            if (busy) return;
            switch (page)
            {
                case Page.SignIn: SignIn(); break;
                case Page.Choose: StartInstall(); break;
                case Page.Progress: if (failedStep >= 0) RunInstaller(failedStep); break;
                case Page.Done: Close(); break;
            }
        }

        void OnSecondary()
        {
            if (busy) return;
            switch (page)
            {
                case Page.SignIn: if (tfaSecret != null) ShowSignIn(); else Close(); break;
                case Page.Choose: SignOut(); ShowSignIn(); break;
                case Page.Progress: if (accessToken != null) ShowChoose(); else ShowSignIn(); break;
            }
        }

        async void SignIn()
        {
            signInError.Text = "";
            string user = email.Text.Trim(), pw = password.Text, tfa = code.Text.Trim();
            if (tfaSecret == null && (user.Length == 0 || pw.Length == 0)) { signInError.Text = "Enter your email and password."; return; }
            if (tfaSecret != null && tfa.Length == 0) { signInError.Text = "Enter the code from your authenticator app."; code.Focus(); return; }
            SetBusy(true, tfaSecret == null ? "Signing in..." : "Checking...");
            var deviceInfo = new Dictionary<string, object> { { "os", "windows" }, { "type", "setup" }, { "name", Program.Title } };
            Dictionary<string, object> body;
            if (tfaSecret == null)
                body = new Dictionary<string, object> { { "username", user }, { "password", pw }, { "id", "" }, { "uuid", "" }, { "type", "account" }, { "deviceInfo", deviceInfo } };
            else
                body = new Dictionary<string, object> { { "username", userEmail }, { "id", "" }, { "uuid", "" }, { "type", "email_code" }, { "tfaCode", tfa }, { "secret", tfaSecret }, { "deviceInfo", deviceInfo } };
            try
            {
                var r = await Task.Run(() => api.Call("POST", "/api/login", null, body));
                string type = Api.Str(r, "type");
                if (type == "access_token" && Api.Str(r, "access_token").Length > 0)
                {
                    accessToken = Api.Str(r, "access_token");
                    Program.AddSecret(accessToken);
                    if (tfaSecret == null) userEmail = user;
                    tfaSecret = null;
                    password.Text = "";
                    code.Text = "";
                    Program.Log("Signed in as " + userEmail);
                    await LoadGroups();
                }
                else if (type == "email_check" && Api.Str(r, "secret").Length > 0)
                {
                    tfaSecret = Api.Str(r, "secret");
                    Program.AddSecret(tfaSecret);
                    userEmail = user;
                    password.Text = "";
                    SetBusy(false, null);
                    email.Enabled = password.Enabled = false;
                    codeBox.Visible = true;
                    signInError.Top = S(372);
                    primary.Text = "Verify";
                    secondary.Text = "Back";
                    code.Focus();
                    if (Api.Str(r, "tfa_type") != "tfa_check")
                        signInError.Text = "Enter the code NTA Remote sent to your email.";
                }
                else
                {
                    SetBusy(false, null);
                    signInError.Text = "This sign-in method is not supported by " + Program.Title + ".";
                }
            }
            catch (ApiException ex)
            {
                SetBusy(false, null);
                signInError.Text = ex.Message;
                Program.Log("Sign-in failed: " + ex.Message);
                if (tfaSecret != null) { code.SelectAll(); code.Focus(); }
                else password.Focus();
            }
            catch (Exception ex)
            {
                SetBusy(false, null);
                signInError.Text = "Sign-in did not work: " + ex.Message;
                Program.Log("Sign-in failed: " + ex);
            }
            if (page == Page.SignIn && tfaSecret != null) secondary.Text = "Back";
        }

        async Task LoadGroups()
        {
            SetBusy(true, "Loading groups...");
            try
            {
                var r = await Task.Run(() => api.Call("GET", "/api/nta/setup/groups", accessToken, null));
                groups = new List<KeyValuePair<string, string>>();
                var list = r.ContainsKey("groups") ? r["groups"] as System.Collections.ArrayList : null;
                if (list != null)
                    foreach (var o in list)
                    {
                        var g = o as Dictionary<string, object>;
                        if (g != null) groups.Add(new KeyValuePair<string, string>(Api.Str(g, "id"), Api.Str(g, "path")));
                    }
                SetBusy(false, null);
                if (groups.Count == 0)
                {
                    SignOut();
                    ShowSignIn();
                    signInError.Text = "Your account does not manage any groups. Ask an NTA Remote administrator for Manage rights on the group, then sign in again.";
                    return;
                }
                ShowChoose();
            }
            catch (ApiException ex)
            {
                SetBusy(false, null);
                if (ex.Status == 401) { accessToken = null; ShowSignIn(); }
                signInError.Text = ex.Message;
                if (page == Page.Choose) chooseError.Text = ex.Message;
                Program.Log("Loading groups failed: " + ex.Message);
            }
        }

        void StartInstall()
        {
            var item = groupList.SelectedItem as GroupItem;
            string error = item == null ? "Choose a group." : Program.CheckName(computerName.Text);
            if (error != null) { chooseError.Text = error; return; }
            chosenGroupId = item.Id;
            chosenGroupPath = item.Path;
            chosenName = computerName.Text.Trim();
            string groupId = chosenGroupId, name = chosenName, token = accessToken;
            installer = new HostInstaller(api, () =>
            {
                var r = api.Call("POST", "/api/nta/setup/link", token, new Dictionary<string, object> { { "group_id", groupId }, { "name", name } });
                return new EnrolLink
                {
                    Token = Api.Str(r, "token"), Group = Api.Str(r, "group"), Product = Api.Str(r, "product"),
                    Version = Api.Str(r, "version"), Sha256 = Api.Str(r, "sha256").ToLowerInvariant(),
                };
            }, name);
            installer.Log = Program.Log;
            installer.StepChanged += (step, state, detail) => BeginInvoke((Action)(() => ShowStep(step, state, detail)));
            Program.Log("Installing as \"" + name + "\" into " + chosenGroupPath);
            for (int i = 0; i < stepTexts.Count; i++) ShowStep(i, StepState.Waiting, "");
            progressTitle.Text = "Installing on " + name;
            Show(Page.Progress);
            RunInstaller(0);
        }

        async void RunInstaller(int from)
        {
            failedStep = -1;
            errorBox.Visible = false;
            primary.Text = "Retry";
            secondary.Text = "Back";
            SetBusy(true, "Installing...");
            try
            {
                await Task.Run(() => installer.Run(from));
                SetBusy(false, null);
                ShowDone();
            }
            catch (StepFailedException ex)
            {
                SetBusy(false, null);
                primary.Text = "Retry";
                failedStep = ex.Step;
                var text = "Step: " + HostInstaller.StepNames[ex.Step] + "\r\n" + Program.Redact(ex.Message);
                if (ex.Output.Length > 0) text += "\r\n\r\nApp output:\r\n" + Program.Redact(ex.Output).Replace("\r\n", "\n").Replace("\n", "\r\n");
                if (Program.LogFile != null) text += "\r\n\r\nLog: " + Program.LogFile;
                errorBox.Text = text;
                errorBox.Visible = true;
                // After the link step, going back means a new link; a used link cannot enrol again.
                if (ex.Step == HostInstaller.StepLink && accessToken == null) secondary.Text = "Sign in";
            }
        }

        void ShowStep(int step, StepState state, string detail)
        {
            var icon = stepIcons[step];
            var text = stepTexts[step];
            string name = HostInstaller.StepNames[step];
            if (step == HostInstaller.StepAssign && chosenGroupPath != null) name = "Add the computer to " + chosenGroupPath;
            text.Text = name + (detail.Length > 0 ? "  —  " + detail : "");
            switch (state)
            {
                case StepState.Waiting: icon.Text = "○"; icon.ForeColor = Theme.BorderStrong; text.ForeColor = Theme.Muted; break;
                case StepState.Running: icon.Text = "●"; icon.ForeColor = Theme.Accent; text.ForeColor = Theme.Ink; break;
                case StepState.Done: icon.Text = "✔"; icon.ForeColor = Theme.Ok; text.ForeColor = Theme.Ink; break;
                case StepState.Skipped: icon.Text = "–"; icon.ForeColor = Theme.Muted; text.ForeColor = Theme.Muted; break;
                case StepState.Warning: icon.Text = "!"; icon.ForeColor = Theme.Warn; text.ForeColor = Theme.Warn; break;
                case StepState.Failed: icon.Text = "✖"; icon.ForeColor = Theme.Danger; text.ForeColor = Theme.Danger; break;
            }
        }

        void ShowDone()
        {
            string group = installer.Link != null && installer.Link.Group.Length > 0 ? installer.Link.Group : chosenGroupPath;
            doneText.Text = installer.FinalName + " is in NTA Remote under " + group + " (ID " + HostInstaller.FormatId(installer.Id) + ").";
            doneSub.Text = "NTA Remote Host is running as a service with a stored unattended password. You have been signed out of this setup app.";
            Program.Log("Done: " + installer.FinalName + " in " + group + " (ID " + installer.Id + ")");
            Show(Page.Done);
            primary.Text = "Close";
            primary.Enabled = true;
            secondary.Visible = false;
            SignOut();
        }

        void SignOut()
        {
            string token = accessToken;
            accessToken = null;
            if (token == null) return;
            try { api.Call("POST", "/api/logout", token, null); Program.Log("Signed out"); }
            catch (Exception ex) { Program.Log("Sign-out: " + ex.Message); }
            Program.ForgetSecret(token);
        }

        void SetBusy(bool on, string label)
        {
            busy = on;
            UseWaitCursor = on && page != Page.Progress;
            primary.Enabled = !on;
            secondary.Enabled = !on;
            if (on && label != null) primary.Text = label;
            if (!on && page == Page.SignIn) primary.Text = tfaSecret != null ? "Verify" : "Sign in";
            if (!on && page == Page.Choose) { primary.Text = "Install"; UpdateChooseButton(); }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (busy && page == Page.Progress && e.CloseReason == CloseReason.UserClosing)
            {
                MessageBox.Show(this, "Setup is still running. Wait for it to finish or fail.", Program.Title, MessageBoxButtons.OK, MessageBoxIcon.Information);
                e.Cancel = true;
                return;
            }
            SignOut();
            base.OnFormClosing(e);
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, string lParam);
    }
}
