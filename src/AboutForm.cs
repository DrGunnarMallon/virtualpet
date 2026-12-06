using System;
using System.Diagnostics;
using System.Drawing;
using System.Reflection;
using System.Windows.Forms;

namespace DesktopCat
{
    /// <summary>About window: logo, version, publisher, copyright, website, privacy note.</summary>
    internal sealed class AboutForm : Form
    {
        static readonly Color Back = Color.FromArgb(250, 246, 252);
        static readonly Color Accent = Color.FromArgb(74, 59, 134);
        static readonly Color Muted = Color.FromArgb(130, 120, 140);

        readonly Image logo;

        public AboutForm(double dpi)
        {
            Func<int, int> px = v => (int)Math.Round(v * dpi);
            var asm = Assembly.GetExecutingAssembly();
            string version = asm.GetName().Version.ToString(3);
            var copy = (AssemblyCopyrightAttribute)Attribute.GetCustomAttribute(asm, typeof(AssemblyCopyrightAttribute));

            Text = "About Desktop Cats";
            Font = new Font("Segoe UI", 9f);
            BackColor = Back;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ShowInTaskbar = true;
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            var flow = new FlowLayoutPanel
            {
                FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoSize = true,
                Padding = new Padding(px(24), px(18), px(24), px(16)), Dock = DockStyle.Fill,
            };

            using (var s = asm.GetManifestResourceStream("DesktopCat.logo.png"))
                if (s != null) logo = Image.FromStream(s);
            if (logo != null)
                flow.Controls.Add(new PictureBox
                {
                    Image = logo, SizeMode = PictureBoxSizeMode.Zoom, Size = new Size(px(96), px(96)),
                    Margin = new Padding(0, 0, 0, px(8)),
                });

            flow.Controls.Add(new Label { Text = "Desktop Cats", AutoSize = true, ForeColor = Accent, Font = new Font("Segoe UI", 16f, FontStyle.Bold) });
            flow.Controls.Add(new Label { Text = "Version " + version, AutoSize = true, ForeColor = Muted, Margin = new Padding(px(3), 0, 0, px(10)) });
            flow.Controls.Add(new Label { Text = "Made by " + AppInfo.Author + " · " + AppInfo.Publisher, AutoSize = true });
            flow.Controls.Add(new Label { Text = copy != null ? copy.Copyright : "", AutoSize = true, Margin = new Padding(px(3), px(2), 0, px(6)) });

            var link = new LinkLabel { Text = AppInfo.Website.Replace("https://", ""), AutoSize = true, LinkColor = Accent };
            link.LinkClicked += (s, e) => { try { Process.Start(AppInfo.Website); } catch { } };
            flow.Controls.Add(link);

            flow.Controls.Add(new Label
            {
                Text = "Desktop Cats works entirely offline. It collects no personal data\nand never connects to the internet.",
                AutoSize = true, ForeColor = Muted, Margin = new Padding(px(3), px(12), 0, px(14)),
            });

            var ok = new Button { Text = "OK", AutoSize = true, MinimumSize = new Size(px(80), 0), DialogResult = DialogResult.OK };
            flow.Controls.Add(ok);
            AcceptButton = CancelButton = ok;

            Controls.Add(flow);
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && logo != null) logo.Dispose();
            base.Dispose(disposing);
        }
    }
}
