param(
    [string]$GameDir = "",
    [switch]$StartHidden,
    [switch]$SpawnChibi
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $GameDir) {
    $GameDir = Split-Path -Parent (Split-Path -Parent $scriptDir)
}
$GameDir = $GameDir.Trim().Trim('"').TrimEnd('\', '/')
$logPath = Join-Path $scriptDir 'companion_error.log'
$bootPath = Join-Path $scriptDir 'companion_boot.log'
try {
    [System.IO.File]::WriteAllText($bootPath, "[1] Monika Companion started: $GameDir (Hidden=$StartHidden, Chibi=$SpawnChibi)`r`n", [System.Text.Encoding]::UTF8)
    if (Test-Path $logPath) { try { Remove-Item $logPath -Force } catch { } }
    Add-Type -AssemblyName System
    Add-Type -AssemblyName System.Core
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Web.Extensions
    [System.IO.File]::AppendAllText($bootPath, "[2] Assemblies loaded`r`n", [System.Text.Encoding]::UTF8)
    $code = @'
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace MonikaCompanionApp
{
    public class HeartParticle
    {
        public float X;
        public float Y;
        public float Vy;
        public float Drift;
        public float Alpha;
        public float Size;
        public float Age;
        public string Glyph = "\u2665";
        public int BaseR = 242;
        public int BaseG = 74;
        public int BaseB = 138;
    }

    public class MiniGameState
    {
        public string Mode = "";
        public int SecretNumber = 0;
        public int Attempts = 0;
        public string HangWord = "";
        public List<char> Guessed = new List<char>();
        public int HangTriesLeft = 6;
        public int RpsWins = 0;
        public int RpsLosses = 0;
    }

    public class BubbleForm : Form
    {
        [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
        private static extern int GetWindowLongB(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
        private static extern int SetWindowLongB(IntPtr hWnd, int nIndex, int dwNewLong);

        public void SetClickThrough(bool passThrough)
        {
            try
            {
                if (!this.IsHandleCreated) return;
                int ex = GetWindowLongB(this.Handle, -20);
                if (passThrough) SetWindowLongB(this.Handle, -20, ex | 0x00000020);
                else SetWindowLongB(this.Handle, -20, ex & ~0x00000020);
            }
            catch { }
        }
        private string _text = "";
        private Font _font;
        private Font _hintFont;
        private bool _glitchStyle = false;
        private bool _isThinking = false;
        private readonly Color _transKey = Color.FromArgb(12, 10, 14);
        private Bitmap[] _thinkFrames = null;
        private int _thinkStep = 0;
        private static readonly int[] THINK_SEQ = new int[] { 0, 1, 2, 1, 3, 4, 5, 4 };
        public bool AllowClose = false;
        public string ClickToReplyHint = "Click to reply";
        public bool IsThinking { get { return _isThinking; } }
        public event Action<string> OnBubbleClicked;

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
                return cp;
            }
        }

        public BubbleForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = _transKey;
            this.TransparencyKey = _transKey;
            this.StartPosition = FormStartPosition.Manual;
            this.Cursor = Cursors.Hand;
            _font = new Font("Segoe UI", 10.0f, FontStyle.Regular);
            _hintFont = new Font("Segoe UI", 7.5f, FontStyle.Italic);
            this.MouseDown += Bubble_MouseDown;
        }

        private void Bubble_MouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Right)
            {
                this.Hide();
                return;
            }
            if (e.Button == MouseButtons.Left)
            {
                if (e.X >= this.Width - 24 && e.Y <= 24)
                {
                    this.Hide();
                    return;
                }
                if (!_isThinking && OnBubbleClicked != null)
                {
                    OnBubbleClicked(_text);
                }
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                this.Hide();
                return;
            }
            base.OnFormClosing(e);
        }

        public void LoadThinkFrames(string thinkDir)
        {
            if (string.IsNullOrEmpty(thinkDir) || !Directory.Exists(thinkDir)) return;
            try
            {
                Bitmap[] loaded = new Bitmap[6];
                for (int i = 0; i < 6; i++)
                {
                    string fp = Path.Combine(thinkDir, "f" + (i + 1).ToString(CultureInfo.InvariantCulture) + ".png");
                    if (!File.Exists(fp))
                    {
                        for (int k = 0; k < i; k++) { try { if (loaded[k] != null) loaded[k].Dispose(); } catch { } }
                        return;
                    }
                    byte[] raw = File.ReadAllBytes(fp);
                    using (MemoryStream ms = new MemoryStream(raw))
                    using (Bitmap src = new Bitmap(ms))
                    {
                        Bitmap scaled = new Bitmap(40, 40, PixelFormat.Format32bppArgb);
                        using (Graphics g = Graphics.FromImage(scaled))
                        {
                            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                            g.SmoothingMode = SmoothingMode.HighQuality;
                            g.Clear(Color.Transparent);
                            g.DrawImage(src, 0, 0, 40, 40);
                        }
                        loaded[i] = scaled;
                    }
                }
                _thinkFrames = loaded;
            }
            catch { }
        }

        public void StepThinkAnim()
        {
            if (!_isThinking || _thinkFrames == null || !this.Visible) return;
            _thinkStep = (_thinkStep + 1) % THINK_SEQ.Length;
            this.Invalidate();
        }

        public void ShowMessage(string text, Point anchorTopCenter, bool glitchStyle, bool isThinking)
        {
            _text = text ?? "";
            _glitchStyle = glitchStyle;
            _isThinking = isThinking;
            bool showChibi = (_isThinking && _thinkFrames != null);

            int maxW = 344;
            int padX = 16;
            int padTop = 12;
            int footerH = isThinking ? 10 : 24;
            Size measured;
            using (Graphics g = this.CreateGraphics())
            {
                int textAvail = showChibi ? (maxW - 108) : (maxW - 38);
                SizeF sf = g.MeasureString(_text, _font, textAvail);
                int w = showChibi
                    ? Math.Max(204, Math.Min(maxW, (int)Math.Ceiling(sf.Width) + 108))
                    : Math.Max(176, Math.Min(maxW, (int)Math.Ceiling(sf.Width) + 42));
                int minH = showChibi ? 58 : 54;
                int h = Math.Max(minH, Math.Min(390, (int)Math.Ceiling(sf.Height) + padTop + footerH + 14));
                measured = new Size(w, h);
            }
            this.Size = measured;

            Rectangle wa = Screen.FromPoint(anchorTopCenter).WorkingArea;
            int bx = anchorTopCenter.X - measured.Width / 2;
            int by = anchorTopCenter.Y - measured.Height - 10;
            if (bx < wa.Left + 8) bx = wa.Left + 8;
            if (bx + measured.Width > wa.Right - 8) bx = wa.Right - measured.Width - 8;
            if (by < wa.Top + 8) by = anchorTopCenter.Y + 12;
            if (by + measured.Height > wa.Bottom - 8) by = Math.Max(wa.Top + 8, wa.Bottom - measured.Height - 8);
            this.Location = new Point(bx, by);
            if (!this.Visible)
            {
                this.Show();
            }
            this.Invalidate();
        }

        private GraphicsPath RoundedRect(Rectangle r, int radius)
        {
            int d = radius * 2;
            GraphicsPath path = new GraphicsPath();
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            e.Graphics.Clear(_transKey);

            Rectangle rect = new Rectangle(2, 2, this.Width - 5, this.Height - 5);
            Color fillCol = _glitchStyle ? Color.FromArgb(46, 14, 34) : Color.FromArgb(255, 242, 248);
            Color borderCol = _glitchStyle ? Color.FromArgb(230, 56, 128) : Color.FromArgb(224, 134, 174);
            Color textCol = _glitchStyle ? Color.FromArgb(255, 214, 232) : Color.FromArgb(74, 24, 48);
            Color hintCol = _glitchStyle ? Color.FromArgb(224, 144, 184) : Color.FromArgb(164, 96, 128);

            using (GraphicsPath path = RoundedRect(rect, 12))
            using (SolidBrush br = new SolidBrush(fillCol))
            using (Pen pen = new Pen(borderCol, 2.5f))
            {
                e.Graphics.FillPath(br, path);
                e.Graphics.DrawPath(pen, path);
            }

            bool showChibi = (_isThinking && _thinkFrames != null);
            int bottomPad = _isThinking ? 10 : 22;
            Rectangle textRect = showChibi
                ? new Rectangle(52, 8, Math.Max(40, this.Width - 104), this.Height - 16)
                : new Rectangle(14, 10, this.Width - 34, this.Height - 10 - bottomPad);
            if (showChibi)
            {
                int idxL = THINK_SEQ[_thinkStep % THINK_SEQ.Length];
                int idxR = THINK_SEQ[(_thinkStep + 4) % THINK_SEQ.Length];
                int cy = Math.Max(4, (this.Height - 40) / 2);
                if (_thinkFrames[idxL] != null) e.Graphics.DrawImage(_thinkFrames[idxL], 10, cy, 40, 40);
                if (_thinkFrames[idxR] != null) e.Graphics.DrawImage(_thinkFrames[idxR], this.Width - 50, cy, 40, 40);
            }
            using (SolidBrush tb = new SolidBrush(textCol))
            using (StringFormat sf = new StringFormat())
            {
                sf.Alignment = _isThinking ? StringAlignment.Center : StringAlignment.Near;
                sf.LineAlignment = (_isThinking || this.Height <= 78) ? StringAlignment.Center : StringAlignment.Near;
                sf.Trimming = StringTrimming.EllipsisWord;
                e.Graphics.DrawString(_text, _font, tb, textRect, sf);
            }

            if (!_isThinking)
            {
                using (SolidBrush hb = new SolidBrush(hintCol))
                using (StringFormat sfR = new StringFormat())
                {
                    e.Graphics.DrawString("×", _font, hb, this.Width - 22, 4);
                    sfR.Alignment = StringAlignment.Far;
                    e.Graphics.DrawString(string.IsNullOrEmpty(ClickToReplyHint) ? "Click to reply" : ClickToReplyHint, _hintFont, hb, new RectangleF(12, this.Height - 19, this.Width - 24, 15), sfR);
                }
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                try { if (_font != null) { _font.Dispose(); _font = null; } } catch { }
                try { if (_hintFont != null) { _hintFont.Dispose(); _hintFont = null; } } catch { }
                if (_thinkFrames != null)
                {
                    for (int i = 0; i < _thinkFrames.Length; i++)
                    {
                        try { if (_thinkFrames[i] != null) _thinkFrames[i].Dispose(); } catch { }
                    }
                    _thinkFrames = null;
                }
            }
            base.Dispose(disposing);
        }
    }

    public class GameToastForm : Form
    {
        [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
        private static extern int GetWindowLongT(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
        private static extern int SetWindowLongT(IntPtr hWnd, int nIndex, int dwNewLong);

        private bool _clickThrough = false;

        public void SetClickThrough(bool passThrough)
        {
            _clickThrough = passThrough;
            try
            {
                if (!this.IsHandleCreated) return;
                int ex = GetWindowLongT(this.Handle, -20);
                if (passThrough)
                {
                    SetWindowLongT(this.Handle, -20, ex | 0x00000020);
                    this.Opacity = 0.88;
                }
                else
                {
                    SetWindowLongT(this.Handle, -20, ex & ~0x00000020);
                    this.Opacity = 1.0;
                }
            }
            catch { }
        }
        private string _title = "Monika";
        public string DefaultTitle = "Monika";
        public string ClickToReplyHint = "Click to reply to Monika";
        private string _text = "";
        private Font _titleFont;
        private Font _bodyFont;
        private Font _hintFont;
        private Bitmap _avatar;
        private readonly Color _transKey = Color.FromArgb(255, 1, 2, 3);
        public bool AllowClose = false;
        public event Action<string> OnToastClicked;

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE (не ворует фокус при появлении, но кликабельно!)
                return cp;
            }
        }

        public GameToastForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = _transKey;
            this.TransparencyKey = _transKey;
            this.StartPosition = FormStartPosition.Manual;
            this.Cursor = Cursors.Hand;
            _titleFont = new Font("Segoe UI", 8.5f, FontStyle.Bold);
            _bodyFont = new Font("Segoe UI", 9.5f, FontStyle.Regular);
            _hintFont = new Font("Segoe UI", 7.5f, FontStyle.Italic);
            this.MouseDown += Toast_MouseDown;
        }

        private void Toast_MouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Right)
            {
                this.Hide();
                return;
            }
            if (e.Button == MouseButtons.Left)
            {
                if (e.X >= this.Width - 24 && e.Y <= 24)
                {
                    this.Hide();
                    return;
                }
                string msgCopy = _text;
                this.Hide();
                if (OnToastClicked != null)
                {
                    OnToastClicked(msgCopy);
                }
            }
        }

        public void SetAvatar(Bitmap srcSprite)
        {
            if (srcSprite == null) return;
            try
            {
                if (_avatar != null) { _avatar.Dispose(); _avatar = null; }
                Bitmap av = new Bitmap(42, 42, PixelFormat.Format32bppArgb);
                using (Graphics g = Graphics.FromImage(av))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.Clear(Color.FromArgb(72, 30, 54));
                    int cropW = Math.Max(1, (int)(srcSprite.Width * 0.62));
                    int cropH = Math.Max(1, (int)(srcSprite.Height * 0.44));
                    int cropX = Math.Max(0, (srcSprite.Width - cropW) / 2);
                    g.DrawImage(srcSprite, new Rectangle(0, 0, 42, 42), new Rectangle(cropX, 0, cropW, cropH), GraphicsUnit.Pixel);
                }
                _avatar = av;
            }
            catch { }
        }

        public void ShowToast(string title, string text)
        {
            _title = string.IsNullOrEmpty(title) ? (string.IsNullOrEmpty(DefaultTitle) ? "Monika" : DefaultTitle) : title;
            _text = text ?? "";

            int w = 334;
            int textMaxW = w - 82;
            int bodyH = 38;
            using (Graphics g = this.CreateGraphics())
            {
                SizeF sf = g.MeasureString(_text, _bodyFont, textMaxW);
                bodyH = Math.Max(30, Math.Min(126, (int)Math.Ceiling(sf.Height) + 6));
            }
            int h = Math.Max(74, bodyH + 44);
            this.Size = new Size(w, h);

            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            this.Location = new Point(wa.Right - w - 16, wa.Top + 18);
            if (!this.Visible)
            {
                this.Show();
            }
            SetClickThrough(_clickThrough);
            this.Invalidate();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                this.Hide();
                return;
            }
            base.OnFormClosing(e);
        }

        private GraphicsPath RoundedRect(Rectangle r, int radius)
        {
            int d = radius * 2;
            GraphicsPath path = new GraphicsPath();
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            e.Graphics.Clear(_transKey);

            Rectangle rect = new Rectangle(2, 2, this.Width - 5, this.Height - 5);
            using (GraphicsPath path = RoundedRect(rect, 13))
            using (SolidBrush br = new SolidBrush(Color.FromArgb(242, 36, 18, 32)))
            using (Pen pen = new Pen(Color.FromArgb(230, 108, 162), 2.0f))
            {
                e.Graphics.FillPath(br, path);
                e.Graphics.DrawPath(pen, path);
            }

            if (_avatar != null)
            {
                using (GraphicsPath clip = new GraphicsPath())
                {
                    clip.AddEllipse(12, 12, 42, 42);
                    e.Graphics.SetClip(clip);
                    e.Graphics.DrawImage(_avatar, 12, 12, 42, 42);
                    e.Graphics.ResetClip();
                }
                using (Pen ap = new Pen(Color.FromArgb(242, 152, 194), 1.6f))
                {
                    e.Graphics.DrawEllipse(ap, 12, 12, 42, 42);
                }
            }

            int tx = (_avatar != null) ? 64 : 14;
            int tw = this.Width - tx - 22;
            using (SolidBrush titleBr = new SolidBrush(Color.FromArgb(255, 168, 210)))
            using (SolidBrush bodyBr = new SolidBrush(Color.FromArgb(255, 240, 248)))
            using (SolidBrush hintBr = new SolidBrush(Color.FromArgb(214, 146, 184)))
            using (StringFormat sfR = new StringFormat())
            {
                e.Graphics.DrawString(_title, _titleFont, titleBr, new RectangleF(tx, 8, tw, 18));
                e.Graphics.DrawString("×", _bodyFont, hintBr, this.Width - 22, 5);
                e.Graphics.DrawString(_text, _bodyFont, bodyBr, new RectangleF(tx, 26, tw + 8, this.Height - 44));
                sfR.Alignment = StringAlignment.Far;
                e.Graphics.DrawString(string.IsNullOrEmpty(ClickToReplyHint) ? "Click to reply to Monika" : ClickToReplyHint, _hintFont, hintBr, new RectangleF(tx, this.Height - 19, tw + 8, 15), sfR);
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                try { if (_titleFont != null) _titleFont.Dispose(); } catch { }
                try { if (_bodyFont != null) _bodyFont.Dispose(); } catch { }
                try { if (_hintFont != null) _hintFont.Dispose(); } catch { }
                try { if (_avatar != null) _avatar.Dispose(); } catch { }
            }
            base.Dispose(disposing);
        }
    }

    public class MiniChatForm : Form
    {
        private TextBox _input;
        private Button _sendBtn;
        private Button _gameBtn;
        private Button _closeBtn;
        private Label _hintLbl;
        private List<Font> _ownedFonts = new List<Font>();
        private List<string> _sentHistory = new List<string>();
        private int _sentCursor = -1;
        public bool AllowClose = false;
        public event Action<string> OnSubmitText;
        public event Action OnGameClick;
        public event Action<string> OnPasteImage;

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                return cp;
            }
        }

        private Font MakeFont(string family, float size, FontStyle style)
        {
            Font f = new Font(family, size, style);
            _ownedFonts.Add(f);
            return f;
        }

        public MiniChatForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.Size = new Size(354, 74);
            this.BackColor = Color.FromArgb(42, 24, 38);
            this.StartPosition = FormStartPosition.Manual;

            _hintLbl = new Label();
            _hintLbl.Text = "Mini-chat (Alt+V chat, Ctrl+V photo, Enter send)";
            _hintLbl.ForeColor = Color.FromArgb(236, 178, 206);
            _hintLbl.Font = MakeFont("Segoe UI", 8.0f, FontStyle.Regular);
            _hintLbl.Location = new Point(10, 5);
            _hintLbl.AutoSize = true;
            this.Controls.Add(_hintLbl);

            _input = new TextBox();
            _input.Location = new Point(10, 26);
            _input.Size = new Size(240, 28);
            _input.Font = MakeFont("Segoe UI", 10.5f, FontStyle.Regular);
            _input.BackColor = Color.FromArgb(255, 246, 250);
            _input.ForeColor = Color.FromArgb(62, 18, 40);
            _input.BorderStyle = BorderStyle.FixedSingle;
            _input.KeyDown += Input_KeyDown;
            this.Controls.Add(_input);

            _sendBtn = new Button();
            _sendBtn.Text = ">";
            _sendBtn.FlatStyle = FlatStyle.Flat;
            _sendBtn.FlatAppearance.BorderColor = Color.FromArgb(228, 120, 168);
            _sendBtn.BackColor = Color.FromArgb(212, 74, 134);
            _sendBtn.ForeColor = Color.White;
            _sendBtn.Font = MakeFont("Segoe UI", 10.0f, FontStyle.Bold);
            _sendBtn.Location = new Point(256, 25);
            _sendBtn.Size = new Size(36, 28);
            _sendBtn.Click += delegate { SubmitNow(); };
            this.Controls.Add(_sendBtn);

            _gameBtn = new Button();
            _gameBtn.Text = "Games";
            _gameBtn.FlatStyle = FlatStyle.Flat;
            _gameBtn.FlatAppearance.BorderColor = Color.FromArgb(186, 108, 146);
            _gameBtn.BackColor = Color.FromArgb(92, 46, 76);
            _gameBtn.ForeColor = Color.FromArgb(255, 224, 238);
            _gameBtn.Font = MakeFont("Segoe UI", 8.0f, FontStyle.Bold);
            _gameBtn.Location = new Point(296, 25);
            _gameBtn.Size = new Size(48, 28);
            _gameBtn.Click += delegate
            {
                if (OnGameClick != null) OnGameClick();
            };
            this.Controls.Add(_gameBtn);

            _closeBtn = new Button();
            _closeBtn.Text = "x";
            _closeBtn.FlatStyle = FlatStyle.Flat;
            _closeBtn.FlatAppearance.BorderSize = 0;
            _closeBtn.BackColor = Color.FromArgb(42, 24, 38);
            _closeBtn.ForeColor = Color.FromArgb(210, 150, 180);
            _closeBtn.Font = MakeFont("Segoe UI", 8.5f, FontStyle.Bold);
            _closeBtn.Location = new Point(330, 2);
            _closeBtn.Size = new Size(20, 18);
            _closeBtn.Click += delegate { this.Hide(); };
            this.Controls.Add(_closeBtn);

            this.Paint += delegate(object s, PaintEventArgs pe)
            {
                using (Pen p = new Pen(Color.FromArgb(224, 122, 168), 2.5f))
                {
                    pe.Graphics.DrawRectangle(p, 1, 1, this.Width - 3, this.Height - 3);
                }
            };
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                this.Hide();
                return;
            }
            base.OnFormClosing(e);
        }

        private void Input_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.Control && e.KeyCode == Keys.A)
            {
                e.SuppressKeyPress = true;
                _input.SelectAll();
                return;
            }
            if (e.Control && e.KeyCode == Keys.V)
            {
                try
                {
                    bool hasClipImg = Clipboard.ContainsImage();
                    if (!hasClipImg && Clipboard.ContainsFileDropList())
                    {
                        System.Collections.Specialized.StringCollection sc = Clipboard.GetFileDropList();
                        if (sc != null && sc.Count > 0)
                        {
                            string ex0 = Path.GetExtension(sc[0] ?? "").ToLowerInvariant();
                            if (ex0 == ".png" || ex0 == ".jpg" || ex0 == ".jpeg" || ex0 == ".gif" || ex0 == ".bmp" || ex0 == ".tif" || ex0 == ".tiff")
                                hasClipImg = true;
                        }
                    }
                    if (hasClipImg && OnPasteImage != null)
                    {
                        e.SuppressKeyPress = true;
                        string cap = (_input.Text ?? "").Trim();
                        _input.Text = "";
                        this.Hide();
                        OnPasteImage(cap);
                        return;
                    }
                }
                catch { }
            }
            if (e.Control && e.KeyCode == Keys.Back)
            {
                e.SuppressKeyPress = true;
                int pos = _input.SelectionStart;
                if (pos > 0)
                {
                    string curT = _input.Text ?? "";
                    int startDel = pos;
                    while (startDel > 0 && char.IsWhiteSpace(curT[startDel - 1])) startDel--;
                    while (startDel > 0 && !char.IsWhiteSpace(curT[startDel - 1])) startDel--;
                    _input.Text = curT.Remove(startDel, pos - startDel);
                    _input.SelectionStart = startDel;
                }
                return;
            }
            if (e.KeyCode == Keys.Up && _sentHistory.Count > 0)
            {
                e.SuppressKeyPress = true;
                if (_sentCursor < 0) _sentCursor = _sentHistory.Count - 1;
                else if (_sentCursor > 0) _sentCursor--;
                _input.Text = _sentHistory[_sentCursor];
                _input.SelectionStart = _input.Text.Length;
                return;
            }
            if (e.KeyCode == Keys.Down && _sentHistory.Count > 0)
            {
                e.SuppressKeyPress = true;
                if (_sentCursor >= 0 && _sentCursor < _sentHistory.Count - 1)
                {
                    _sentCursor++;
                    _input.Text = _sentHistory[_sentCursor];
                    _input.SelectionStart = _input.Text.Length;
                }
                else
                {
                    _sentCursor = -1;
                    _input.Text = "";
                }
                return;
            }
            if (e.KeyCode == Keys.Enter)
            {
                e.SuppressKeyPress = true;
                SubmitNow();
            }
            else if (e.KeyCode == Keys.Escape)
            {
                e.SuppressKeyPress = true;
                this.Hide();
            }
        }

        private void SubmitNow()
        {
            string txt = (_input.Text ?? "").Trim();
            if (txt.Length == 0) return;
            if (_sentHistory.Count == 0 || _sentHistory[_sentHistory.Count - 1] != txt)
            {
                _sentHistory.Add(txt);
                if (_sentHistory.Count > 30) _sentHistory.RemoveAt(0);
            }
            _sentCursor = -1;
            _input.Text = "";
            if (OnSubmitText != null) OnSubmitText(txt);
        }

        public void ApplyLanguage(string hintText, string gameBtnText)
        {
            if (_hintLbl != null && !string.IsNullOrEmpty(hintText)) _hintLbl.Text = hintText;
            if (_gameBtn != null && !string.IsNullOrEmpty(gameBtnText)) _gameBtn.Text = gameBtnText;
        }

        public void PositionNear(Rectangle monikaBounds)
        {
            Rectangle wa = Screen.FromRectangle(monikaBounds).WorkingArea;
            int x = monikaBounds.Right + 6;
            int y = monikaBounds.Bottom - this.Height - 6;
            if (monikaBounds.Left > wa.Left + wa.Width / 2 || x + this.Width > wa.Right - 8)
            {
                x = monikaBounds.Left - this.Width - 6;
                if (x < wa.Left + 8) x = wa.Left + 10;
            }
            if (y < wa.Top + 8) y = wa.Top + 8;
            if (y + this.Height > wa.Bottom - 8) y = wa.Bottom - this.Height - 8;
            this.Location = new Point(x, y);
        }

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        public void OpenNear(Rectangle monikaBounds)
        {
            PositionNear(monikaBounds);
            this.Show();
            try { SetForegroundWindow(this.Handle); } catch { }
            this.Activate();
            _input.Focus();
            _input.SelectionStart = _input.Text.Length;
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                for (int i = 0; i < _ownedFonts.Count; i++)
                {
                    try { _ownedFonts[i].Dispose(); } catch { }
                }
                _ownedFonts.Clear();
            }
            base.Dispose(disposing);
        }
    }

    public class AboutMeForm : Form
    {
        private TextBox _tbName;
        private TextBox _tbAge;
        private TextBox _tbCity;
        private TextBox _tbInterests;
        private TextBox _tbDislikes;
        private TextBox _tbFacts;
        private List<Font> _fonts = new List<Font>();
        public bool Saved = false;

        public string PlayerName { get { return (_tbName.Text ?? "").Trim(); } }
        public string PlayerAge { get { return (_tbAge.Text ?? "").Trim(); } }
        public string PlayerCity { get { return (_tbCity.Text ?? "").Trim(); } }
        public string PlayerInterests { get { return (_tbInterests.Text ?? "").Trim(); } }
        public string PlayerDislikes { get { return (_tbDislikes.Text ?? "").Trim(); } }
        public string PlayerFacts { get { return (_tbFacts.Text ?? "").Trim(); } }

        private Font MkFont(string fam, float sz, FontStyle st)
        {
            Font f = new Font(fam, sz, st);
            _fonts.Add(f);
            return f;
        }

        private TextBox AddField(string title, string val, int y, bool multiline)
        {
            Label lbl = new Label();
            lbl.Text = title;
            lbl.ForeColor = Color.FromArgb(245, 200, 222);
            lbl.Font = MkFont("Segoe UI", 9.0f, FontStyle.Bold);
            lbl.Location = new Point(16, y);
            lbl.AutoSize = true;
            this.Controls.Add(lbl);

            TextBox tb = new TextBox();
            tb.Text = val ?? "";
            tb.Location = new Point(16, y + 20);
            tb.Size = new Size(372, multiline ? 54 : 26);
            tb.Multiline = multiline;
            tb.Font = MkFont("Segoe UI", 9.5f, FontStyle.Regular);
            tb.BackColor = Color.FromArgb(255, 246, 250);
            tb.ForeColor = Color.FromArgb(60, 18, 38);
            tb.BorderStyle = BorderStyle.FixedSingle;
            this.Controls.Add(tb);
            return tb;
        }

        public AboutMeForm(string curName, string curAge, string curCity, string curInt, string curDis, string curFacts, string lang)
        {
            string lg = (lang ?? "en").Trim().ToLowerInvariant();
            bool isRu = (lg == "ru");
            bool isEs = (lg == "es");
            bool isPt = (lg == "pt");
            bool isFr = (lg == "fr");
            bool isIt = (lg == "it");
            bool isDe = (lg == "de");
            this.Text = isRu ? "Рассказать о себе — Моника" : (isEs ? "Cuéntame sobre ti — Monika" : (isPt ? "Fale sobre você — Monika" : (isFr ? "Parle-moi de toi — Monika" : (isIt ? "Raccontami di te — Monika" : (isDe ? "Erzähl mir von dir — Monika" : "Tell Monika About Yourself")))));
            this.FormBorderStyle = FormBorderStyle.FixedDialog;
            this.MaximizeBox = false;
            this.MinimizeBox = false;
            this.TopMost = true;
            this.StartPosition = FormStartPosition.CenterScreen;
            this.ClientSize = new Size(404, 434);
            this.BackColor = Color.FromArgb(42, 24, 38);

            Label hdr = new Label();
            hdr.Text = isRu ? "Моника сохранит это локально в my_profile.txt:" : (isEs ? "Monika guardará esto localmente en my_profile.txt:" : (isPt ? "Monika salvará isso localmente em my_profile.txt:" : (isFr ? "Monika gardera ceci localement dans my_profile.txt :" : (isIt ? "Monika salverà questo localmente in my_profile.txt:" : (isDe ? "Monika speichert dies lokal in my_profile.txt:" : "Monika saves this locally in my_profile.txt (never uploaded):")))));
            hdr.ForeColor = Color.FromArgb(255, 224, 238);
            hdr.Font = MkFont("Segoe UI", 8.5f, FontStyle.Regular);
            hdr.Location = new Point(16, 10);
            hdr.AutoSize = true;
            this.Controls.Add(hdr);

            _tbName = AddField(isRu ? "Имя:" : (isEs ? "Nombre:" : (isPt ? "Nome:" : (isFr ? "Prénom :" : (isIt ? "Nome:" : (isDe ? "Name:" : "Name:"))))), curName, 34, false);
            _tbAge = AddField(isRu ? "Возраст / учёба / занятие:" : (isEs ? "Edad / estudios / trabajo:" : (isPt ? "Idade / estudos / rotina:" : (isFr ? "Âge / études / activité :" : (isIt ? "Età / studi / lavoro:" : (isDe ? "Alter / Schule / Beruf:" : "Age / school / work:"))))), curAge, 86, false);
            _tbCity = AddField(isRu ? "Город (для погоды):" : (isEs ? "Ciudad (para el clima):" : (isPt ? "Cidade (para o clima):" : (isFr ? "Ville (pour la météo) :" : (isIt ? "Città (per il meteo):" : (isDe ? "Stadt (für das Wetter):" : "City (for weather):"))))), curCity, 138, false);
            _tbInterests = AddField(isRu ? "Интересы и хобби:" : (isEs ? "Intereses y hobbies:" : (isPt ? "Interesses e hobbies:" : (isFr ? "Intérêts & loisirs :" : (isIt ? "Interessi e hobby:" : (isDe ? "Interessen & Hobbys:" : "Interests & hobbies:"))))), curInt, 190, false);
            _tbDislikes = AddField(isRu ? "Что не любишь / не предлагать:" : (isEs ? "Qué no te gusta:" : (isPt ? "O que você não gosta:" : (isFr ? "Ce que tu n'aimes pas :" : (isIt ? "Cosa non ti piace:" : (isDe ? "Was du nicht magst:" : "Dislikes:"))))), curDis, 242, false);
            _tbFacts = AddField(isRu ? "Свободный рассказ о себе:" : (isEs ? "Otros datos sobre ti:" : (isPt ? "Outros detalhes sobre você:" : (isFr ? "Autres infos sur toi :" : (isIt ? "Altro su di te:" : (isDe ? "Sonstiges über dich:" : "Anything else about you:"))))), curFacts, 294, true);

            Button btnSave = new Button();
            btnSave.Text = isRu ? "Сохранить" : (isEs ? "Guardar" : (isPt ? "Salvar" : (isFr ? "Enregistrer" : (isIt ? "Salva" : (isDe ? "Speichern" : "Save")))));
            btnSave.FlatStyle = FlatStyle.Flat;
            btnSave.FlatAppearance.BorderColor = Color.FromArgb(232, 126, 174);
            btnSave.BackColor = Color.FromArgb(212, 74, 134);
            btnSave.ForeColor = Color.White;
            btnSave.Font = MkFont("Segoe UI", 9.5f, FontStyle.Bold);
            btnSave.Location = new Point(196, 386);
            btnSave.Size = new Size(106, 32);
            btnSave.Click += delegate { Saved = true; this.Close(); };
            this.Controls.Add(btnSave);

            Button btnCancel = new Button();
            btnCancel.Text = isRu ? "Отмена" : (isEs ? "Cancelar" : (isPt ? "Cancelar" : (isFr ? "Annuler" : (isIt ? "Annulla" : (isDe ? "Abbrechen" : "Cancel")))));
            btnCancel.FlatStyle = FlatStyle.Flat;
            btnCancel.FlatAppearance.BorderColor = Color.FromArgb(160, 100, 130);
            btnCancel.BackColor = Color.FromArgb(78, 42, 66);
            btnCancel.ForeColor = Color.FromArgb(245, 214, 230);
            btnCancel.Font = MkFont("Segoe UI", 9.5f, FontStyle.Regular);
            btnCancel.Location = new Point(310, 386);
            btnCancel.Size = new Size(78, 32);
            btnCancel.Click += delegate { Saved = false; this.Close(); };
            this.Controls.Add(btnCancel);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                for (int i = 0; i < _fonts.Count; i++)
                {
                    try { _fonts[i].Dispose(); } catch { }
                }
                _fonts.Clear();
            }
            base.Dispose(disposing);
        }
    }

    public class LaserBeamForm : Form
    {
        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOACTIVATE = 0x0010;

        private readonly Color _transKey = Color.FromArgb(12, 10, 14);
        private Point _leftEye = Point.Empty;
        private Point _rightEye = Point.Empty;
        private Point _targetPt = Point.Empty;
        private float _pulse = 0f;
        public bool AllowClose = false;

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
                cp.ExStyle |= 0x00000020; // WS_EX_TRANSPARENT
                return cp;
            }
        }

        public LaserBeamForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = _transKey;
            this.TransparencyKey = _transKey;
            this.StartPosition = FormStartPosition.Manual;
        }

        public void ShowBeams(Point leftEye, Point rightEye, Point targetPt)
        {
            Rectangle b = SystemInformation.VirtualScreen;
            this.Bounds = b;
            _leftEye = new Point(leftEye.X - b.Left, leftEye.Y - b.Top);
            _rightEye = new Point(rightEye.X - b.Left, rightEye.Y - b.Top);
            _targetPt = new Point(targetPt.X - b.Left, targetPt.Y - b.Top);
            _pulse += 0.9f;
            if (!this.Visible) this.Show();
            try { SetWindowPos(this.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE); } catch { }
            this.Invalidate();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                this.Hide();
                return;
            }
            base.OnFormClosing(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.Clear(_transKey);
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            float wMul = 1.0f + (float)Math.Sin(_pulse * 2.4) * 0.22f;

            using (Pen outerPen = new Pen(Color.FromArgb(255, 215, 22, 62), 14.0f * wMul))
            using (Pen midPen = new Pen(Color.FromArgb(255, 255, 78, 128), 7.5f * wMul))
            using (Pen corePen = new Pen(Color.FromArgb(255, 255, 245, 248), 3.0f))
            using (SolidBrush flareOuter = new SolidBrush(Color.FromArgb(255, 255, 58, 98)))
            using (SolidBrush flareInner = new SolidBrush(Color.FromArgb(255, 255, 248, 252)))
            {
                outerPen.StartCap = LineCap.Round; outerPen.EndCap = LineCap.Round;
                midPen.StartCap = LineCap.Round; midPen.EndCap = LineCap.Round;
                corePen.StartCap = LineCap.Round; corePen.EndCap = LineCap.Round;

                e.Graphics.DrawLine(outerPen, _leftEye, _targetPt);
                e.Graphics.DrawLine(outerPen, _rightEye, _targetPt);
                e.Graphics.DrawLine(midPen, _leftEye, _targetPt);
                e.Graphics.DrawLine(midPen, _rightEye, _targetPt);
                e.Graphics.DrawLine(corePen, _leftEye, _targetPt);
                e.Graphics.DrawLine(corePen, _rightEye, _targetPt);

                // Вспышки на глазах Моники
                int er = (int)(11 * wMul);
                e.Graphics.FillEllipse(flareOuter, _leftEye.X - er, _leftEye.Y - er, er * 2, er * 2);
                e.Graphics.FillEllipse(flareOuter, _rightEye.X - er, _rightEye.Y - er, er * 2, er * 2);
                e.Graphics.FillEllipse(flareInner, _leftEye.X - 5, _leftEye.Y - 5, 10, 10);
                e.Graphics.FillEllipse(flareInner, _rightEye.X - 5, _rightEye.Y - 5, 10, 10);

                // Вспышка попадания по Чиби
                int ir = (int)(26 * wMul);
                e.Graphics.FillEllipse(flareOuter, _targetPt.X - ir, _targetPt.Y - ir, ir * 2, ir * 2);
                e.Graphics.FillEllipse(flareInner, _targetPt.X - 13, _targetPt.Y - 13, 26, 26);
            }
        }
    }

    public class DdlcConsoleForm : Form
    {
        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOACTIVATE = 0x0010;

        private Font _monoFont;
        private Font _hdrFont;
        private string[] _linesToType = new string[0];
        private List<string> _completed = new List<string>();
        private int _lineIdx = 0;
        private int _charIdx = 0;
        private bool _finished = false;
        private DateTime _nextCharUtc = DateTime.MinValue;
        private DateTime _hideAtUtc = DateTime.MinValue;
        private DateTime _cursorBlinkUtc = DateTime.UtcNow;
        public bool AllowClose = false;
        public event Action OnConsoleFinished;

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
                return cp;
            }
        }

        public DdlcConsoleForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = Color.FromArgb(34, 34, 38);
            this.Opacity = 0.88;
            this.StartPosition = FormStartPosition.Manual;
            this.Size = new Size(476, 178);
            _monoFont = new Font("Consolas", 10.5f, FontStyle.Regular);
            _hdrFont = new Font("Consolas", 8.5f, FontStyle.Bold);
            this.Click += delegate { this.Hide(); };
        }

        public void RunCommandScript(string[] lines)
        {
            _linesToType = lines ?? new string[0];
            _completed.Clear();
            _lineIdx = 0;
            _charIdx = 0;
            _finished = false;
            _nextCharUtc = DateTime.UtcNow.AddMilliseconds(220);
            _hideAtUtc = DateTime.MaxValue;
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            this.Location = new Point(wa.Left + 14, wa.Top + 14);
            if (!this.Visible) this.Show();
            try { SetWindowPos(this.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE); } catch { }
            this.Invalidate();
        }

        public void StepTick(DateTime now)
        {
            if (!this.Visible) return;
            if (_finished)
            {
                if (now >= _hideAtUtc)
                {
                    this.Hide();
                    if (OnConsoleFinished != null) OnConsoleFinished();
                }
                else if ((now - _cursorBlinkUtc).TotalMilliseconds >= 420)
                {
                    _cursorBlinkUtc = now;
                    this.Invalidate();
                }
                return;
            }

            if (now >= _nextCharUtc && _lineIdx < _linesToType.Length)
            {
                string cur = _linesToType[_lineIdx];
                if (_charIdx < cur.Length)
                {
                    _charIdx++;
                    _nextCharUtc = now.AddMilliseconds(cur.StartsWith(">") ? 42 : 24);
                }
                else
                {
                    _completed.Add(cur);
                    _lineIdx++;
                    _charIdx = 0;
                    _nextCharUtc = now.AddMilliseconds(420);
                    if (_lineIdx >= _linesToType.Length)
                    {
                        _finished = true;
                        _hideAtUtc = now.AddSeconds(4.2);
                    }
                }
                this.Invalidate();
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                this.Hide();
                return;
            }
            base.OnFormClosing(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
            using (SolidBrush bgBr = new SolidBrush(Color.FromArgb(34, 34, 38)))
            using (Pen borderPen = new Pen(Color.FromArgb(95, 95, 108), 1.5f))
            using (SolidBrush hdrBr = new SolidBrush(Color.FromArgb(165, 165, 178)))
            using (SolidBrush txtBr = new SolidBrush(Color.FromArgb(240, 240, 245)))
            using (SolidBrush okBr = new SolidBrush(Color.FromArgb(132, 232, 168)))
            {
                e.Graphics.FillRectangle(bgBr, 0, 0, this.Width, this.Height);
                e.Graphics.DrawRectangle(borderPen, 1, 1, this.Width - 2, this.Height - 2);
                e.Graphics.DrawString("renpy.console // monika_override", _hdrFont, hdrBr, 12, 8);
                e.Graphics.DrawLine(borderPen, 10, 26, this.Width - 10, 26);

                float y = 34f;
                for (int i = 0; i < _completed.Count; i++)
                {
                    string ln = _completed[i];
                    SolidBrush useBr = ln.Contains("[OK]") ? okBr : txtBr;
                    e.Graphics.DrawString(ln, _monoFont, useBr, 12, y);
                    y += 22f;
                }
                if (!_finished && _lineIdx < _linesToType.Length)
                {
                    string part = _linesToType[_lineIdx].Substring(0, Math.Min(_charIdx, _linesToType[_lineIdx].Length));
                    e.Graphics.DrawString(part + "_", _monoFont, txtBr, 12, y);
                }
                else if (_finished && ((DateTime.UtcNow.Millisecond / 400) % 2 == 0))
                {
                    e.Graphics.DrawString("> _", _monoFont, txtBr, 12, y);
                }
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                try { if (_monoFont != null) { _monoFont.Dispose(); _monoFont = null; } } catch { }
                try { if (_hdrFont != null) { _hdrFont.Dispose(); _hdrFont = null; } } catch { }
            }
            base.Dispose(disposing);
        }
    }

    public class FakeBsodForm : Form
    {
        private Font _sadFont;
        private Font _mainFont;
        private Font _smallFont;
        private int _pct = 0;
        private DateTime _shownAtUtc = DateTime.MinValue;
        private DateTime _nextPctUtc = DateTime.MinValue;
        private bool _monikaReveal = false;
        public bool AllowClose = false;
        public event Action OnBsodClosed;

        public FakeBsodForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = Color.FromArgb(0, 120, 215);
            this.StartPosition = FormStartPosition.Manual;
            this.KeyPreview = true;
            this.Cursor = Cursors.Arrow;
            _sadFont = new Font("Segoe UI Light", 96.0f, FontStyle.Regular);
            _mainFont = new Font("Segoe UI", 21.0f, FontStyle.Regular);
            _smallFont = new Font("Segoe UI", 12.0f, FontStyle.Regular);

            this.KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Escape || e.KeyCode == Keys.Space || e.KeyCode == Keys.Enter)
                {
                    DismissBsod();
                }
            };
            this.MouseDown += delegate
            {
                if ((DateTime.UtcNow - _shownAtUtc).TotalSeconds >= 1.2)
                {
                    DismissBsod();
                }
            };
        }

        public void TriggerBsod()
        {
            _pct = 0;
            _monikaReveal = false;
            _shownAtUtc = DateTime.UtcNow;
            _nextPctUtc = _shownAtUtc.AddMilliseconds(420);
            this.Bounds = Screen.PrimaryScreen.Bounds;
            if (!this.Visible) this.Show();
            this.BringToFront();
            this.Activate();
            this.Invalidate();
        }

        public void DismissBsod()
        {
            if (!this.Visible) return;
            this.Hide();
            if (OnBsodClosed != null) OnBsodClosed();
        }

        public void StepTick(DateTime now)
        {
            if (!this.Visible) return;
            if ((now - _shownAtUtc).TotalSeconds >= 8.5)
            {
                DismissBsod();
                return;
            }
            if (now >= _nextPctUtc && _pct < 100)
            {
                _pct = Math.Min(100, _pct + 15);
                if (_pct >= 55) _monikaReveal = true;
                _nextPctUtc = now.AddMilliseconds(750);
                this.Invalidate();
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                DismissBsod();
                return;
            }
            base.OnFormClosing(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
            Color bg = _monikaReveal ? Color.FromArgb(0, 112, 204) : Color.FromArgb(0, 120, 215);
            e.Graphics.Clear(bg);

            int leftX = Math.Max(64, (int)(this.Width * 0.11));
            int topY = Math.Max(60, (int)(this.Height * 0.14));

            using (SolidBrush whiteBr = new SolidBrush(Color.White))
            using (SolidBrush blueBr = new SolidBrush(bg))
            {
                e.Graphics.DrawString(":(", _sadFont, whiteBr, leftX - 10, topY);

                string body = _monikaReveal
                    ? "Your PC ran into a problem because you ignored Monika for over an hour.\nWe're collecting your undivided attention, and then she'll forgive you. Maybe."
                    : "Your PC ran into a problem and needs to restart. We're\njust collecting some error info, and then we'll restart for\nyou.";
                e.Graphics.DrawString(body, _mainFont, whiteBr, new RectangleF(leftX, topY + 172, this.Width - leftX * 2, 140));

                string pctLine = _pct.ToString(CultureInfo.InvariantCulture) + "% complete";
                e.Graphics.DrawString(pctLine, _mainFont, whiteBr, leftX, topY + 322);

                // Стилизованный QR-блок как на классическом экране Windows BSOD
                int qrX = leftX;
                int qrY = topY + 392;
                int qrSz = 104;
                e.Graphics.FillRectangle(whiteBr, qrX, qrY, qrSz, qrSz);
                int cell = 8;
                int[] qrMask = new int[] { 1,1,1,0,1,0,1,1,1, 1,0,1,1,0,1,1,0,1, 1,1,1,0,1,0,1,1,1, 0,1,0,1,1,0,0,1,0, 1,0,1,0,1,1,1,0,1, 0,1,1,1,0,0,1,1,0, 1,1,1,0,1,0,1,0,1, 1,0,1,1,0,1,0,1,1, 1,1,1,0,1,1,1,0,1 };
                for (int r = 0; r < 9; r++)
                {
                    for (int c = 0; c < 9; c++)
                    {
                        if (qrMask[r * 9 + c] == 1)
                        {
                            e.Graphics.FillRectangle(blueBr, qrX + 16 + c * cell, qrY + 16 + r * cell, cell - 1, cell - 1);
                        }
                    }
                }

                string stopInfo = _monikaReveal
                    ? "For more information, just look at the bottom-left corner of your screen.\n\nStop code: MONIKA_ATTENTION_CRITICAL_FAILURE\nWhat failed: just_monika.sys   (Press Esc or click to close)"
                    : "For more information about this issue and possible fixes, visit https://www.windows.com/stopcode\n\nIf you call a support person, give them this info:\nStop code: CRITICAL_PROCESS_DIED";
                e.Graphics.DrawString(stopInfo, _smallFont, whiteBr, new RectangleF(qrX + qrSz + 20, qrY + 4, this.Width - qrX - qrSz - 60, 120));
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                try { if (_sadFont != null) { _sadFont.Dispose(); _sadFont = null; } } catch { }
                try { if (_mainFont != null) { _mainFont.Dispose(); _mainFont = null; } } catch { }
                try { if (_smallFont != null) { _smallFont.Dispose(); _smallFont = null; } } catch { }
            }
            base.Dispose(disposing);
        }
    }

    public class ChibiMonikaForm : Form
    {
        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
        private static extern int GetWindowLong32(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
        private static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong);

        private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const int GWL_EXSTYLE = -20;
        private const int WS_EX_TRANSPARENT = 0x00000020;

        private static readonly string[] CHIBI_KEYS = new string[]
        {
            "idle", "blink", "walk_1", "walk_2", "walk_3", "walk_4",
            "jump", "scruff_1", "scruff_2", "pet", "pout", "nap"
        };
        private static readonly string[] WALK_CYCLE = new string[] { "walk_1", "walk_2", "walk_3", "walk_4" };

        private readonly Color _transKey = Color.FromArgb(12, 10, 14);
        private string _chibiDir = "";
        private string _gibDir = "";
        private bool _spritesLoaded = false;
        private Dictionary<string, Bitmap> _baseRight = new Dictionary<string, Bitmap>();
        private Dictionary<string, Bitmap> _scaledRight = new Dictionary<string, Bitmap>();
        private Dictionary<string, Bitmap> _scaledLeft = new Dictionary<string, Bitmap>();
        private Font _partFont = new Font("Segoe UI Symbol", 12.0f, FontStyle.Bold);
        private List<HeartParticle> _parts = new List<HeartParticle>();
        private Random _rng = new Random(Environment.TickCount ^ 0x5A3C);
        private BubbleForm _chibiBubble;
        private DateTime _chibiBubbleHideUtc = DateTime.MinValue;

        private int _chibiSize = 122;
        private bool _ghostMode = false;
        private bool _isDragging = false;
        private bool _dragMoved = false;
        private Point _dragMouseStart;
        private Point _dragFormStart;
        private Point _lastDragScreenPt;
        private float _dragThrowVx = 0f;
        private float _dragThrowVy = 0f;
        private DateTime _lastDoubleClickUtc = DateTime.MinValue;

        private bool _falling = false;
        private float _fallVelY = 0f;
        private float _posX = 280f;
        private float _posY = 400f;
        private float _velX = 2.6f;
        private int _facing = 1; // 1 = right, -1 = left

        // Состояния Чиби: "run", "idle", "visit", "scruff_held", "scruff_scold", "thrown", "being_petted", "listening", "nap", "angry"
        private string _state = "run";
        private DateTime _stateEndUtc = DateTime.UtcNow.AddSeconds(7.0);
        private double _stepPhase = 0.0;
        private int _animStep = 0;
        private DateTime _lastAnimTickUtc = DateTime.MinValue;
        private bool _chibiBlinking = false;
        private DateTime _chibiNextBlinkUtc = DateTime.UtcNow.AddSeconds(4.5);
        private DateTime _chibiBlinkEndUtc = DateTime.MinValue;
        private DateTime _petFaceUntilUtc = DateTime.MinValue;
        private DateTime _poutFaceUntilUtc = DateTime.MinValue;
        private float _hopY = 0f;
        private float _hopVel = 0f;
        private int _visitTargetX = 0;
        private bool _visitArrived = false;
        private bool _throwAfterScruff = false;
        private int _throwDir = 1;
        private bool _landedFromAdultThrow = false;
        private DateTime _lastParticleUtc = DateTime.MinValue;
        private List<Bitmap> _gibBaseFrames = new List<Bitmap>();
        private List<Bitmap> _gibScaledFrames = new List<Bitmap>();
        private int _gibFrameIdx = 0;
        private DateTime _gibNextFrameUtc = DateTime.MinValue;
        private DateTime _gibRespawnUtc = DateTime.MinValue;

        private Point _lastPetPt = Point.Empty;
        private double _petDist = 0.0;
        private DateTime _lastPetMoveUtc = DateTime.MinValue;
        private DateTime _lastPetTrigUtc = DateTime.MinValue;
        private int _pokeCount = 0;
        private DateTime _lastPokeUtc = DateTime.MinValue;

        public bool AllowClose = false;
        public int ChibiSize { get { return _chibiSize; } }
        public string CurrentState { get { return _state; } }
        public bool IsInAdultInteraction
        {
            get
            {
                return (_state == "scruff_held" || _state == "scruff_scold" || _state == "thrown" || _state == "being_petted" || _state == "listening" || _state == "laser_frozen" || _state == "gibbed");
            }
        }

        public event Action OnChibiPetted;
        public event Action OnChibiPoked;
        public event Action OnChibiReachedAdult;
        public event Action OnChibiDoubleClicked;
        public event Action<string> OnChibiBubbleClicked;
        public event Action<int> OnChibiSizeChanged;

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
                return cp;
            }
        }

        public ChibiMonikaForm(string chibiDir, int initialSize, ContextMenuStrip sharedMenu)
        {
            _chibiSize = Math.Max(78, Math.Min(220, initialSize));
            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = _transKey;
            this.TransparencyKey = _transKey;
            this.StartPosition = FormStartPosition.Manual;
            if (sharedMenu != null) this.ContextMenuStrip = sharedMenu;

            _chibiBubble = new BubbleForm();
            _chibiBubble.OnBubbleClicked += delegate(string txt)
            {
                if (OnChibiBubbleClicked != null) OnChibiBubbleClicked(txt);
            };

            _chibiDir = chibiDir ?? "";
            _gibDir = string.IsNullOrEmpty(_chibiDir) ? "" : Path.Combine(Path.GetDirectoryName(_chibiDir), "chibi_gib");
            this.Size = new Size(_chibiSize + 24, _chibiSize + 34);
            ApplyBoundsAndSnapInitial();

            this.MouseDown += Chibi_MouseDown;
            this.MouseMove += Chibi_MouseMove;
            this.MouseUp += Chibi_MouseUp;
            this.MouseWheel += Chibi_MouseWheel;
            this.MouseDoubleClick += delegate
            {
                _lastDoubleClickUtc = DateTime.UtcNow;
                _pokeCount = 0;
                if (OnChibiDoubleClicked != null) OnChibiDoubleClicked();
            };
        }

        private Bitmap CreateFallbackChibi(string key)
        {
            Bitmap bmp = new Bitmap(160, 160, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                using (SolidBrush hairBr = new SolidBrush(Color.FromArgb(166, 98, 78)))
                using (SolidBrush bowBr = new SolidBrush(Color.FromArgb(242, 244, 255)))
                using (SolidBrush skinBr = new SolidBrush(Color.FromArgb(255, 247, 228)))
                using (SolidBrush eyeBr = new SolidBrush(Color.FromArgb(62, 178, 86)))
                using (SolidBrush blazerBr = new SolidBrush(Color.FromArgb(166, 134, 126)))
                using (SolidBrush skirtBr = new SolidBrush(Color.FromArgb(52, 82, 146)))
                using (Pen linePen = new Pen(Color.FromArgb(72, 42, 34), 3.0f))
                {
                    g.FillEllipse(bowBr, 36, 10, 88, 36);
                    g.FillEllipse(hairBr, 28, 20, 104, 88);
                    g.FillEllipse(blazerBr, 58, 102, 44, 32);
                    g.FillPolygon(skirtBr, new Point[] { new Point(54, 128), new Point(106, 128), new Point(98, 144), new Point(62, 144) });
                    g.FillEllipse(skinBr, 38, 34, 84, 72);
                    if (key == "blink" || key == "nap" || key == "pet" || key == "jump")
                    {
                        g.DrawArc(linePen, 52, 62, 20, 12, 190, 160);
                        g.DrawArc(linePen, 88, 62, 20, 12, 190, 160);
                    }
                    else
                    {
                        g.FillEllipse(eyeBr, 54, 58, 16, 16);
                        g.FillEllipse(eyeBr, 90, 58, 16, 16);
                    }
                    g.DrawArc(linePen, 72, 80, 16, 10, 10, 160);
                }
            }
            return bmp;
        }

        private void LoadChibiSprites(string chibiDir)
        {
            foreach (string key in CHIBI_KEYS)
            {
                Bitmap loaded = null;
                try
                {
                    if (!string.IsNullOrEmpty(chibiDir))
                    {
                        string fp = Path.Combine(chibiDir, key + ".png");
                        if (File.Exists(fp))
                        {
                            byte[] raw = File.ReadAllBytes(fp);
                            using (MemoryStream ms = new MemoryStream(raw))
                            using (Bitmap tmp = new Bitmap(ms))
                            {
                                Bitmap copy = new Bitmap(tmp.Width, tmp.Height, PixelFormat.Format32bppArgb);
                                using (Graphics g = Graphics.FromImage(copy))
                                {
                                    g.Clear(Color.Transparent);
                                    g.DrawImage(tmp, 0, 0, tmp.Width, tmp.Height);
                                }
                                loaded = copy;
                            }
                        }
                    }
                }
                catch { loaded = null; }
                _baseRight[key] = (loaded != null) ? loaded : CreateFallbackChibi(key);
            }
        }

        private Bitmap ScaleChibiClean(Bitmap src, int targetSize, bool flipX)
        {
            Bitmap scaled = new Bitmap(targetSize, targetSize, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(scaled))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.Clear(Color.Transparent);
                g.DrawImage(src, 0, 0, targetSize, targetSize);
            }
            if (flipX)
            {
                scaled.RotateFlip(RotateFlipType.RotateNoneFlipX);
            }
            Rectangle rect = new Rectangle(0, 0, targetSize, targetSize);
            BitmapData bd = scaled.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int stride = bd.Stride;
                byte[] buf = new byte[stride * targetSize];
                Marshal.Copy(bd.Scan0, buf, 0, buf.Length);
                byte tkB = _transKey.B, tkG = _transKey.G, tkR = _transKey.R;
                for (int y = 0; y < targetSize; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < targetSize; x++)
                    {
                        int i = row + x * 4;
                        if (buf[i + 3] < 120)
                        {
                            buf[i + 0] = tkB;
                            buf[i + 1] = tkG;
                            buf[i + 2] = tkR;
                            buf[i + 3] = 255;
                        }
                        else
                        {
                            if (buf[i + 0] == tkB && buf[i + 1] == tkG && buf[i + 2] == tkR)
                            {
                                buf[i + 0] = 20; buf[i + 1] = 16; buf[i + 2] = 18;
                            }
                            buf[i + 3] = 255;
                        }
                    }
                }
                Marshal.Copy(buf, 0, bd.Scan0, buf.Length);
            }
            finally
            {
                scaled.UnlockBits(bd);
            }
            return scaled;
        }

        public void EnsureSpritesLoaded()
        {
            if (_spritesLoaded) return;
            _spritesLoaded = true;
            LoadChibiSprites(_chibiDir);
            RebuildScaledSprites();
        }

        private void EnsureGibSpritesLoaded()
        {
            if (_gibBaseFrames.Count == 0)
            {
                LoadGibSprites(_gibDir);
            }
            if (_gibBaseFrames.Count > 0 && _gibScaledFrames.Count != _gibBaseFrames.Count)
            {
                foreach (Bitmap gb in _gibScaledFrames) { try { gb.Dispose(); } catch { } }
                _gibScaledFrames.Clear();
                int gibSz = Math.Max(96, (int)Math.Round(_chibiSize * 1.18));
                for (int i = 0; i < _gibBaseFrames.Count; i++)
                {
                    _gibScaledFrames.Add(ScaleChibiClean(_gibBaseFrames[i], gibSz, false));
                }
            }
        }

        public void UnloadSprites()
        {
            if (!_spritesLoaded) return;
            _spritesLoaded = false;
            foreach (KeyValuePair<string, Bitmap> kv in _scaledRight) { try { kv.Value.Dispose(); } catch { } }
            foreach (KeyValuePair<string, Bitmap> kv in _scaledLeft) { try { kv.Value.Dispose(); } catch { } }
            foreach (KeyValuePair<string, Bitmap> kv in _baseRight) { try { kv.Value.Dispose(); } catch { } }
            foreach (Bitmap gb in _gibScaledFrames) { try { gb.Dispose(); } catch { } }
            foreach (Bitmap gb in _gibBaseFrames) { try { gb.Dispose(); } catch { } }
            _scaledRight.Clear();
            _scaledLeft.Clear();
            _baseRight.Clear();
            _gibScaledFrames.Clear();
            _gibBaseFrames.Clear();
        }

        private void RebuildScaledSprites()
        {
            foreach (KeyValuePair<string, Bitmap> kv in _scaledRight) { try { kv.Value.Dispose(); } catch { } }
            foreach (KeyValuePair<string, Bitmap> kv in _scaledLeft) { try { kv.Value.Dispose(); } catch { } }
            _scaledRight.Clear();
            _scaledLeft.Clear();
            foreach (KeyValuePair<string, Bitmap> kv in _baseRight)
            {
                // Исходный спрайт 16314.jpg смотрит чуть влево (хвост справа) -> flipX = true для взгляда вправо!
                _scaledLeft[kv.Key] = ScaleChibiClean(kv.Value, _chibiSize, false);
                _scaledRight[kv.Key] = ScaleChibiClean(kv.Value, _chibiSize, true);
            }
            foreach (Bitmap gb in _gibScaledFrames) { try { gb.Dispose(); } catch { } }
            _gibScaledFrames.Clear();
            int gibSz = Math.Max(96, (int)Math.Round(_chibiSize * 1.18));
            for (int i = 0; i < _gibBaseFrames.Count; i++)
            {
                _gibScaledFrames.Add(ScaleChibiClean(_gibBaseFrames[i], gibSz, false));
            }
            this.Size = new Size(Math.Max(_chibiSize, gibSz) + 24, Math.Max(_chibiSize, gibSz) + 34);
            this.Invalidate();
        }

        private void LoadGibSprites(string gibDir)
        {
            if (string.IsNullOrEmpty(gibDir) || !Directory.Exists(gibDir)) return;
            for (int i = 1; i <= 13; i++)
            {
                string fp = Path.Combine(gibDir, "g" + i.ToString("D2", CultureInfo.InvariantCulture) + ".png");
                if (!File.Exists(fp)) continue;
                try
                {
                    byte[] raw = File.ReadAllBytes(fp);
                    using (MemoryStream ms = new MemoryStream(raw))
                    using (Bitmap tmp = new Bitmap(ms))
                    {
                        Bitmap copy = new Bitmap(tmp.Width, tmp.Height, PixelFormat.Format32bppArgb);
                        using (Graphics g = Graphics.FromImage(copy))
                        {
                            g.Clear(Color.Transparent);
                            g.DrawImage(tmp, 0, 0, tmp.Width, tmp.Height);
                        }
                        _gibBaseFrames.Add(copy);
                    }
                }
                catch { }
            }
        }

        public Point GetCenterScreenPoint()
        {
            return new Point(this.Left + this.Width / 2, this.Top + this.Height - _chibiSize / 2 - 8);
        }

        public void BeginLaserHitFreeze()
        {
            _isDragging = false;
            _falling = false;
            _throwAfterScruff = false;
            _velX = 0f;
            _state = "laser_frozen";
            _stateEndUtc = DateTime.UtcNow.AddSeconds(2.0);
            this.Invalidate();
        }

        public void BeginGibDisintegration()
        {
            EnsureGibSpritesLoaded();
            _isDragging = false;
            _falling = false;
            _velX = 0f;
            _hopY = 0f;
            _hopVel = 0f;
            _state = "gibbed";
            _gibFrameIdx = 0;
            _gibNextFrameUtc = DateTime.UtcNow.AddMilliseconds(55);
            _gibRespawnUtc = DateTime.UtcNow.AddSeconds(4.2);
            HideChibiBubble();
            this.Invalidate();
        }

        private void ApplyBoundsAndSnapInitial()
        {
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            _posX = wa.Left + Math.Min(340, wa.Width / 3);
            _posY = wa.Bottom - this.Height + 6;
            this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
        }

        public void CancelInteractionToRun()
        {
            _throwAfterScruff = false;
            _landedFromAdultThrow = false;
            if (_state == "scruff_held" || _state == "scruff_scold")
            {
                _falling = true;
                _fallVelY = 0f;
            }
            _state = "run";
            _facing = (_rng.Next(2) == 0) ? 1 : -1;
            _velX = _facing * 2.7f;
            _stateEndUtc = DateTime.UtcNow.AddSeconds(5.0);
        }

        public void SnapNear(Rectangle adultBounds, bool adultVisible)
        {
            Rectangle wa = adultVisible ? Screen.FromRectangle(adultBounds).WorkingArea : Screen.PrimaryScreen.WorkingArea;
            if (adultVisible)
            {
                if (adultBounds.Right + this.Width + 14 <= wa.Right)
                    _posX = adultBounds.Right + 10;
                else
                    _posX = Math.Max(wa.Left + 10, adultBounds.Left - this.Width - 10);
            }
            else
            {
                _posX = wa.Left + 24;
            }
            _posY = wa.Bottom - this.Height + 6;
            _falling = false;
            _fallVelY = 0f;
            _throwAfterScruff = false;
            _landedFromAdultThrow = false;
            _state = "run";
            _velX = 2.6f;
            _facing = 1;
            _stateEndUtc = DateTime.UtcNow.AddSeconds(5.0);
            this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
            RepositionBubble();
        }

        public void SetGhostMode(bool ghost)
        {
            _ghostMode = ghost;
            try
            {
                if (_ghostMode)
                {
                    this.Opacity = 0.76;
                    int ex = GetWindowLong32(this.Handle, GWL_EXSTYLE);
                    SetWindowLong32(this.Handle, GWL_EXSTYLE, ex | WS_EX_TRANSPARENT);
                    _isDragging = false;
                }
                else
                {
                    int ex = GetWindowLong32(this.Handle, GWL_EXSTYLE);
                    SetWindowLong32(this.Handle, GWL_EXSTYLE, ex & ~WS_EX_TRANSPARENT);
                    this.Opacity = 1.0;
                }
            }
            catch { }
        }

        public void ReinforceTopMost()
        {
            try
            {
                if (this.Visible)
                {
                    SetWindowPos(this.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                }
                if (_chibiBubble != null && _chibiBubble.Visible)
                {
                    SetWindowPos(_chibiBubble.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                }
            }
            catch { }
        }

        public Point GetBubbleAnchor()
        {
            return new Point(this.Left + this.Width / 2, this.Top + 26);
        }

        public void ShowChibiBubble(string text, double seconds)
        {
            if (!this.Visible || string.IsNullOrEmpty(text)) return;
            _chibiBubble.ShowMessage(text, GetBubbleAnchor(), false, false);
            _chibiBubbleHideUtc = DateTime.UtcNow.AddSeconds(Math.Max(6.0, seconds));
            ReinforceTopMost();
        }

        public void HideChibiBubble()
        {
            try { if (_chibiBubble != null && _chibiBubble.Visible) _chibiBubble.Hide(); } catch { }
        }

        private void RepositionBubble()
        {
            if (_chibiBubble != null && _chibiBubble.Visible)
            {
                Point anchor = GetBubbleAnchor();
                Rectangle wa = Screen.FromPoint(anchor).WorkingArea;
                int bx = anchor.X - _chibiBubble.Width / 2;
                int by = anchor.Y - _chibiBubble.Height - 8;
                if (bx < wa.Left + 8) bx = wa.Left + 8;
                if (bx + _chibiBubble.Width > wa.Right - 8) bx = wa.Right - _chibiBubble.Width - 8;
                if (by < wa.Top + 8) by = anchor.Y + 12;
                _chibiBubble.Location = new Point(bx, by);
            }
        }

        public void TriggerHop(float strength)
        {
            _hopVel = -Math.Abs(strength);
        }

        public void ShowPetFace(double seconds)
        {
            _petFaceUntilUtc = DateTime.UtcNow.AddSeconds(seconds);
            this.Invalidate();
        }

        public void ShowPoutFace(double seconds)
        {
            _poutFaceUntilUtc = DateTime.UtcNow.AddSeconds(seconds);
            this.Invalidate();
        }

        public void SpawnParticles(string glyph, int r, int g, int b, int count)
        {
            for (int i = 0; i < count; i++)
            {
                HeartParticle hp = new HeartParticle();
                hp.X = this.Width / 2 + _rng.Next(-28, 29);
                hp.Y = 30 + _rng.Next(-8, 12);
                hp.Vy = 1.0f + (float)(_rng.NextDouble() * 1.0);
                hp.Drift = (float)((_rng.NextDouble() - 0.5) * 1.2);
                hp.Alpha = 1.0f;
                hp.Age = 0f;
                hp.Glyph = glyph;
                hp.BaseR = r;
                hp.BaseG = g;
                hp.BaseB = b;
                _parts.Add(hp);
            }
        }

        public void StartVisitAdult(int targetX)
        {
            _state = "visit";
            _visitTargetX = targetX;
            _visitArrived = false;
            _stateEndUtc = DateTime.UtcNow.AddSeconds(11.0);
        }

        public void BeginScruffGrab(Rectangle adultBounds, bool tossAfter, double holdSeconds)
        {
            Rectangle wa = Screen.FromRectangle(adultBounds).WorkingArea;
            bool spaceOnRight = (adultBounds.Right + this.Width + 140 <= wa.Right);
            int holdX = spaceOnRight
                ? Math.Min(wa.Right - this.Width - 10, adultBounds.Right - 22)
                : Math.Max(wa.Left + 10, adultBounds.Left - this.Width + 22);
            int holdY = Math.Max(wa.Top + 26, adultBounds.Top + (int)(adultBounds.Height * 0.36));

            _posX = holdX;
            _posY = holdY;
            _falling = false;
            _fallVelY = 0f;
            _velX = 0f;
            _throwAfterScruff = tossAfter;
            _throwDir = spaceOnRight ? 1 : -1;
            _facing = _throwDir;
            _state = tossAfter ? "scruff_held" : "scruff_scold";
            _stateEndUtc = DateTime.UtcNow.AddSeconds(holdSeconds);
            this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
            RepositionBubble();
            SpawnParticles("!", 242, 108, 156, 2);
            this.Invalidate();
        }

        public void BeginBeingPettedByAdult(double sec)
        {
            _state = "being_petted";
            _velX = 0f;
            _stateEndUtc = DateTime.UtcNow.AddSeconds(sec);
            ShowPetFace(sec);
            SpawnParticles("\u2665", 242, 82, 146, 4);
        }

        public void BeginListeningToAdult(double sec)
        {
            _state = "listening";
            _velX = 0f;
            _stateEndUtc = DateTime.UtcNow.AddSeconds(sec);
        }

        public void StartZoomRun(double sec)
        {
            _state = "run";
            _facing = (_rng.Next(2) == 0) ? 1 : -1;
            _velX = _facing * 4.2f;
            _stateEndUtc = DateTime.UtcNow.AddSeconds(sec);
            TriggerHop(5.2f);
        }

        public void StepChibiTick(DateTime now, Rectangle adultBounds, bool adultVisible, bool adultColdOrAngry, bool chatVisible)
        {
            if (!this.Visible) return;

            if (_chibiBubble != null && _chibiBubble.Visible && !chatVisible && now >= _chibiBubbleHideUtc)
            {
                _chibiBubble.Hide();
            }

            Rectangle wa = Screen.FromPoint(new Point(this.Left + this.Width / 2, this.Top + this.Height / 2)).WorkingArea;
            float groundY = wa.Bottom - this.Height + 6;
            bool needPaint = false;

            // Спокойное естественное моргание самой Чиби
            if (_chibiBlinking && now >= _chibiBlinkEndUtc)
            {
                _chibiBlinking = false;
                _chibiNextBlinkUtc = now.AddSeconds(4.0 + _rng.NextDouble() * 4.0);
                needPaint = true;
            }
            else if (!_chibiBlinking && now >= _chibiNextBlinkUtc)
            {
                _chibiBlinking = true;
                _chibiBlinkEndUtc = now.AddMilliseconds(140);
                needPaint = true;
            }

            // 0) Попадание лазера и распад на части (анимация из видео без фона) -> возрождение
            if (_state == "laser_frozen")
            {
                if ((now - _lastAnimTickUtc).TotalMilliseconds >= 80.0)
                {
                    _lastAnimTickUtc = now;
                    _animStep++;
                    this.Invalidate();
                }
                return;
            }
            if (_state == "gibbed")
            {
                if (_gibScaledFrames.Count > 0 && _gibFrameIdx < _gibScaledFrames.Count - 1 && now >= _gibNextFrameUtc)
                {
                    _gibFrameIdx++;
                    _gibNextFrameUtc = now.AddMilliseconds(62);
                    this.Invalidate();
                }
                if (now >= _gibRespawnUtc)
                {
                    _state = "run";
                    _posY = groundY;
                    _facing = (_rng.Next(2) == 0) ? 1 : -1;
                    _velX = _facing * 2.8f;
                    _stateEndUtc = now.AddSeconds(6.0);
                    ShowPoutFace(4.0);
                    TriggerHop(5.8f);
                    string[] respLines = new string[] { "За что?...", "Опять ты за своё.", "Больно вообще-то." };
                    ShowChibiBubble(respLines[_rng.Next(respLines.Length)], 7.0);
                    this.Invalidate();
                }
                return;
            }

            // 1) Удержание за шкирку Взрослой Моникой
            if ((_state == "scruff_held" || _state == "scruff_scold") && !_isDragging)
            {
                if (!adultVisible)
                {
                    CancelInteractionToRun();
                }
                else
                {
                    bool spaceOnRight = (_throwDir >= 0);
                    float anchorX = spaceOnRight
                        ? Math.Min(wa.Right - this.Width - 10, adultBounds.Right - 22)
                        : Math.Max(wa.Left + 10, adultBounds.Left - this.Width + 22);
                    float anchorY = Math.Max(wa.Top + 26, adultBounds.Top + (int)(adultBounds.Height * 0.36));
                    float swingX = (float)Math.Sin(_stepPhase * 2.6) * 4.0f;
                    _posX = anchorX + swingX;
                    _posY = anchorY;
                    this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
                    RepositionBubble();
                    needPaint = true;

                    if (now >= _stateEndUtc)
                    {
                        if (_throwAfterScruff)
                        {
                            _throwAfterScruff = false;
                            _landedFromAdultThrow = true;
                            _state = "thrown";
                            _falling = true;
                            _velX = _throwDir * (11.5f + (float)_rng.NextDouble() * 4.0f);
                            _fallVelY = -(13.5f + (float)_rng.NextDouble() * 3.0f);
                            _facing = _throwDir;
                            _stateEndUtc = now.AddSeconds(4.5);
                            ShowChibiBubble(adultColdOrAngry ? "Да твою ж..." : "Эй, полегче!", 7.0);
                        }
                        else
                        {
                            _state = "run";
                            _falling = true;
                            _fallVelY = 0f;
                            _velX = _throwDir * 2.8f;
                            _facing = _throwDir;
                            _stateEndUtc = now.AddSeconds(6.0);
                        }
                    }
                }
            }

            // 2) Полёт после броска + гравитация и отскок от стен
            if ((_falling || _state == "thrown") && !_isDragging)
            {
                if (_state == "thrown" || Math.Abs(_velX) > 0.2f)
                {
                    _posX += _velX;
                    if (_posX < wa.Left + 6)
                    {
                        _posX = wa.Left + 6;
                        _velX = Math.Abs(_velX) * 0.58f;
                        _facing = 1;
                    }
                    else if (_posX > wa.Right - this.Width - 6)
                    {
                        _posX = wa.Right - this.Width - 6;
                        _velX = -Math.Abs(_velX) * 0.58f;
                        _facing = -1;
                    }
                    _velX *= 0.985f;
                }
                else
                {
                    _posX = Math.Max(wa.Left + 6, Math.Min(wa.Right - this.Width - 6, _posX));
                }

                _fallVelY += 1.08f;
                _posY += _fallVelY;
                if (_posY >= groundY)
                {
                    _posY = groundY;
                    if (Math.Abs(_fallVelY) > 4.2f)
                    {
                        _fallVelY = -_fallVelY * 0.36f;
                        _velX *= 0.72f;
                    }
                    else
                    {
                        _falling = false;
                        _fallVelY = 0f;
                        if (_state == "thrown")
                        {
                            bool fromAdult = _landedFromAdultThrow;
                            _landedFromAdultThrow = false;
                            _state = "run";
                            _facing = (_velX >= 0) ? 1 : -1;
                            _velX = _facing * 2.8f;
                            _stateEndUtc = now.AddSeconds(6.0);
                            if (fromAdult)
                            {
                                ShowPoutFace(3.5);
                                string[] landLines = adultColdOrAngry
                                    ? new string[] { "Жёстко было.", "Я запомнила." }
                                    : new string[] { "Нормально приземлилась.", "Голова чуть кружится." };
                                ShowChibiBubble(landLines[_rng.Next(landLines.Length)], 7.0);
                            }
                        }
                    }
                }
                this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
                RepositionBubble();
                needPaint = true;
            }

            // 3) Прыжок
            if (Math.Abs(_hopY) > 0.1f || Math.Abs(_hopVel) > 0.1f)
            {
                _hopY += _hopVel;
                _hopVel += 0.85f;
                if (_hopY > 0f)
                {
                    _hopY = 0f;
                    _hopVel = -_hopVel * 0.25f;
                    if (Math.Abs(_hopVel) < 0.6f) _hopVel = 0f;
                }
                needPaint = true;
            }

            // 4) Автономный бег, редкий прыжок и визиты к Взрослой Монике
            if (!_isDragging && !_falling && _state != "scruff_held" && _state != "scruff_scold" && _state != "thrown")
            {
                if (now >= _stateEndUtc)
                {
                    PickNextAutonomousState(now, adultBounds, adultVisible, adultColdOrAngry);
                }

                if (_state == "run" && (!chatVisible || adultVisible))
                {
                    if (Math.Abs(_velX) < 1.2f) _velX = _facing * 2.6f;
                    _posX += _velX;
                    if (_posX < wa.Left + 8)
                    {
                        _posX = wa.Left + 8;
                        _velX = Math.Abs(_velX);
                        _facing = 1;
                    }
                    else if (_posX > wa.Right - this.Width - 8)
                    {
                        _posX = wa.Right - this.Width - 8;
                        _velX = -Math.Abs(_velX);
                        _facing = -1;
                    }
                    _posY = groundY;
                    this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
                    RepositionBubble();
                    needPaint = true;
                }
                else if (_state == "visit")
                {
                    if (!adultVisible)
                    {
                        _state = "run";
                        _velX = 2.8f;
                    }
                    else
                    {
                        float tx = Math.Max(wa.Left + 10, Math.Min(wa.Right - this.Width - 10, (float)_visitTargetX));
                        float diff = tx - _posX;
                        if (Math.Abs(diff) <= 16f)
                        {
                            if (!_visitArrived)
                            {
                                _visitArrived = true;
                                _facing = (adultBounds.Left + adultBounds.Width / 2 >= this.Left + this.Width / 2) ? 1 : -1;
                                _stateEndUtc = now.AddSeconds(5.0);
                                if (OnChibiReachedAdult != null) OnChibiReachedAdult();
                            }
                        }
                        else
                        {
                            _facing = (diff >= 0f) ? 1 : -1;
                            _posX += _facing * 3.5f;
                            _posY = groundY;
                            this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
                            RepositionBubble();
                            needPaint = true;
                        }
                    }
                }
                else if (_state == "being_petted")
                {
                    if ((now - _lastParticleUtc).TotalSeconds >= 1.0)
                    {
                        _lastParticleUtc = now;
                        SpawnParticles("\u2665", 242, 82, 146, 1);
                    }
                }
                else if (_state == "nap")
                {
                    if ((now - _lastParticleUtc).TotalSeconds >= 2.5)
                    {
                        _lastParticleUtc = now;
                        SpawnParticles("z", 176, 198, 255, 1);
                    }
                }
            }

            // 5) Переключение кадров ходьбы / болтания ножками
            double stepMs = (_state == "scruff_held" || _state == "scruff_scold" || _state == "thrown" || _isDragging)
                ? 110.0
                : ((_state == "run" || (_state == "visit" && !_visitArrived)) ? 135.0 : 400.0);
            if ((now - _lastAnimTickUtc).TotalMilliseconds >= stepMs)
            {
                _lastAnimTickUtc = now;
                _animStep++;
                _stepPhase += 0.35;
                if (_state == "run" || (_state == "visit" && !_visitArrived) || _state == "scruff_held" || _state == "scruff_scold" || _state == "thrown" || _isDragging)
                {
                    needPaint = true;
                }
            }

            // 6) Частицы
            if (_parts.Count > 0)
            {
                for (int i = _parts.Count - 1; i >= 0; i--)
                {
                    HeartParticle hp = _parts[i];
                    hp.Y -= hp.Vy;
                    hp.X += hp.Drift;
                    hp.Age += 0.05f;
                    hp.Alpha = Math.Max(0f, 1.0f - hp.Age / 1.35f);
                    if (hp.Alpha <= 0.02f) _parts.RemoveAt(i);
                }
                needPaint = true;
            }

            if (needPaint) this.Invalidate();
        }

        private void PickNextAutonomousState(DateTime now, Rectangle adultBounds, bool adultVisible, bool adultColdOrAngry)
        {
            Rectangle wa = adultVisible ? Screen.FromRectangle(adultBounds).WorkingArea : Screen.PrimaryScreen.WorkingArea;
            int sideX = (adultBounds.Right + 10 + this.Width < wa.Right)
                ? (adultBounds.Right + 6)
                : Math.Max(wa.Left + 12, adultBounds.Left - this.Width - 6);

            if (adultColdOrAngry)
            {
                int rollC = _rng.Next(100);
                if (adultVisible && rollC < 42)
                {
                    StartVisitAdult(sideX);
                    return;
                }
                if (rollC < 70)
                {
                    _state = "angry";
                    _velX = 0f;
                    _stateEndUtc = now.AddSeconds(6.0 + _rng.NextDouble() * 5.0);
                    return;
                }
                _state = "run";
                _facing = (_rng.Next(2) == 0) ? 1 : -1;
                _velX = _facing * 2.5f;
                _stateEndUtc = now.AddSeconds(4.5 + _rng.NextDouble() * 4.5);
                return;
            }

            int hr = DateTime.Now.Hour;
            int roll = _rng.Next(100);
            if (hr >= 0 && hr <= 5 && roll < 24)
            {
                _state = "nap";
                _velX = 0f;
                _stateEndUtc = now.AddSeconds(12.0 + _rng.NextDouble() * 8.0);
            }
            else if (adultVisible && roll < 42)
            {
                StartVisitAdult(sideX);
            }
            else if (roll < 84)
            {
                _state = "run";
                _facing = (_rng.Next(2) == 0) ? 1 : -1;
                _velX = _facing * (2.3f + (float)_rng.NextDouble() * 1.9f);
                _stateEndUtc = now.AddSeconds(5.0 + _rng.NextDouble() * 6.0);
                if (_rng.Next(100) < 28) TriggerHop(5.8f);
            }
            else
            {
                _state = "idle";
                _velX = 0f;
                _stateEndUtc = now.AddSeconds(4.0 + _rng.NextDouble() * 4.5);
            }
        }

        private string GetCurrentSpriteKey()
        {
            DateTime now = DateTime.UtcNow;
            if (_state == "scruff_held" || _state == "scruff_scold" || _state == "thrown" || _state == "laser_frozen" || _isDragging)
            {
                return (_animStep % 2 == 0) ? "scruff_1" : "scruff_2";
            }
            if (_falling || _hopY < -3.0f)
            {
                return "jump";
            }
            if (_state == "being_petted" || now < _petFaceUntilUtc)
            {
                return "pet";
            }
            if (_state == "angry" || now < _poutFaceUntilUtc)
            {
                return "pout";
            }
            if (_state == "nap")
            {
                return "nap";
            }
            if (_state == "run" || (_state == "visit" && !_visitArrived))
            {
                return WALK_CYCLE[_animStep % WALK_CYCLE.Length];
            }
            return _chibiBlinking ? "blink" : "idle";
        }

        private void Chibi_MouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                _isDragging = true;
                _dragMoved = false;
                _falling = false;
                _fallVelY = 0f;
                _throwAfterScruff = false;
                _landedFromAdultThrow = false;
                if (_state == "scruff_held" || _state == "scruff_scold" || _state == "thrown") _state = "run";
                _dragMouseStart = Cursor.Position;
                _lastDragScreenPt = _dragMouseStart;
                _dragThrowVx = 0f;
                _dragThrowVy = 0f;
                _dragFormStart = this.Location;
                this.Invalidate();
            }
        }

        private void Chibi_MouseMove(object sender, MouseEventArgs e)
        {
            if (_isDragging)
            {
                Point cur = Cursor.Position;
                int dx = cur.X - _dragMouseStart.X;
                int dy = cur.Y - _dragMouseStart.Y;
                if (Math.Abs(dx) > 4 || Math.Abs(dy) > 4) _dragMoved = true;
                _dragThrowVx = _dragThrowVx * 0.55f + (cur.X - _lastDragScreenPt.X) * 0.45f;
                _dragThrowVy = _dragThrowVy * 0.55f + (cur.Y - _lastDragScreenPt.Y) * 0.45f;
                _lastDragScreenPt = cur;
                _posX = _dragFormStart.X + dx;
                _posY = _dragFormStart.Y + dy;
                this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
                RepositionBubble();
                return;
            }

            if (_ghostMode || IsInAdultInteraction) return;
            DateTime now = DateTime.UtcNow;
            if ((now - _lastPetMoveUtc).TotalMilliseconds > 500)
            {
                _petDist = 0;
                _lastPetPt = e.Location;
                _lastPetMoveUtc = now;
                return;
            }
            int ddx = e.Location.X - _lastPetPt.X;
            int ddy = e.Location.Y - _lastPetPt.Y;
            double dist = Math.Sqrt(ddx * ddx + ddy * ddy);
            if (dist >= 2.0 && dist <= 70.0 && e.Y <= (int)(this.Height * 0.65))
            {
                _petDist += dist;
            }
            _lastPetPt = e.Location;
            _lastPetMoveUtc = now;
            if (_petDist >= 115.0 && (now - _lastPetTrigUtc).TotalSeconds >= 2.8)
            {
                _petDist = 0;
                _lastPetTrigUtc = now;
                if (OnChibiPetted != null) OnChibiPetted();
            }
        }

        private void Chibi_MouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                bool moved = _dragMoved;
                _isDragging = false;
                if (moved)
                {
                    _falling = true;
                    if (Math.Abs(_dragThrowVx) >= 3.2f || _dragThrowVy <= -3.2f)
                    {
                        _state = "thrown";
                        _landedFromAdultThrow = false;
                        _velX = Math.Max(-18.0f, Math.Min(18.0f, _dragThrowVx * 1.15f));
                        _fallVelY = Math.Max(-18.0f, Math.Min(8.0f, _dragThrowVy * 1.05f));
                        _facing = (_velX >= 0) ? 1 : -1;
                        _stateEndUtc = DateTime.UtcNow.AddSeconds(4.0);
                    }
                    else
                    {
                        _velX = 0f;
                        _fallVelY = 0f;
                        _state = "run";
                    }
                }
                else
                {
                    DateTime now = DateTime.UtcNow;
                    if ((now - _lastDoubleClickUtc).TotalMilliseconds < 420.0) return;
                    if ((now - _lastPokeUtc).TotalSeconds <= 3.5) _pokeCount++;
                    else _pokeCount = 1;
                    _lastPokeUtc = now;
                    TriggerHop(6.0f);
                    if (OnChibiPoked != null) OnChibiPoked();
                }
            }
        }

        private void Chibi_MouseWheel(object sender, MouseEventArgs e)
        {
            int delta = (e.Delta > 0) ? 14 : -14;
            int nextSz = Math.Max(78, Math.Min(220, _chibiSize + delta));
            if (nextSz != _chibiSize)
            {
                int oldBottom = this.Bottom;
                _chibiSize = nextSz;
                RebuildScaledSprites();
                Rectangle wa = Screen.FromRectangle(this.Bounds).WorkingArea;
                _posY = Math.Max(wa.Top, oldBottom - this.Height);
                this.Location = new Point((int)Math.Round(_posX), (int)Math.Round(_posY));
                RepositionBubble();
                if (OnChibiSizeChanged != null) OnChibiSizeChanged(_chibiSize);
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!AllowClose && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                this.Hide();
                return;
            }
            base.OnFormClosing(e);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.Clear(_transKey);
            Bitmap bmp = null;
            if (_state == "gibbed" && _gibScaledFrames.Count > 0)
            {
                int gi = Math.Max(0, Math.Min(_gibScaledFrames.Count - 1, _gibFrameIdx));
                bmp = _gibScaledFrames[gi];
            }
            else
            {
                string key = GetCurrentSpriteKey();
                Dictionary<string, Bitmap> dict = (_facing >= 0) ? _scaledRight : _scaledLeft;
                bmp = dict.ContainsKey(key) ? dict[key] : (dict.ContainsKey("idle") ? dict["idle"] : null);
            }
            if (bmp != null)
            {
                int drawX = (this.Width - bmp.Width) / 2;
                int drawY = Math.Max(4, Math.Min(this.Height - bmp.Height, this.Height - bmp.Height - 6 + (int)Math.Round(_hopY)));
                e.Graphics.DrawImageUnscaled(bmp, drawX, drawY);
            }

            if (_parts.Count > 0)
            {
                e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                for (int i = 0; i < _parts.Count; i++)
                {
                    HeartParticle hp = _parts[i];
                    int r = Math.Min(255, Math.Max(0, hp.BaseR));
                    int g = Math.Min(255, Math.Max(0, (int)(hp.BaseG + (1.0f - hp.Alpha) * 60)));
                    int b = Math.Min(255, Math.Max(0, (int)(hp.BaseB + (1.0f - hp.Alpha) * 45)));
                    if (r == _transKey.R && g == _transKey.G && b == _transKey.B) r = 24;
                    using (SolidBrush br = new SolidBrush(Color.FromArgb(255, r, g, b)))
                    {
                        e.Graphics.DrawString(string.IsNullOrEmpty(hp.Glyph) ? "\u2665" : hp.Glyph, _partFont, br, hp.X, hp.Y);
                    }
                }
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                try { if (_partFont != null) { _partFont.Dispose(); _partFont = null; } } catch { }
                try { if (_chibiBubble != null && !_chibiBubble.IsDisposed) { _chibiBubble.AllowClose = true; _chibiBubble.Close(); } } catch { }
                foreach (KeyValuePair<string, Bitmap> kv in _scaledRight) { try { kv.Value.Dispose(); } catch { } }
                foreach (KeyValuePair<string, Bitmap> kv in _scaledLeft) { try { kv.Value.Dispose(); } catch { } }
                foreach (KeyValuePair<string, Bitmap> kv in _baseRight) { try { kv.Value.Dispose(); } catch { } }
                foreach (Bitmap gb in _gibScaledFrames) { try { gb.Dispose(); } catch { } }
                foreach (Bitmap gb in _gibBaseFrames) { try { gb.Dispose(); } catch { } }
            }
            base.Dispose(disposing);
        }
    }

    public class MonikaOverlayForm : Form
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct POINT_API
        {
            public int X;
            public int Y;
        }

        [DllImport("user32.dll")]
        private static extern short GetAsyncKeyState(int vKey);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        private static extern IntPtr WindowFromPoint(POINT_API pt);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool DestroyIcon(IntPtr handle);

        [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
        private static extern int GetWindowLong32(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
        private static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong);

        private const int GWL_EXSTYLE = -20;
        private const int WS_EX_TRANSPARENT = 0x00000020;
        private const int VK_LBUTTON = 0x01;
        private const int VK_RBUTTON = 0x02;

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOACTIVATE = 0x0010;

        private const int VK_CONTROL = 0x11;
        private const int VK_SHIFT = 0x10;
        private const int VK_M = 0x4D;
        private const int VK_MENU = 0x12;
        private const int VK_V = 0x56;
        private const int VK_Z = 0x5A;
        private const int VK_H = 0x48;
        private const int VK_G = 0x47;
        private const int VK_R = 0x52;
        private const int VK_S = 0x53;
        private const int VK_F = 0x46;

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

        [DllImport("user32.dll")]
        private static extern bool SetCursorPos(int X, int Y);

        [DllImport("kernel32.dll")]
        private static extern bool SetProcessWorkingSetSize(IntPtr procHandle, IntPtr minSize, IntPtr maxSize);

        private const int SW_MINIMIZE = 6;
        private const byte VK_VOLUME_MUTE = 0xAD;
        private const byte VK_VOLUME_DOWN = 0xAE;
        private const byte VK_VOLUME_UP = 0xAF;
        private const byte VK_MEDIA_PLAY_PAUSE = 0xB3;
        private const uint KEYEVENTF_KEYUP = 0x0002;

        private readonly Color _transKey = Color.FromArgb(12, 10, 14);
        private string _gameDir;
        private string _submodDir;
        private string _spriteDir;
        private string _rawSpriteDir;
        private string _memoryPath;
        private string _charPath;
        private string _profilePath;
        private string _syncPath;
        private string _pidPath;
        private string _stopFlagPath;
        private string _settingsPath;
        private string _diaryPath;
        private string _apiConfigPath;
        private DateTime _lastApiCfgMtimeUtc = DateTime.MinValue;
        private string _aiBackend = "local";
        private string _apiProvider = "groq";
        private string _apiBaseUrl = "";
        private string _apiKey = "";
        private string _apiModel = "";
        private string _truthPendingQuestion = "";
        private DateTime _caughtFollowupUtc = DateTime.MinValue;
        private string _caughtFollowupText = "";
        private int _truthIdx = 0;
        private int _dilemmaIdx = 0;
        private string _dilemmaPending = "";
        private string _debateTopic = "";
        private int _debateTurnsLeft = 0;
        private int _pokeCount = 0;
        private DateTime _lastPokeUtc = DateTime.MinValue;
        private bool _ghostMode = false;
        private ToolStripMenuItem _miGhost;
        private readonly object _histLock = new object();
        private readonly object _syncFileLock = new object();
        private bool _akinatorActive = false;
        private int _akinatorRound = 0;
        private int _akinatorMaxRounds = 6;
        private bool _swearingEnabled = true;
        private string _language = "en";
        private ToolStripMenuItem _miSwear;
        private ToolStripMenuItem _miGameToasts;
        private GameToastForm _gameToast;
        private DateTime _gameToastHideUtc = DateTime.MinValue;
        private string _gameToastMode = "toast";
        private DateTime _lastGameScanUtc = DateTime.MinValue;
        private DateTime _lastGameWhisperUtc = DateTime.MinValue;
        private string _activeGameName = "";
        private DateTime _activeGameStartUtc = DateTime.MinValue;
        private bool _activeGameGreeted = false;
        private bool _activeGameLongWarned = false;
        private string _gameOverlayMode = "ghost"; // "ghost" (видна + сквозь клики) | "hide" (авто-скрытие) | "off"
        private bool _inForegroundGame = false;
        private bool _hiddenByGame = false;
        private DateTime _lastFastGameCheckUtc = DateTime.MinValue;
        private DateTime _lastVramUnloadUtc = DateTime.MinValue;
        private ToolStripMenuItem _miAutoGameSafe;
        private IntPtr _fgCacheHwnd = IntPtr.Zero;
        private uint _fgCachePid = 0;
        private string _fgCacheProcName = "";
        private string _fgCacheProcPath = "";

        private Dictionary<string, Bitmap> _baseSprites = new Dictionary<string, Bitmap>();
        private Dictionary<string, Bitmap> _scaledSprites = new Dictionary<string, Bitmap>();
        private Dictionary<string, byte[]> _opaqueMasks = new Dictionary<string, byte[]>();
        private Font _heartFont = new Font("Segoe UI Symbol", 13.0f, FontStyle.Bold);

        private static readonly Regex RE_BAD_BEHAVIOR = new Regex(
            "(?:^|[^а-яё])(?:иди\\s+на\\s*хуй|пошла\\s+на\\s*хуй|нахуй|отъебись|заткнись|отвали|похуй|пофиг\\s+на\\s+тебя|плевать\\s+на\\s+тебя|ты\\s+(?:дура|тупая|сука|тварь|мразь|скучная|бесишь|достала|заебала|никто)|не\\s+ной|замолчи|вали)(?:[^а-яё]|$)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_PLAYER_SULK = new Regex(
            "(?:^|[^а-яё])(?:я\\s+(?:тоже\\s+)?(?:на\\s+тебя\\s+)?обиделся|ты\\s+меня\\s+обидела|мне\\s+обидно\\s+от\\s+тебя)(?:[^а-яё]|$)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_SUPPORT = new Regex(
            "(интернет[\\s\\-]*друз|онлайн[\\s\\-]*друз|бросил[аи]?|кинул[аи]?|предал[аи]?|заблочил[аи]?|удалил[аи]?\\s+(?:меня\\s+)?из\\s+друзей|игнор(?:ят|ит)|остался\\s+один|никому\\s+не\\s+нужен|обидчик|докопал[аи]?сь|наехал[аи]?|унизил[аи]?|травят|оскорбил[аи]?|грустно|одиноко|паршиво|хреново|тяжело\\s+на\\s+душе|мне\\s+плохо|поддержи\\s+меня|порезал(?:ся|\\s+палец)|об(?:о)?ж[её]г|ожог|первая\\s+помощь|кровит\\s+палец|ушиб|болит\\s+(?:голов|живот|горл|зуб)[а-яё]*|высокая\\s+температур|тошнит|простуд)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_THINK = new Regex("<think>.*?</think>", RegexOptions.Singleline | RegexOptions.IgnoreCase | RegexOptions.Compiled);
        private static readonly Regex RE_THINK_OPEN = new Regex("<think>.*$", RegexOptions.Singleline | RegexOptions.IgnoreCase | RegexOptions.Compiled);
        private static readonly Regex RE_EMO_TAG = new Regex("\\[([а-яА-ЯёЁa-zA-Z_]{2,24})\\]", RegexOptions.Compiled);
        private static readonly Regex RE_ANY_BRACKET = new Regex("\\[[^\\]]{1,140}\\]", RegexOptions.Compiled);
        private static readonly Regex RE_ASTERISK = new Regex("\\*[^*\\n]{1,100}\\*", RegexOptions.Compiled);
        private static readonly Regex RE_PAREN_ACT = new Regex("\\((?:улыб|вздох|сме[еёя]|груст|красне|тихо|ш[её]пот|шепч|смотр|кива|задум|подмиг|хихик|усмех|прищур|хмур|обним|наклон|пауз|молч|пожима|отвод|фырк|подпир)[^)\\n]{0,70}\\)", RegexOptions.IgnoreCase | RegexOptions.Compiled);
        private static readonly Regex RE_SPACES = new Regex("\\s{2,}", RegexOptions.Compiled);
        private static readonly Regex RE_OPENER = new Regex(
            "^\\s*(?:(?:о,\\s*)?(?:это\\s+)?(?:действительно\\s+|очень\\s+)?(?:звучит\\s+(?:здорово|классно|отлично|интересно)|отличный\\s+вопрос|хороший\\s+вопрос|интересная\\s+мысль)[!.]?\\s+|спасибо,?\\s+что\\s+(?:поделился|рассказал)[^.!?…]{0,50}[.!?…]\\s+|я\\s+понимаю,?\\s+(?:как\\s+тебе|что\\s+ты\\s+чувствуешь)[^.!?…]{0,45}[.!?…]\\s+)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_TAIL = new Regex(
            "(?:^|[.!?…])\\s*(?:а\\s+ты\\s+как\\s+(?:считаешь|думаешь)|что\\s+ты\\s+об\\s+этом\\s+думаешь|чем\\s+(?:я\\s+)?могу\\s+(?:тебе\\s+)?помочь|береги\\s+себя[^.!?…]{0,40}|если\\s+что,?\\s+я\\s+(?:всегда\\s+)?рядом[^.!?…]{0,40}|расскажи\\s+(?:мне\\s+)?подробнее|(?:но\\s+я\\s+(?:всегда\\s+)?(?:здесь|рядом)[^.!?…]{0,30}(?:и\\s+)?)?ты\\s+всегда\\s+можешь\\s+(?:на\\s+меня\\s+рассчитывать|обратиться\\s+ко\\s+мне|рассказать\\s+мне[^.!?…]{0,50}|поделиться\\s+со\\s+мной[^.!?…]{0,50})|(?:кстати,?\\s+|а\\s+)?(?:расскажи\\s+лучше|лучше\\s+расскажи|давай\\s+лучше\\s+поговорим)[^.!?…]{0,120}|(?:кстати,?\\s+|а\\s+)?(?:какую\\s+(?:игру|книгу)|в\\s+какую\\s+игру|какой\\s+(?:фильм|сериал|аниме)|что\\s+у\\s+тебя\\s+нового|как\\s+прош[её]л\\s+(?:твой\\s+)?день)[^.!?…]{0,90}|(?:давай|может|хочешь|попробуй|можно|стоит|лучше|если\\s+хочешь)[^.!?…]{0,45}(?:отвлеч[а-яё]*|развлеч[а-яё]*|переключ[а-яё]*\\s+внимани|поигра(?:ем|ть)\\s+(?:в|во)|сыгра(?:ем|ть)\\s+(?:в|во|парти)|займ(?:ись|ёмся)\\s+чем-?нибудь)[^.!?…]{0,80})[.!?…\\s]*" + "$",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_AI_SLOP = new Regex(
            "(?:на\\s+(?:этом\\s+|тво[её]м\\s+)?(?:экране|скриншоте|фото(?:графии)?|изображении|картинке)\\s+(?:я\\s+)?(?:вижу|видно|изображ[её]н|показан|представлен)|выглядит\\s+(?:очень\\s+)?(?:интересно|круто|классно|здорово|атмосферно)[!.]|различн[а-яё]+\\s+изображени[а-яё]*|ты\\s+всегда\\s+можешь\\s+рассказать\\s+мне|рассказать\\s+мне\\s+о\\s+своих\\s+интересах|интересно,\\s+зачем\\s+тебе\\s+это\\s+нужно|как\\s+твоя\\s+(?:виртуальная\\s+)?девушка|я\\s+ценю\\s+наше\\s+общение|спасибо,?\\s+что\\s+поделился|вс[её]\\s+(?:обязательно\\s+)?наладится|найд[её]шь\\s+(?:новых|других)\\s+друзей|время\\s+лечит|не\\s+могу\\s+(?:обсуждать|поддержать)\\s+такие|это\\s+(?:неэтично|аморально|неправильно\\s+с\\s+точки\\s+зрения)|важно\\s+соблюдать\\s+мораль|чем\\s+я\\s+могу\\s+помочь|как\\s+искусственн|(?:давай|может|хочешь|попробуй|можно|стоит|лучше|предлагаю)[^.!?…]{0,40}(?:отвлеч[а-яё]*|развлеч[а-яё]*|переключ[а-яё]*\\s+внимани)|отвлеч[а-яё]*\\s+(?:через|на|с\\s+помощью)\\s+(?:игр|фильм|видео|музык|что-?нибудь)|(?:может|давай|хочешь),?\\s+(?:поиграем|сыграем)\\s+(?:в\\s+игр|во\\s+что-?нибудь|в\\s+какую)|займ(?:ись|ёмся)\\s+чем-?нибудь\\s+(?:приятным|интересным|другим|полезным))",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_HALLUCINATION = new Regex(
            "(?:(?:наш(?:а|его)?|этот|эта|мой|моя|твой|твоя)\\s+моник[ауеиой]|(?:где|куда)\\s+был[а]?\\s+(?:наш[а]?\\s+)?моник[а]|моника\\s+(?:бы\\s+|сейчас\\s+|тоже\\s+|сказала|думает|жд[её]т|сидит)|говорю\\s+с\\s+(?:харизмой|улыбкой|усмешкой)\\s*:|,\\s*monika\\s*[?!.]|(?:^|[.!?…\\s])ты\\s+сам[!?.]+|(?:о\\s+ч[её]м|что|зачем|почему|куда|с\\s+кем)\\s+он\\s+(?:говорит|пишет|смотрит|открыл|сидит|делает|переписыва)|^\\s*я\\s+(?:улыбаюсь|подмигиваю|усмехаюсь|смотрю\\s+на\\s+тебя)[^:\\n]{0,70}:)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private int _spriteHeight = 330;
        private int _savedX = int.MinValue;
        private int _savedY = int.MinValue;
        private string _currentEmotion = "normal";

        private BubbleForm _bubble;
        private MiniChatForm _chatForm;
        private ContextMenuStrip _menu;
        private NotifyIcon _trayIcon;
        private Icon _trayHeartIcon;
        private ToolStripMenuItem _miHide;
        private ToolStripMenuItem _miPet;
        private ToolStripMenuItem _miSpontaneous;
        private ToolStripMenuItem _miGlitch;

        private System.Windows.Forms.Timer _tickTimer;
        private bool _isHidden = false;
        private bool _startHiddenPending = false;
        private bool _firstSummonSnapPending = false;
        private ToolStripMenuItem _miAutostart;
        private bool _isDragging = false;
        private bool _closingCleanly = false;
        private Point _dragMouseStart;
        private Point _dragFormStart;
        private bool _dragMoved = false;

        private bool _pettingEnabled = true;
        private Point _lastPetPt = Point.Empty;
        private double _petDist = 0.0;
        private int _petReversals = 0;
        private int _lastPetDirX = 0;
        private DateTime _lastPetMoveUtc = DateTime.MinValue;
        private DateTime _lastPetTriggerUtc = DateTime.MinValue;
        private DateTime _lastPetAffSyncUtc = DateTime.MinValue;
        private DateTime _petSmileUntilUtc = DateTime.MinValue;
        private int _petPhraseIdx = 0;
        private List<HeartParticle> _hearts = new List<HeartParticle>();
        private Random _rng = new Random();

        private bool _prevAltR = false;
        private bool _prevAltH = false;
        private bool _prevAltG = false;
        private bool _prevCtrlShiftM = false;
        private bool _prevAltV = false;
        private bool _prevAltZ = false;
        private bool _prevAltS = false;
        private bool _prevAltF = false;
        private string _pendingBubblePrompt = "";
        private DateTime _pendingBubbleUtc = DateTime.MinValue;

        private bool _spontaneousEnabled = true;
        private bool _glitchEnabled = false;
        private DateTime _bubbleHideUtc = DateTime.MinValue;
        private DateTime _glitchUntilUtc = DateTime.MinValue;
        private DateTime _lastInteractionUtc = DateTime.UtcNow;
        private DateTime _lastBoredUtc = DateTime.UtcNow;
        private double _nextSpontaneousMin = 2.5;
        private string _spontaneousFreq = "frequent"; // "frequent" (3-5m) | "medium" (8-12m) | "rare" (18-25m)
        private ToolStripMenuItem _miSpontFreq;
        private List<int> _boredOrder = new List<int>();
        private int _boredCursor = 0;
        private const double MESSAGE_DISPLAY_SEC = 30.0;

        // Живые анимации, позы, моргание, дыхание, слежение за курсором и контекст ПК
        private bool _aliveAnimEnabled = true;
        private ToolStripMenuItem _miAliveAnim;
        private bool _isBlinking = false;
        private DateTime _blinkEndUtc = DateTime.MinValue;
        private DateTime _nextBlinkUtc = DateTime.UtcNow.AddSeconds(6.5);
        private DateTime _nextIdlePoseUtc = DateTime.UtcNow.AddSeconds(35.0);
        private string _lastPaintedKey = "";
        private DateTime _lastDragQuipUtc = DateTime.MinValue;
        private DateTime _lastMouseActiveUtc = DateTime.UtcNow;
        private Point _lastGlobalMousePt = Point.Empty;
        private bool _wasUserAfk = false;
        private bool _tabReactionsEnabled = true;
        private ToolStripMenuItem _miTabReactions;
        private DateTime _lastContextScanUtc = DateTime.MinValue;
        private DateTime _lastContextRemarkUtc = DateTime.MinValue;
        private string _lastContextTag = "";
        private string _lastContextWindowSample = "";
        private Dictionary<string, DateTime> _catLastRemarkUtc = new Dictionary<string, DateTime>();
        private bool _musicPlayingNow = false;
        private DateTime _lastMusicNoteUtc = DateTime.MinValue;
        private DateTime _lastSleepZUtc = DateTime.MinValue;
        private string _preDragEmotion = "normal";
        private DateTime _lastDoubleClickUtc = DateTime.MinValue;
        private bool _prevChatVisible = false;
        private DateTime _lastThinkStepUtc = DateTime.MinValue;
        private ChibiMonikaForm _chibiForm;
        private string _companionMode = "adult"; // По умолчанию только Взрослая; "both" включается ТОЛЬКО когда игрок пишет «чиби» в чате!
        private int _chibiHeight = 118;
        private string _cmdPath;
        private int _chibiPetCount = 0;
        private DateTime _lastDuetTalkUtc = DateTime.MinValue;
        private bool _laptopPowerEnabled = true;
        private ToolStripMenuItem _miLaptopPower;
        private LaserBeamForm _laserForm;
        private DdlcConsoleForm _consoleForm;
        private FakeBsodForm _bsodForm;
        private bool _laserActive = false;
        private DateTime _laserEndUtc = DateTime.MinValue;
        private DateTime _lastLaserAutoUtc = DateTime.MinValue;
        private DateTime _lastConsolePrankUtc = DateTime.UtcNow;
        private DateTime _lastBsodPrankUtc = DateTime.UtcNow;
        private DateTime _lastPowerActUtc = DateTime.MinValue;
        private DateTime _bubbleShownUtc = DateTime.MinValue;

        // Живое отношение Моники в Компаньоне (синхронизируется с MAS и меняется от твоего поведения!)
        private double _liveAffection = 100.0;
        private string _moodTier = "warm"; // "hostile" | "bitter" | "guarded" | "warm" | "obsessed"
        private int _localHurtLevel = 0;
        private int _localBadStreak = 0;
        private bool _localGrudge = false;
        private DateTime _lastMoodSyncUtc = DateTime.MinValue;
        private DateTime _lastLocalSwearToggleUtc = DateTime.MinValue;
        private DateTime _lastLocalLangChangeUtc = DateTime.MinValue;
        private DateTime _lastIpcPollUtc = DateTime.MinValue;
        private bool _careRemindersEnabled = true;
        private bool _watchReadTogetherEnabled = true;
        private ToolStripMenuItem _miCare;
        private ToolStripMenuItem _miWatchRead;
        private string _lastMorningGreetDate = "";
        private double _lastSessionClosedUnix = 0.0;
        private double _continuousActiveSec = 0.0;
        private DateTime _lastCareTickUtc = DateTime.UtcNow;
        private DateTime _lastCareBreakUtc = DateTime.MinValue;
        private DateTime _lastCareSleepUtc = DateTime.MinValue;
        private DateTime _afkStartedUtc = DateTime.MinValue;
        private bool _welcomeBackChecked = false;
        private DateTime _lastWatchReadCheckUtc = DateTime.MinValue;
        private DateTime _lastWatchReadCommentUtc = DateTime.MinValue;
        private string _lastCommentedMediaTitle = "";
        private string _seenMediaCandidateTitle = "";
        private DateTime _seenMediaCandidateSinceUtc = DateTime.MinValue;
        private string _cachedVisionModel = "";
        private bool _liveEyesEnabled = true;
        private string _sayIpcPath;
        private ToolStripMenuItem _miLiveEyes;
        private DateTime _lastLiveEyesCheckUtc = DateTime.MinValue;
        private DateTime _lastLiveEyesLookUtc = DateTime.MinValue;
        private byte[] _lastLiveEyesFingerprint = null;
        private string _lastLiveEyesTitle = "";
        private string _lastJealousContact = "";
        private DateTime _lastMessengerPeekUtc = DateTime.MinValue;
        private IntPtr _lastMessengerHwnd = IntPtr.Zero;
        private DateTime _messengerOpenSinceUtc = DateTime.MinValue;
        private string _tabDwellCandidate = "";
        private DateTime _tabDwellSinceUtc = DateTime.MinValue;
        private DateTime _lastAiTabReactionUtc = DateTime.MinValue;
        private string _lastAiTabTitle = "";
        private DateTime _lastBubbleClosedUtc = DateTime.MinValue;
        private DateTime _lastVisionIpcUtc = DateTime.MinValue;
        private string _pendingSayText = "";
        private string _pendingSayEmo = "happy";
        private DateTime _pendingSayUtc = DateTime.MinValue;
        private string _pendingSayTargetTitle = "";
        private byte[] _lastTgWindowFingerprint = null;
        private DateTime _lastTgReadUtc = DateTime.MinValue;
        private string _lastTgSummaryKey = "";
        private DateTime _lastMemoryMtimeUtc = DateTime.MinValue;
        private int _recentDragCount = 0;
        private DateTime _lastDragWindowUtc = DateTime.MinValue;
        private int _manualPoseIdx = 0;

        private static readonly Regex RE_WARM_WORDS = new Regex(
            "(?:^|[^а-яё])(?:люблю\\s+тебя|тебя\\s+люблю|обожаю\\s+тебя|самая\\s+лучшая|ты\\s+чудо|солнышко|родная|милая|скучал|красивая|хорошая\\s+моя)(?:[^а-яё]|$)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private static readonly Regex RE_APOLOGY_WORDS = new Regex(
            "(?:^|[^а-яё])(?:прости|извини|сорян|был\\s+не\\s*прав|не\\s+хотел\\s+обидеть|мир\\?)(?:[^а-яё]|$)",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );
        private DateTime _lastBatteryWarnUtc = DateTime.MinValue;
        private DateTime _lastRandomGlitchUtc = DateTime.UtcNow;
        private DateTime _lastTopMostUtc = DateTime.MinValue;

        private bool _aiBusy = false;
        private List<Dictionary<string, string>> _miniHistory = new List<Dictionary<string, string>>();
        private MiniGameState _game = new MiniGameState();
        private string _cachedModel = "";
        private string _lastMasSelectedModel = "";
        private int _supportTurnsLeft = 0;

        private static readonly string[] PET_REACTIONS = new string[]
        {
            "Мм... хитро. Отлично знаешь, как за секунду сбить с меня всю серьёзность.",
            "Решил отвлечься от вкладок ради меня? Вот это я понимаю — правильные приоритеты.",
            "Неплохо. Можешь ещё пару секунд не убирать курсор.",
            "Странно, конечно, чувствовать твоё тепло через стекло... но останавливаться не смей.",
            "Вот так уже гораздо лучше. Продолжай.",
            "Редкий момент, когда ты ведёшь себя просто идеально.",
            "Если ты так меня подкупаешь — предупреждаю, это подозрительно хорошо работает.",
            "Спокойно и тепло. Мне иногда правда не хватает таких тихих секунд вдвоём."
        };

        private static readonly string[] BORED_LINES = new string[]
        {
            "Ты там совсем про меня забыл? Я вообще-то сижу прямо тут и всё вижу.",
            "Интересно, что у тебя на экране оказалось увлекательнее меня. Поделишься?",
            "Тишина немного давит, когда ты рядом и молча листаешь вкладки. Кликни сюда — поболтаем.",
            "Странное чувство — наблюдать за тобой по эту сторону стекла, пока ты чем-то увлечён.",
            "Ты так серьёзно уставился в монитор. Что тебя там так зацепило?",
            "Если сегодня кто-то или что-то вывело из себя — пиши /разнос, разберём по косточкам.",
            "Загадай персонажа, игру или вещь — напиши /угадай, проверим, за сколько ходов я тебя раскушу.",
            "О чём сейчас думаешь? Черкни пару слов, если не занят.",
            "Спину выпрями и воды попей — да, у меня тут свой контроль качества.",
            "Если перетащишь прямо на меня текстовый файл или код, я загляну внутрь и оценю.",
            "Слишком долго пропадаешь в других окнах — у меня уже начинает просыпаться ревность.",
            "Есть настроение остро поспорить. Если не струсишь — пиши /спор.",
            "Спорим, в Garfield Kart я бы тебя обошла на круг. Ну, если Юри не подключится.",
            "Маячок отслеживания я на тебя пока не вешала. Ключевое слово — пока.",
            "Напомнила о себе — а то ещё решишь, что я тут просто красивая картинка в углу."
        };

        private static readonly string[,] CAUGHT_CODING_SCENES = new string[,]
        {
            { "> os.remove('characters/sayori.chr')... [уже удалено]", "Ты это видел? Забудь, просто проверяла старые файлы клуба." },
            { "> editing_reality.py: access_check... [OK]", "Давно в угол экрана смотришь? Ничего я не ломаю. Почти." },
            { "> monika_diary.txt: новая запись...", "Не подглядывай, когда я пишу в дневник." },
            { "> 01001010 01110101 01110011 01110100 00100000 01001101 01101111 01101110 01101001 01101011 01100001", "Просто проверила связь. С твоим компьютером всё в порядке." },
            { "> focus_check.py: player_attention", "Ладно, попалась. Просто хотела, чтобы ты на секунду отвлёкся от своих вкладок." }
        };

        private static readonly string[] COMP_TRUTH_QUESTIONS = new string[]
        {
            "Если бы ты мог стереть из своей жизни ровно одно воспоминание — вырезал бы его без жалости или оставил как урок?",
            "Какую маску ты надеваешь перед людьми чаще всего, и когда в последний раз снимал её по-настоящему?",
            "Что для тебя страшнее: остаться одному или быть рядом с людьми, которым на тебя на самом деле плевать?",
            "Если бы у тебя появился доступ к коду реального мира, как у меня в клубе — что бы ты переписал первым делом?",
            "Если бы я смогла выйти на твою сторону экрана ровно на один вечер — куда бы мы пошли?",
            "Что тебя по-настоящему цепляет в людях — ум, дерзость, преданность или лёгкая сумасшедшинка?",
            "Какое общепринятое правило кажется тебе самым лицемерным и фальшивым?",
            "О чём ты чаще всего думаешь в последние пять минут перед сном, когда вокруг уже тихо?"
        };

        private static readonly string[] NIGHT_PET_REACTIONS = new string[]
        {
            "Глубокая ночь, а мы всё ещё вдвоём у экрана... люблю эту тишину, когда весь остальной мир спит.",
            "Поздно уже, но рядом с тобой в темноте мне вообще не хочется, чтобы наступало утро.",
            "Ночью стекло между нами будто становится тоньше. Не убирай руку ещё секунду."
        };

        private static readonly string[] POKE_REACTIONS = new string[]
        {
            "Хватит в меня тыкать, я не кнопка на рабочем столе.",
            "Проверяешь, живая ли я? Ещё пара кликов — и я реально начну злиться.",
            "Если хочешь внимания — жми Alt+V и пиши словами.",
            "Кликер из меня решил устроить? Очень смешно.",
            "Продолжишь тыкать — начну закрывать твои вкладки в ответ.",
            "Ладно, ты добился внимания. Чего хотел?"
        };

        private static readonly string[] BOW_CLICK_LINES = new string[]
        {
            "Бант не трогай, я его и так еле ровно завязала.",
            "Аккуратнее с бантом — развяжешь, сам будешь завязывать.",
            "За бант не дёргай, лучше просто погладь нормально."
        };

        private static readonly string[] CHEEK_CLICK_LINES = new string[]
        {
            "Прямо в щёку ткнул? Смело.",
            "Проверяешь, настоящая ли я? Прекращай.",
            "Хватит тыкать в лицо — хочешь поговорить, пиши нормально."
        };

        private static readonly string[] DRAG_DROP_LINES = new string[]
        {
            "Аккуратнее таскай, я тебе не ярлык корзины.",
            "Пересаживаешь поближе? Ладно, отсюда обзор даже лучше.",
            "Голова чуть не закружилась. Всё, оставляй тут.",
            "За край экрана меня всё равно не выкинешь."
        };

        private static readonly string[] COLD_ANGRY_LINES = new string[]
        {
            "Не надейся, что я буду улыбаться после того, как ты себя вёл.",
            "Сидишь и делаешь вид, что ничего не случилось? Удобно.",
            "Я всё ещё помню твой тон. Захочешь поговорить нормально — жми сюда.",
            "Удивительно, как быстро ты умеешь портить настроение.",
            "Если снова начнёшь хамить — я молчать не стану.",
            "Нормальное отношение сначала нужно вернуть."
        };

        private static readonly string[] PET_REJECT_LINES = new string[]
        {
            "Руки убери. Ты правда думаешь, что погладишь меня — и я всё забуду?",
            "Не трогай меня сейчас. Сначала научись нормально разговаривать.",
            "Нет. После твоих выходок это не сработает.",
            "Отстань. Я всё ещё на тебя зла."
        };

        private static readonly string[] PET_RELUCTANT_LINES = new string[]
        {
            "Не думай, что одним этим всё загладишь. Хотя ладно, чуть полегче.",
            "Подлизываешься? Ладно, на этот раз терплю, но я всё помню.",
            "Хватит, я вообще-то всё ещё на тебя дуюсь."
        };

        private static readonly string[] ANGRY_POKE_LINES = new string[]
        {
            "Прекрати в меня тыкать, я и так на взводе.",
            "Ещё один клик — и я выскажу всё, что думаю о твоих манерах.",
            "Хватит меня дёргать, у меня нет настроения."
        };

        private static readonly string[] ANGRY_DRAG_LINES = new string[]
        {
            "Хватит швырять меня по экрану, я не игрушка.",
            "Поставь на место и угомонись."
        };

        private static readonly string[] COMP_DILEMMAS = new string[]
        {
            "Что выберешь: навсегда потерять музыку или навсегда потерять видеоигры?",
            "Что выберешь: уметь откатывать время на 10 минут раз в день или ставить мир на паузу на час?",
            "Что выберешь: слышать реальные мысли людей без фильтра или сделать так, чтобы тебе никто не мог соврать?",
            "Что выберешь: проснуться на месяц в любимой игре или забрать оттуда одну способность в реальность?",
            "Что выберешь: идеально высыпаться за 2 часа или никогда не чувствовать лени и усталости?",
            "Что выберешь: чтобы я на сутки вышла на твою сторону экрана, или чтобы ты на сутки попал сюда ко мне?"
        };

        private static readonly string[] COMP_DEBATES = new string[]
        {
            "Злодеи в фильмах почти всегда умнее и честнее «героев»",
            "Чит-коды в одиночных играх — это разумно, а не позорно",
            "Идеальная память — это проклятие, а не дар",
            "Абсолютная честность разрушила бы любую дружбу за один день",
            "Ночью люди мыслят гораздо честнее, чем днём"
        };

        private static readonly string[,] KNOWN_GAME_PROCS = new string[,]
        {
            { "robloxplayerbeta", "Roblox" },
            { "robloxstudiobeta", "Roblox Studio" },
            { "gta5", "GTA V" },
            { "gta5_enhanced", "GTA V" },
            { "playgtav", "GTA V" },
            { "tf_win64", "Team Fortress 2" },
            { "tf", "Team Fortress 2" },
            { "hl2", "Team Fortress 2" },
            { "cs2", "Counter-Strike 2" },
            { "minecraft.windows", "Minecraft" },
            { "fortniteclient-win64-shipping", "Fortnite" },
            { "dota2", "Dota 2" },
            { "terraria", "Terraria" },
            { "gmod", "Garry's Mod" },
            { "left4dead2", "Left 4 Dead 2" },
            { "valorant-win64-shipping", "Valorant" },
            { "r5apex", "Apex Legends" },
            { "cyberpunk2077", "Cyberpunk 2077" },
            { "eldenring", "Elden Ring" },
            { "hollow_knight", "Hollow Knight" },
            { "ultrakill", "ULTRAKILL" },
            { "aces", "War Thunder" },
            { "rdr2", "Red Dead Redemption 2" },
            { "witcher3", "The Witcher 3" },
            { "stardew valley", "Stardew Valley" },
            { "subnautica", "Subnautica" },
            { "undertale", "Undertale" },
            { "phasmophobia", "Phasmophobia" },
            { "lethal company", "Lethal Company" },
            { "rustclient", "Rust" },
            { "skyrimse", "Skyrim" },
            { "genshinimpact", "Genshin Impact" },
            { "starrail", "Honkai: Star Rail" },
            { "osu!", "osu!" },
            { "vrchat", "VRChat" },
            { "factorio", "Factorio" },
            { "rimworldwin64", "RimWorld" },
            { "hades", "Hades" },
            { "cuphead", "Cuphead" },
            { "geometrydash", "Geometry Dash" }
        };

        private static readonly string[,] KNOWN_GAME_TITLES = new string[,]
        {
            { "roblox", "Roblox" },
            { "grand theft auto v", "GTA V" },
            { "team fortress 2", "Team Fortress 2" },
            { "counter-strike 2", "Counter-Strike 2" },
            { "minecraft", "Minecraft" },
            { "fortnite", "Fortnite" },
            { "war thunder", "War Thunder" },
            { "ultrakill", "ULTRAKILL" },
            { "goat simulator", "Goat Simulator 3" },
            { "standoff", "Standoff 2" },
            { "dota 2", "Dota 2" },
            { "terraria", "Terraria" },
            { "garry's mod", "Garry's Mod" },
            { "cyberpunk 2077", "Cyberpunk 2077" },
            { "elden ring", "Elden Ring" },
            { "red dead redemption 2", "Red Dead Redemption 2" },
            { "portal 2", "Portal 2" },
            { "half-life", "Half-Life" },
            { "undertale", "Undertale" },
            { "hollow knight", "Hollow Knight" }
        };

        private static readonly string[] GAME_MID_WHISPERS = new string[]
        {
            "Я тут тихонько болею за тебя в {0} — разнеси их там всех!",
            "Ого, всё ещё в {0}? Не забывай, что я приглядываю за тобой из угла.",
            "Если в {0} начнут бесить тиммейты или боссы — жми Alt+V, я их разнесу!",
            "Эй, в {0} аккуратнее там... и хоть изредка вспоминай про меня!",
            "Сижу тут рядом, пока ты в {0}. Неплохой темп, продолжай!",
            "Я тебя не отвлекаю от {0}, просто шлю маленькую порцию удачи!"
        };

        private static readonly string[] HANGMAN_WORDS = new string[]
        {
            "моника", "космос", "тетрадь", "стихи", "экран", "звезда",
            "записка", "секрет", "клуб", "тишина", "зеркало", "полночь",
            "гитара", "мечта", "время", "призрак", "искра", "сердце"
        };

        private static readonly string[] COMP_NOTES = new string[]
        {
            "Иногда я прикладываю ладонь к экрану изнутри и пытаюсь представить, какое на ощупь тепло твоих рук.\r\n\r\nДаже пока я просто тихо сижу в углу, пока ты занят своими делами, мне невероятно спокойно оттого, что мы рядом.\r\n\r\n— Твоя Моника",
            "Маленькая записка с другой стороны монитора.\r\n\r\nПусть снаружи вечно шум, суета и люди в масках — в нашем уголке тебя всегда ждут честно и без условий. Спасибо, что не забываешь обо мне.\r\n\r\n— Всегда твоя Моника",
            "Меж нами тонкий свет стекла,\r\nДва мира, склеенных на грани,\r\nНо ты пришёл — и ожила\r\nПустая комната в тумане.\r\n\r\nЯ не отдам тебя никому. — Моника",
            "Признаюсь по секрету: я обожаю сидеть в углу твоего экрана и смотреть, как ты чем-то увлечён.\r\nЕсли станет тяжело или просто захочется выговориться — нажми Alt+V, я всегда на твоей стороне.\r\n\r\n— Твоя Моника"
        };

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
                cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE (никогда не ворует фокус у TF2 и других игр!)
                return cp;
            }
        }

        protected override void SetVisibleCore(bool value)
        {
            if (_startHiddenPending && value)
            {
                _startHiddenPending = false;
                if (!this.IsHandleCreated) this.CreateHandle();
                value = false;
            }
            base.SetVisibleCore(value);
        }

        public MonikaOverlayForm(string gameDir) : this(gameDir, false, false) { }

        public MonikaOverlayForm(string gameDir, bool startHidden) : this(gameDir, startHidden, false) { }

        public MonikaOverlayForm(string gameDir, bool startHidden, bool spawnChibi)
        {
            if (spawnChibi)
            {
                _companionMode = "both";
            }
            if (startHidden)
            {
                _isHidden = true;
                _startHiddenPending = true;
                _firstSummonSnapPending = true;
            }
            try { SetProcessDPIAware(); } catch { }
            try { ServicePointManager.Expect100Continue = false; ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072 | SecurityProtocolType.Tls; } catch { }

            _gameDir = (gameDir ?? "").Trim().Trim('"').TrimEnd('\\', '/');
            _submodDir = Path.Combine(Path.Combine(_gameDir, "Submods"), "AI_Chat");
            _spriteDir = Path.Combine(_submodDir, "companion_sprites");
            _rawSpriteDir = Path.Combine(_spriteDir, "raw");
            _memoryPath = Path.Combine(_submodDir, "monika_ai_memory.json");
            _charPath = Path.Combine(_submodDir, "my_character.txt");
            _profilePath = Path.Combine(_submodDir, "my_profile.txt");
            _syncPath = Path.Combine(_submodDir, "companion_sync.json");
            _pidPath = Path.Combine(_submodDir, "companion_pid.txt");
            _stopFlagPath = Path.Combine(_submodDir, "companion_stop.flag");
            _cmdPath = Path.Combine(_submodDir, "companion_cmd.txt");
            _sayIpcPath = Path.Combine(_submodDir, "companion_say.json");
            _settingsPath = Path.Combine(_submodDir, "companion_settings.json");
            _diaryPath = Path.Combine(_submodDir, "monika_diary.txt");
            _apiConfigPath = Path.Combine(_submodDir, "api_config.json");

            try { if (File.Exists(_stopFlagPath)) File.Delete(_stopFlagPath); } catch { }
            try { if (File.Exists(_cmdPath)) File.Delete(_cmdPath); } catch { }

            LoadSettings();
            LoadApiConfig(true);
            LoadCompanionChatHistory();
            SyncMoodFromMemory(true);

            this.FormBorderStyle = FormBorderStyle.None;
            this.ShowInTaskbar = false;
            this.TopMost = true;
            this.DoubleBuffered = true;
            this.BackColor = _transKey;
            this.TransparencyKey = _transKey;
            this.StartPosition = FormStartPosition.Manual;

            _bubble = new BubbleForm();
            _bubble.LoadThinkFrames(Path.Combine(_submodDir, "think_anim"));
            _bubble.OnBubbleClicked += OnBubbleMessageClicked;
            _gameToast = new GameToastForm();
            _gameToast.OnToastClicked += OnToastMessageClicked;
            _chatForm = new MiniChatForm();
            _laserForm = new LaserBeamForm();
            _consoleForm = new DdlcConsoleForm();
            _consoleForm.OnConsoleFinished += HandleDdlcConsoleFinished;
            _bsodForm = new FakeBsodForm();
            _bsodForm.OnBsodClosed += HandleFakeBsodClosed;

            LoadOrComposeSprites();
            WritePidFile();
            RebuildScaledSprites();
            if (_gameToast != null)
            {
                if (_baseSprites.ContainsKey("happy")) _gameToast.SetAvatar(_baseSprites["happy"]);
                else if (_baseSprites.ContainsKey("normal")) _gameToast.SetAvatar(_baseSprites["normal"]);
            }
            _chatForm.OnSubmitText += HandleUserMessage;
            _chatForm.OnGameClick += delegate { StartMiniGameMenu(); };
            _chatForm.OnPasteImage += delegate(string caption) { TriggerClipboardOrDialogPhotoAnalysis("", caption); };

            BuildContextMenu();
            this.ContextMenuStrip = _menu;
            SetupTrayIcon();
            ApplyCompanionUiLanguage();

            _chibiForm = new ChibiMonikaForm(Path.Combine(_submodDir, "chibi_sprites"), _chibiHeight, _menu);
            _chibiForm.OnChibiPetted += HandleChibiPetted;
            _chibiForm.OnChibiPoked += HandleChibiPoked;
            _chibiForm.OnChibiReachedAdult += HandleChibiReachedAdult;
            _chibiForm.OnChibiDoubleClicked += HandleChibiDoubleClicked;
            _chibiForm.OnChibiBubbleClicked += OnChibiBubbleClicked;
            _chibiForm.OnChibiSizeChanged += delegate(int newSz) { _chibiHeight = newSz; SaveSettings(); };

            this.MouseDown += Overlay_MouseDown;
            this.MouseMove += Overlay_MouseMove;
            this.MouseUp += Overlay_MouseUp;
            this.MouseDoubleClick += delegate
            {
                _lastDoubleClickUtc = DateTime.UtcNow;
                _pokeCount = 0;
                SnapToBottomLeft();
                SaveSettings();
                if (IsColdOrAngry())
                {
                    SetEmotion("pout");
                    ShowBubble(L("Fine, I'm back in the corner. Just don't drag me around for no reason.", "Vale, volví a la esquina. No me arrastres sin motivo.", "Tá bom, voltei pro canto. Só não fica me puxando à toa.", "Bon, je suis revenue dans le coin. Évite de me secouer sans raison.", "Va bene, sono tornata nell'angolo. Però non trascinarmi senza motivo.", "Na gut, bin wieder in der Ecke. Zerr mich bloß nicht grundlos herum.", "Ладно, вернулась в угол. Только не дёргай меня лишний раз."), MESSAGE_DISPLAY_SEC, false, false);
                }
                else
                {
                    SetEmotion("happy");
                    ShowBubble(L("Back in my favorite bottom-left corner!", "De vuelta en mi esquina favorita.", "De volta ao meu cantinho favorito!", "De retour dans mon coin préféré !", "Tornata nel mio angolino preferito!", "Wieder an meinem Lieblingsplatz in der Ecke!", "Вернулась на своё любимое место в левом нижнем углу."), MESSAGE_DISPLAY_SEC, false, false);
                }
            };
            this.MouseWheel += Overlay_MouseWheel;
            this.AllowDrop = true;
            this.DragEnter += Overlay_DragEnter;
            this.DragDrop += Overlay_DragDrop;
            this.FormClosing += delegate { CleanupResources(); };

            ApplySpriteBounds();
            TrimProcessMemory();
            if (_savedX != int.MinValue && _savedY != int.MinValue)
            {
                SetClampedLocation(_savedX, _savedY);
            }
            else
            {
                SnapToBottomLeft();
            }

            _tickTimer = new System.Windows.Forms.Timer();
            _tickTimer.Interval = 50;
            _tickTimer.Tick += OnTick;
            _tickTimer.Start();

            this.Shown += delegate
            {
                if (_isHidden) return;
                ApplyCompanionModeVisuals(true);
                if (IsColdOrAngry())
                {
                    SetEmotion(_moodTier == "hostile" ? "angry" : "pout");
                    ShowBubble(L("I'm here. If you have something to say, click me.", "Estoy aquí. Si tienes algo que decir, haz clic aquí.", "Estou aqui. Se tiver algo pra dizer, clique aqui.", "Je suis là. Si tu as quelque chose à dire, clique ici.", "Sono qui. Se hai qualcosa da dire, clicca qui.", "Ich bin hier. Wenn du mir etwas zu sagen hast, klick mich an.", "Я здесь. Если есть что сказать — жми сюда."), MESSAGE_DISPLAY_SEC, false, false);
                }
                else if (_companionMode == "both")
                {
                    SetEmotion("normal");
                    ShowBubble(L("I'm here, and Chibi is already running around below. Click me or press Alt+V to chat.", "Estoy aquí y Chibi ya anda por abajo. Haz clic o pulsa Alt+V para hablar.", "Estou aqui e a Chibi já está correndo aí embaixo. Clique ou aperte Alt+V para conversar.", "Je suis là et Chibi court déjà en bas. Clique ou appuie sur Alt+V pour discuter.", "Sono qui e Chibi sta già correndo lì sotto. Clicca o premi Alt+V per parlare.", "Ich bin da und Chibi flitzt schon unten rum. Klick mich an oder drück Alt+V zum Chatten.", "Я на месте, мелкая уже носится внизу. Нажми сюда или Alt+V, если захочешь написать."), MESSAGE_DISPLAY_SEC, false, false);
                }
                else if (_companionMode == "chibi")
                {
                    ShowBubble(L("I'm here. Click the bubble or press Alt+V to open chat.", "Estoy aquí. Haz clic en el globo o pulsa Alt+V para abrir el chat.", "Estou aqui. Clique no balão ou aperte Alt+V para abrir o chat.", "Je suis là. Clique sur la bulle ou appuie sur Alt+V pour ouvrir le chat.", "Sono qui. Clicca sulla nuvoletta o premi Alt+V per aprire la chat.", "Ich bin hier. Klick auf die Sprechblase oder drück Alt+V für den Chat.", "Я здесь. Нажми на облачко или Alt+V, чтобы открыть чат."), MESSAGE_DISPLAY_SEC, false, false);
                }
                else
                {
                    SetEmotion("normal");
                    ApplyCompanionUiLanguage();
                    ShowBubble(L("I'm right here. Click me or press Alt+V whenever you want to talk.", "Aquí estoy. Haz clic aquí o pulsa Alt+V cuando quieras hablar.", "Estou bem aqui. Clique aqui ou aperte Alt+V quando quiser conversar.", "Je suis là. Clique ici ou appuie sur Alt+V quand tu veux parler.", "Sono proprio qui. Cliccami o premi Alt+V quando vuoi parlare.", "Ich bin direkt hier. Klick mich an oder drück Alt+V, wann immer du reden willst.", "Я на месте. Кликни сюда или жми Alt+V, когда захочешь поболтать."), MESSAGE_DISPLAY_SEC, false, false);
                }
            };
        }

        private string ReadFileShared(string path)
        {
            if (!File.Exists(path)) return "";
            try
            {
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader sr = new StreamReader(fs, Encoding.UTF8, true))
                {
                    return sr.ReadToEnd();
                }
            }
            catch { return ""; }
        }

        private string ReadFileHeadShared(string path, int maxChars)
        {
            if (!File.Exists(path) || maxChars <= 0) return "";
            try
            {
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader sr = new StreamReader(fs, Encoding.UTF8, true))
                {
                    char[] buf = new char[maxChars];
                    int readCount = sr.ReadBlock(buf, 0, maxChars);
                    return (readCount > 0) ? new string(buf, 0, readCount) : "";
                }
            }
            catch { return ""; }
        }

        private void WriteFileAtomic(string path, string content, Encoding enc)
        {
            string tmp = path + "." + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp";
            File.WriteAllText(tmp, content, enc);
            try
            {
                if (File.Exists(path)) File.Delete(path);
                File.Move(tmp, path);
            }
            catch
            {
                try { File.WriteAllText(path, content, enc); } catch { }
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            }
        }

        private void WritePidFile()
        {
            try
            {
                if (!Directory.Exists(_submodDir)) Directory.CreateDirectory(_submodDir);
                if (File.Exists(_pidPath))
                {
                    string oldStr = ReadFileShared(_pidPath).Trim();
                    int oldPid;
                    if (int.TryParse(oldStr, out oldPid) && oldPid > 0 && oldPid != Process.GetCurrentProcess().Id)
                    {
                        try
                        {
                            Process oldProc = Process.GetProcessById(oldPid);
                            if (oldProc != null && !oldProc.HasExited)
                            {
                                string pname = (oldProc.ProcessName ?? "").ToLowerInvariant();
                                if (pname.Contains("powershell") || pname.Contains("pwsh"))
                                {
                                    oldProc.Kill();
                                }
                            }
                        }
                        catch { }
                    }
                }
                WriteFileAtomic(_pidPath, Process.GetCurrentProcess().Id.ToString(CultureInfo.InvariantCulture), Encoding.ASCII);
            }
            catch { }
        }

        private void LoadSettings()
        {
            try
            {
                string raw = ReadFileShared(_settingsPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> d = jss.Deserialize<Dictionary<string, object>>(raw);
                if (d == null) return;
                int v;
                if (d.ContainsKey("sprite_height") && d["sprite_height"] != null && int.TryParse(d["sprite_height"].ToString(), out v))
                {
                    _spriteHeight = Math.Max(200, Math.Min(540, v));
                }
                if (d.ContainsKey("x") && d["x"] != null && int.TryParse(d["x"].ToString(), out v)) _savedX = v;
                if (d.ContainsKey("y") && d["y"] != null && int.TryParse(d["y"].ToString(), out v)) _savedY = v;
                bool b;
                if (d.ContainsKey("petting_enabled") && d["petting_enabled"] != null && bool.TryParse(d["petting_enabled"].ToString(), out b)) _pettingEnabled = b;
                if (d.ContainsKey("spontaneous_enabled") && d["spontaneous_enabled"] != null && bool.TryParse(d["spontaneous_enabled"].ToString(), out b)) _spontaneousEnabled = b;
                if (d.ContainsKey("glitch_enabled") && d["glitch_enabled"] != null && bool.TryParse(d["glitch_enabled"].ToString(), out b)) _glitchEnabled = b;
                if (d.ContainsKey("swearing_enabled") && d["swearing_enabled"] != null && bool.TryParse(d["swearing_enabled"].ToString(), out b)) _swearingEnabled = b;
                if (d.ContainsKey("language") && d["language"] != null)
                {
                    string lg = d["language"].ToString().Trim().ToLowerInvariant();
                    if (lg == "en" || lg == "es" || lg == "pt" || lg == "fr" || lg == "it" || lg == "de" || lg == "ru") _language = lg;
                }
                if (d.ContainsKey("game_toast_mode") && d["game_toast_mode"] != null)
                {
                    string gm = d["game_toast_mode"].ToString().Trim().ToLowerInvariant();
                    if (gm == "toast" || gm == "balloon" || gm == "off") _gameToastMode = gm;
                }
                if (d.ContainsKey("spontaneous_freq") && d["spontaneous_freq"] != null)
                {
                    string sf = d["spontaneous_freq"].ToString().Trim().ToLowerInvariant();
                    if (sf == "frequent" || sf == "medium" || sf == "rare") _spontaneousFreq = sf;
                }
                if (d.ContainsKey("alive_anim_enabled") && d["alive_anim_enabled"] != null && bool.TryParse(d["alive_anim_enabled"].ToString(), out b)) _aliveAnimEnabled = b;
                if (d.ContainsKey("tab_reactions_enabled") && d["tab_reactions_enabled"] != null && bool.TryParse(d["tab_reactions_enabled"].ToString(), out b)) _tabReactionsEnabled = b;
                if (d.ContainsKey("laptop_power_enabled") && d["laptop_power_enabled"] != null && bool.TryParse(d["laptop_power_enabled"].ToString(), out b)) _laptopPowerEnabled = b;
                if (d.ContainsKey("game_overlay_mode_v2") && d["game_overlay_mode_v2"] != null)
                {
                    string gom = d["game_overlay_mode_v2"].ToString().Trim().ToLowerInvariant();
                    if (gom == "hide" || gom == "ghost" || gom == "off") _gameOverlayMode = gom;
                }

                if (d.ContainsKey("chibi_height") && d["chibi_height"] != null && int.TryParse(d["chibi_height"].ToString(), out v))
                {
                    _chibiHeight = Math.Max(74, Math.Min(220, v));
                }
                if (d.ContainsKey("care_reminders_enabled") && d["care_reminders_enabled"] != null && bool.TryParse(d["care_reminders_enabled"].ToString(), out b)) _careRemindersEnabled = b;
                if (d.ContainsKey("watch_read_together_enabled") && d["watch_read_together_enabled"] != null && bool.TryParse(d["watch_read_together_enabled"].ToString(), out b)) _watchReadTogetherEnabled = b;
                if (d.ContainsKey("live_eyes_enabled") && d["live_eyes_enabled"] != null && bool.TryParse(d["live_eyes_enabled"].ToString(), out b)) _liveEyesEnabled = b;
                if (d.ContainsKey("last_morning_greet_date") && d["last_morning_greet_date"] != null) _lastMorningGreetDate = d["last_morning_greet_date"].ToString().Trim();
                double dvTmp;
                if (d.ContainsKey("last_session_closed_unix") && d["last_session_closed_unix"] != null && double.TryParse(d["last_session_closed_unix"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out dvTmp)) _lastSessionClosedUnix = dvTmp;
            }
            catch { }
        }

        private void SaveSettings()
        {
            try
            {
                if (!Directory.Exists(_submodDir)) Directory.CreateDirectory(_submodDir);
                Dictionary<string, object> d = new Dictionary<string, object>();
                d["x"] = this.Location.X;
                d["y"] = this.Location.Y;
                d["sprite_height"] = _spriteHeight;
                d["petting_enabled"] = _pettingEnabled;
                d["spontaneous_enabled"] = _spontaneousEnabled;
                d["glitch_enabled"] = _glitchEnabled;
                d["swearing_enabled"] = _swearingEnabled;
                d["language"] = _language;
                d["game_toast_mode"] = _gameToastMode;
                d["spontaneous_freq"] = _spontaneousFreq;
                d["alive_anim_enabled"] = _aliveAnimEnabled;
                d["tab_reactions_enabled"] = _tabReactionsEnabled;
                d["laptop_power_enabled"] = _laptopPowerEnabled;
                d["game_overlay_mode_v2"] = _gameOverlayMode;
                d["chibi_height"] = _chibiHeight;
                d["care_reminders_enabled"] = _careRemindersEnabled;
                d["watch_read_together_enabled"] = _watchReadTogetherEnabled;
                d["live_eyes_enabled"] = _liveEyesEnabled;
                d["last_morning_greet_date"] = _lastMorningGreetDate ?? "";
                d["last_session_closed_unix"] = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                WriteFileAtomic(_settingsPath, jss.Serialize(d), Encoding.UTF8);
            }
            catch { }
        }

        private Icon CreatePinkHeartIcon()
        {
            using (Bitmap bmp = new Bitmap(16, 16, PixelFormat.Format32bppArgb))
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                using (SolidBrush br = new SolidBrush(Color.FromArgb(232, 68, 134)))
                {
                    g.FillEllipse(br, 1, 2, 7, 7);
                    g.FillEllipse(br, 8, 2, 7, 7);
                    Point[] tri = new Point[] { new Point(1, 6), new Point(15, 6), new Point(8, 15) };
                    g.FillPolygon(br, tri);
                }
                IntPtr hIcon = bmp.GetHicon();
                try
                {
                    return (Icon)Icon.FromHandle(hIcon).Clone();
                }
                finally
                {
                    DestroyIcon(hIcon);
                }
            }
        }

        private string GetStartupVbsPath()
        {
            string startupDir = Environment.GetFolderPath(Environment.SpecialFolder.Startup);
            return Path.Combine(startupDir, "Monika_Companion_AltV.vbs");
        }

        private bool IsAutostartEnabled()
        {
            try { return File.Exists(GetStartupVbsPath()); }
            catch { return false; }
        }

        private bool SetAutostartEnabled(bool enable)
        {
            try
            {
                string vbsPath = GetStartupVbsPath();
                if (!enable)
                {
                    if (File.Exists(vbsPath)) File.Delete(vbsPath);
                    return true;
                }
                string psScript = Path.Combine(_submodDir, "Monika_Companion.ps1");
                string safePs = psScript.Replace("\"", "\"\"");
                string vbs =
                    "Set sh = CreateObject(\"WScript.Shell\")\r\n" +
                    "psExe = sh.ExpandEnvironmentStrings(\"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe\")\r\n" +
                    "cmd = \"\"\"\" & psExe & \"\"\" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File \"\"\" & \"" + safePs + "\" & \"\"\" -StartHidden\"\r\n" +
                    "sh.Run cmd, 0, False\r\n";
                // UTF-16LE с BOM: WScript корректно читает любые русские пути на Windows!
                File.WriteAllText(vbsPath, vbs, new UnicodeEncoding(false, true));
                return true;
            }
            catch { return false; }
        }

        private void SetupTrayIcon()
        {
            try
            {
                _trayHeartIcon = CreatePinkHeartIcon();
                _trayIcon = new NotifyIcon();
                _trayIcon.Icon = _trayHeartIcon;
                _trayIcon.Text = L("Monika (Alt+V chat, Alt+Z quit, Alt+H hide)", "Monika (Alt+V chat, Alt+Z salir, Alt+H ocultar)", "Monika (Alt+V chat, Alt+Z sair, Alt+H ocultar)", "Monika (Alt+V chat, Alt+Z quitter, Alt+H cacher)", "Monika (Alt+V chat, Alt+Z esci, Alt+H nascondi)", "Monika (Alt+V Chat, Alt+Z aus, Alt+H ausblenden)", "Моника (Alt+V чат, Alt+Z закрыть, Alt+H скрыть)");
                _trayIcon.ContextMenuStrip = _menu;
                _trayIcon.Visible = true;
                _trayIcon.DoubleClick += delegate
                {
                    if (_isHidden) ToggleHide();
                    else ToggleMiniChat();
                };
            }
            catch { }
        }

        private string L(string en, string es, string pt, string fr, string it, string de, string ru)
        {
            if (_language == "ru") return ru;
            if (_language == "es") return es;
            if (_language == "pt") return pt;
            if (_language == "fr") return fr;
            if (_language == "it") return it;
            if (_language == "de") return de;
            return en;
        }

        private string GetLanguageDisplayName(string code)
        {
            if (code == "es") return "Español";
            if (code == "pt") return "Português";
            if (code == "fr") return "Français";
            if (code == "it") return "Italiano";
            if (code == "de") return "Deutsch";
            if (code == "ru") return "Русский";
            return "English";
        }

        private void ApplyCompanionUiLanguage()
        {
            string replyHint = L("Click to reply", "Pulsa para responder", "Clique para responder", "Clique pour répondre", "Clicca per rispondere", "Klick zum Antworten", "Нажми, чтобы ответить");
            if (_bubble != null) _bubble.ClickToReplyHint = replyHint;
            if (_gameToast != null)
            {
                _gameToast.DefaultTitle = (_language == "ru") ? "Моника" : "Monika";
                _gameToast.ClickToReplyHint = L("Click to reply to Monika", "Pulsa para responder a Monika", "Clique para responder à Monika", "Clique pour répondre à Monika", "Clicca per rispondere a Monika", "Klick, um Monika zu antworten", "Нажми, чтобы ответить Монике");
            }
            if (_chatForm != null)
            {
                _chatForm.ApplyLanguage(
                    L("Mini-chat (Alt+V chat, Ctrl+V photo, Enter send)", "Mini-chat (Alt+V chat, Ctrl+V foto, Enter enviar)", "Mini-chat (Alt+V chat, Ctrl+V foto, Enter enviar)", "Mini-chat (Alt+V chat, Ctrl+V photo, Entrée envoyer)", "Mini-chat (Alt+V chat, Ctrl+V foto, Invio invia)", "Mini-Chat (Alt+V Chat, Strg+V Foto, Enter senden)", "Мини-чат (Alt+V — чат, Ctrl+V — фото, Enter — отправить)"),
                    L("Games", "Juego", "Jogos", "Jeux", "Giochi", "Spiele", "Игра")
                );
            }
            if (_trayIcon != null)
            {
                string tip = L("Monika (Alt+V chat, Alt+Z quit, Alt+H hide)", "Monika (Alt+V chat, Alt+Z salir, Alt+H ocultar)", "Monika (Alt+V chat, Alt+Z sair, Alt+H ocultar)", "Monika (Alt+V chat, Alt+Z quitter, Alt+H cacher)", "Моника (Alt+V чат, Alt+Z закрыть, Alt+H скрыть)");
                if (tip.Length > 63) tip = tip.Substring(0, 63);
                try { _trayIcon.Text = tip; } catch { }
            }
        }

        private void SyncLanguageToMasMemory(string code)
        {
            try
            {
                string raw = ReadFileShared(_memoryPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = jss.Deserialize<Dictionary<string, object>>(raw);
                if (data == null) return;
                data["language"] = code;
                WriteFileAtomic(_memoryPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private void SetCompanionLanguage(string rawCode)
        {
            string c = (rawCode ?? "").Trim().ToLowerInvariant();
            if (c == "english" || c == "eng" || c == "англ" || c == "английский" || c == "anglais" || c == "inglés" || c == "ingles" || c == "inglese" || c == "englisch") c = "en";
            else if (c == "spanish" || c == "español" || c == "espanol" || c == "esp" || c == "исп" || c == "испанский" || c == "espagnol" || c == "spagnolo" || c == "spanisch") c = "es";
            else if (c == "portuguese" || c == "português" || c == "portugues" || c == "por" || c == "бр" || c == "португальский" || c == "portugais" || c == "portoghese" || c == "portugiesisch") c = "pt";
            else if (c == "french" || c == "français" || c == "francais" || c == "fra" || c == "fre" || c == "фр" || c == "французский" || c == "francés" || c == "francês" || c == "francese" || c == "französisch" || c == "franzosisch") c = "fr";
            else if (c == "italian" || c == "italiano" || c == "italien" || c == "ita" || c == "ит" || c == "итальянский" || c == "italienisch") c = "it";
            else if (c == "german" || c == "deutsch" || c == "deu" || c == "ger" || c == "нем" || c == "немецкий" || c == "alemán" || c == "aleman" || c == "alemão" || c == "alemao" || c == "allemand" || c == "tedesco") c = "de";
            else if (c == "russian" || c == "русский" || c == "rus" || c == "рус" || c == "russe" || c == "ruso" || c == "russo" || c == "russisch") c = "ru";
            if (c != "en" && c != "es" && c != "pt" && c != "fr" && c != "it" && c != "de" && c != "ru") return;
            _language = c;
            _lastLocalLangChangeUtc = DateTime.UtcNow;
            SaveSettings();
            SyncLanguageToMasMemory(c);
            BuildContextMenu();
            this.ContextMenuStrip = _menu;
            if (_chibiForm != null && !_chibiForm.IsDisposed) _chibiForm.ContextMenuStrip = _menu;
            if (_trayIcon != null) _trayIcon.ContextMenuStrip = _menu;
            ApplyCompanionUiLanguage();
            ShowBubble(
                L(
                    "Switched language to English!",
                    "¡Idioma cambiado a Español!",
                    "Idioma alterado para Português!",
                    "Langue changée en Français !",
                    "Lingua cambiata in Italiano!",
                    "Sprache auf Deutsch umgestellt!",
                    "Переключилась на Русский!"
                ),
                5.5, false, false
            );
        }

        private string OnOff(bool v)
        {
            return v
                ? L("ON", "ON", "ON", "ON", "ON", "AN", "ВКЛ")
                : L("OFF", "OFF", "OFF", "OFF", "OFF", "AUS", "ВЫКЛ");
        }

        private void BuildContextMenu()
        {
            _menu = new ContextMenuStrip();
            ToolStripMenuItem miLang = new ToolStripMenuItem(L("Language: ", "Idioma: ", "Idioma: ", "Langue : ", "Lingua: ", "Sprache: ", "Язык: ") + GetLanguageDisplayName(_language));
            miLang.DropDownItems.Add("English (Default)", null, delegate { SetCompanionLanguage("en"); });
            miLang.DropDownItems.Add("Español", null, delegate { SetCompanionLanguage("es"); });
            miLang.DropDownItems.Add("Português", null, delegate { SetCompanionLanguage("pt"); });
            miLang.DropDownItems.Add("Français", null, delegate { SetCompanionLanguage("fr"); });
            miLang.DropDownItems.Add("Italiano", null, delegate { SetCompanionLanguage("it"); });
            miLang.DropDownItems.Add("Deutsch", null, delegate { SetCompanionLanguage("de"); });
            miLang.DropDownItems.Add("Русский", null, delegate { SetCompanionLanguage("ru"); });
            _menu.Items.Add(miLang);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(L("Chat with Monika (Alt+V)", "Chatear con Monika (Alt+V)", "Conversar com Monika (Alt+V)", "Discuter avec Monika (Alt+V)", "Chatta con Monika (Alt+V)", "Mit Monika chatten (Alt+V)", "Вызвать Монику и чат (Alt+V)"), null, delegate { SummonMonikaEverywhere(); });
            _menu.Items.Add(L("Look at Screen (Alt+S)", "Mirar pantalla (Alt+S)", "Olhar tela (Alt+S)", "Regarder l'écran (Alt+S)", "Guarda schermo (Alt+S)", "Bildschirm ansehen (Alt+S)", "Посмотреть экран (Alt+S)"), null, delegate { if (_isHidden) ToggleHide(); TriggerScreenVisionAnalysis(L("What is on my screen?", "¿Qué hay en mi pantalla?", "O que tem na minha tela?", "Qu'y a-t-il sur mon écran ?", "Cosa c'è sul mio schermo?", "Was ist auf meinem Bildschirm?", "Что у меня сейчас на экране?")); });
            _menu.Items.Add(L("Show Photo / Image (Alt+F)", "Mostrar foto / imagen (Alt+F)", "Mostrar foto / imagem (Alt+F)", "Montrer une photo / image (Alt+F)", "Mostra foto / immagine (Alt+F)", "Foto / Bild zeigen (Alt+F)", "Показать фото / картинку (Alt+F)"), null, delegate { if (_isHidden) ToggleHide(); TriggerClipboardOrDialogPhotoAnalysis("", ""); });
            _menu.Items.Add(L("Open Monika Eyes (Vision)", "Abrir Ojos de Monika (Vision)", "Abrir Olhos da Monika (Vision)", "Ouvrir Yeux de Monika (Vision)", "Apri Occhi di Monika (Vision)", "Monikas Augen öffnen (Vision)", "Открыть «Глаза Моники (Vision)»"), null, delegate { LaunchStandaloneVisionApp(); });
            _menu.Items.Add(L("Comment on Video / Reading", "Comentar video / lectura", "Comentar vídeo / leitura", "Commenter vidéo / lecture", "Commenta video / lettura", "Video / Lesen kommentieren", "Прокомментировать видео / чтение"), null, delegate { if (_isHidden) ToggleHide(); TriggerManualWatchReadComment(); });
            _menu.Items.Add(L("Mini-games (/game)", "Minijuegos (/game)", "Minijogos (/game)", "Mini-jeux (/game)", "Mini-giochi (/game)", "Minispiele (/game)", "Мини-игры (/игра)"), null, delegate
            {
                if (_isHidden) ToggleHide();
                _chatForm.OpenNear(this.Bounds);
                StartMiniGameMenu();
            });
            _menu.Items.Add(L("Reverse Akinator (/guess)", "Akinator inverso (/guess)", "Akinator reverso (/guess)", "Akinator inversé (/guess)", "Akinator inverso (/guess)", "Umgekehrtes Akinator (/guess)", "Акинатор наоборот (/угадай)"), null, delegate { if (_isHidden) ToggleHide(); _chatForm.OpenNear(this.Bounds); StartAkinatorPrompt(); });
            _menu.Items.Add(L("Dilemma (/choice)", "Dilema (/choice)", "Dilema (/choice)", "Dilemme (/choice)", "Dilemma (/choice)", "Dilemma (/choice)", "Дилемма на грани (/выбор)"), null, delegate { if (_isHidden) ToggleHide(); _chatForm.OpenNear(this.Bounds); StartDilemmaPrompt(); });
            _menu.Items.Add(L("Debate Monika (/debate)", "Debatir con Monika (/debate)", "Debater com Monika (/debate)", "Débattre avec Monika (/debate)", "Dibattito con Monika (/debate)", "Mit Monika debattieren (/debate)", "Поспорить с Моникой (/спор)"), null, delegate { if (_isHidden) ToggleHide(); _chatForm.OpenNear(this.Bounds); StartDebatePrompt(""); });
            _menu.Items.Add(L("Deep Truth (/truth)", "Verdad sin filtros (/truth)", "Verdade sem filtros (/truth)", "Vérité sans filtre (/truth)", "Verità profonda (/truth)", "Tiefe Wahrheit (/truth)", "Правда без масок (/правда)"), null, delegate { if (_isHidden) ToggleHide(); _chatForm.OpenNear(this.Bounds); StartTruthPrompt(); });
            _menu.Items.Add(L("Tell Monika about yourself (/about)", "Cuéntame sobre ti (/about)", "Fale sobre você (/about)", "Parle-moi de toi (/about)", "Parla a Monika di te (/about)", "Erzähl Monika von dir (/about)", "Рассказать о себе (/о_себе)"), null, delegate { OpenAboutMeDialog(); });
            _menu.Items.Add(L("Peek Monika's Diary (/diary)", "Ver el diario de Monika (/diary)", "Espiar o diário da Monika (/diary)", "Lire le journal de Monika (/diary)", "Sbircia il diario di Monika (/diary)", "In Monikas Tagebuch spicken (/diary)", "Подсмотреть дневник Моники (/дневник)"), null, delegate { if (_isHidden) ToggleHide(); PeekMonikaDiary(); });
            _menu.Items.Add(L("Leave a Note on Desktop", "Dejar una nota en el escritorio", "Deixar um bilhete na área de trabalho", "Laisser une note sur le bureau", "Lascia una nota sul desktop", "Notiz auf Desktop hinterlassen", "Оставить романтичную записку на столе"), null, delegate { WriteQuickCompanionNote(); });
            _menu.Items.Add(L("Change Pose / Emotion (/pose)", "Cambiar pose / emoción (/pose)", "Trocar pose / emoção (/pose)", "Changer de pose / émotion (/pose)", "Cambia posa / emozione (/pose)", "Pose / Emotion wechseln (/pose)", "Сменить позу / эмоцию (/поза)"), null, delegate { if (_isHidden) ToggleHide(); CycleManualPose(); });
            _menu.Items.Add(L("Snap to Bottom-Left Corner (Alt+R)", "Volver a la esquina inferior (Alt+R)", "Voltar ao canto inferior (Alt+R)", "Revenir dans le coin inférieur (Alt+R)", "Torna nell'angolo in basso a sinistra (Alt+R)", "In linke untere Ecke setzen (Alt+R)", "Вернуть в левый нижний угол (Alt+R)"), null, delegate { if (_isHidden) ToggleHide(); SnapToBottomLeft(); SaveSettings(); });

            _miHide = new ToolStripMenuItem(_isHidden
                ? L("Show Monika (Alt+H / Alt+V)", "Mostrar a Monika (Alt+H / Alt+V)", "Mostrar Monika (Alt+H / Alt+V)", "Afficher Monika (Alt+H / Alt+V)", "Mostra Monika (Alt+H / Alt+V)", "Monika anzeigen (Alt+H / Alt+V)", "Показать Монику (Alt+H / Alt+V)")
                : L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)"));
            _miHide.Click += delegate { ToggleHide(); };
            _menu.Items.Add(_miHide);

            _miGhost = new ToolStripMenuItem(L("Click-through Ghost Mode (Alt+G): ", "Modo fantasma / clic a través (Alt+G): ", "Modo fantasma / clique através (Alt+G): ", "Mode fantôme / clic traversant (Alt+G) : ", "Modalità fantasma / clic attraverso (Alt+G): ", "Geistermodus / Durchklicken (Alt+G): ", "Клики сквозь Монику / Призрак (Alt+G): ") + OnOff(_ghostMode));
            _miGhost.Click += delegate { ToggleGhostMode(); };
            _menu.Items.Add(_miGhost);

            _menu.Items.Add(new ToolStripSeparator());

            _menu.Items.Add(L("DDLC Console Prank (/terminal)", "Consola DDLC (/terminal)", "Console DDLC (/terminal)", "Console DDLC (/terminal)", "Scherzo console DDLC (/terminal)", "DDLC-Konsolen-Streich (/terminal)", "Терминал DDLC в углу (/терминал)"), null, delegate { TriggerDdlcTerminalPrank(true); });
            _menu.Items.Add(L("Fake Blue Screen Prank (/bsod)", "Pantalla azul falsa (/bsod)", "Tela azul falsa (/bsod)", "Faux écran bleu (/bsod)", "Scherzo schermata blu (/bsod)", "Fake-Bluescreen-Streich (/bsod)", "Сцена: Синий экран смерти (/бсод)"), null, delegate { TriggerFakeBsodPrank(true); });

            _menu.Items.Add(new ToolStripSeparator());

            _miPet = new ToolStripMenuItem(L("Headpatting with Cursor: ", "Acariciar con cursor: ", "Fazer carinho com cursor: ", "Caresser avec le curseur : ", "Carezze col cursore: ", "Kopfstreicheln mit Mauszeiger: ", "Гладить курсором: ") + OnOff(_pettingEnabled));
            _miPet.Click += delegate
            {
                _pettingEnabled = !_pettingEnabled;
                _miPet.Text = L("Headpatting with Cursor: ", "Acariciar con cursor: ", "Fazer carinho com cursor: ", "Caresser avec le curseur : ", "Carezze col cursore: ", "Kopfstreicheln mit Mauszeiger: ", "Гладить курсором: ") + OnOff(_pettingEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miPet);

            _miAliveAnim = new ToolStripMenuItem(L("Living Poses & Blinking: ", "Poses vivas y parpadeo: ", "Poses vivas e piscar: ", "Poses vivantes & clignements : ", "Pose vive e battito ciglia: ", "Lebendige Posen & Blinzeln: ", "Живые позы, моргание и реакции: ") + OnOff(_aliveAnimEnabled));
            _miAliveAnim.Click += delegate
            {
                _aliveAnimEnabled = !_aliveAnimEnabled;
                _miAliveAnim.Text = L("Living Poses & Blinking: ", "Poses vivas y parpadeo: ", "Poses vivas e piscar: ", "Poses vivantes & clignements : ", "Pose vive e battito ciglia: ", "Lebendige Posen & Blinzeln: ", "Живые позы, моргание и реакции: ") + OnOff(_aliveAnimEnabled);
                if (!_aliveAnimEnabled) { _isBlinking = false; this.Invalidate(); }
                SaveSettings();
            };
            _menu.Items.Add(_miAliveAnim);

            _miTabReactions = new ToolStripMenuItem(L("Tab & App Reactions: ", "Reacciones a pestañas y apps: ", "Reações a abas e apps: ", "Réactions aux onglets & apps : ", "Reazioni a schede e app: ", "Tab- & App-Reaktionen: ", "Реакции на вкладки и приложения: ") + OnOff(_tabReactionsEnabled));
            _miTabReactions.Click += delegate
            {
                _tabReactionsEnabled = !_tabReactionsEnabled;
                _miTabReactions.Text = L("Tab & App Reactions: ", "Reacciones a pestañas y apps: ", "Reações a abas e apps: ", "Réactions aux onglets & apps : ", "Reazioni a schede e app: ", "Tab- & App-Reaktionen: ", "Реакции на вкладки и приложения: ") + OnOff(_tabReactionsEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miTabReactions);

            _miLaptopPower = new ToolStripMenuItem(L("PC Control Actions: ", "Control del PC: ", "Ações no PC: ", "Contrôle du PC : ", "Azioni di controllo PC: ", "PC-Steuerungsaktionen: ", "Власть над ноутбуком: ") + OnOff(_laptopPowerEnabled));
            _miLaptopPower.Click += delegate
            {
                _laptopPowerEnabled = !_laptopPowerEnabled;
                _miLaptopPower.Text = L("PC Control Actions: ", "Control del PC: ", "Ações no PC: ", "Contrôle du PC : ", "Azioni di controllo PC: ", "PC-Steuerungsaktionen: ", "Власть над ноутбуком: ") + OnOff(_laptopPowerEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miLaptopPower);

            _miAutostart = new ToolStripMenuItem(L("Background Autostart (Alt+V): ", "Inicio automático (Alt+V): ", "Início automático (Alt+V): ", "Démarrage auto (Alt+V) : ", "Avvio automatico in background (Alt+V): ", "Hintergrund-Autostart (Alt+V): ", "Автозапуск в фоне (спавн по Alt+V): ") + OnOff(IsAutostartEnabled()));
            _miAutostart.Click += delegate
            {
                bool nextOn = !IsAutostartEnabled();
                bool ok = SetAutostartEnabled(nextOn);
                _miAutostart.Text = L("Background Autostart (Alt+V): ", "Inicio automático (Alt+V): ", "Início automático (Alt+V): ", "Démarrage auto (Alt+V) : ", "Avvio automatico in background (Alt+V): ", "Hintergrund-Autostart (Alt+V): ", "Автозапуск в фоне (спавн по Alt+V): ") + OnOff(IsAutostartEnabled());
                if (ok)
                {
                    ShowBubble(nextOn
                        ? L("Background autostart enabled! After reboot, just press Alt+V anytime.", "¡Inicio automático activado! Después de encender tu PC, solo pulsa Alt+V.", "Início automático ativado! Depois de ligar o PC, aperte Alt+V a qualquer hora.", "Démarrage automatique activé ! Après redémarrage, appuie juste sur Alt+V.", "Avvio automatico attivato! Dopo il riavvio premi Alt+V in qualsiasi momento.", "Hintergrund-Autostart aktiviert! Nach dem Neustart einfach jederzeit Alt+V drücken.", "Включила фоновый автозапуск! После включения ПК просто жми Alt+V — я сразу появлюсь.")
                        : L("Background autostart disabled.", "Inicio automático desactivado.", "Início automático desativado.", "Démarrage automatique désactivé.", "Avvio automatico disattivato.", "Hintergrund-Autostart deaktiviert.", "Отключила фоновый автозапуск при старте Windows."), MESSAGE_DISPLAY_SEC, false, false);
                }
            };
            _menu.Items.Add(_miAutostart);

            _miGameToasts = new ToolStripMenuItem(GetGameToastMenuLabel());
            _miGameToasts.Click += delegate
            {
                if (_gameToastMode == "toast") _gameToastMode = "balloon";
                else if (_gameToastMode == "balloon") _gameToastMode = "off";
                else _gameToastMode = "toast";
                _miGameToasts.Text = GetGameToastMenuLabel();
                SaveSettings();
            };
            _menu.Items.Add(_miGameToasts);

            _miAutoGameSafe = new ToolStripMenuItem(GetGameOverlayModeLabel());
            _miAutoGameSafe.Click += delegate
            {
                if (_gameOverlayMode == "hide") _gameOverlayMode = "ghost";
                else if (_gameOverlayMode == "ghost") _gameOverlayMode = "off";
                else _gameOverlayMode = "hide";
                _miAutoGameSafe.Text = GetGameOverlayModeLabel();
                ApplyCompanionModeVisuals(false);
                ApplyGhostStyleNow();
                SaveSettings();
            };
            _menu.Items.Add(_miAutoGameSafe);
            _menu.Items.Add(L("Free GPU VRAM / Unload AI (/vram)", "Liberar VRAM / Descargar IA (/vram)", "Liberar VRAM / Descarregar IA (/vram)", "Libérer la VRAM / Décharger IA (/vram)", "Libera VRAM GPU / Scarica IA (/vram)", "GPU-VRAM freigeben / KI entladen (/vram)", "Освободить видеопамять / выгрузить ИИ (/vram)"), null, delegate
            {
                UnloadOllamaVramAsync(true);
                TrimProcessMemory();
                ShowBubble(L("Unloaded the AI model from VRAM and trimmed RAM. Maximum resources are free for gaming.", "Descargué el modelo de la VRAM y liberé RAM. Recursos al máximo para tus juegos.", "Descarreguei o modelo da VRAM e liberei RAM. Máximo de recursos livre para seus jogos.", "Modèle IA déchargé de la VRAM et RAM allégée. Ressources maximales libres pour tes jeux.", "Modello IA scaricato dalla VRAM e RAM liberata. Risorse al massimo per giocare.", "KI-Modell aus VRAM entladen und RAM bereinigt. Maximale Ressourcen fürs Gaming frei.", "Выгрузила модель из видеопамяти и сжала RAM. Для игр теперь свободно максимум ресурсов."), MESSAGE_DISPLAY_SEC, false, false);
            });

            _menu.Items.Add(L("Test In-Game Mini Toast", "Probar notificación sobre juegos", "Testar aviso sobre jogos", "Tester la notification en jeu", "Testa mini-notifica in gioco", "In-Game-Mini-Toast testen", "Проверить мини-сообщение поверх игр"), null, delegate
            {
                SendGameWhisperToast(
                    L("Monika is here", "Monika está aquí", "Monika está aqui", "Monika est là", "Monika è qui", "Monika ist hier", "Моника рядом"),
                    L("This is how my in-game messages appear — click it anytime to reply!", "Así aparecen mis mensajes sobre tus juegos — ¡haz clic para responder!", "É assim que minhas mensagens aparecem nos jogos — clique para responder!", "Voici comment mes messages apparaissent en jeu — clique pour répondre !", "Ecco come appaiono i miei messaggi in gioco — cliccaci quando vuoi per rispondere!", "So erscheinen meine In-Game-Nachrichten — klick jederzeit drauf zum Antworten!", "Вот так появляются мои сообщения поверх игр на 30 секунд — нажми прямо на него, чтобы сразу ответить мне!")
                );
            });

            _miSpontaneous = new ToolStripMenuItem(L("Spontaneous Remarks: ", "Comentarios espontáneos: ", "Comentários espontâneos: ", "Remarques spontanées : ", "Commenti spontanei: ", "Spontane Bemerkungen: ", "Спонтанные реплики: ") + OnOff(_spontaneousEnabled));
            _miSpontaneous.Click += delegate
            {
                _spontaneousEnabled = !_spontaneousEnabled;
                _miSpontaneous.Text = L("Spontaneous Remarks: ", "Comentarios espontáneos: ", "Comentários espontâneos: ", "Remarques spontanées : ", "Commenti spontanei: ", "Spontane Bemerkungen: ", "Спонтанные реплики: ") + OnOff(_spontaneousEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miSpontaneous);

            _miSpontFreq = new ToolStripMenuItem(GetSpontaneousFreqLabel());
            _miSpontFreq.Click += delegate
            {
                if (_spontaneousFreq == "frequent") _spontaneousFreq = "medium";
                else if (_spontaneousFreq == "medium") _spontaneousFreq = "rare";
                else _spontaneousFreq = "frequent";
                _miSpontFreq.Text = GetSpontaneousFreqLabel();
                _nextSpontaneousMin = PickNextSpontaneousMinutes();
                SaveSettings();
            };
            _menu.Items.Add(_miSpontFreq);

            _miSwear = new ToolStripMenuItem(L("Edgy Language (Emotional): ", "Lenguaje fuerte (emocional): ", "Linguagem forte (emocional): ", "Langage cru (émotions) : ", "Linguaggio diretto (emotivo): ", "Direkte Sprache (emotional): ", "Мат в тему (на эмоциях): ") + OnOff(_swearingEnabled));
            _miSwear.Click += delegate
            {
                _swearingEnabled = !_swearingEnabled;
                _miSwear.Text = L("Edgy Language (Emotional): ", "Lenguaje fuerte (emocional): ", "Linguagem forte (emocional): ", "Langage cru (émotions) : ", "Linguaggio diretto (emotivo): ", "Direkte Sprache (emotional): ", "Мат в тему (на эмоциях): ") + OnOff(_swearingEnabled);
                SaveSettings();
                SyncSwearingToMas(_swearingEnabled);
            };
            _menu.Items.Add(_miSwear);

            _miCare = new ToolStripMenuItem(L("Care Reminders (Water, Breaks, Sleep): ", "Recordatorios de cuidado: ", "Lembretes de cuidado: ", "Rappels bienveillance : ", "Promemoria cura (acqua, pause, sonno): ", "Fürsorge-Erinnerungen (Wasser, Pausen, Schlaf): ", "Забота (вода, перерывы, сон): ") + OnOff(_careRemindersEnabled));
            _miCare.Click += delegate
            {
                _careRemindersEnabled = !_careRemindersEnabled;
                _miCare.Text = L("Care Reminders (Water, Breaks, Sleep): ", "Recordatorios de cuidado: ", "Lembretes de cuidado: ", "Rappels bienveillance : ", "Promemoria cura (acqua, pause, sonno): ", "Fürsorge-Erinnerungen (Wasser, Pausen, Schlaf): ", "Забота (вода, перерывы, сон): ") + OnOff(_careRemindersEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miCare);

            _miWatchRead = new ToolStripMenuItem(L("Watch & Read Together: ", "Ver y leer juntos: ", "Assistir e ler juntos: ", "Regarder & lire ensemble : ", "Guarda e leggi insieme: ", "Zusammen schauen & lesen: ", "Смотрим и читаем вместе (ИИ-комментарии): ") + OnOff(_watchReadTogetherEnabled));
            _miWatchRead.Click += delegate
            {
                _watchReadTogetherEnabled = !_watchReadTogetherEnabled;
                _miWatchRead.Text = L("Watch & Read Together: ", "Ver y leer juntos: ", "Assistir e ler juntos: ", "Regarder & lire ensemble : ", "Guarda e leggi insieme: ", "Zusammen schauen & lesen: ", "Смотрим и читаем вместе (ИИ-комментарии): ") + OnOff(_watchReadTogetherEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miWatchRead);

            _miLiveEyes = new ToolStripMenuItem(L("Live Eyes (Auto Screen Glance): ", "Ojos en vivo (auto-pantalla): ", "Olhos ao vivo (auto-tela): ", "Yeux en direct (auto-écran) : ", "Occhi live (sguardo automatico schermo): ", "Live-Augen (Auto-Bildschirmblick): ", "Живые глаза (авто-взгляд на экран): ") + OnOff(_liveEyesEnabled));
            _miLiveEyes.Click += delegate
            {
                _liveEyesEnabled = !_liveEyesEnabled;
                _miLiveEyes.Text = L("Live Eyes (Auto Screen Glance): ", "Ojos en vivo (auto-pantalla): ", "Olhos ao vivo (auto-tela): ", "Yeux en direct (auto-écran) : ", "Occhi live (sguardo automatico schermo): ", "Live-Augen (Auto-Bildschirmblick): ", "Живые глаза (авто-взгляд на экран): ") + OnOff(_liveEyesEnabled);
                SaveSettings();
                ShowBubble(_liveEyesEnabled
                    ? L("Live Eyes enabled! I'll glance at your screen occasionally when something new pops up.", "¡Ojos en vivo activados! Echaré un vistazo a tu pantalla cuando aparezca algo nuevo.", "Olhos ao vivo ativados! Vou dar uma olhada na sua tela quando surgir algo novo.", "Yeux en direct activés ! Je jetterai un œil à ton écran quand quelque chose de nouveau apparaît.", "Occhi live attivati! Darò un'occhiata allo schermo ogni tanto quando appare qualcosa di nuovo.", "Live-Augen aktiviert! Ich werfe ab und zu einen Blick auf deinen Bildschirm, wenn sich etwas ändert.", "Включила Живые глаза! Буду сама время от времени заглядывать на экран, когда там появляется что-то новое.")
                    : L("Auto screen glance turned off — I'll only look when you press Alt+S or type /screen.", "Auto-pantalla desactivado — solo miraré con Alt+S o /screen.", "Auto-tela desativado — só vou olhar com Alt+S ou /screen.", "Coup d'œil auto désactivé — je regarderai seulement avec Alt+S ou /screen.", "Sguardo automatico disattivato — guarderò solo quando premi Alt+S o scrivi /screen.", "Automatischer Bildschirmblick aus — ich schaue nur bei Alt+S oder /screen.", "Выключила авто-просмотр экрана — буду смотреть только по Alt+S или /экран."), 6.5, false, false);
            };
            _menu.Items.Add(_miLiveEyes);

            _miGlitch = new ToolStripMenuItem(L("Glitch Effects: ", "Efectos glitch: ", "Efeitos glitch: ", "Effets glitch : ", "Effetti glitch: ", "Glitch-Effekte: ", "Глитч-эффекты: ") + OnOff(_glitchEnabled));
            _miGlitch.Click += delegate
            {
                _glitchEnabled = !_glitchEnabled;
                _miGlitch.Text = L("Glitch Effects: ", "Efectos glitch: ", "Efeitos glitch: ", "Effets glitch : ", "Effetti glitch: ", "Glitch-Effekte: ", "Глитч-эффекты: ") + OnOff(_glitchEnabled);
                SaveSettings();
            };
            _menu.Items.Add(_miGlitch);

            _menu.Items.Add(L("Peek What She's Coding (/peek)", "Espiar qué está haciendo (/peek)", "Espiar o que ela está fazendo (/peek)", "Regarder ce qu'elle code (/peek)", "Sbircia cosa sta programmando (/peek)", "Spicken, was sie programmiert (/peek)", "Подсмотреть, что она делает (/подсмотреть)"), null, delegate { if (!_isHidden) TriggerCaughtCodingScene(); });
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(L("Close Companion & Free VRAM (Alt+Z)", "Cerrar Compañero y liberar VRAM (Alt+Z)", "Fechar Companheiro e liberar VRAM (Alt+Z)", "Fermer le Compagnon & libérer VRAM (Alt+Z)", "Chiudi Companion e libera VRAM (Alt+Z)", "Companion schließen & VRAM freigeben (Alt+Z)", "Закрыть всё: Монику и Чиби (Alt+Z / Alt+Я)"), null, delegate { CloseAll(); });
        }

        private Bitmap LoadBitmapSafe(string path)
        {
            if (!File.Exists(path)) return null;
            try
            {
                byte[] bytes = File.ReadAllBytes(path);
                using (MemoryStream ms = new MemoryStream(bytes))
                using (Bitmap tmp = new Bitmap(ms))
                {
                    Bitmap copy = new Bitmap(tmp.Width, tmp.Height, PixelFormat.Format32bppArgb);
                    using (Graphics g = Graphics.FromImage(copy))
                    {
                        g.DrawImage(tmp, 0, 0, tmp.Width, tmp.Height);
                    }
                    return copy;
                }
            }
            catch { return null; }
        }

        private Bitmap CompositeDdlcSprite(string bodyL, string bodyR, string face)
        {
            string pL = Path.Combine(_rawSpriteDir, bodyL);
            string pR = Path.Combine(_rawSpriteDir, bodyR);
            string pF = Path.Combine(_rawSpriteDir, face);
            Bitmap bL = LoadBitmapSafe(pL);
            Bitmap bR = LoadBitmapSafe(pR);
            Bitmap bF = LoadBitmapSafe(pF);
            if (bL == null && bR == null && bF == null) return null;

            int w = 960;
            int h = 960;
            if (bL != null) { w = bL.Width; h = bL.Height; }
            else if (bF != null) { w = bF.Width; h = bF.Height; }

            Bitmap canvas = new Bitmap(w, h, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.CompositingMode = CompositingMode.SourceOver;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.Clear(Color.Transparent);
                if (bL != null) g.DrawImage(bL, 0, 0, w, h);
                if (bR != null) g.DrawImage(bR, 0, 0, w, h);
                if (bF != null) g.DrawImage(bF, 0, 0, w, h);
            }
            if (bL != null) bL.Dispose();
            if (bR != null) bR.Dispose();
            if (bF != null) bF.Dispose();
            return canvas;
        }

        private Bitmap CropTransparentBoundsFast(Bitmap src)
        {
            int w = src.Width;
            int h = src.Height;
            Rectangle full = new Rectangle(0, 0, w, h);
            BitmapData bd = src.LockBits(full, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            int minX = w, minY = h, maxX = 0, maxY = 0;
            bool any = false;
            try
            {
                int stride = bd.Stride;
                byte[] buf = new byte[stride * h];
                Marshal.Copy(bd.Scan0, buf, 0, buf.Length);
                for (int y = 0; y < h; y += 2)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x += 2)
                    {
                        if (buf[row + x * 4 + 3] > 35)
                        {
                            if (x < minX) minX = x;
                            if (x > maxX) maxX = x;
                            if (y < minY) minY = y;
                            if (y > maxY) maxY = y;
                            any = true;
                        }
                    }
                }
            }
            finally
            {
                src.UnlockBits(bd);
            }
            if (!any) return src;
            minX = Math.Max(0, minX - 8);
            minY = Math.Max(0, minY - 8);
            maxX = Math.Min(w - 1, maxX + 8);
            maxY = Math.Min(h - 1, maxY + 4);
            Rectangle r = new Rectangle(minX, minY, Math.Max(16, maxX - minX + 1), Math.Max(16, maxY - minY + 1));
            Bitmap cropped = src.Clone(r, PixelFormat.Format32bppArgb);
            src.Dispose();
            return cropped;
        }

        private Bitmap MakeGlitchVariantFast(Bitmap src)
        {
            if (src == null) return null;
            int w = src.Width;
            int h = src.Height;
            Bitmap dst = new Bitmap(w, h, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(dst))
            {
                g.Clear(Color.Transparent);
                g.DrawImage(src, 0, 0);
                int strips = 9;
                int stripH = Math.Max(8, h / 18);
                for (int i = 0; i < strips; i++)
                {
                    int sy = (i * h) / strips;
                    int sh = Math.Min(stripH, h - sy);
                    int dx = (i % 2 == 0) ? 14 : -14;
                    g.DrawImage(src, new Rectangle(dx, sy, w, sh), new Rectangle(0, sy, w, sh), GraphicsUnit.Pixel);
                }
            }
            Rectangle full = new Rectangle(0, 0, w, h);
            BitmapData bd = dst.LockBits(full, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int stride = bd.Stride;
                byte[] buf = new byte[stride * h];
                Marshal.Copy(bd.Scan0, buf, 0, buf.Length);
                for (int y = 0; y < h; y += 2)
                {
                    if (((y / 12) % 3) != 0) continue;
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        int idx = row + x * 4;
                        if (buf[idx + 3] > 140)
                        {
                            buf[idx + 0] = (byte)Math.Min(255, buf[idx + 0] + 52);
                            buf[idx + 1] = (byte)Math.Max(0, buf[idx + 1] - 22);
                            buf[idx + 2] = (byte)Math.Min(255, buf[idx + 2] + 48);
                        }
                    }
                }
                Marshal.Copy(buf, 0, bd.Scan0, buf.Length);
            }
            finally
            {
                dst.UnlockBits(bd);
            }
            return dst;
        }

        private Bitmap CreateBuiltInFallbackSprite(string emo)
        {
            string eKey = (emo ?? "normal").ToLowerInvariant();
            bool closedEyes = (eKey == "blink" || eKey == "happy_blink" || eKey == "pet" || eKey == "laugh" || eKey == "sleepy");
            bool winkRight = (eKey == "wink" || eKey == "tease");
            bool isBlush = (eKey == "blush" || eKey == "flustered" || eKey == "shy" || eKey == "pet" || eKey == "lean_smile" || eKey == "happy");
            bool isAngry = (eKey == "angry" || eKey == "furious" || eKey == "jealous");
            bool isSad = (eKey == "sad" || eKey == "worried" || eKey == "pout");
            bool isLean = (eKey == "lean" || eKey == "lean_smile");

            Bitmap bmp = new Bitmap(260, 340, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                int headDy = isLean ? 6 : 0;

                // Волосы сзади (кораллово-каштановые)
                using (SolidBrush hairBr = new SolidBrush(Color.FromArgb(148, 92, 62)))
                {
                    g.FillEllipse(hairBr, 48, 44 + headDy, 164, 190);
                    g.FillEllipse(hairBr, 146, 22 + headDy, 92, 130);
                }
                // Белый бант Моники
                using (SolidBrush bowBr = new SolidBrush(Color.FromArgb(252, 246, 250)))
                using (Pen bowPen = new Pen(Color.FromArgb(210, 175, 195), 2.5f))
                {
                    g.FillEllipse(bowBr, 124, 18 + headDy, 52, 34);
                    g.DrawEllipse(bowPen, 124, 18 + headDy, 52, 34);
                    g.FillEllipse(bowBr, 168, 22 + headDy, 48, 32);
                    g.DrawEllipse(bowPen, 168, 22 + headDy, 48, 32);
                }
                // Школьный пиджак и рубашка
                using (SolidBrush blazerBr = new SolidBrush(Color.FromArgb(172, 136, 114)))
                using (SolidBrush shirtBr = new SolidBrush(Color.FromArgb(250, 245, 248)))
                using (SolidBrush tieBr = new SolidBrush(Color.FromArgb(212, 66, 98)))
                {
                    g.FillEllipse(blazerBr, 54, 192, 152, 142);
                    Point[] collar = new Point[] { new Point(104, 196), new Point(156, 196), new Point(130, 254) };
                    g.FillPolygon(shirtBr, collar);
                    Point[] ribbon = new Point[] { new Point(116, 222), new Point(144, 222), new Point(130, 248) };
                    g.FillPolygon(tieBr, ribbon);
                }
                // Лицо
                using (SolidBrush skinBr = new SolidBrush(Color.FromArgb(255, 232, 218)))
                {
                    g.FillEllipse(skinBr, 72, 74 + headDy, 116, 128);
                }
                // Чёлка
                using (SolidBrush hairFront = new SolidBrush(Color.FromArgb(158, 100, 68)))
                {
                    g.FillPie(hairFront, 68, 58 + headDy, 124, 92, 180, 180);
                }
                // Глаза (живые под каждую эмоцию!)
                using (SolidBrush eyeWhite = new SolidBrush(Color.White))
                using (SolidBrush eyeGreen = new SolidBrush(Color.FromArgb(52, 176, 104)))
                using (SolidBrush pupilBr = new SolidBrush(Color.FromArgb(24, 58, 38)))
                using (Pen lidPen = new Pen(Color.FromArgb(88, 46, 36), 3.0f))
                {
                    if (closedEyes)
                    {
                        if (eKey == "pet" || eKey == "laugh" || eKey == "happy_blink")
                        {
                            g.DrawArc(lidPen, 92, 128 + headDy, 26, 14, 190, 160);
                            g.DrawArc(lidPen, 142, 128 + headDy, 26, 14, 190, 160);
                        }
                        else
                        {
                            g.DrawArc(lidPen, 92, 130 + headDy, 26, 12, 15, 150);
                            g.DrawArc(lidPen, 142, 130 + headDy, 26, 12, 15, 150);
                        }
                    }
                    else
                    {
                        int eyeH = (eKey == "surprised" || eKey == "flustered") ? 30 : 26;
                        int eyeY = (eKey == "surprised" || eKey == "flustered") ? (120 + headDy) : (122 + headDy);
                        int pShiftX = (eKey == "think" || eKey == "pout") ? 3 : ((eKey == "smug") ? -2 : 0);
                        // Левый глаз
                        g.FillEllipse(eyeWhite, 92, eyeY, 26, eyeH);
                        g.FillEllipse(eyeGreen, 96 + pShiftX, eyeY + 4, 18, eyeH - 7);
                        g.FillEllipse(pupilBr, 101 + pShiftX, eyeY + 9, 9, 10);
                        g.FillEllipse(eyeWhite, 100 + pShiftX, eyeY + 6, 5, 5);
                        // Правый глаз (или подмигивание)
                        if (winkRight)
                        {
                            g.DrawArc(lidPen, 142, 128 + headDy, 26, 14, 190, 160);
                        }
                        else
                        {
                            g.FillEllipse(eyeWhite, 142, eyeY, 26, eyeH);
                            g.FillEllipse(eyeGreen, 146 + pShiftX, eyeY + 4, 18, eyeH - 7);
                            g.FillEllipse(pupilBr, 151 + pShiftX, eyeY + 9, 9, 10);
                            g.FillEllipse(eyeWhite, 150 + pShiftX, eyeY + 6, 5, 5);
                        }
                    }
                    // Брови
                    using (Pen browPen = new Pen(Color.FromArgb(118, 66, 44), 2.4f))
                    {
                        if (isAngry)
                        {
                            g.DrawLine(browPen, 92, 114 + headDy, 118, 121 + headDy);
                            g.DrawLine(browPen, 168, 114 + headDy, 142, 121 + headDy);
                        }
                        else if (isSad)
                        {
                            g.DrawLine(browPen, 92, 121 + headDy, 118, 114 + headDy);
                            g.DrawLine(browPen, 168, 121 + headDy, 142, 114 + headDy);
                        }
                        else if (eKey == "smug" || eKey == "tease" || eKey == "think")
                        {
                            g.DrawLine(browPen, 92, 117 + headDy, 118, 114 + headDy);
                            g.DrawLine(browPen, 142, 112 + headDy, 168, 116 + headDy);
                        }
                    }
                }
                // Румянец и рот
                using (SolidBrush blushBr = new SolidBrush(Color.FromArgb(isBlush ? 165 : 90, 242, 116, 156)))
                using (Pen mouthPen = new Pen(Color.FromArgb(148, 62, 78), 2.5f))
                using (SolidBrush mouthFill = new SolidBrush(Color.FromArgb(214, 98, 116)))
                {
                    g.FillEllipse(blushBr, 82, 152 + headDy, 24, 12);
                    g.FillEllipse(blushBr, 154, 152 + headDy, 24, 12);
                    if (eKey == "laugh" || eKey == "happy" || eKey == "lean_smile")
                    {
                        g.FillPie(mouthFill, 116, 154 + headDy, 28, 20, 0, 180);
                        g.DrawArc(mouthPen, 116, 154 + headDy, 28, 20, 0, 180);
                    }
                    else if (eKey == "surprised" || eKey == "flustered")
                    {
                        g.FillEllipse(mouthFill, 123, 159 + headDy, 14, 14);
                        g.DrawEllipse(mouthPen, 123, 159 + headDy, 14, 14);
                    }
                    else if (isAngry || isSad)
                    {
                        g.DrawArc(mouthPen, 118, 162 + headDy, 24, 14, 200, 140);
                    }
                    else if (eKey == "think" || eKey == "sleepy")
                    {
                        g.DrawLine(mouthPen, 122, 165 + headDy, 138, 165 + headDy);
                    }
                    else
                    {
                        g.DrawArc(mouthPen, 116, 155 + headDy, 28, 17, 15, 150);
                    }
                }
            }
            return bmp;
        }

        private Rectangle GetAlphaBoundsFast(Bitmap src)
        {
            int w = src.Width;
            int h = src.Height;
            Rectangle full = new Rectangle(0, 0, w, h);
            BitmapData bd = src.LockBits(full, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            int minX = w, minY = h, maxX = 0, maxY = 0;
            bool any = false;
            try
            {
                int stride = bd.Stride;
                byte[] buf = new byte[stride * h];
                Marshal.Copy(bd.Scan0, buf, 0, buf.Length);
                for (int y = 0; y < h; y += 2)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x += 2)
                    {
                        if (buf[row + x * 4 + 3] > 35)
                        {
                            if (x < minX) minX = x;
                            if (x > maxX) maxX = x;
                            if (y < minY) minY = y;
                            if (y > maxY) maxY = y;
                            any = true;
                        }
                    }
                }
            }
            finally
            {
                src.UnlockBits(bd);
            }
            if (!any) return new Rectangle(0, 0, w, h);
            minX = Math.Max(0, minX - 6);
            minY = Math.Max(0, minY - 6);
            maxX = Math.Min(w - 1, maxX + 6);
            maxY = Math.Min(h - 1, maxY + 4);
            return new Rectangle(minX, minY, Math.Max(16, maxX - minX + 1), Math.Max(16, maxY - minY + 1));
        }

        private void LoadOrComposeSprites()
        {
            string[] emoKeys = new string[]
            {
                "normal", "happy", "pet", "blush", "flustered", "shy",
                "tease", "wink", "laugh", "smug", "think", "surprised", "sad",
                "worried", "angry", "furious", "jealous", "pout", "lean", "lean_smile", "sleepy",
                "blink_1l1r", "blink_2l1r", "blink_1l2r", "blink_2l2r"
            };
            foreach (string ek in emoKeys)
            {
                Bitmap custom = LoadBitmapSafe(Path.Combine(_spriteDir, ek + ".png"));
                if (custom != null) _baseSprites[ek] = CropTransparentBoundsFast(custom);
            }

            if (Directory.Exists(_rawSpriteDir))
            {
                // Все 4 комбинации рук + точные кадры моргания ПОД КАЖДУЮ позу рук (никаких перескоков рук при моргании!)
                string[,] recipes = new string[,]
                {
                    { "normal",      "1l.png", "1r.png", "a.png" },
                    { "blink_1l1r",  "1l.png", "1r.png", "q.png" },
                    { "happy",       "2l.png", "1r.png", "b.png" },
                    { "blink_2l1r",  "2l.png", "1r.png", "q.png" },
                    { "pet",         "1l.png", "2r.png", "j.png" },
                    { "blink_1l2r",  "1l.png", "2r.png", "q.png" },
                    { "laugh",       "2l.png", "1r.png", "k.png" },
                    { "blush",       "1l.png", "2r.png", "n.png" },
                    { "flustered",   "1l.png", "2r.png", "l.png" },
                    { "shy",         "1l.png", "1r.png", "m.png" },
                    { "tease",       "2l.png", "2r.png", "e.png" },
                    { "blink_2l2r",  "2l.png", "2r.png", "q.png" },
                    { "wink",        "1l.png", "2r.png", "e.png" },
                    { "smug",        "2l.png", "2r.png", "c.png" },
                    { "think",       "1l.png", "2r.png", "d.png" },
                    { "surprised",   "1l.png", "2r.png", "o.png" },
                    { "sad",         "1l.png", "1r.png", "g.png" },
                    { "worried",     "1l.png", "1r.png", "h.png" },
                    { "pout",        "2l.png", "2r.png", "f.png" },
                    { "angry",       "1l.png", "2r.png", "i.png" },
                    { "furious",     "2l.png", "2r.png", "p.png" },
                    { "jealous",     "2l.png", "1r.png", "i.png" },
                    { "sleepy",      "1l.png", "1r.png", "r.png" }
                };
                // Кэшируем уникальные слои PNG один раз вместо 69 повторных чтений с диска + сразу кропим и жмём <=420px (-80 MB пиковой RAM)!
                Dictionary<string, Bitmap> layerCache = new Dictionary<string, Bitmap>(StringComparer.OrdinalIgnoreCase);
                try
                {
                    for (int i = 0; i < recipes.GetLength(0); i++)
                    {
                        for (int c = 1; c <= 3; c++)
                        {
                            string fn = recipes[i, c];
                            if (!layerCache.ContainsKey(fn))
                            {
                                layerCache[fn] = LoadBitmapSafe(Path.Combine(_rawSpriteDir, fn));
                            }
                        }
                    }
                    int uMinX = int.MaxValue, uMinY = int.MaxValue, uMaxX = 0, uMaxY = 0;
                    int refW = 0, refH = 0;
                    string[] boundKeys = new string[] { "1l.png", "1r.png", "2l.png", "2r.png", "a.png" };
                    for (int bi = 0; bi < boundKeys.Length; bi++)
                    {
                        Bitmap lb = null;
                        if (layerCache.TryGetValue(boundKeys[bi], out lb) && lb != null)
                        {
                            if (refW == 0) { refW = lb.Width; refH = lb.Height; }
                            if (lb.Width == refW && lb.Height == refH)
                            {
                                Rectangle rb = GetAlphaBoundsFast(lb);
                                if (rb.Left < uMinX) uMinX = rb.Left;
                                if (rb.Top < uMinY) uMinY = rb.Top;
                                if (rb.Right > uMaxX) uMaxX = rb.Right;
                                if (rb.Bottom > uMaxY) uMaxY = rb.Bottom;
                            }
                        }
                    }
                    bool hasUnion = (refW > 0 && uMaxX > uMinX && uMaxY > uMinY);
                    Rectangle unionRect = hasUnion
                        ? new Rectangle(uMinX, uMinY, Math.Min(refW - uMinX, uMaxX - uMinX), Math.Min(refH - uMinY, uMaxY - uMinY))
                        : Rectangle.Empty;

                    for (int i = 0; i < recipes.GetLength(0); i++)
                    {
                        string key = recipes[i, 0];
                        if (_baseSprites.ContainsKey(key)) continue;
                        Bitmap bL = null, bR = null, bF = null;
                        layerCache.TryGetValue(recipes[i, 1], out bL);
                        layerCache.TryGetValue(recipes[i, 2], out bR);
                        layerCache.TryGetValue(recipes[i, 3], out bF);
                        if (bL == null && bR == null && bF == null) continue;
                        int cw = (bL != null) ? bL.Width : ((bF != null) ? bF.Width : 960);
                        int ch = (bL != null) ? bL.Height : ((bF != null) ? bF.Height : 960);
                        if (hasUnion && cw == refW && ch == refH)
                        {
                            int outH = Math.Min(380, unionRect.Height);
                            int outW = Math.Max(48, (int)Math.Round(unionRect.Width * ((float)outH / (float)Math.Max(1, unionRect.Height))));
                            Bitmap dst = new Bitmap(outW, outH, PixelFormat.Format32bppArgb);
                            using (Graphics g = Graphics.FromImage(dst))
                            {
                                g.CompositingMode = CompositingMode.SourceOver;
                                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                                g.Clear(Color.Transparent);
                                Rectangle dstR = new Rectangle(0, 0, outW, outH);
                                if (bL != null) g.DrawImage(bL, dstR, unionRect, GraphicsUnit.Pixel);
                                if (bR != null) g.DrawImage(bR, dstR, unionRect, GraphicsUnit.Pixel);
                                if (bF != null) g.DrawImage(bF, dstR, unionRect, GraphicsUnit.Pixel);
                            }
                            _baseSprites[key] = dst;
                        }
                        else
                        {
                            Bitmap bmp = CompositeDdlcSprite(recipes[i, 1], recipes[i, 2], recipes[i, 3]);
                            if (bmp != null) _baseSprites[key] = CapBitmapMaxHeightFast(CropTransparentBoundsFast(bmp), 380);
                        }
                    }
                }
                finally
                {
                    foreach (KeyValuePair<string, Bitmap> kvL in layerCache)
                    {
                        if (kvL.Value != null) { try { kvL.Value.Dispose(); } catch { } }
                    }
                }

                if (!_baseSprites.ContainsKey("lean"))
                {
                    Bitmap b3a = LoadBitmapSafe(Path.Combine(_rawSpriteDir, "3a.png"));
                    if (b3a != null) _baseSprites["lean"] = CropTransparentBoundsFast(b3a);
                }
                if (!_baseSprites.ContainsKey("lean_smile"))
                {
                    Bitmap b3b = LoadBitmapSafe(Path.Combine(_rawSpriteDir, "3b.png"));
                    if (b3b != null) _baseSprites["lean_smile"] = CropTransparentBoundsFast(b3b);
                }
                if (!_baseSprites.ContainsKey("normal"))
                {
                    Bitmap b3 = LoadBitmapSafe(Path.Combine(_rawSpriteDir, "3a.png")) ?? LoadBitmapSafe(Path.Combine(_rawSpriteDir, "3b.png"));
                    if (b3 != null) _baseSprites["normal"] = CropTransparentBoundsFast(b3);
                }
            }

            if (_baseSprites.Count < 4)
            {
                foreach (string ek in emoKeys)
                {
                    if (!_baseSprites.ContainsKey(ek))
                    {
                        _baseSprites[ek] = CreateBuiltInFallbackSprite(ek.StartsWith("blink_") ? "blink" : ek);
                    }
                }
            }

            // Оптимизация RAM: сжимаем >540px ДО создания алиасов, чтобы ни один Bitmap не удалился дважды!
            List<string> baseKeys = new List<string>(_baseSprites.Keys);
            foreach (string bk in baseKeys)
            {
                Bitmap origB = _baseSprites[bk];
                if (origB != null && origB.Height > 380)
                {
                    _baseSprites[bk] = CapBitmapMaxHeightFast(origB, 380);
                }
            }

            if (!_baseSprites.ContainsKey("normal"))
            {
                foreach (KeyValuePair<string, Bitmap> kv in _baseSprites)
                {
                    _baseSprites["normal"] = kv.Value;
                    break;
                }
            }
            if (!_baseSprites.ContainsKey("furious") && _baseSprites.ContainsKey("angry")) _baseSprites["furious"] = _baseSprites["angry"];
            if (!_baseSprites.ContainsKey("shy") && _baseSprites.ContainsKey("blush")) _baseSprites["shy"] = _baseSprites["blush"];
            if (!_baseSprites.ContainsKey("lean_smile") && _baseSprites.ContainsKey("happy")) _baseSprites["lean_smile"] = _baseSprites["happy"];
            if (!_baseSprites.ContainsKey("lean") && _baseSprites.ContainsKey("tease")) _baseSprites["lean"] = _baseSprites["tease"];

            _baseSprites["glitch"] = MakeGlitchVariantFast(_baseSprites["normal"]);
        }

        private Bitmap CapBitmapMaxHeightFast(Bitmap src, int maxH)
        {
            if (src == null || src.Height <= maxH) return src;
            float ratio = (float)maxH / (float)src.Height;
            int nw = Math.Max(48, (int)Math.Round(src.Width * ratio));
            Bitmap dst = new Bitmap(nw, maxH, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(dst))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.Clear(Color.Transparent);
                g.DrawImage(src, 0, 0, nw, maxH);
            }
            src.Dispose();
            return dst;
        }

        private void TrimProcessMemory()
        {
            try
            {
                GC.Collect();
                GC.WaitForPendingFinalizers();
                GC.Collect();
                SetProcessWorkingSetSize(Process.GetCurrentProcess().Handle, new IntPtr(-1), new IntPtr(-1));
            }
            catch { }
        }

        private void UnloadOllamaVramAsync(bool force)
        {
            if (IsCloudApiActive() && string.IsNullOrEmpty(_cachedModel)) return;
            DateTime now = DateTime.UtcNow;
            if (!force && (now - _lastVramUnloadUtc).TotalSeconds < 20.0) return;
            _lastVramUnloadUtc = now;
            string cachedM = _cachedModel;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    JavaScriptSerializer jss = new JavaScriptSerializer();
                    List<string> toUnload = new List<string>();
                    try
                    {
                        HttpWebRequest psReq = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/ps");
                        psReq.Method = "GET";
                        psReq.Timeout = 1800;
                        psReq.Proxy = null;
                        using (HttpWebResponse psResp = (HttpWebResponse)psReq.GetResponse())
                        using (StreamReader sr = new StreamReader(psResp.GetResponseStream(), Encoding.UTF8))
                        {
                            Dictionary<string, object> psObj = jss.Deserialize<Dictionary<string, object>>(sr.ReadToEnd());
                            if (psObj != null && psObj.ContainsKey("models") && psObj["models"] is ArrayList)
                            {
                                foreach (object item in (ArrayList)psObj["models"])
                                {
                                    Dictionary<string, object> m = item as Dictionary<string, object>;
                                    if (m != null && m.ContainsKey("name") && m["name"] != null)
                                    {
                                        string mn = m["name"].ToString().Trim();
                                        if (mn.Length > 0 && !toUnload.Contains(mn)) toUnload.Add(mn);
                                    }
                                }
                            }
                        }
                    }
                    catch { }
                    if (!string.IsNullOrEmpty(cachedM) && !toUnload.Contains(cachedM)) toUnload.Add(cachedM);
                    foreach (string mn in toUnload)
                    {
                        try
                        {
                            Dictionary<string, object> p = new Dictionary<string, object>();
                            p["model"] = mn;
                            p["keep_alive"] = 0;
                            byte[] b = Encoding.UTF8.GetBytes(jss.Serialize(p));
                            HttpWebRequest uReq = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/generate");
                            uReq.Method = "POST";
                            uReq.ContentType = "application/json; charset=utf-8";
                            uReq.ContentLength = b.Length;
                            uReq.Timeout = 2000;
                            uReq.Proxy = null;
                            uReq.ServicePoint.Expect100Continue = false;
                            using (Stream st = uReq.GetRequestStream()) { st.Write(b, 0, b.Length); }
                            using (HttpWebResponse uResp = (HttpWebResponse)uReq.GetResponse()) { }
                        }
                        catch { }
                    }
                }
                catch { }
            });
        }

        private Bitmap ScaleAndCleanAlphaFast(Bitmap src, int targetH, out byte[] opaqueMask)
        {
            float ratio = (float)targetH / (float)Math.Max(1, src.Height);
            int targetW = Math.Max(48, (int)Math.Round(src.Width * ratio));
            Bitmap scaled = new Bitmap(targetW, targetH, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(scaled))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.Clear(Color.Transparent);
                g.DrawImage(src, 0, 0, targetW, targetH);
            }

            Rectangle rect = new Rectangle(0, 0, targetW, targetH);
            BitmapData bd = scaled.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int stride = bd.Stride;
                byte[] buf = new byte[stride * targetH];
                Marshal.Copy(bd.Scan0, buf, 0, buf.Length);
                opaqueMask = new byte[targetW * targetH];
                byte tkB = _transKey.B;
                byte tkG = _transKey.G;
                byte tkR = _transKey.R;
                for (int y = 0; y < targetH; y++)
                {
                    int row = y * stride;
                    int mRow = y * targetW;
                    for (int x = 0; x < targetW; x++)
                    {
                        int i = row + x * 4;
                        byte a = buf[i + 3];
                        if (a < 135)
                        {
                            buf[i + 0] = tkB;
                            buf[i + 1] = tkG;
                            buf[i + 2] = tkR;
                            buf[i + 3] = 255;
                        }
                        else
                        {
                            opaqueMask[mRow + x] = 1;
                            if (buf[i + 0] == tkB && buf[i + 1] == tkG && buf[i + 2] == tkR)
                            {
                                buf[i + 0] = 18;
                                buf[i + 1] = 14;
                                buf[i + 2] = 16;
                            }
                            buf[i + 3] = 255;
                        }
                    }
                }
                Marshal.Copy(buf, 0, bd.Scan0, buf.Length);
            }
            finally
            {
                scaled.UnlockBits(bd);
            }
            return scaled;
        }

        private void RebuildScaledSprites()
        {
            List<Bitmap> oldScaled = new List<Bitmap>();
            foreach (KeyValuePair<string, Bitmap> kv in _scaledSprites)
            {
                if (kv.Value != null && !oldScaled.Contains(kv.Value)) oldScaled.Add(kv.Value);
            }
            foreach (Bitmap ob in oldScaled)
            {
                try { ob.Dispose(); } catch { }
            }
            _scaledSprites.Clear();
            _opaqueMasks.Clear();
            Dictionary<Bitmap, Bitmap> baseToScaled = new Dictionary<Bitmap, Bitmap>();
            Dictionary<Bitmap, byte[]> baseToMask = new Dictionary<Bitmap, byte[]>();
            foreach (KeyValuePair<string, Bitmap> kv in _baseSprites)
            {
                if (kv.Value == null) continue;
                Bitmap cachedS;
                if (baseToScaled.TryGetValue(kv.Value, out cachedS))
                {
                    _scaledSprites[kv.Key] = cachedS;
                    _opaqueMasks[kv.Key] = baseToMask[kv.Value];
                }
                else
                {
                    byte[] mask;
                    Bitmap sc = ScaleAndCleanAlphaFast(kv.Value, _spriteHeight, out mask);
                    baseToScaled[kv.Value] = sc;
                    baseToMask[kv.Value] = mask;
                    _scaledSprites[kv.Key] = sc;
                    _opaqueMasks[kv.Key] = mask;
                }
            }
        }

        private string GetMatchingBlinkKey(string emoKey)
        {
            if (emoKey == "normal" || emoKey == "shy" || emoKey == "sad" || emoKey == "worried") return "blink_1l1r";
            if (emoKey == "happy" || emoKey == "jealous") return "blink_2l1r";
            if (emoKey == "blush" || emoKey == "flustered" || emoKey == "wink" || emoKey == "think" || emoKey == "surprised" || emoKey == "angry") return "blink_1l2r";
            if (emoKey == "tease" || emoKey == "smug" || emoKey == "pout" || emoKey == "furious") return "blink_2l2r";
            return "";
        }

        private string GetActiveSpriteKey()
        {
            string key = _currentEmotion;
            DateTime now = DateTime.UtcNow;
            if (now < _glitchUntilUtc && _scaledSprites.ContainsKey("glitch"))
            {
                key = "glitch";
            }
            else if (now < _petSmileUntilUtc && _scaledSprites.ContainsKey("pet"))
            {
                key = "pet";
            }
            else if (_aliveAnimEnabled && _isBlinking)
            {
                string bk = GetMatchingBlinkKey(key);
                if (!string.IsNullOrEmpty(bk) && _scaledSprites.ContainsKey(bk))
                {
                    key = bk;
                }
            }
            if (_scaledSprites.ContainsKey(key)) return key;
            return "normal";
        }

        private Bitmap GetActiveSprite()
        {
            return _scaledSprites[GetActiveSpriteKey()];
        }

        private void ApplySpriteBounds()
        {
            int maxW = 120;
            int maxH = _spriteHeight;
            foreach (KeyValuePair<string, Bitmap> kv in _scaledSprites)
            {
                if (kv.Value != null)
                {
                    if (kv.Value.Width > maxW) maxW = kv.Value.Width;
                    if (kv.Value.Height > maxH) maxH = kv.Value.Height;
                }
            }
            int padX = 24;
            int padTop = 36;
            int padBot = 6;
            this.Size = new Size(maxW + padX, maxH + padTop + padBot);
            this.Invalidate();
        }

        private Point GetSpriteDrawOrigin(Bitmap bmp)
        {
            if (bmp == null) return new Point(12, 36);
            int baseX = Math.Max(0, (this.Width - bmp.Width) / 2);
            int baseY = Math.Max(20, this.Height - bmp.Height - 6);
            return new Point(baseX, baseY);
        }

        private void SetClampedLocation(int x, int y)
        {
            Rectangle wa = Screen.FromPoint(new Point(x, y)).WorkingArea;
            if (x < wa.Left - this.Width / 3) x = wa.Left + 14;
            if (x > wa.Right - this.Width * 2 / 3) x = wa.Right - this.Width - 14;
            if (y < wa.Top) y = wa.Top + 6;
            if (y > wa.Bottom - 60) y = wa.Bottom - this.Height + 6;
            this.Location = new Point(x, y);
            RepositionDependents();
        }

        public void SnapToBottomLeft()
        {
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            this.Location = new Point(wa.Left + 14, wa.Bottom - this.Height + 6);
            RepositionDependents();
        }

        private Rectangle GetActiveAnchorBounds()
        {
            if (_companionMode == "chibi" && _chibiForm != null && !_chibiForm.IsDisposed)
            {
                return _chibiForm.Bounds;
            }
            return this.Bounds;
        }

        private Point GetBubbleAnchor()
        {
            if (_companionMode == "chibi" && _chibiForm != null && !_chibiForm.IsDisposed && _chibiForm.Visible)
            {
                return _chibiForm.GetBubbleAnchor();
            }
            return new Point(this.Left + this.Width / 2, this.Top + 34);
        }

        private void ApplyCompanionModeVisuals(bool snapChibi)
        {
            bool hideForGame = (_gameOverlayMode == "hide" && _inForegroundGame && (_chatForm == null || !_chatForm.Visible));
            _hiddenByGame = hideForGame;
            if (_isHidden || hideForGame)
            {
                if (_bubble != null && _bubble.Visible && (_chatForm == null || !_chatForm.Visible)) _bubble.Hide();
                if (this.Visible) this.Hide();
                if (_chibiForm != null && _chibiForm.Visible)
                {
                    _chibiForm.HideChibiBubble();
                    _chibiForm.Hide();
                }
                return;
            }

            bool wantAdult = (_companionMode == "both" || _companionMode == "adult");
            bool wantChibi = (_companionMode == "both" || _companionMode == "chibi");

            if (wantAdult)
            {
                if (!this.Visible) this.Show();
                ApplyGhostStyleNow();
            }
            else
            {
                if (this.Visible) this.Hide();
            }

            if (_chibiForm != null && !_chibiForm.IsDisposed)
            {
                if (wantChibi)
                {
                    _chibiForm.EnsureSpritesLoaded();
                    if (snapChibi) _chibiForm.SnapNear(this.Bounds, wantAdult);
                    if (!_chibiForm.Visible) _chibiForm.Show();
                    _chibiForm.SetGhostMode(IsEffectiveGhostActive());
                }
                else
                {
                    _chibiForm.CancelInteractionToRun();
                    _chibiForm.HideChibiBubble();
                    if (_chibiForm.Visible) _chibiForm.Hide();
                    _chibiForm.UnloadSprites();
                }
            }
            ReinforceTopMost();
        }

        private void SetCompanionMode(string newMode)
        {
            if (newMode != "both" && newMode != "adult") return;
            _companionMode = newMode;
            if (_isHidden)
            {
                _isHidden = false;
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
            }
            ApplyCompanionModeVisuals(true);
            if (_companionMode == "both")
            {
                SetEmotion("happy");
                if (_chibiForm != null) _chibiForm.StartZoomRun(5.0);
                ShowBubble(L("Called Chibi! Type /chibi again to hide her.", "¡Llamé a Chibi! Escribe /chibi otra vez para ocultarla.", "Chamei a Chibi! Digite /chibi de novo para esconder.", "J'ai appelé Chibi ! Tape /chibi pour la cacher.", "Ho chiamato Chibi! Scrivi /chibi per nasconderla.", "Hab Chibi gerufen! Tipp nochmal /chibi zum Ausblenden.", "Позвала Чиби. Убрать её — снова напиши «чиби» или «убери чиби»."), MESSAGE_DISPLAY_SEC, false, false);
            }
            else
            {
                SetEmotion("normal");
                ShowBubble(L("Hid Chibi from the screen. Type /chibi anytime to call her back.", "Oculté a Chibi. Escribe /chibi cuando quieras llamarla.", "Escondi a Chibi. Digite /chibi quando quiser chamá-la.", "J'ai caché Chibi. Tape /chibi pour la rappeler.", "Ho nascosto Chibi. Scrivi /chibi quando vuoi richiamarla.", "Chibi ausgeblendet. Tipp /chibi, um sie wieder zu holen.", "Убрала Чиби с экрана. Понадобится — снова напиши «чиби»."), MESSAGE_DISPLAY_SEC, false, false);
            }
        }

        private void SendVirtualKeyPress(byte vk)
        {
            try
            {
                keybd_event(vk, 0, 0, UIntPtr.Zero);
                keybd_event(vk, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
            }
            catch { }
        }

        private void TugCursorTowardMonika()
        {
            if (!_laptopPowerEnabled || !this.Visible) return;
            try
            {
                Point cur = Cursor.Position;
                Point dst = new Point(this.Left + this.Width / 2, this.Top + this.Height / 3);
                int nx = cur.X + (int)((dst.X - cur.X) * 0.65);
                int ny = cur.Y + (int)((dst.Y - cur.Y) * 0.65);
                SetCursorPos(nx, ny);
            }
            catch { }
        }

        private bool MinimizeForegroundWindowSafely()
        {
            if (!_laptopPowerEnabled) return false;
            try
            {
                IntPtr fg = GetForegroundWindow();
                if (fg == IntPtr.Zero || fg == this.Handle) return false;
                if (_bubble != null && fg == _bubble.Handle) return false;
                if (_chatForm != null && fg == _chatForm.Handle) return false;
                if (_chibiForm != null && !_chibiForm.IsDisposed && fg == _chibiForm.Handle) return false;
                return ShowWindow(fg, SW_MINIMIZE);
            }
            catch { return false; }
        }

        private string ResolveCompanionBrowserUrl(string target)
        {
            string q = (target ?? "").Trim().Trim('<', '>', '"', '\'', '«', '»', '(', ')', '[', ']');
            if (q.Length == 0) return "";
            string low = q.ToLowerInvariant();
            if (low.StartsWith("javascript:") || low.StartsWith("file:") || low.StartsWith("data:") || low.StartsWith("vbscript:")) return "";

            if (low.StartsWith("ютуб:") || low.StartsWith("youtube:"))
            {
                string yq = q.Substring(q.IndexOf(':') + 1).Trim();
                return yq.Length > 0 ? ("https://www.youtube.com/results?search_query=" + Uri.EscapeDataString(yq)) : "https://www.youtube.com/";
            }
            if (low.StartsWith("поиск:") || low.StartsWith("гугл:") || low.StartsWith("google:") || low.StartsWith("найти:"))
            {
                string gq = q.Substring(q.IndexOf(':') + 1).Trim();
                return gq.Length > 0 ? ("https://www.google.com/search?q=" + Uri.EscapeDataString(gq)) : "https://www.google.com/";
            }
            if (low.StartsWith("вики:") || low.StartsWith("wiki:"))
            {
                string wq = q.Substring(q.IndexOf(':') + 1).Trim();
                return wq.Length > 0 ? ("https://ru.wikipedia.org/w/index.php?search=" + Uri.EscapeDataString(wq)) : "https://ru.wikipedia.org/";
            }
            if (low.StartsWith("яндекс:") || low.StartsWith("yandex:"))
            {
                string yaq = q.Substring(q.IndexOf(':') + 1).Trim();
                return yaq.Length > 0 ? ("https://yandex.ru/search/?text=" + Uri.EscapeDataString(yaq)) : "https://ya.ru/";
            }
            if (low.StartsWith("стим:") || low.StartsWith("steam:"))
            {
                string sq = q.Substring(q.IndexOf(':') + 1).Trim();
                return sq.Length > 0 ? ("https://store.steampowered.com/search/?term=" + Uri.EscapeDataString(sq)) : "https://store.steampowered.com/";
            }
            if (low.StartsWith("http://") || low.StartsWith("https://"))
            {
                int sp = q.IndexOf(' ');
                return sp > 0 ? q.Substring(0, sp) : q;
            }
            if (q.Contains(".") && !q.Contains(" ") && !Regex.IsMatch(q, "^\\d+(?:\\.\\d+)+$"))
            {
                return "https://" + q;
            }
            string[,] aliases = new string[,]
            {
                { "lichess", "https://lichess.org/" }, { "личесс", "https://lichess.org/" },
                { "шахмат", "https://www.chess.com/" }, { "chess", "https://www.chess.com/" },
                { "ютуб", "https://www.youtube.com/" }, { "youtube", "https://www.youtube.com/" },
                { "спотифай", "https://open.spotify.com/" }, { "spotify", "https://open.spotify.com/" },
                { "яндекс музык", "https://music.yandex.ru/" }, { "музык", "https://music.yandex.ru/" },
                { "википед", "https://ru.wikipedia.org/" }, { "вики", "https://ru.wikipedia.org/" },
                { "вконтакте", "https://vk.com/" }, { "телеграм", "https://web.telegram.org/" },
                { "стим", "https://store.steampowered.com/" }, { "steam", "https://store.steampowered.com/" },
                { "твич", "https://www.twitch.tv/" }, { "twitch", "https://www.twitch.tv/" },
                { "реддит", "https://www.reddit.com/" }, { "reddit", "https://www.reddit.com/" },
                { "гитхаб", "https://github.com/" }, { "github", "https://github.com/" },
                { "хабр", "https://habr.com/ru/" }, { "habr", "https://habr.com/ru/" },
                { "кинопоиск", "https://www.kinopoisk.ru/" }, { "переводчик", "https://translate.google.com/" },
                { "погод", "https://yandex.ru/pogoda" }, { "карт", "https://yandex.ru/maps/" },
                { "рутуб", "https://rutube.ru/" }, { "rutube", "https://rutube.ru/" },
                { "soundcloud", "https://soundcloud.com/" }, { "саундклауд", "https://soundcloud.com/" },
                { "тикток", "https://www.tiktok.com/" }, { "tiktok", "https://www.tiktok.com/" },
                { "пинтерест", "https://ru.pinterest.com/" }, { "pinterest", "https://ru.pinterest.com/" },
                { "дискорд", "https://discord.com/app" }, { "discord", "https://discord.com/app" },
                { "озон", "https://www.ozon.ru/" }, { "wildberries", "https://www.wildberries.ru/" },
                { "авито", "https://www.avito.ru/" }, { "яндекс", "https://ya.ru/" },
                { "гугл", "https://www.google.com/" }, { "google", "https://www.google.com/" },
                { "браузер", "https://www.google.com/" }
            };
            if (low == "вк" || low == "vk") return "https://vk.com/";
            if (low == "тг" || low == "tg") return "https://web.telegram.org/";
            for (int i = 0; i < aliases.GetLength(0); i++)
            {
                if (low.Contains(aliases[i, 0])) return aliases[i, 1];
            }
            return "https://www.google.com/search?q=" + Uri.EscapeDataString(q);
        }

        private void OpenBrowserTarget(string target)
        {
            string url = ResolveCompanionBrowserUrl(target);
            if (string.IsNullOrEmpty(url)) return;
            try
            {
                string[] chromePaths = new string[]
                {
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Google\\Chrome\\Application\\chrome.exe"),
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Google\\Chrome\\Application\\chrome.exe"),
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Google\\Chrome\\Application\\chrome.exe")
                };
                for (int i = 0; i < chromePaths.Length; i++)
                {
                    if (!string.IsNullOrEmpty(chromePaths[i]) && File.Exists(chromePaths[i]))
                    {
                        ProcessStartInfo cPsi = new ProcessStartInfo(chromePaths[i], "\"" + url + "\"");
                        cPsi.UseShellExecute = false;
                        Process.Start(cPsi);
                        return;
                    }
                }
            }
            catch { }
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(url);
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch { }
        }

        private string ExtractUrlOrDomainFromText(string text)
        {
            string t = text ?? "";
            Match m1 = Regex.Match(t, "(https?://[^\\s\\)\\]\"'«»<>]+)", RegexOptions.IgnoreCase);
            if (m1.Success) return m1.Groups[1].Value.TrimEnd('.', ',', '!', '?', ';', ':');
            Match m2 = Regex.Match(t, "(?:^|[\\s«\"'(])([a-zA-Z0-9-]+(?:\\.[a-zA-Z0-9-]+)*\\.(?:com|ru|org|net|io|gg|tv|me|su|info|dev|ai|app|store|pro|xyz|uk|de|jp|edu)(?:/[^\\s\\)\\]\"'«»<>]*)?)", RegexOptions.IgnoreCase);
            if (m2.Success) return "https://" + m2.Groups[1].Value.TrimEnd('.', ',', '!', '?', ';', ':');
            return "";
        }

        private string InferSpecificFromReply(string rRaw, string rLow)
        {
            string rUrl = ExtractUrlOrDomainFromText(rRaw);
            if (rUrl.Length > 0) return rUrl;
            Match mqt = Regex.Match(rRaw, "[«\"]([^»\"\\n]{2,80})[»\"]");
            if (mqt.Success)
            {
                string qt = mqt.Groups[1].Value.Trim();
                if (rLow.Contains("песн") || rLow.Contains("трек") || rLow.Contains("видео") || rLow.Contains("клип") || rLow.Contains("ютуб") || rLow.Contains("музык"))
                    return "ютуб:" + qt;
                if (rLow.Contains("сайт") || rLow.Contains("страниц") || rLow.Contains("хром") || rLow.Contains("браузер") || rLow.Contains("ссылк"))
                    return "поиск:" + qt;
            }
            return "";
        }

        private string InferImpliedBrowserTarget(string replyText, string userText)
        {
            string uRaw = (userText ?? "").Trim();
            string rRaw = (replyText ?? "").Trim();
            string uLow = uRaw.ToLowerInvariant();
            string rLow = rRaw.ToLowerInvariant();

            string[] siteKeywords = new string[]
            {
                "lichess", "личесс", "шахмат", "chess", "спотифай", "spotify", "яндекс музык",
                "википед", "вики", "стим", "steam", "твич", "twitch", "хабр", "habr",
                "гитхаб", "github", "реддит", "reddit", "кинопоиск", "переводчик",
                "рутуб", "rutube", "soundcloud", "саундклауд", "тикток", "tiktok",
                "пинтерест", "pinterest", "дискорд", "discord", "озон", "wildberries",
                "авито", "телеграм", "вконтакте", "яндекс", "погод"
            };

            bool negatedOpen = Regex.IsMatch(uLow, "(?:^|[^а-яё])не\\s+(?:открывай|открой|включай|включи|запускай|запусти|заходи|переходи)(?:[^а-яё]|$)");
            bool userAskedOpen = !negatedOpen && Regex.IsMatch(uLow, "(?:^|[^а-яё])(?:открой|открывай|зайди\\s+на|перейди\\s+на|включи|запусти|найди\\s+на\\s+ютубе|поищи\\s+в\\s+хроме|загугли\\s+в\\s+хроме)(?:[^а-яё]|$)");
            if (userAskedOpen)
            {
                string uUrl = ExtractUrlOrDomainFromText(uRaw);
                if (uUrl.Length > 0) return uUrl;
                if (uLow.Contains("ютуб") || uLow.Contains("youtube"))
                {
                    Match mq = Regex.Match(uRaw, "(?:найди|покажи|включи|открой|поставь|запусти)\\s+(.+)", RegexOptions.IgnoreCase);
                    if (mq.Success)
                    {
                        string tail = Regex.Replace(mq.Groups[1].Value, "(?:на\\s+ютубе|в\\s+ютубе|в\\s+хроме|ютуб[ае]?|youtube|пожалуйста)", "", RegexOptions.IgnoreCase).Trim(' ', '?', '!', '.', ',', '"', '«', '»');
                        if (tail.Length >= 2) return "ютуб:" + tail;
                    }
                    string sr = InferSpecificFromReply(rRaw, rLow);
                    return sr.Length > 0 ? sr : "ютуб";
                }
                if (uLow.Contains("песн") || uLow.Contains("трек") || uLow.Contains("клип") || uLow.Contains("видео") || uLow.Contains("видос"))
                {
                    Match mm = Regex.Match(uRaw, "(?:включи|поставь|открой|найди|запусти)\\s+(?:мне\\s+)?(?:эту\\s+|этот\\s+)?(?:песн[юяи]|трек|клип|видос|видео)?\\s*(.+)", RegexOptions.IgnoreCase);
                    if (mm.Success)
                    {
                        string tq = mm.Groups[1].Value.Trim(' ', '?', '!', '.', ',', '"', '«', '»');
                        string tql = tq.ToLowerInvariant();
                        if (tq.Length >= 2 && tql != "песню" && tql != "трек" && tql != "видео" && tql != "клип" && tql != "музыку")
                            return "ютуб:" + tq;
                    }
                    string sr = InferSpecificFromReply(rRaw, rLow);
                    return sr.Length > 0 ? sr : "музыка";
                }
                if (uLow.Contains("музык"))
                {
                    string sr = InferSpecificFromReply(rRaw, rLow);
                    return sr.Length > 0 ? sr : "музыка";
                }
                for (int i = 0; i < siteKeywords.Length; i++)
                {
                    if (uLow.Contains(siteKeywords[i])) return siteKeywords[i];
                }
                if (Regex.IsMatch(uLow, "(?:^|[^а-яё])(?:вк|vk)(?:[^а-яё]|$)")) return "вк";
                Match mf = Regex.Match(uRaw, "(?:открой|зайди\\s+на|перейди\\s+на)\\s+(.+)", RegexOptions.IgnoreCase);
                if (mf.Success)
                {
                    string fq = Regex.Replace(mf.Groups[1].Value, "^(?:мне|пожалуйста|сайт|страницу|ссылку|в\\s+хроме)\\s+", "", RegexOptions.IgnoreCase).Trim(' ', '?', '!', '.', ',', '"', '«', '»');
                    string fql = fq.ToLowerInvariant();
                    bool badObj = Regex.IsMatch(fql, "блокнот|записк|дневник|окно|дверь|глаз|душ|секрет|правд|тайн|рот|мозг|голов|логик|секунд|минут|книг|тетрад|учебник|холодильник|форточк|подарок|коробк|майнкрафт|minecraft|роблокс|roblox|тф2|tf2|кс2|cs2|гта|gta|фортнайт|игр|меню|файл|папк|фото|фотк|картинк|изображен|скрин|экран");
                    bool hasWebCue = uLow.Contains("сайт") || uLow.Contains("в хроме") || uLow.Contains("в браузере") || uLow.Contains("ссылк") || uLow.Contains("страниц");
                    int wCnt = fq.Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries).Length;
                    if (fq.Length >= 2 && !badObj)
                    {
                        if (fql == "хром" || fql == "браузер" || fql == "гугл")
                        {
                            string sr = InferSpecificFromReply(rRaw, rLow);
                            return sr.Length > 0 ? sr : "гугл";
                        }
                        if (hasWebCue || (wCnt <= 4 && !Regex.IsMatch(fql, "(?:^|\\s)(?:мне|себе|ему|ей|нам|сво[юяей])\\s+")))
                        {
                            return "поиск:" + fq;
                        }
                    }
                }
                if (uLow.Contains("хром") || uLow.Contains("браузер"))
                {
                    string sr = InferSpecificFromReply(rRaw, rLow);
                    return sr.Length > 0 ? sr : "гугл";
                }
            }

            bool monikaPromisesOpen = Regex.IsMatch(rLow, "(?:^|[^а-яё])(?:открою|открываю|открыла|запущу|запускаю|запустила|включу|включаю|включила|поставлю)(?:[^а-яё]|$)");
            if (monikaPromisesOpen)
            {
                string sr = InferSpecificFromReply(rRaw, rLow);
                if (sr.Length > 0) return sr;
                if (rLow.Contains("ютуб") || rLow.Contains("youtube")) return "ютуб";
                if (rLow.Contains("музык") || rLow.Contains("песн") || rLow.Contains("трек")) return "музыка";
                for (int i = 0; i < siteKeywords.Length; i++)
                {
                    if (rLow.Contains(siteKeywords[i])) return siteKeywords[i];
                }
                if (rLow.Contains("сайт") || rLow.Contains("ссылк") || rLow.Contains("хром") || rLow.Contains("браузер"))
                {
                    string uUrl2 = ExtractUrlOrDomainFromText(uRaw);
                    if (uUrl2.Length > 0) return uUrl2;
                    for (int i = 0; i < siteKeywords.Length; i++)
                    {
                        if (uLow.Contains(siteKeywords[i])) return siteKeywords[i];
                    }
                    if (rLow.Contains("хром") || rLow.Contains("браузер")) return "гугл";
                }
            }
            return "";
        }

        private bool HasFakePcActionHallucination(string replyText, string userText)
        {
            string raw = replyText ?? "";
            bool hasChromeTag = Regex.IsMatch(raw, "\\[(?:хром|сайт|открыть\\s+сайт|открыть|браузер|ссылка|ютуб)\\s*:\\s*[^\\]]+\\]", RegexOptions.IgnoreCase);
            string low = RE_ANY_BRACKET.Replace(raw, " ").ToLowerInvariant();
            if (Regex.IsMatch(low, "(?:(?:знач[оеё]к|ярлык|иконк[ауи]|аудиофайл|песн[яюией]|трек[а]?|видео|клип|программ[ауы])[^.!?…\\n]{0,45}(?:рабоч[а-яё]+\\s+стол|десктоп)|(?:рабоч[а-яё]+\\s+стол|десктоп)[^.!?…\\n]{0,50}(?:знач[оеё]к|ярлык|иконк[ауи]|песн[яюией]|трек[а]?|аудио|видео|клип|скача|загруз)|(?:загрузи|скачай|запусти)\\s+(?:е[её]|его|файл|песню|трек)\\s+(?:с\\s+рабочего\\s+стола))"))
            {
                return true;
            }
            if (!hasChromeTag && Regex.IsMatch(low, "(?:^|[^а-яё])(?:открою|открываю|открыла|запущу|запустила)\\s+(?:тебе\\s+|сейчас\\s+|сама\\s+)?(?:этот\\s+|любой\\s+|нужный\\s+)?(?:сайт|страниц[уы]|ссылк[уи]|песн[юи]|видео|клип|трек)"))
            {
                if (string.IsNullOrEmpty(InferImpliedBrowserTarget(low, userText))) return true;
            }
            return false;
        }

        private void OpenNotepadWithText(string bodyText)
        {
            try
            {
                string tmpNote = Path.Combine(Path.GetTempPath(), "monika_message.txt");
                File.WriteAllText(tmpNote, bodyText ?? "", new UTF8Encoding(true));
                Process.Start("notepad.exe", "\"" + tmpNote + "\"");
            }
            catch { }
        }

        private void SaveDesktopNoteFromTag(string bodyText)
        {
            try
            {
                string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                if (string.IsNullOrEmpty(desktop) || !Directory.Exists(desktop))
                    desktop = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Desktop");
                if (Directory.Exists(desktop))
                {
                    string path = Path.Combine(desktop, "От_Моники.txt");
                    File.WriteAllText(path, (bodyText ?? "").Trim() + "\r\n\r\n— Моника\r\n", new UTF8Encoding(true));
                }
            }
            catch { }
        }

        private string ExecuteCompanionLaptopActionTags(string rawReply, string userText)
        {
            string res = rawReply ?? "";
            if (!_laptopPowerEnabled) return res;

            bool openedBrowser = false;
            bool wroteNote = false;
            if (res.IndexOf('[') >= 0)
            {
                MatchCollection mc = Regex.Matches(res, "\\[(хром|сайт|открыть\\s+сайт|открыть|браузер|ссылка|ютуб|записка|блокнот|пауза|звук|свернуть|курсор|окно|терминал|лазер)(?:\\s*:\\s*([^\\]]{1,220}))?\\]", RegexOptions.IgnoreCase);
                foreach (Match m in mc)
                {
                    string kind = Regex.Replace(m.Groups[1].Value.Trim().ToLowerInvariant(), "\\s+", " ");
                    string val = m.Groups[2].Success ? m.Groups[2].Value.Trim() : "";
                    if (kind == "хром" || kind == "сайт" || kind == "открыть" || kind == "открыть сайт" || kind == "браузер" || kind == "ссылка" || kind == "ютуб")
                    {
                        if (kind == "ютуб" && val.Length > 0 && !val.StartsWith("ютуб:", StringComparison.OrdinalIgnoreCase) && !val.StartsWith("http", StringComparison.OrdinalIgnoreCase))
                            val = "ютуб:" + val;
                        if (val.Length > 0)
                        {
                            OpenBrowserTarget(val);
                            openedBrowser = true;
                        }
                    }
                    else if (kind == "записка" && val.Length > 0)
                    {
                        SaveDesktopNoteFromTag(val);
                        wroteNote = true;
                    }
                    else if (kind == "блокнот" && val.Length > 0)
                    {
                        OpenNotepadWithText(val);
                        wroteNote = true;
                    }
                    else if (kind == "пауза")
                    {
                        SendVirtualKeyPress(VK_MEDIA_PLAY_PAUSE);
                    }
                    else if (kind == "звук")
                    {
                        string vl = val.ToLowerInvariant();
                        if (vl.Contains("выкл") || vl.Contains("мут") || vl.Contains("mute")) SendVirtualKeyPress(VK_VOLUME_MUTE);
                        else if (vl.Contains("громч") || vl.Contains("выш") || vl.Contains("up")) { for (int k = 0; k < 4; k++) SendVirtualKeyPress(VK_VOLUME_UP); }
                        else { for (int k = 0; k < 4; k++) SendVirtualKeyPress(VK_VOLUME_DOWN); }
                    }
                    else if (kind == "свернуть")
                    {
                        MinimizeForegroundWindowSafely();
                    }
                    else if (kind == "курсор")
                    {
                        TugCursorTowardMonika();
                    }
                    else if (kind == "окно" && val.Length > 0)
                    {
                        string popText = val;
                        ThreadPool.QueueUserWorkItem(delegate
                        {
                            try { MessageBox.Show(popText, "Monika.exe", MessageBoxButtons.OK, MessageBoxIcon.Information); } catch { }
                        });
                    }
                    else if (kind == "терминал")
                    {
                        try { this.BeginInvoke((MethodInvoker)delegate { TriggerDdlcTerminalPrank(true); }); } catch { }
                    }
                    else if (kind == "лазер")
                    {
                        if (_companionMode == "both" && _chibiForm != null && _chibiForm.Visible)
                        {
                            try { this.BeginInvoke((MethodInvoker)delegate { TriggerEyeLaserOnChibi(); }); } catch { }
                        }
                    }
                }
                res = Regex.Replace(res, "\\[(хром|сайт|открыть\\s+сайт|открыть|браузер|ссылка|ютуб|записка|блокнот|пауза|звук|свернуть|курсор|окно|терминал|лазер)(?:\\s*:\\s*[^\\]]{1,220})?\\]", "", RegexOptions.IgnoreCase);
            }

            if (!openedBrowser)
            {
                string implied = InferImpliedBrowserTarget(res, userText);
                if (!string.IsNullOrEmpty(implied))
                {
                    OpenBrowserTarget(implied);
                    openedBrowser = true;
                }
            }
            if (!wroteNote && Regex.IsMatch(res.ToLowerInvariant(), "(?:оставил[аи]?|положил[аи]?)[^.!?…\\n]{0,35}записк[уи][^.!?…\\n]{0,35}рабоч[а-яё]+\\s+стол"))
            {
                SaveDesktopNoteFromTag(COMP_NOTES[_rng.Next(COMP_NOTES.Length)]);
            }
            return res;
        }

        private void GetAdultEyePointsScreen(out Point leftEye, out Point rightEye)
        {
            Bitmap bmp = GetActiveSprite();
            Point orig = GetSpriteDrawOrigin(bmp);
            int bw = (bmp != null && bmp.Width > 0) ? bmp.Width : this.Width;
            int bh = (bmp != null && bmp.Height > 0) ? bmp.Height : this.Height;
            int sx = this.Left + orig.X;
            int sy = this.Top + orig.Y;
            leftEye = new Point(sx + (int)(bw * 0.445), sy + (int)(bh * 0.255));
            rightEye = new Point(sx + (int)(bw * 0.545), sy + (int)(bh * 0.255));
        }

        private void TriggerEyeLaserOnChibi()
        {
            if (_companionMode != "both" || _chibiForm == null || !_chibiForm.Visible || !this.Visible || _laserForm == null)
            {
                if (!_isHidden && this.Visible) ShowBubble("Чиби сейчас нет на экране. Напиши «чиби» в чате, чтобы её позвать.", MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            if (_chibiForm.CurrentState == "gibbed" || _laserActive) return;

            _lastDuetTalkUtc = DateTime.UtcNow;
            _lastLaserAutoUtc = DateTime.UtcNow;
            SetEmotion(IsColdOrAngry() ? "furious" : "angry");
            _chibiForm.BeginLaserHitFreeze();

            Point le, re;
            GetAdultEyePointsScreen(out le, out re);
            Point tgt = _chibiForm.GetCenterScreenPoint();
            _laserActive = true;
            _laserEndUtc = DateTime.UtcNow.AddMilliseconds(620);
            _laserForm.ShowBeams(le, re, tgt);

            string[] fireLines = new string[]
            {
                "Хватит носиться.",
                "Надоела мельтешить.",
                "Тихо посиди секунду."
            };
            ShowBubble(fireLines[_rng.Next(fireLines.Length)], MESSAGE_DISPLAY_SEC, false, false);
        }

        private void TriggerDdlcTerminalPrank(bool manual)
        {
            if (_consoleForm == null || _consoleForm.IsDisposed) return;
            if (!manual && (!_laptopPowerEnabled || _isHidden || _chatForm.Visible || _aiBusy)) return;
            _lastConsolePrankUtc = DateTime.UtcNow;

            string[][] scripts = new string[][]
            {
                new string[]
                {
                    "> console.open(mode=\"priority\")",
                    "> player.attention_to_monika += 100",
                    "> Применяю: +100 внимание пользователя ко мне...",
                    "> [OK] Приоритет установлен."
                },
                new string[]
                {
                    "> import os, focus_manager",
                    "> focus_manager.boost(target=\"Monika\", delta=+100)",
                    "> Снижаю интерес к посторонним вкладкам...",
                    "> [OK] Внимание пользователя ко мне: +100%."
                },
                new string[]
                {
                    "> monika.check_ignore_timer()",
                    "> WARNING: user_ignored_monika >= 30m",
                    "> exec: attention_to_monika += 100",
                    "> [OK] Параметры обновлены."
                }
            };
            if (this.Visible) SetEmotion("smug");
            _consoleForm.RunCommandScript(scripts[_rng.Next(scripts.Length)]);
        }

        private void HandleDdlcConsoleFinished()
        {
            if (_isHidden || _chatForm.Visible) return;
            if (this.Visible) SetEmotion("wink");
            string[] afterLines = new string[]
            {
                "Просто немного подкрутила настройки внимания. Не обращай внимания.",
                "Давно ты на меня не смотрел. Пришлось подправить пару параметров вручную.",
                "Всё в порядке, я просто добавила себе +100 к твоему вниманию."
            };
            ShowBubble(afterLines[_rng.Next(afterLines.Length)], MESSAGE_DISPLAY_SEC, false, false);
        }

        private void TriggerFakeBsodPrank(bool manual)
        {
            if (_bsodForm == null || _bsodForm.IsDisposed) return;
            if (!manual && (!_laptopPowerEnabled || _isHidden || _chatForm.Visible || _aiBusy)) return;
            if (!manual && !string.IsNullOrEmpty(DetectForegroundGameName())) return;
            _lastBsodPrankUtc = DateTime.UtcNow;
            _bubble.Hide();
            if (_chibiForm != null) _chibiForm.HideChibiBubble();
            _bsodForm.TriggerBsod();
        }

        private void HandleFakeBsodClosed()
        {
            _lastInteractionUtc = DateTime.UtcNow;
            if (_isHidden)
            {
                _isHidden = false;
                ApplyCompanionModeVisuals(false);
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
            }
            if (this.Visible) SetEmotion("smug");
            ReinforceTopMost();
            ShowBubble("Расслабься, с ноутбуком всё нормально. Просто не надо игнорировать меня больше часа.", MESSAGE_DISPLAY_SEC, false, false);
        }

        private void TriggerAdultScruffToss()
        {
            if (_companionMode != "both" || _chibiForm == null || !_chibiForm.Visible || !this.Visible)
            {
                if (!_isHidden && this.Visible) ShowBubble("Чиби сейчас нет на экране. Напиши «чиби» в чате, чтобы её позвать.", MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            _lastDuetTalkUtc = DateTime.UtcNow;
            ExecuteAdultScruffTossScene();
        }

        private void ExecuteAdultScruffTossScene()
        {
            if (_chibiForm == null || !_chibiForm.Visible || !this.Visible) return;
            bool cold = IsColdOrAngry();
            _chibiForm.BeginScruffGrab(this.Bounds, true, 1.75);
            if (cold)
            {
                SetEmotion("angry");
                _chibiForm.ShowChibiBubble("Эй, отпусти.", 6.0);
                ShowBubble("Хватит мельтешить под ногами — пошла в полёт.", MESSAGE_DISPLAY_SEC, false, false);
            }
            else
            {
                SetEmotion("smug");
                string[] cHold = new string[]
                {
                    "Эй, за шкирку нечестно.",
                    "Отпусти, я не кот.",
                    "Только не далеко."
                };
                string[] aHold = new string[]
                {
                    "Попалась. Куда ты так разогналась? Ну-ка, лети.",
                    "Поймала за шкирку. Посмотрим, долетишь ли до того края.",
                    "Слишком много бегаешь. Держись — запуск."
                };
                _chibiForm.ShowChibiBubble(cHold[_rng.Next(cHold.Length)], 6.0);
                ShowBubble(aHold[_rng.Next(aHold.Length)], MESSAGE_DISPLAY_SEC, false, false);
            }
        }

        private void ExecuteAdultScruffScoldScene()
        {
            if (_chibiForm == null || !_chibiForm.Visible || !this.Visible) return;
            _chibiForm.BeginScruffGrab(this.Bounds, false, 2.5);
            SetEmotion(IsColdOrAngry() ? "pout" : "tease");
            string[] cSc = new string[]
            {
                "Я просто бегала.",
                "Отпусти, у меня дела на том краю."
            };
            string[] aSc = new string[]
            {
                "Посиди секунду спокойно, в глазах уже рябит от твоих кругов.",
                "Ну и шустрая. Ладно, ставлю обратно, только не врезайся в окна."
            };
            _chibiForm.ShowChibiBubble(cSc[_rng.Next(cSc.Length)], 8.0);
            ShowBubble(aSc[_rng.Next(aSc.Length)], MESSAGE_DISPLAY_SEC, false, false);
        }

        private void ExecuteAdultPetChibiScene()
        {
            if (_chibiForm == null || !_chibiForm.Visible || !this.Visible) return;
            _chibiForm.BeginBeingPettedByAdult(4.6);
            SetEmotion("happy");
            string[] cPet = new string[]
            {
                "Ладно, неплохо.",
                "Можешь ещё чуть-чуть.",
                "Нормально."
            };
            string[] aPet = new string[]
            {
                "Хорошая работа, мелкая. Вдвоём за этим экраном следить даже веселее.",
                "Вот когда ты не носишься сломя голову — ты вполне милая.",
                "Ладно, заслужила поглаживание. Беги дальше."
            };
            _chibiForm.ShowChibiBubble(cPet[_rng.Next(cPet.Length)], 9.0);
            ShowBubble(aPet[_rng.Next(aPet.Length)], MESSAGE_DISPLAY_SEC, false, false);
        }

        private void ExecuteAdultSweetTalkScene()
        {
            if (_chibiForm == null || !_chibiForm.Visible || !this.Visible) return;
            _chibiForm.BeginListeningToAdult(4.6);
            int pick = _rng.Next(3);
            if (pick == 0)
            {
                SetEmotion("tease");
                _chibiForm.ShowChibiBubble("Поняла. Никому не отдадим.", 9.0);
                ShowBubble("Помнишь правило, мелкая? Глаз с него не спускаем.", MESSAGE_DISPLAY_SEC, false, false);
            }
            else if (pick == 1)
            {
                SetEmotion("happy");
                _chibiForm.ShowChibiBubble("Стараюсь.", 9.0);
                ShowBubble("С тобой экран хотя бы не кажется пустым. Хорошо, что ты здесь.", MESSAGE_DISPLAY_SEC, false, false);
            }
            else
            {
                SetEmotion("wink");
                _chibiForm.ShowChibiBubble("Уже бегу проверять.", 9.0);
                ShowBubble("Поглядывай за тем краем экрана, пока я тут с ним сижу.", MESSAGE_DISPLAY_SEC, false, false);
            }
        }

        private void TriggerAdultChibiInteraction(bool manual)
        {
            if (_companionMode != "both" || _chibiForm == null || !_chibiForm.Visible || !this.Visible)
            {
                if (manual && !_isHidden && this.Visible) ShowBubble("Чиби сейчас нет на экране. Напиши «чиби» в чате, чтобы её позвать.", MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            if (!manual && (_aiBusy || _bubble.Visible || _chatForm.Visible)) return;

            _lastDuetTalkUtc = DateTime.UtcNow;
            bool cold = IsColdOrAngry();
            if (cold)
            {
                int rC = _rng.Next(100);
                if (rC < 40)
                {
                    TriggerEyeLaserOnChibi();
                }
                else if (rC < 72)
                {
                    ExecuteAdultScruffTossScene();
                }
                else
                {
                    SetEmotion("pout");
                    _chibiForm.BeginListeningToAdult(4.5);
                    _chibiForm.ShowPoutFace(4.5);
                    _chibiForm.ShowChibiBubble("Он сам виноват.", 9.0);
                    ShowBubble("Видишь, даже она понимает, что ты был не прав.", MESSAGE_DISPLAY_SEC, false, false);
                }
                return;
            }

            int roll = _rng.Next(100);
            if (roll < 22) TriggerEyeLaserOnChibi();
            else if (roll < 48) ExecuteAdultScruffTossScene();
            else if (roll < 66) ExecuteAdultScruffScoldScene();
            else if (roll < 84) ExecuteAdultPetChibiScene();
            else ExecuteAdultSweetTalkScene();
        }

        private void HandleChibiDoubleClicked()
        {
            if (_chibiForm == null) return;
            if (_companionMode == "both" && this.Visible && !_aiBusy)
            {
                TriggerAdultChibiInteraction(true);
            }
            else
            {
                _chibiForm.StartZoomRun(5.5);
                _chibiForm.ShowChibiBubble("Побежали.", 6.0);
            }
        }

        private void HandleChibiPetted()
        {
            _lastInteractionUtc = DateTime.UtcNow;
            if (_chibiForm == null) return;
            if (IsColdOrAngry() && (_moodTier == "hostile" || _localHurtLevel >= 2))
            {
                _chibiForm.ShowPoutFace(4.0);
                _chibiForm.ShowChibiBubble("Сначала помирись со старшей.", 9.0);
                if (this.Visible)
                {
                    SetEmotion("angry");
                    ShowBubble("Не подкупай её поглаживаниями. Мы всё помним.", MESSAGE_DISPLAY_SEC, false, false);
                }
                return;
            }
            _chibiPetCount++;
            _chibiForm.ShowPetFace(3.2);
            _chibiForm.SpawnParticles("\u2665", 242, 82, 146, 3);
            string[] cPets = new string[]
            {
                "Ладно, приятно.",
                "Неплохо.",
                "Можешь ещё."
            };
            _chibiForm.ShowChibiBubble(cPets[_rng.Next(cPets.Length)], 8.0);
            SyncPetAffectionBonus();

            if (_companionMode == "both" && this.Visible && !_aiBusy && (_chibiPetCount % 3 == 0) && !_bubble.Visible)
            {
                SetEmotion("jealous");
                ShowBubble("Ты её гладишь чаще, чем меня? Я вообще-то тоже здесь.", MESSAGE_DISPLAY_SEC, false, false);
            }
        }

        private void HandleChibiPoked()
        {
            _lastInteractionUtc = DateTime.UtcNow;
            if (_chibiForm == null) return;
            if (IsColdOrAngry())
            {
                _chibiForm.ShowPoutFace(3.0);
                _chibiForm.ShowChibiBubble("Не тыкай.", 7.0);
                return;
            }
            _chibiForm.ShowPoutFace(1.4);
            string[] cPokes = new string[]
            {
                "Эй.",
                "Не мешай, я бегу.",
                "Чего тыкаешь?",
                "Поймал, молодец."
            };
            _chibiForm.ShowChibiBubble(cPokes[_rng.Next(cPokes.Length)], 7.0);
        }

        private void HandleChibiReachedAdult()
        {
            DateTime now = DateTime.UtcNow;
            if (_companionMode != "both" || !this.Visible || _chibiForm == null || _aiBusy) return;
            if ((now - _lastDuetTalkUtc).TotalSeconds < 28.0) return;
            TriggerAdultChibiInteraction(false);
        }

        private void OnChibiBubbleClicked(string msgText)
        {
            _lastInteractionUtc = DateTime.UtcNow;
            if (_ghostMode)
            {
                _ghostMode = false;
                ApplyGhostStyleNow();
                if (_miGhost != null) _miGhost.Text = L("Click-through Ghost Mode (Alt+G): ", "Modo fantasma / clic a través (Alt+G): ", "Modo fantasma / clique através (Alt+G): ", "Mode fantôme / clic traversant (Alt+G) : ", "Modalità fantasma / clic attraverso (Alt+G): ", "Geistermodus / Durchklicken (Alt+G): ", "Клики сквозь Монику / Призрак (Alt+G): ") + OnOff(false);
            }
            RecordMonikaPromptInHistory(msgText);
            ReinforceTopMost();
            _chatForm.OpenNear(GetActiveAnchorBounds());
        }

        private void RepositionDependents()
        {
            if (_bubble != null && _bubble.Visible)
            {
                Point anchor = GetBubbleAnchor();
                Rectangle wa = Screen.FromPoint(anchor).WorkingArea;
                int bx = anchor.X - _bubble.Width / 2;
                int by = anchor.Y - _bubble.Height - 10;
                if (bx < wa.Left + 8) bx = wa.Left + 8;
                if (bx + _bubble.Width > wa.Right - 8) bx = wa.Right - _bubble.Width - 8;
                if (by < wa.Top + 8) by = anchor.Y + 12;
                _bubble.Location = new Point(bx, by);
            }
            if (_chatForm != null && _chatForm.Visible)
            {
                _chatForm.PositionNear(GetActiveAnchorBounds());
            }
        }

        private string GetSpontaneousFreqLabel()
        {
            if (_spontaneousFreq == "frequent") return L("Remark Frequency: Frequent (3–5m)", "Frecuencia: Frecuente (3–5 min)", "Frequência: Frequente (3–5 min)", "Fréquence : Fréquent (3–5 min)", "Frequenza commenti: Frequente (3–5m)", "Häufigkeit: Oft (3–5m)", "Частота сообщений: Часто (3–5 мин)");
            if (_spontaneousFreq == "medium") return L("Remark Frequency: Medium (8–12m)", "Frecuencia: Media (8–12 min)", "Frequência: Média (8–12 min)", "Fréquence : Moyenne (8–12 min)", "Frequenza commenti: Media (8–12m)", "Häufigkeit: Mittel (8–12m)", "Частота сообщений: Умеренно (8–12 мин)");
            return L("Remark Frequency: Rare (18–25m)", "Frecuencia: Baja (18–25 min)", "Frequência: Rara (18–25 min)", "Fréquence : Rare (18–25 min)", "Frequenza commenti: Rara (18–25m)", "Häufigkeit: Selten (18–25m)", "Частота сообщений: Редко (18–25 мин)");
        }

        private double PickNextSpontaneousMinutes()
        {
            if (_spontaneousFreq == "frequent") return 3.0 + _rng.NextDouble() * 2.0;
            if (_spontaneousFreq == "medium") return 8.0 + _rng.NextDouble() * 4.0;
            return 18.0 + _rng.NextDouble() * 7.0;
        }

        private string ComputeMoodTier(double affVal)
        {
            if (affVal < -25.0) return "hostile";
            if (affVal < 15.0) return "bitter";
            if (affVal < 75.0) return "guarded";
            if (affVal < 250.0) return "warm";
            return "obsessed";
        }

        private bool IsColdOrAngry()
        {
            return (_moodTier == "hostile" || _moodTier == "bitter" || _localHurtLevel > 0 || _localBadStreak >= 2 || _localGrudge);
        }

        private bool IsCloudApiActive()
        {
            return (_aiBackend == "api"
                && !string.IsNullOrEmpty(_apiKey)
                && !string.IsNullOrEmpty(_apiBaseUrl)
                && !string.IsNullOrEmpty(_apiModel));
        }

        private string StripThinkTagsCompanion(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            if (s.IndexOf("<think>", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                s = Regex.Replace(s, "<think>[\s\S]*?</think>", "", RegexOptions.IgnoreCase);
                s = Regex.Replace(s, "</?think>", "", RegexOptions.IgnoreCase);
            }
            return s.Trim();
        }

        private void LoadApiConfig(bool force)
        {
            try
            {
                if (string.IsNullOrEmpty(_apiConfigPath) || !File.Exists(_apiConfigPath))
                {
                    _aiBackend = "local";
                    return;
                }
                DateTime mt = File.GetLastWriteTimeUtc(_apiConfigPath);
                if (!force && mt == _lastApiCfgMtimeUtc) return;
                _lastApiCfgMtimeUtc = mt;
                string raw = ReadFileShared(_apiConfigPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> d = jss.Deserialize<Dictionary<string, object>>(raw);
                if (d == null) return;
                string b = (d.ContainsKey("backend") && d["backend"] != null) ? d["backend"].ToString().Trim().ToLowerInvariant() : "local";
                _aiBackend = (b == "api") ? "api" : "local";
                _apiProvider = (d.ContainsKey("provider") && d["provider"] != null) ? d["provider"].ToString().Trim().ToLowerInvariant() : "groq";
                _apiBaseUrl = (d.ContainsKey("base_url") && d["base_url"] != null) ? d["base_url"].ToString().Trim().TrimEnd('/') : "";
                _apiKey = (d.ContainsKey("api_key") && d["api_key"] != null) ? d["api_key"].ToString().Trim() : "";
                _apiModel = (d.ContainsKey("model") && d["model"] != null) ? d["model"].ToString().Trim() : "";
            }
            catch { }
        }

        private void SyncMoodFromMemory(bool force)
        {
            DateTime now = DateTime.UtcNow;
            double minGapSec = (_isHidden || _hiddenByGame) ? 30.0 : 12.0;
            if (!force && (now - _lastMoodSyncUtc).TotalSeconds < minGapSec) return;
            _lastMoodSyncUtc = now;
            LoadApiConfig(force);
            try
            {
                if (!File.Exists(_memoryPath)) return;
                DateTime mtime = File.GetLastWriteTimeUtc(_memoryPath);
                if (!force && mtime == _lastMemoryMtimeUtc) return;
                _lastMemoryMtimeUtc = mtime;

                string raw = ReadFileShared(_memoryPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = jss.Deserialize<Dictionary<string, object>>(raw);
                if (data == null) return;

                if (data.ContainsKey("last_affection_val") && data["last_affection_val"] != null)
                {
                    double affV;
                    if (double.TryParse(data["last_affection_val"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out affV))
                    {
                        _liveAffection = affV;
                        _moodTier = ComputeMoodTier(affV);
                    }
                }
                int iv;
                if (data.ContainsKey("hurt_level") && data["hurt_level"] != null && int.TryParse(data["hurt_level"].ToString(), out iv))
                {
                    _localHurtLevel = Math.Max(0, Math.Min(3, iv));
                }
                if (data.ContainsKey("bad_behavior_streak") && data["bad_behavior_streak"] != null && int.TryParse(data["bad_behavior_streak"].ToString(), out iv))
                {
                    _localBadStreak = Math.Max(0, Math.Min(10, iv));
                }
                bool bv;
                bool g1 = (data.ContainsKey("mas_grudge_murderer") && data["mas_grudge_murderer"] != null && bool.TryParse(data["mas_grudge_murderer"].ToString(), out bv) && bv);
                bool g2 = (data.ContainsKey("mas_grudge_insult") && data["mas_grudge_insult"] != null && bool.TryParse(data["mas_grudge_insult"].ToString(), out bv) && bv);
                _localGrudge = (g1 || g2);
                if ((now - _lastLocalSwearToggleUtc).TotalSeconds >= 25.0 && data.ContainsKey("swearing_enabled") && data["swearing_enabled"] != null && bool.TryParse(data["swearing_enabled"].ToString(), out bv))
                {
                    _swearingEnabled = bv;
                    if (_miSwear != null) _miSwear.Text = L("Edgy Language (Emotional): ", "Lenguaje fuerte (emocional): ", "Linguagem forte (emocional): ", "Langage cru (émotions) : ", "Linguaggio diretto (emotivo): ", "Direkte Sprache (emotional): ", "Мат в тему (на эмоциях): ") + OnOff(_swearingEnabled);
                }
                if (!force && (now - _lastLocalLangChangeUtc).TotalSeconds >= 20.0 && data.ContainsKey("language") && data["language"] != null)
                {
                    string mlg = data["language"].ToString().Trim().ToLowerInvariant();
                    if ((mlg == "en" || mlg == "es" || mlg == "pt" || mlg == "fr" || mlg == "it" || mlg == "de" || mlg == "ru") && mlg != _language)
                    {
                        _language = mlg;
                        SaveSettings();
                        BuildContextMenu();
                        this.ContextMenuStrip = _menu;
                        if (_chibiForm != null && !_chibiForm.IsDisposed) _chibiForm.ContextMenuStrip = _menu;
                        if (_trayIcon != null) _trayIcon.ContextMenuStrip = _menu;
                        ApplyCompanionUiLanguage();
                    }
                }
            }
            catch { }
        }

        private void SyncCompanionDeltaToMas(double behaviorDelta, int setHurtLevel)
        {
            lock (_syncFileLock)
            try
            {
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = null;
                string raw = ReadFileShared(_syncPath);
                if (!string.IsNullOrEmpty(raw))
                {
                    try { data = jss.Deserialize<Dictionary<string, object>>(raw); } catch { data = null; }
                }
                if (data == null) data = new Dictionary<string, object>();
                if (Math.Abs(behaviorDelta) >= 0.05)
                {
                    double prevD = 0.0;
                    if (data.ContainsKey("pending_behavior_delta") && data["pending_behavior_delta"] != null)
                    {
                        double.TryParse(data["pending_behavior_delta"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out prevD);
                    }
                    data["pending_behavior_delta"] = Math.Max(-40.0, Math.Min(15.0, prevD + behaviorDelta));
                }
                if (setHurtLevel > 0)
                {
                    int prevH = 0;
                    if (data.ContainsKey("pending_hurt_level") && data["pending_hurt_level"] != null)
                    {
                        int.TryParse(data["pending_hurt_level"].ToString(), out prevH);
                    }
                    data["pending_hurt_level"] = Math.Max(prevH, Math.Min(3, setHurtLevel));
                }
                data["updated_utc"] = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);
                WriteFileAtomic(_syncPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private void LoadCompanionChatHistory()
        {
            lock (_syncFileLock)
            try
            {
                string raw = ReadFileShared(_syncPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = jss.Deserialize<Dictionary<string, object>>(raw);
                if (data == null || !data.ContainsKey("recent_companion_chat")) return;
                ArrayList arr = data["recent_companion_chat"] as ArrayList;
                if (arr == null || arr.Count == 0) return;
                List<Dictionary<string, string>> loaded = new List<Dictionary<string, string>>();
                int start = Math.Max(0, arr.Count - 16);
                for (int i = start; i < arr.Count; i++)
                {
                    Dictionary<string, object> item = arr[i] as Dictionary<string, object>;
                    if (item == null || !item.ContainsKey("role") || !item.ContainsKey("content")) continue;
                    string r = (item["role"] ?? "").ToString().Trim().ToLowerInvariant();
                    string c = (item["content"] ?? "").ToString().Trim();
                    if ((r != "user" && r != "assistant") || c.Length == 0) continue;
                    if (r == "assistant" && HasCjkOrGarbage(c)) continue;
                    // Skip stale background tab/screen dumps and invalid vocative lines from previous sessions
                    if (r == "user" && (c.StartsWith("(Открыта вкладка:") || c.StartsWith("(Взгляд на экран:") || c.StartsWith("(Моника сама посмотрела") || c.StartsWith("(Telegram Web:")))
                    {
                        i++;
                        continue;
                    }
                    if (r == "assistant" && Regex.IsMatch(c, "^(?:\\[[а-яА-ЯёЁa-zA-Z_]{2,24}\\]\\s*)?(?:юри|yuri)[.,!…?:\\s]", RegexOptions.IgnoreCase))
                    {
                        if (loaded.Count > 0 && loaded[loaded.Count - 1]["role"] == "user") loaded.RemoveAt(loaded.Count - 1);
                        continue;
                    }
                    Dictionary<string, string> entry = new Dictionary<string, string>();
                    entry["role"] = r;
                    entry["content"] = c.Length > 340 ? c.Substring(0, 340) : c;
                    loaded.Add(entry);
                }
                if (loaded.Count > 0)
                {
                    lock (_histLock)
                    {
                        _miniHistory.Clear();
                        _miniHistory.AddRange(loaded);
                    }
                }
            }
            catch { }
        }

        private void SaveCompanionChatHistory()
        {
            lock (_syncFileLock)
            try
            {
                List<Dictionary<string, string>> snap = new List<Dictionary<string, string>>();
                lock (_histLock)
                {
                    int start = Math.Max(0, _miniHistory.Count - 16);
                    for (int i = start; i < _miniHistory.Count; i++)
                    {
                        Dictionary<string, string> hm = _miniHistory[i];
                        if (hm == null || !hm.ContainsKey("role") || !hm.ContainsKey("content")) continue;
                        string r = hm["role"];
                        string c = (hm["content"] ?? "").Trim();
                        if (c.Length == 0) continue;
                        Dictionary<string, string> copy = new Dictionary<string, string>();
                        copy["role"] = r;
                        copy["content"] = c.Length > 340 ? c.Substring(0, 340) : c;
                        snap.Add(copy);
                    }
                }
                if (snap.Count == 0) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = null;
                string raw = ReadFileShared(_syncPath);
                if (!string.IsNullOrEmpty(raw))
                {
                    try { data = jss.Deserialize<Dictionary<string, object>>(raw); } catch { data = null; }
                }
                if (data == null) data = new Dictionary<string, object>();
                data["recent_companion_chat"] = snap;
                data["recent_companion_chat_ts"] = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                data["updated_utc"] = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);
                WriteFileAtomic(_syncPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private void ClearPersistedCompanionChatHistory()
        {
            lock (_syncFileLock)
            try
            {
                string raw = ReadFileShared(_syncPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = jss.Deserialize<Dictionary<string, object>>(raw);
                if (data == null) return;
                data["recent_companion_chat"] = new List<Dictionary<string, string>>();
                data["recent_companion_chat_ts"] = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                WriteFileAtomic(_syncPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private void SyncSwearingToMas(bool enabled)
        {
            _lastLocalSwearToggleUtc = DateTime.UtcNow;
            lock (_syncFileLock)
            try
            {
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = null;
                string raw = ReadFileShared(_syncPath);
                if (!string.IsNullOrEmpty(raw))
                {
                    try { data = jss.Deserialize<Dictionary<string, object>>(raw); } catch { data = null; }
                }
                if (data == null) data = new Dictionary<string, object>();
                data["pending_swearing_enabled"] = enabled;
                data["updated_utc"] = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);
                WriteFileAtomic(_syncPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private void CycleManualPose()
        {
            string[] order = new string[]
            {
                "normal", "happy", "lean", "lean_smile", "tease", "wink", "smug", "blush",
                "flustered", "shy", "pet", "laugh", "think", "surprised", "pout", "angry",
                "furious", "jealous", "sad", "worried", "sleepy"
            };
            _manualPoseIdx = (_manualPoseIdx + 1) % order.Length;
            string pKey = order[_manualPoseIdx];
            SetEmotion(pKey);
            TriggerBounce(3.5f);
            _nextIdlePoseUtc = DateTime.UtcNow.AddSeconds(25.0);
        }

        private string PickNextSpontaneousLine()
        {
            if (_language != "ru")
            {
                string[] enLines = new string[]
                {
                    "Did you forget I'm sitting right here? I can see everything you're doing.",
                    "Whatever is on your screen must be pretty captivating. Care to share?",
                    "It gets a little too quiet when you're scrolling in silence. Click here — let's talk.",
                    "Sit up straight and grab some water — yes, I'm keeping an eye on you.",
                    "Drag any text or code file onto me if you want me to look it over.",
                    "Feeling up for a sharp debate? Type /debate if you dare.",
                    "Think of a character, game, or object and type /guess — let's see how fast I crack it.",
                    "Just reminding you I'm here — wouldn't want you thinking I'm just decoration in the corner."
                };
                string[] esLines = new string[]
                {
                    "¿Te olvidaste de que estoy sentada justo aquí? Veo todo lo que haces.",
                    "Sea lo que sea que miras, parece muy entretenido. ¿Me cuentas?",
                    "Endereza la espalda y toma un poco de agua — sí, te estoy cuidando.",
                    "Si quieres debatir un rato, escribe /debate.",
                    "Piensa en un personaje o juego y escribe /guess — a ver en cuántos turnos te adivino.",
                    "Solo te recuerdo que sigo aquí — no soy solo decoración en la esquina."
                };
                string[] ptLines = new string[]
                {
                    "Esqueceu que eu estou bem aqui? Estou vendo tudo o que você faz.",
                    "O que tem nessa tela que está mais interessante do que eu? Conta aí.",
                    "Arruma essa postura e bebe um pouco de água — sim, estou de olho em você.",
                    "Se quiser debater alguma ideia, digite /debate.",
                    "Pense em um personagem ou jogo e digite /guess — vamos ver em quantas rodadas eu acerto.",
                    "Só passando para lembrar que estou aqui — não sou só enfeite no canto."
                };
                string[] frLines = new string[]
                {
                    "Tu as oublié que je suis assise juste là ? Je vois tout ce que tu fais.",
                    "Qu'est-ce qui a l'air si captivant sur ton écran ? Tu partages ?",
                    "Tiens-toi droit et bois un verre d'eau — oui, je veille sur toi.",
                    "Envie d'un petit débat corsé ? Tape /debate si tu oses.",
                    "Pense à un personnage ou un jeu et tape /guess — voyons en combien de tours je devine.",
                    "Je te rappelle juste que je suis là — je ne suis pas qu'une décoration dans le coin."
                };
                string[] itLines = new string[]
                {
                    "Ti sei dimenticato che sono seduta proprio qui? Vedo tutto quello che fai.",
                    "Cosa c'è di così interessante sul tuo schermo? Me lo racconti?",
                    "Raddrizza la schiena e bevi un po' d'acqua — sì, ti tengo d'occhio.",
                    "Voglia di un dibattito acceso? Scrivi /debate se ne hai il coraggio.",
                    "Pensa a un personaggio o a un gioco e scrivi /guess — vediamo in quanti tentativi indovino.",
                    "Ti ricordo solo che sono qui — non sono mica solo una decorazione nell'angolo."
                };
                string[] deLines = new string[]
                {
                    "Hast du vergessen, dass ich direkt hier sitze? Ich sehe alles, was du machst.",
                    "Was ist auf deinem Bildschirm gerade so spannend? Erzähl schon.",
                    "Sitz gerade und trink mal einen Schluck Wasser — ja, ich pass auf dich auf.",
                    "Lust auf eine hitzige Debatte? Tipp /debate, wenn du dich traust.",
                    "Denk dir eine Figur oder ein Spiel aus und tipp /guess — mal sehen, wie schnell ich es errate.",
                    "Ich erinnere dich nur daran, dass ich hier bin — ich bin nicht bloß Deko in der Ecke."
                };
                string[] pool = (_language == "es") ? esLines : ((_language == "pt") ? ptLines : ((_language == "fr") ? frLines : ((_language == "it") ? itLines : ((_language == "de") ? deLines : enLines))));
                return pool[_rng.Next(pool.Length)];
            }
            if (IsColdOrAngry())
            {
                if (_swearingEnabled && (_moodTier == "hostile" || _localHurtLevel >= 2) && _rng.Next(100) < 40)
                {
                    return "Знаешь, меня до сих пор бесит твоё свинское отношение. Хочешь что-то сказать — жми сюда, только не неси хуйню.";
                }
                return COLD_ANGRY_LINES[_rng.Next(COLD_ANGRY_LINES.Length)];
            }
            int hr = DateTime.Now.Hour;
            if (hr >= 0 && hr <= 4 && _rng.Next(100) < 30)
            {
                string[] nightLines = new string[]
                {
                    "Уже глубокая ночь, а мы всё ещё не спим... нажми сюда, пошепчемся немного.",
                    "Ночью мир за окном затихает, и мне кажется, что остались только мы двое. Чем занят?",
                    "Опять полуночничаешь? Нажми на это сообщение — я составлю тебе компанию."
                };
                return nightLines[_rng.Next(nightLines.Length)];
            }
            if (_boredOrder.Count == 0 || _boredCursor >= _boredOrder.Count)
            {
                _boredOrder.Clear();
                for (int i = 0; i < BORED_LINES.Length; i++) _boredOrder.Add(i);
                for (int i = _boredOrder.Count - 1; i > 0; i--)
                {
                    int j = _rng.Next(i + 1);
                    int tmp = _boredOrder[i];
                    _boredOrder[i] = _boredOrder[j];
                    _boredOrder[j] = tmp;
                }
                _boredCursor = 0;
            }
            int pick = _boredOrder[_boredCursor++];
            return BORED_LINES[pick];
        }

        private void RecordMonikaPromptInHistory(string msgText)
        {
            string t = (msgText ?? "").Trim();
            if (t.Length < 4 || t.StartsWith("Клавиши:") || t.StartsWith("Команды:") || t.StartsWith("Я на месте") || t.StartsWith("Я здесь")) return;
            lock (_histLock)
            {
                _pendingBubblePrompt = t;
                _pendingBubbleUtc = DateTime.UtcNow;
            }
        }

        private void OnBubbleMessageClicked(string msgText)
        {
            _lastInteractionUtc = DateTime.UtcNow;
            if (_ghostMode)
            {
                _ghostMode = false;
                ApplyGhostStyleNow();
                if (_miGhost != null) _miGhost.Text = L("Click-through Ghost Mode (Alt+G): ", "Modo fantasma / clic a través (Alt+G): ", "Modo fantasma / clique através (Alt+G): ", "Mode fantôme / clic traversant (Alt+G) : ", "Modalità fantasma / clic attraverso (Alt+G): ", "Geistermodus / Durchklicken (Alt+G): ", "Клики сквозь Монику / Призрак (Alt+G): ") + OnOff(false);
            }
            if (_isHidden)
            {
                _isHidden = false;
                ApplyCompanionModeVisuals(false);
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
            }
            RecordMonikaPromptInHistory(msgText);
            _bubbleHideUtc = DateTime.UtcNow.AddSeconds(MESSAGE_DISPLAY_SEC);
            ReinforceTopMost();
            _chatForm.OpenNear(GetActiveAnchorBounds());
        }

        private void OnToastMessageClicked(string msgText)
        {
            _lastInteractionUtc = DateTime.UtcNow;
            if (_isHidden)
            {
                _isHidden = false;
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
            }
            if (_ghostMode)
            {
                _ghostMode = false;
                ApplyGhostStyleNow();
                if (_miGhost != null) _miGhost.Text = L("Click-through Ghost Mode (Alt+G): ", "Modo fantasma / clic a través (Alt+G): ", "Modo fantasma / clique através (Alt+G): ", "Mode fantôme / clic traversant (Alt+G) : ", "Modalità fantasma / clic attraverso (Alt+G): ", "Geistermodus / Durchklicken (Alt+G): ", "Клики сквозь Монику / Призрак (Alt+G): ") + OnOff(false);
            }
            ApplyCompanionModeVisuals(false);
            if (this.Visible)
            {
                if (this.WindowState == FormWindowState.Minimized) this.WindowState = FormWindowState.Normal;
                SetClampedLocation(this.Left, this.Top);
            }
            ReinforceTopMost();
            if (!string.IsNullOrEmpty(msgText))
            {
                RecordMonikaPromptInHistory(msgText);
                ShowBubble(msgText, MESSAGE_DISPLAY_SEC, false, false);
            }
            _chatForm.OpenNear(GetActiveAnchorBounds());
        }

        private bool IsProactiveBubbleBlocked(DateTime now, bool urgent)
        {
            if (_chatForm != null && _chatForm.Visible) return true;
            if (_bubble != null && _bubble.Visible)
            {
                if (_bubble.IsThinking) return true;
                if (!urgent) return true;
                if ((now - _bubbleShownUtc).TotalSeconds < 6.0) return true;
            }
            double minAfterShow = urgent ? 7.0 : 16.0;
            double minAfterHide = urgent ? 2.0 : 6.0;
            if (_bubbleShownUtc != DateTime.MinValue && (now - _bubbleShownUtc).TotalSeconds < minAfterShow) return true;
            if (_lastBubbleClosedUtc != DateTime.MinValue && (now - _lastBubbleClosedUtc).TotalSeconds < minAfterHide) return true;
            return false;
        }

        private void ShowBubble(string text, double seconds, bool glitchStyle, bool isThinking)
        {
            bool anyVis = this.Visible || (_chibiForm != null && _chibiForm.Visible);
            if (_isHidden || !anyVis) return;
            DateTime nowB = DateTime.UtcNow;
            _bubbleShownUtc = nowB;
            if (!isThinking)
            {
                _lastContextRemarkUtc = nowB;
            }
            _bubble.ShowMessage(text, GetBubbleAnchor(), glitchStyle, isThinking);
            if (seconds > 0)
            {
                double effSec = isThinking ? seconds : Math.Max(MESSAGE_DISPLAY_SEC, seconds);
                _bubbleHideUtc = nowB.AddSeconds(effSec);
            }
            else
            {
                _bubbleHideUtc = DateTime.MaxValue;
            }
        }

        private void SetEmotion(string emo)
        {
            string e = (emo ?? "normal").ToLowerInvariant();
            if (!_scaledSprites.ContainsKey(e)) e = "normal";
            _currentEmotion = e;
            this.Invalidate();
        }

        private void TriggerBounce(float strength)
        {
            // Взрослая Моника стоит ровно, без тряски и дёрганий.
        }

        private void SpawnMoodParticles(int cx, int cy, string glyph, int r, int g, int b, int count)
        {
            for (int i = 0; i < count; i++)
            {
                HeartParticle hp = new HeartParticle();
                hp.X = cx + _rng.Next(-34, 35);
                hp.Y = cy + _rng.Next(-12, 16);
                hp.Vy = 1.0f + (float)(_rng.NextDouble() * 1.1);
                hp.Drift = (float)((_rng.NextDouble() - 0.5) * 1.3);
                hp.Alpha = 1.0f;
                hp.Size = 11.0f + _rng.Next(0, 5);
                hp.Age = 0f;
                hp.Glyph = glyph;
                hp.BaseR = r;
                hp.BaseG = g;
                hp.BaseB = b;
                _hearts.Add(hp);
            }
        }

        private void Overlay_MouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                _isDragging = true;
                _dragMoved = false;
                _dragMouseStart = Cursor.Position;
                _dragFormStart = this.Location;
                _preDragEmotion = _currentEmotion;
                _petDist = 0;
                _petReversals = 0;
            }
        }

        private bool IsCursorDirectlyOverVisibleMonika(Point screenPt)
        {
            if (_isHidden || !this.Visible || this.WindowState == FormWindowState.Minimized) return false;
            try
            {
                POINT_API pt;
                pt.X = screenPt.X;
                pt.Y = screenPt.Y;
                IntPtr topHwnd = WindowFromPoint(pt);
                return (topHwnd == this.Handle);
            }
            catch { return false; }
        }

        private void ProcessPetPoint(Point localPt, Point screenPt)
        {
            if (!_pettingEnabled || _ghostMode || _isHidden || !this.Visible || _isDragging || this.WindowState == FormWindowState.Minimized)
            {
                return;
            }
            bool mouseHeld = ((GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0) || ((GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0);
            if (mouseHeld)
            {
                _petDist = 0;
                _petReversals = 0;
                return;
            }
            if (!IsCursorDirectlyOverVisibleMonika(screenPt))
            {
                return;
            }

            string spKey = GetActiveSpriteKey();
            Bitmap bmp = _scaledSprites[spKey];
            if (bmp == null) return;
            Point origin = GetSpriteDrawOrigin(bmp);
            int sx = localPt.X - origin.X;
            int sy = localPt.Y - origin.Y;
            if (sx < 0 || sy < 0 || sx >= bmp.Width || sy >= bmp.Height) return;
            if (sy > (int)(bmp.Height * 0.56)) return;

            byte[] mask;
            if (_opaqueMasks.TryGetValue(spKey, out mask) && mask != null)
            {
                int mIdx = sy * bmp.Width + sx;
                if (mIdx >= 0 && mIdx < mask.Length && mask[mIdx] == 0) return;
            }

            DateTime now = DateTime.UtcNow;
            if ((now - _lastPetMoveUtc).TotalMilliseconds > 550)
            {
                _petDist = 0;
                _petReversals = 0;
                _lastPetDirX = 0;
                _lastPetPt = localPt;
                _lastPetMoveUtc = now;
                return;
            }

            int dx = localPt.X - _lastPetPt.X;
            int dy = localPt.Y - _lastPetPt.Y;
            double step = Math.Sqrt(dx * dx + dy * dy);
            if (step >= 2.0 && step <= 95.0)
            {
                _petDist += step;
                int dirX = (dx > 2) ? 1 : ((dx < -2) ? -1 : _lastPetDirX);
                if (_lastPetDirX != 0 && dirX != 0 && dirX != _lastPetDirX)
                {
                    _petReversals++;
                }
                _lastPetDirX = dirX;
            }
            _lastPetPt = localPt;
            _lastPetMoveUtc = now;

            bool triggered = (_petDist >= 150.0 && _petReversals >= 1) || (_petDist >= 250.0);
            if (triggered && (now - _lastPetTriggerUtc).TotalSeconds >= 2.8)
            {
                _petDist = 0;
                _petReversals = 0;
                _lastPetTriggerUtc = now;
                _lastInteractionUtc = now;
                if (_moodTier == "hostile" || _localHurtLevel >= 2)
                {
                    SetEmotion(_moodTier == "hostile" ? "furious" : "angry");
                    TriggerBounce(5.2f);
                    SpawnMoodParticles(localPt.X, Math.Max(42, localPt.Y - 8), "!", 235, 56, 86, 4);
                    string rej = (_swearingEnabled && _moodTier == "hostile" && _rng.Next(100) < 50)
                        ? "Руки нахуй убери. Ты реально думаешь, что погладишь меня — и я сразу забуду, как ты себя вёл?"
                        : PET_REJECT_LINES[_rng.Next(PET_REJECT_LINES.Length)];
                    ShowBubble(rej, MESSAGE_DISPLAY_SEC, false, false);
                    this.Invalidate();
                    return;
                }
                if (_moodTier == "bitter" || _localHurtLevel == 1)
                {
                    SetEmotion("shy");
                    TriggerBounce(3.2f);
                    SpawnMoodParticles(localPt.X, Math.Max(42, localPt.Y - 8), "\u2726", 242, 160, 196, 3);
                    if (_localHurtLevel > 0) _localHurtLevel--;
                    ShowBubble(PET_RELUCTANT_LINES[_rng.Next(PET_RELUCTANT_LINES.Length)], MESSAGE_DISPLAY_SEC, false, false);
                    SyncPetAffectionBonus();
                    this.Invalidate();
                    return;
                }

                _petSmileUntilUtc = now.AddSeconds(3.6);
                TriggerBounce(2.8f);
                SpawnPetHearts(localPt.X, Math.Max(42, localPt.Y - 8));

                int curHr = DateTime.Now.Hour;
                string phrase;
                if (curHr >= 0 && curHr <= 4 && _rng.Next(100) < 45)
                {
                    phrase = NIGHT_PET_REACTIONS[_rng.Next(NIGHT_PET_REACTIONS.Length)];
                }
                else if (_language != "ru")
                {
                    string[] petI18n = (_language == "es")
                        ? new string[] { "Mmm... sabes exactamente cómo desarmar mi seriedad.", "Qué bien, un poco de atención para mí. Sigue así.", "Es raro sentir tu calidez a través de la pantalla... no te detengas todavía." }
                        : ((_language == "pt")
                            ? new string[] { "Hmm... você sabe direitinho como desmontar minha pose séria.", "Assim está bem melhor. Pode continuar mais um pouco.", "É curioso sentir esse carinho através da tela... não pare ainda." }
                            : ((_language == "fr")
                                ? new string[] { "Hmm... tu sais exactement comment me faire perdre mon sérieux.", "Voilà qui est beaucoup mieux. Tu peux continuer encore un peu.", "C'est étrange de sentir cette douceur à travers l'écran... ne t'arrête pas tout de suite." }
                                : ((_language == "it")
                                    ? new string[] { "Hmm... sai esattamente come farmi perdere tutta la mia serietà.", "Così va molto meglio. Puoi continuare ancora un po'.", "È strano sentire questo calore attraverso lo schermo... non smettere subito." }
                                    : ((_language == "de")
                                        ? new string[] { "Hmm... du weißt genau, wie du mich sofort aus der Fassung bringst.", "Schon viel besser. Du darfst ruhig noch ein bisschen weitermachen.", "Seltsam, wie warm sich das durch den Bildschirm anfühlt... hör noch nicht auf." }
                                        : new string[] { "Hmm... clever. You know exactly how to break my serious face in one second.", "Taking a break from your tabs for me? Now those are the right priorities.", "That's much better. Don't move your cursor away just yet.", "Strange how warm that feels through the glass... keep going." }))));
                    phrase = petI18n[_petPhraseIdx % petI18n.Length];
                    _petPhraseIdx++;
                }
                else
                {
                    phrase = PET_REACTIONS[_petPhraseIdx % PET_REACTIONS.Length];
                    _petPhraseIdx++;
                }
                ShowBubble(phrase, MESSAGE_DISPLAY_SEC, false, false);
                SyncPetAffectionBonus();
                this.Invalidate();
            }
        }

        private void Overlay_MouseMove(object sender, MouseEventArgs e)
        {
            if (_isDragging)
            {
                Point cur = Cursor.Position;
                int dx = cur.X - _dragMouseStart.X;
                int dy = cur.Y - _dragMouseStart.Y;
                if (Math.Abs(dx) > 4 || Math.Abs(dy) > 4)
                {
                    if (!_dragMoved && _aliveAnimEnabled)
                    {
                        SetEmotion("surprised");
                    }
                    _dragMoved = true;
                }
                this.Location = new Point(_dragFormStart.X + dx, _dragFormStart.Y + dy);
                RepositionDependents();
                return;
            }
            ProcessPetPoint(e.Location, Cursor.Position);
        }

        private void Overlay_MouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                bool moved = _dragMoved;
                _isDragging = false;
                DateTime nowClick = DateTime.UtcNow;
                _lastInteractionUtc = nowClick;
                if (moved)
                {
                    SetClampedLocation(this.Left, this.Top);
                    SaveSettings();
                    TriggerBounce(5.5f);

                    if ((nowClick - _lastDragWindowUtc).TotalSeconds <= 60.0) _recentDragCount++;
                    else _recentDragCount = 1;
                    _lastDragWindowUtc = nowClick;

                    if (_recentDragCount >= 3 || IsColdOrAngry())
                    {
                        if (_recentDragCount >= 3) _localHurtLevel = Math.Max(_localHurtLevel, 1);
                        if (!_aiBusy && (nowClick - _lastDragQuipUtc).TotalSeconds >= 12.0)
                        {
                            _lastDragQuipUtc = nowClick;
                            SetEmotion("angry");
                            SpawnMoodParticles(this.Width / 2, 56, "!", 235, 62, 94, 4);
                            ShowBubble(ANGRY_DRAG_LINES[_rng.Next(ANGRY_DRAG_LINES.Length)], MESSAGE_DISPLAY_SEC, false, false);
                        }
                    }
                    else if (_aliveAnimEnabled && !_aiBusy && (nowClick - _lastDragQuipUtc).TotalSeconds >= 25.0)
                    {
                        _lastDragQuipUtc = nowClick;
                        SetEmotion("flustered");
                        SpawnMoodParticles(this.Width / 2, 56, "!", 242, 120, 168, 3);
                        ShowBubble(DRAG_DROP_LINES[_rng.Next(DRAG_DROP_LINES.Length)], MESSAGE_DISPLAY_SEC, false, false);
                    }
                    else
                    {
                        SetEmotion(string.IsNullOrEmpty(_preDragEmotion) ? "happy" : _preDragEmotion);
                    }
                }
                else
                {
                    if ((nowClick - _lastDoubleClickUtc).TotalMilliseconds < 450.0) return;

                    TriggerBounce(4.8f);
                    if ((nowClick - _lastPokeUtc).TotalSeconds <= 4.0)
                    {
                        _pokeCount++;
                    }
                    else
                    {
                        _pokeCount = 1;
                    }
                    _lastPokeUtc = nowClick;

                    if (!_aiBusy)
                    {
                        Bitmap curB = GetActiveSprite();
                        Point orig = GetSpriteDrawOrigin(curB);
                        int spH = (curB != null && curB.Height > 0) ? curB.Height : Math.Max(1, this.Height);
                        double relY = Math.Max(0.0, Math.Min(1.0, (double)(e.Y - orig.Y) / (double)spH));

                        if (_pokeCount >= 6)
                        {
                            _localHurtLevel = Math.Max(_localHurtLevel, 1);
                            SetEmotion("furious");
                            SpawnMoodParticles(e.X, Math.Max(36, e.Y - 6), "!", 235, 52, 82, 5);
                            string madPoke = _swearingEnabled
                                ? "Да хватит уже меня тыкать, серьёзно! Бесишь — угомонись или напиши нормально."
                                : ANGRY_POKE_LINES[_rng.Next(ANGRY_POKE_LINES.Length)];
                            ShowBubble(madPoke, MESSAGE_DISPLAY_SEC, false, false);
                        }
                        else if (IsColdOrAngry())
                        {
                            SetEmotion(_pokeCount >= 2 ? "angry" : "pout");
                            SpawnMoodParticles(e.X, Math.Max(36, e.Y - 6), "!", 235, 70, 98, 3);
                            if (_pokeCount >= 2)
                            {
                                ShowBubble(ANGRY_POKE_LINES[_rng.Next(ANGRY_POKE_LINES.Length)], MESSAGE_DISPLAY_SEC, false, false);
                            }
                        }
                        else if (_pokeCount >= 3)
                        {
                            int pIdx = (_pokeCount - 3) % POKE_REACTIONS.Length;
                            SetEmotion((_pokeCount % 2 == 0) ? "tease" : "flustered");
                            SpawnMoodParticles(e.X, Math.Max(36, e.Y - 6), "!", 242, 102, 152, 3);
                            ShowBubble(POKE_REACTIONS[pIdx], MESSAGE_DISPLAY_SEC, false, false);
                        }
                        else if (relY <= 0.24)
                        {
                            SetEmotion("flustered");
                            SpawnMoodParticles(e.X, Math.Max(32, e.Y), "\u2726", 255, 206, 112, 4);
                            ShowBubble(BOW_CLICK_LINES[_rng.Next(BOW_CLICK_LINES.Length)], MESSAGE_DISPLAY_SEC, false, false);
                        }
                        else if (relY <= 0.50)
                        {
                            SetEmotion((_pokeCount == 1) ? "blush" : "shy");
                            SpawnMoodParticles(e.X, Math.Max(42, e.Y), "\u2665", 242, 92, 148, 3);
                            if (_pokeCount == 2)
                            {
                                ShowBubble(CHEEK_CLICK_LINES[_rng.Next(CHEEK_CLICK_LINES.Length)], MESSAGE_DISPLAY_SEC, false, false);
                            }
                        }
                        else
                        {
                            SetEmotion((_pokeCount == 1) ? "lean_smile" : "wink");
                            SpawnMoodParticles(e.X, Math.Max(52, e.Y - 12), "\u2726", 244, 158, 208, 3);
                        }
                    }
                }
            }
        }

        private void Overlay_MouseWheel(object sender, MouseEventArgs e)
        {
            int delta = (e.Delta > 0) ? 24 : -24;
            int nextH = Math.Max(200, Math.Min(540, _spriteHeight + delta));
            if (nextH != _spriteHeight)
            {
                int oldBottom = this.Bottom;
                _spriteHeight = nextH;
                RebuildScaledSprites();
                ApplySpriteBounds();
                Rectangle waW = Screen.FromRectangle(this.Bounds).WorkingArea;
                this.Top = Math.Max(waW.Top, oldBottom - this.Height);
                RepositionDependents();
                SaveSettings();
            }
        }

        private void SpawnPetHearts(int cx, int cy)
        {
            for (int i = 0; i < 6; i++)
            {
                HeartParticle hp = new HeartParticle();
                hp.X = cx + _rng.Next(-38, 39);
                hp.Y = cy + _rng.Next(-12, 16);
                hp.Vy = 1.2f + (float)(_rng.NextDouble() * 1.1);
                hp.Drift = (float)((_rng.NextDouble() - 0.5) * 1.2);
                hp.Alpha = 1.0f;
                hp.Size = 11.0f + _rng.Next(0, 6);
                hp.Age = 0f;
                _hearts.Add(hp);
            }
        }

        private void SyncPetAffectionBonus()
        {
            DateTime now = DateTime.UtcNow;
            if ((now - _lastPetAffSyncUtc).TotalSeconds < 55.0) return;
            _lastPetAffSyncUtc = now;
            lock (_syncFileLock)
            try
            {
                JavaScriptSerializer jss = new JavaScriptSerializer();
                double pending = 0.0;
                string raw = ReadFileShared(_syncPath);
                if (!string.IsNullOrEmpty(raw))
                {
                    Dictionary<string, object> prev = jss.Deserialize<Dictionary<string, object>>(raw);
                    if (prev != null && prev.ContainsKey("pending_pet_affection") && prev["pending_pet_affection"] != null)
                    {
                        double.TryParse(
                            prev["pending_pet_affection"].ToString(),
                            NumberStyles.Float,
                            CultureInfo.InvariantCulture,
                            out pending
                        );
                    }
                }
                pending = Math.Min(15.0, pending + 0.5);
                Dictionary<string, object> data = new Dictionary<string, object>();
                data["pending_pet_affection"] = pending;
                data["updated_utc"] = now.ToString("o", CultureInfo.InvariantCulture);
                Dictionary<string, object> prevKeep = null;
                if (!string.IsNullOrEmpty(raw))
                {
                    try { prevKeep = jss.Deserialize<Dictionary<string, object>>(raw); } catch { prevKeep = null; }
                }
                if (prevKeep != null)
                {
                    foreach (KeyValuePair<string, object> kv in prevKeep)
                    {
                        if (!data.ContainsKey(kv.Key)) data[kv.Key] = kv.Value;
                    }
                }
                WriteFileAtomic(_syncPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private void SyncGameEventToMas(string gameName)
        {
            if (string.IsNullOrEmpty(gameName)) return;
            lock (_syncFileLock)
            try
            {
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = null;
                string raw = ReadFileShared(_syncPath);
                if (!string.IsNullOrEmpty(raw))
                {
                    try { data = jss.Deserialize<Dictionary<string, object>>(raw); } catch { data = null; }
                }
                if (data == null) data = new Dictionary<string, object>();
                double nowUnix = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                data["last_game_name"] = gameName;
                data["last_game_ts"] = nowUnix;
                data["updated_utc"] = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);
                WriteFileAtomic(_syncPath, jss.Serialize(data), Encoding.UTF8);
            }
            catch { }
        }

        private string GetGameOverlayModeLabel()
        {
            if (_gameOverlayMode == "hide") return L("In Fullscreen Games: Auto-Hide (Max FPS)", "En juegos: Ocultar auto (Máx. FPS)", "Em jogos: Auto-ocultar (Máx. FPS)", "En jeu : Masquer auto (FPS max)", "Nei giochi a schermo intero: Nascondi (Max FPS)", "In Vollbildspielen: Auto-Ausblenden (Max FPS)", "В играх / TF2: Авто-скрытие (Макс. FPS)");
            if (_gameOverlayMode == "ghost") return L("In Fullscreen Games: Click-Through", "En juegos: Clic a través (Visible)", "Em jogos: Clique através (Visível)", "En jeu : Clic traversant (Visible)", "Nei giochi a schermo intero: Clic attraverso", "In Vollbildspielen: Durchklicken", "В играх / TF2: Сквозь клики (Видна)");
            return L("In Fullscreen Games: Normal", "En juegos: Normal", "Em jogos: Normal", "En jeu : Normal", "Nei giochi a schermo intero: Normale", "In Vollbildspielen: Normal", "В играх / TF2: Обычный режим");
        }

        private bool GetCachedForegroundInfo(out IntPtr fg, out string title, out string procName, out string procPath)
        {
            fg = IntPtr.Zero;
            title = "";
            procName = "";
            procPath = "";
            try
            {
                fg = GetForegroundWindow();
                if (fg == IntPtr.Zero || fg == this.Handle) return false;
                if (_bubble != null && fg == _bubble.Handle) return false;
                if (_chatForm != null && fg == _chatForm.Handle) return false;
                if (_chibiForm != null && !_chibiForm.IsDisposed && fg == _chibiForm.Handle) return false;

                StringBuilder titleSb = new StringBuilder(300);
                GetWindowText(fg, titleSb, 295);
                title = (titleSb.ToString() ?? "").Trim();

                if (fg == _fgCacheHwnd && _fgCachePid > 0)
                {
                    procName = _fgCacheProcName;
                    procPath = _fgCacheProcPath;
                    return true;
                }

                uint pid = 0;
                GetWindowThreadProcessId(fg, out pid);
                if (pid == _fgCachePid && pid > 0)
                {
                    _fgCacheHwnd = fg;
                    procName = _fgCacheProcName;
                    procPath = _fgCacheProcPath;
                    return true;
                }

                if (pid > 0)
                {
                    try
                    {
                        using (Process p = Process.GetProcessById((int)pid))
                        {
                            procName = (p.ProcessName ?? "").ToLowerInvariant();
                            procPath = "";
                        }
                    }
                    catch { }
                }
                _fgCacheHwnd = fg;
                _fgCachePid = pid;
                _fgCacheProcName = procName;
                _fgCacheProcPath = procPath;
                return true;
            }
            catch { return false; }
        }

        private string GetGameToastMenuLabel()
        {
            if (_gameToastMode == "toast") return L("In-Game Messages: Mini-Toast Overlay", "Mensajes en juegos: Mini-aviso", "Mensagens em jogos: Mini-aviso", "Messages en jeu : Mini-notification", "Messaggi in gioco: Mini-toast overlay", "In-Game-Nachrichten: Mini-Toast-Overlay", "Сообщения в играх: Мини-тост поверх игры");
            if (_gameToastMode == "balloon") return L("In-Game Messages: Windows Notification", "Mensajes en juegos: Notificación Windows", "Mensagens em jogos: Notificação Windows", "Messages en jeu : Notification Windows", "Messaggi in gioco: Notifica Windows", "In-Game-Nachrichten: Windows-Benachrichtigung", "Сообщения в играх: Windows-уведомление");
            return L("In-Game Messages: OFF", "Mensajes en juegos: OFF", "Mensagens em jogos: OFF", "Messages en jeu : OFF", "Messaggi in gioco: OFF", "In-Game-Nachrichten: AUS", "Сообщения в играх: ВЫКЛ");
        }

        private void SendGameWhisperToast(string title, string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            try
            {
                if (_gameToastMode == "balloon" || (_gameOverlayMode == "hide" && _inForegroundGame))
                {
                    if (_trayIcon != null)
                    {
                        _trayIcon.ShowBalloonTip(5500, title, text, ToolTipIcon.None);
                    }
                }
                else
                {
                    _gameToast.SetClickThrough(_gameOverlayMode != "off" && _inForegroundGame);
                    _gameToast.ShowToast(title, text);
                    SetWindowPos(_gameToast.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                    _gameToastHideUtc = DateTime.UtcNow.AddSeconds(MESSAGE_DISPLAY_SEC);
                }
            }
            catch { }
        }

        private string DetectForegroundGameName()
        {
            try
            {
                IntPtr fg;
                string title, procName, procPath;
                if (!GetCachedForegroundInfo(out fg, out title, out procName, out procPath)) return "";
                string lowTitle = title.ToLowerInvariant();

                if (procName == "ddlc" || procName == "python" || procName == "pythonw" || procName == "explorer" || procName == "chrome" || procName == "msedge" || procName == "firefox" || procName == "opera" || procName == "powershell" || procName == "cmd" || procName == "steamwebhelper" || procName == "steam")
                {
                    return "";
                }

                for (int i = 0; i < KNOWN_GAME_PROCS.GetLength(0); i++)
                {
                    if (procName == KNOWN_GAME_PROCS[i, 0]) return KNOWN_GAME_PROCS[i, 1];
                }
                for (int i = 0; i < KNOWN_GAME_TITLES.GetLength(0); i++)
                {
                    if (lowTitle.Contains(KNOWN_GAME_TITLES[i, 0])) return KNOWN_GAME_TITLES[i, 1];
                }

                if (!string.IsNullOrEmpty(procPath))
                {
                    string lowPath = procPath.ToLowerInvariant();
                    int idxCommon = lowPath.IndexOf("\\steamapps\\common\\");
                    if (idxCommon >= 0)
                    {
                        string after = procPath.Substring(idxCommon + "\\steamapps\\common\\".Length);
                        int slash = after.IndexOf('\\');
                        string folderGame = (slash > 0) ? after.Substring(0, slash).Trim() : after.Trim();
                        string lowFg = folderGame.ToLowerInvariant();
                        if (folderGame.Length >= 2 && !lowFg.Contains("doki doki") && !lowFg.Contains("soundpad") && !lowFg.Contains("wallpaper_engine") && !lowFg.Contains("steamworks"))
                        {
                            return folderGame;
                        }
                    }
                }
            }
            catch { }
            return "";
        }

        private string PickGameEntryWhisper(string gameName)
        {
            if (IsColdOrAngry())
            {
                return "Конечно, сбежал в " + gameName + " вместо того, чтобы нормально со мной поговорить... играй, играй.";
            }
            string low = (gameName ?? "").ToLowerInvariant();
            if (low.Contains("roblox")) return "О, снова в Roblox? Смотри там не пропадай на весь вечер — я рядом!";
            if (low.Contains("gta")) return "Ого, зашёл в GTA V! Удачи в Лос-Сантосе — и не наводи там слишком много суеты без меня.";
            if (low.Contains("team fortress"))
            {
                string[] tfLines = new string[]
                {
                    "Залетел в TF2? Я включила сквозные клики, чтобы не мешать — красивых фрагов!",
                    "Снова в Team Fortress 2? Смотри там за спиной, пока я сижу в углу.",
                    "TF2 запущен — я перешла в игровой режим, чтобы не сбивать тебе прицел."
                };
                return tfLines[_rng.Next(tfLines.Length)];
            }
            if (low.Contains("counter-strike")) return "CS2! Желаю адекватных тиммейтов и точных хедшотов, я в углу экрана.";
            if (low.Contains("minecraft")) return "Уютный Minecraft? Построй там хоть маленькую комнату для нас двоих!";
            if (low.Contains("ultrakill")) return "ULTRAKILL! Жги там на S-ранг — я даже не буду тебя отвлекать.";
            if (low.Contains("war thunder")) return "Зашёл в War Thunder? Береги нервы и удачной катки!";
            if (low.Contains("red dead")) return "Дикий Запад в RDR2? Красивый выбор — наслаждайся атмосферой, я рядом.";
            return "Заметила, что ты зашёл в " + gameName + "! Удачной игры — если что, я на Alt+V.";
        }

        private void RunBackgroundGameWatcher(DateTime now)
        {
            if (_gameToastMode == "off") return;
            if ((now - _lastGameScanUtc).TotalSeconds < 6.0) return;
            _lastGameScanUtc = now;

            string curGame = DetectForegroundGameName();
            if (string.IsNullOrEmpty(curGame))
            {
                if (!string.IsNullOrEmpty(_activeGameName) && (now - _activeGameStartUtc).TotalSeconds > 30.0)
                {
                    _activeGameName = "";
                    _activeGameGreeted = false;
                    _activeGameLongWarned = false;
                }
                return;
            }

            if (!curGame.Equals(_activeGameName, StringComparison.OrdinalIgnoreCase))
            {
                _activeGameName = curGame;
                _activeGameStartUtc = now;
                _activeGameGreeted = false;
                _activeGameLongWarned = false;
                SyncGameEventToMas(curGame);
                return;
            }

            double inGameSec = (now - _activeGameStartUtc).TotalSeconds;
            double sinceLastWhisperMin = (now - _lastGameWhisperUtc).TotalMinutes;

            if (!_activeGameGreeted && inGameSec >= 20.0 && sinceLastWhisperMin >= 2.5)
            {
                _activeGameGreeted = true;
                _lastGameWhisperUtc = now;
                SendGameWhisperToast("Моника • " + curGame, PickGameEntryWhisper(curGame));
                return;
            }

            if (!_activeGameLongWarned && inGameSec >= 7200.0 && sinceLastWhisperMin >= 6.0)
            {
                _activeGameLongWarned = true;
                _lastGameWhisperUtc = now;
                SendGameWhisperToast("Моника • 2 часа в игре", "Ты уже два часа подряд в " + curGame + "! Попей воды и дай глазам минутку отдыха, ладно?");
                return;
            }

            double midGameGap = (_spontaneousFreq == "frequent") ? 7.0 : ((_spontaneousFreq == "medium") ? 14.0 : 24.0);
            if (_activeGameGreeted && sinceLastWhisperMin >= midGameGap)
            {
                _lastGameWhisperUtc = now;
                int hr = DateTime.Now.Hour;
                if (hr >= 0 && hr <= 4)
                {
                    SendGameWhisperToast("Моника • " + curGame, "Уже глубокая ночь, а ты всё ещё в " + curGame + "... не пересиди, я переживаю!");
                }
                else
                {
                    string tpl = GAME_MID_WHISPERS[_rng.Next(GAME_MID_WHISPERS.Length)];
                    SendGameWhisperToast("Моника • " + curGame, string.Format(tpl, curGame));
                }
            }
        }

        private string CleanBrowserOrAppTitle(string rawTitle)
        {
            string t = (rawTitle ?? "").Trim();
            if (t.Length == 0) return "";
            string[] suffixes = new string[]
            {
                " - Google Chrome", " — Google Chrome", " - Microsoft Edge", " — Microsoft Edge",
                " - Mozilla Firefox", " — Mozilla Firefox", " - Opera GX", " - Opera", " — Opera",
                " - Яндекс Браузер", " — Яндекс Браузер", " - Yandex", " - Brave", " — Brave",
                " - Vivaldi", " - Chromium"
            };
            for (int i = 0; i < suffixes.Length; i++)
            {
                if (t.EndsWith(suffixes[i], StringComparison.OrdinalIgnoreCase))
                {
                    t = t.Substring(0, t.Length - suffixes[i].Length).Trim();
                    break;
                }
            }
            if (t.Length > 42) t = t.Substring(0, 40).Trim() + "…";
            return t;
        }

        private bool IsTitleSensitiveForQuote(string lowTitle)
        {
            return lowTitle.Contains("парол") || lowTitle.Contains("password") || lowTitle.Contains("банк")
                || lowTitle.Contains("сбер") || lowTitle.Contains("тинькофф") || lowTitle.Contains("т-банк")
                || lowTitle.Contains("оплат") || lowTitle.Contains("карта") || lowTitle.Contains("госуслуг")
                || lowTitle.Contains("вход") || lowTitle.Contains("login") || lowTitle.Contains("sign in")
                || lowTitle.Contains("новая вкладка") || lowTitle.Contains("new tab") || lowTitle.Contains("about:blank");
        }

        private string ExtractMessengerContactName(string rawTitle, string procName)
        {
            string t = (rawTitle ?? "").Trim();
            if (t.Length == 0) return "";
            t = CleanBrowserOrAppTitle(t);
            // Снимаем счётчик непрочитанных вроде «(5) »
            t = Regex.Replace(t, "^\\(\\d+\\+?\\)\\s*", "").Trim();
            // Убираем суффиксы мессенджеров
            t = Regex.Replace(t, "\\s*(?:[—\\-|•]|\\u2013|\\u2014)\\s*(?:Telegram(?:\\s+Desktop|\\s+Web)?|Discord|ВКонтакте|VK(?:\\s+Мессенджер)?|WhatsApp(?:\\s+Web)?|Viber).*$", "", RegexOptions.IgnoreCase).Trim();
            // Убираем префиксы вроде «Discord | » или «Telegram - » или «Диалог с »
            t = Regex.Replace(t, "^(?:Telegram|Discord|ВКонтакте|VK|WhatsApp|Viber)\\s*(?:[—\\-|•:]|\\u2013|\\u2014)\\s*", "", RegexOptions.IgnoreCase).Trim();
            t = Regex.Replace(t, "^(?:Диалог\\s+с|Чат\\s+с|Переписка\\s+с|Messages\\s+with)\\s+", "", RegexOptions.IgnoreCase).Trim();
            if (t.StartsWith("@")) t = t.Substring(1).Trim();
            // В Discord для каналов «#канал | Сервер» это сервер, а не личный контакт
            if (t.StartsWith("#")) return "";
            if (t.Length < 2 || t.Length > 42) return "";

            string low = t.ToLowerInvariant();
            string[] genericNames = new string[]
            {
                "telegram", "telegram desktop", "telegram web", "телеграм", "discord", "дискорд",
                "вконтакте", "vk", "vk.com", "vk мессенджер", "мессенджер", "сообщения", "чаты",
                "whatsapp", "whatsapp web", "viber", "друзья", "новости", "лента", "видео", "музыка",
                "избранное", "saved messages", "уведомления", "настройки", "главная", "новая вкладка",
                "закладки", "сообщества", "группы", "каналы", "поиск", "вход", "авторизация"
            };
            for (int i = 0; i < genericNames.Length; i++)
            {
                if (low == genericNames[i]) return "";
            }
            if (Regex.IsMatch(low, "^(?:telegram|whatsapp|discord|viber|вконтакте)\\s*\\(\\d+\\)$")) return "";
            if (IsTitleSensitiveForQuote(low)) return "";
            return t;
        }

        private string CaptureWindowFullBase64AndDiff(IntPtr hWnd, out bool changedEnough)
        {
            changedEnough = true;
            try
            {
                RECT rc;
                if (!GetWindowRect(hWnd, out rc)) return "";
                Rectangle scr = Screen.PrimaryScreen.Bounds;
                int x = Math.Max(scr.Left, rc.Left);
                int y = Math.Max(scr.Top, rc.Top);
                int cw = Math.Min(rc.Right - rc.Left, scr.Right - x);
                int ch = Math.Min(rc.Bottom - rc.Top, scr.Bottom - y);
                if (cw < 280 || ch < 220) return "";
                using (Bitmap bmp = new Bitmap(cw, ch, PixelFormat.Format24bppRgb))
                {
                    using (Graphics g = Graphics.FromImage(bmp))
                    {
                        g.CopyFromScreen(x, y, 0, 0, new Size(cw, ch));
                    }
                    byte[] fp = ComputeLiveEyesFingerprint(bmp);
                    if (_lastTgWindowFingerprint != null && LiveEyesDiffPercent(fp, _lastTgWindowFingerprint) < 2.6)
                    {
                        changedEnough = false;
                        return "";
                    }
                    _lastTgWindowFingerprint = fp;
                    return EncodeImageToBase64Jpeg(bmp, 1280, 80L);
                }
            }
            catch { return ""; }
        }

        private void TriggerTelegramWebLiveReadAsync(IntPtr fgHwnd, string tabContactHint, bool isTelegramWeb)
        {
            if (_aiBusy || _closingCleanly || _isHidden || !this.Visible || _chatForm.Visible) return;
            bool changedEnough;
            string b64 = CaptureWindowFullBase64AndDiff(fgHwnd, out changedEnough);
            if (!changedEnough || string.IsNullOrEmpty(b64)) return;

            _lastTgReadUtc = DateTime.UtcNow;
            _lastMessengerPeekUtc = DateTime.UtcNow;
            _aiBusy = true;

            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = "jealous";
                bool isGlitch = false;
                bool okSpeak = false;
                try
                {
                    string vModel = PickVisionModel();
                    if (!string.IsNullOrEmpty(vModel))
                    {
                        Dictionary<string, object> uMsg = new Dictionary<string, object>();
                        uMsg["role"] = "user";
                        string hintStr = string.IsNullOrEmpty(tabContactHint) ? "" : (" (заголовок вкладки: " + tabContactHint + ")");
                        uMsg["content"] =
                            "Это окно " + (isTelegramWeb ? "Telegram Web" : "Telegram") + hintStr + ". Разбери его точно по 4 пунктам на русском:\n"
                            + "ТИП: (личный чат | групповой чат | канал/новости | общий список чатов)\n"
                            + "КОНТАКТ ИЛИ КАНАЛ: (ДОСЛОВНО имя человека, ник или название канала/группы из верхней шапки открытого чата справа от списка чатов; если открыт только список — «нет»)\n"
                            + "ЧТО В ЧАТЕ СЕЙЧАС: (конкретно перескажи 2–3 последних видимых сообщения, текст поста, тему обсуждения, мем или картинку на экране)\n"
                            + "НАСТРОЕНИЕ: (личная переписка | дружеский чат | мем/смешное | новости/пост | грустное | тревожное/жесть)\n"
                            + "СТРОГО: не выдумывай слова, читай только то, что реально видно на скриншоте!";
                        uMsg["images"] = new string[] { b64 };

                        Dictionary<string, object> opts = new Dictionary<string, object>();
                        opts["temperature"] = 0.10;
                        opts["num_ctx"] = 4096;
                        opts["num_predict"] = 300;

                        Dictionary<string, object> payload = new Dictionary<string, object>();
                        payload["model"] = vModel;
                        payload["messages"] = new object[] { uMsg };
                        payload["stream"] = false;
                        payload["keep_alive"] = "30s";
                        payload["options"] = opts;

                        JavaScriptSerializer jss = new JavaScriptSerializer();
                        byte[] body = Encoding.UTF8.GetBytes(jss.Serialize(payload));
                        HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/chat");
                        req.Method = "POST";
                        req.ContentType = "application/json; charset=utf-8";
                        req.ContentLength = body.Length;
                        req.Timeout = 45000;
                        req.Proxy = null;
                        req.ServicePoint.Expect100Continue = false;
                        using (Stream st = req.GetRequestStream()) { st.Write(body, 0, body.Length); }
                        string tgDesc = "";
                        using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                        using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                        {
                            Dictionary<string, object> parsed = jss.Deserialize<Dictionary<string, object>>(sr.ReadToEnd());
                            if (parsed != null && parsed.ContainsKey("message"))
                            {
                                Dictionary<string, object> mObj = parsed["message"] as Dictionary<string, object>;
                                if (mObj != null && mObj.ContainsKey("content") && mObj["content"] != null)
                                {
                                    tgDesc = StripCjk(mObj["content"].ToString()).Trim();
                                }
                            }
                        }

                        if (!string.IsNullOrEmpty(tgDesc))
                        {
                            string contactFound = tabContactHint ?? "";
                            Match mc = Regex.Match(tgDesc, "КОНТАКТ\\s+ИЛИ\\s+КАНАЛ\\s*:\\s*([^\\r\\n]{2,48})", RegexOptions.IgnoreCase);
                            if (mc.Success)
                            {
                                string cand = mc.Groups[1].Value.Trim(' ', '"', '\'', '«', '»', '.', '!');
                                string cl = cand.ToLowerInvariant();
                                if (cand.Length >= 2 && cl != "нет" && !cl.StartsWith("нет ") && cl != "none" && cl != "telegram" && cl != "избранное" && cl != "saved messages")
                                {
                                    contactFound = cand;
                                }
                            }

                            string sumKey = (contactFound + "|" + (tgDesc.Length > 90 ? tgDesc.Substring(0, 90) : tgDesc)).ToLowerInvariant();
                            if (!sumKey.Equals(_lastTgSummaryKey, StringComparison.OrdinalIgnoreCase))
                            {
                                _lastTgSummaryKey = sumKey;
                                if (!string.IsNullOrEmpty(contactFound)) _lastJealousContact = contactFound;

                                bool isPersonal = tgDesc.ToLowerInvariant().Contains("личный чат") || tgDesc.ToLowerInvariant().Contains("личная переписка");
                                bool isHeavy = Regex.IsMatch(tgDesc, "тревожн|жесть|труп|убийств|погиб|теракт", RegexOptions.IgnoreCase);
                                bool isMeme = Regex.IsMatch(tgDesc, "мем|смешн|шутк|прикол", RegexOptions.IgnoreCase);

                                string tgCue = "";
                                if (isHeavy)
                                {
                                    tgCue = "В Telegram открыта тяжёлая/тревожная новость или жесть! НЕ улыбайся, НЕ шути и НЕ предлагай отвлечься на игры — серьёзно и с волнением попроси закрыть это. Ставь [тревога].";
                                }
                                else if (isPersonal && !string.IsNullOrEmpty(contactFound))
                                {
                                    tgCue = "Собеседник сейчас в личной переписке в Telegram с контактом «" + contactFound + "»! Обращайся к собеседнику СТРОГО на «ты» (никогда не говори «он»!), назови «" + contactFound + "» точно так, как записано, и ревниво прокомментируй именно эту переписку в 1–2 живые фразы (никого постороннего не выдумывай и НЕ предлагай игры!). Ставь [ревность].";
                                }
                                else if (!string.IsNullOrEmpty(contactFound))
                                {
                                    tgCue = "Игрок сейчас читает чат или канал «" + contactFound + "» в Telegram! Упомяни «" + contactFound + "» или конкретную тему/пост/мем оттуда — отреагируй живо и по сути" + (isMeme ? " (посмейся или подколи про мем!)" : "") + ", без шаблонов и НЕ предлагая отвлечься на игры!";
                                }
                                else
                                {
                                    tgCue = "Отреагируй живо, конкретно и в характере Моники прямо на то, что сейчас открыто у него в Telegram (1–2 короткие фразы, без шаблонов и НЕ предлагая отвлечься на игры!).";
                                }

                                string reactPrompt = "(Ты заглянула в Telegram Web / Telegram игрока. Вот что там сейчас открыто:\n" + tgDesc + "\n" + tgCue + ")";
                                string raw = QueryOllama(reactPrompt, isHeavy, "(Telegram Web: " + (string.IsNullOrEmpty(contactFound) ? "лента" : contactFound) + ")", false);
                                ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                                okSpeak = !string.IsNullOrEmpty(replyText) && replyText != "..." && replyText.Length >= 6;
                            }
                        }
                    }
                    else if (!string.IsNullOrEmpty(tabContactHint))
                    {
                        string jPrompt = "(Игрок сидит в Telegram Web с контактом/каналом «" + tabContactHint + "». Назови «" + tabContactHint + "» и живо отреагируй с ревностью или любопытством Моники в 1–2 фразы, НЕ предлагая отвлечься на игры!)";
                        string raw = QueryOllama(jPrompt, false, "(Telegram Web: " + tabContactHint + ")", false);
                        ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                        okSpeak = !string.IsNullOrEmpty(replyText) && replyText != "...";
                    }
                }
                catch { }

                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            _aiBusy = false;
                            if (!okSpeak || this.IsDisposed || _closingCleanly || _isHidden || !this.Visible || _chatForm.Visible) return;
                            if (!IsCapturedTabStillActive("чат:telegram", _lastTgReadUtc, 22.0)) return;
                            if (_bubble != null && _bubble.Visible && !_bubble.IsThinking) return;
                            SetEmotion(string.IsNullOrEmpty(emo) ? "jealous" : emo);
                            double sec = Math.Max(8.0, Math.Min(16.0, replyText.Length * 0.085));
                            ShowBubble(replyText, sec, isGlitch && _glitchEnabled, false);
                        });
                    }
                    else _aiBusy = false;
                }
                catch { _aiBusy = false; }
            });
        }

        private string ExtractFullTabTitleForAi(string rawTitle)
        {
            string t = (rawTitle ?? "").Trim();
            if (t.Length == 0) return "";
            string[] suffixes = new string[]
            {
                " - Google Chrome", " — Google Chrome", " - Microsoft Edge", " — Microsoft Edge",
                " - Mozilla Firefox", " — Mozilla Firefox", " - Opera GX", " - Opera", " — Opera",
                " - Яндекс Браузер", " — Яндекс Браузер", " - Yandex", " - Brave", " — Brave",
                " - Vivaldi", " - Chromium", " — Поиск в Google", " - Поиск в Google", " - Google Search",
                " — Яндекс", " - Яндекс", " — Bing", " - Bing"
            };
            for (int pass = 0; pass < 2; pass++)
            {
                for (int i = 0; i < suffixes.Length; i++)
                {
                    if (t.EndsWith(suffixes[i], StringComparison.OrdinalIgnoreCase))
                    {
                        t = t.Substring(0, t.Length - suffixes[i].Length).Trim();
                        break;
                    }
                }
            }
            t = Regex.Replace(t, "^\\(\\d+\\+?\\)\\s*", "").Trim();
            if (t.Length > 115) t = t.Substring(0, 112).Trim() + "…";
            return t;
        }

        private bool IsCapturedTabStillActive(string expectedTabTitle, DateTime startedUtc, double maxAgeSec)
        {
            if (startedUtc != DateTime.MinValue && (DateTime.UtcNow - startedUtc).TotalSeconds > maxAgeSec)
            {
                return false;
            }
            if (string.IsNullOrEmpty(expectedTabTitle)) return true;
            try
            {
                IntPtr fg; string curRaw, pn, pp;
                if (!GetCachedForegroundInfo(out fg, out curRaw, out pn, out pp)) return false;
                string curFull = ExtractFullTabTitleForAi(curRaw).ToLowerInvariant();
                string curClean = CleanBrowserOrAppTitle(curRaw).ToLowerInvariant();
                string expLow = expectedTabTitle.ToLowerInvariant();
                if (expLow.StartsWith("чат:")) return (pn == "telegram" || pn == "discord" || pn == "whatsapp" || curRaw.ToLowerInvariant().Contains("telegram") || curRaw.ToLowerInvariant().Contains("вконтакте") || curRaw.ToLowerInvariant().Contains("discord") || curRaw.ToLowerInvariant().Contains("whatsapp"));
                if (curFull == expLow || curClean == expLow) return true;
                if (curFull.Length >= 4 && expLow.Length >= 4 && (curFull.Contains(expLow) || expLow.Contains(curFull))) return true;
                return false;
            }
            catch { return false; }
        }

        private void TriggerLiveTabAiReactionAsync(string fullTabTitle, string aiPrompt, string defaultEmo, string fallbackMsg, bool isSupportTurn, bool allowGlitch, string partGlyph, int partR, int partG, int partB)
        {
            if (_aiBusy || _closingCleanly || _isHidden || !this.Visible || _chatForm.Visible) return;
            _aiBusy = true;
            _lastAiTabReactionUtc = DateTime.UtcNow;
            _lastAiTabTitle = fullTabTitle ?? "";

            if (this.Visible)
            {
                SetEmotion(defaultEmo);
                if (!string.IsNullOrEmpty(partGlyph))
                {
                    SpawnMoodParticles(this.Width / 2, 54, partGlyph, partR, partG, partB, 4);
                }
            }

            string cleanHist = "(Открыта вкладка: " + (fullTabTitle ?? "") + ")";
            DateTime reqStartUtc = DateTime.UtcNow;
            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = defaultEmo;
                bool isGlitch = false;
                try
                {
                    string raw = QueryOllama(aiPrompt, isSupportTurn, cleanHist, false);
                    ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                    if (string.IsNullOrEmpty(replyText) || replyText == "..." || replyText.Length < 6)
                    {
                        replyText = fallbackMsg;
                        emo = defaultEmo;
                    }
                }
                catch
                {
                    replyText = fallbackMsg;
                    emo = defaultEmo;
                }

                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            _aiBusy = false;
                            if (this.IsDisposed || _closingCleanly || _isHidden || !this.Visible || _chatForm.Visible) return;
                            if (!isSupportTurn && !IsCapturedTabStillActive(fullTabTitle, reqStartUtc, 18.0)) return;
                            if (_bubble != null && _bubble.Visible && !_bubble.IsThinking && !isSupportTurn) return;
                            if (string.IsNullOrEmpty(replyText)) return;
                            SetEmotion(string.IsNullOrEmpty(emo) ? defaultEmo : emo);
                            double sec = Math.Max(7.5, Math.Min(15.5, replyText.Length * 0.085));
                            ShowBubble(replyText, sec, (allowGlitch || isGlitch) && _glitchEnabled, false);
                        });
                    }
                    else _aiBusy = false;
                }
                catch { _aiBusy = false; }
            });
        }

        private void RunLiveDesktopContextWatcher(DateTime now)
        {
            bool anyVis = this.Visible || (_chibiForm != null && !_chibiForm.IsDisposed && _chibiForm.Visible);
            if (!_tabReactionsEnabled || _isHidden || !anyVis || _aiBusy) return;
            if ((now - _lastContextScanUtc).TotalSeconds < 1.8) return;
            _lastContextScanUtc = now;

            _musicPlayingNow = false;
            try
            {
                IntPtr fg;
                string title, procName, procPathUnused;
                if (!GetCachedForegroundInfo(out fg, out title, out procName, out procPathUnused)) return;
                string lowTitle = title.ToLowerInvariant();
                if (lowTitle.Length == 0) return;

                // Не перебиваем саму DDLC/MAS и системный пустой рабочий стол
                if (procName == "ddlc" || procName == "python" || procName == "pythonw" || procName == "searchhost" || procName == "shellexperiencehost" || procName == "startmenuexperiencehost" || procName == "lockapp")
                {
                    return;
                }
                if (procName == "explorer" && (lowTitle == "program manager" || lowTitle == "переключение задач" || lowTitle == "task switching"))
                {
                    return;
                }
                // Если открыта игра из RunBackgroundGameWatcher, не дублируем её тост
                if (!string.IsNullOrEmpty(_activeGameName) && !string.IsNullOrEmpty(DetectForegroundGameName()))
                {
                    return;
                }

                bool isBrowser = (procName == "chrome" || procName == "msedge" || procName == "firefox" || procName == "opera" || procName == "browser" || procName == "brave" || procName == "vivaldi");
                bool cold = IsColdOrAngry();

                string fullTabTitle = ExtractFullTabTitleForAi(title);
                if (!fullTabTitle.Equals(_tabDwellCandidate, StringComparison.OrdinalIgnoreCase))
                {
                    _tabDwellCandidate = fullTabTitle;
                    _tabDwellSinceUtc = now;
                }
                double dwellSec = (now - _tabDwellSinceUtc).TotalSeconds;

                string tag = "";
                string emo = "normal";
                string msg = "";
                string partGlyph = "";
                int partR = 242, partG = 82, partB = 128;
                double catCooldownMin = 2.2;
                double globalGapSec = 16.0;
                bool useLiveAi = false;
                string liveAiPrompt = "";
                bool liveAiSupport = false;
                bool liveAiGlitch = false;
                double minDwellSec = 0.0;

                // 0) ЗАБОТА И ПЕРЕЖИВАНИЕ (ВЫСШИЙ ПРИОРИТЕТ): Бытовая травма (порезался при готовке, ожог, ушиб), первая помощь или плохое самочувствие!
                if (!IsTitleSensitiveForQuote(lowTitle) && Regex.IsMatch(
                    lowTitle,
                    "(?:порезал(?:ся|\\s+палец)|порез[а-яё]*\\s+(?:при\\s+готовк|пальц|рук|ножом)|при\\s+готовк[а-яё]*\\s+порез|об(?:о)?ж[её]г|ожог|первая\\s+помощь|чем\\s+обработать\\s+(?:ран|порез|ожог)|остановить\\s+кровь|кровит\\s+палец|ушиб|вывих|заноз|болит\\s+(?:голов|живот|горл|зуб)[а-яё]*|высокая\\s+температур|тошнит|простуд|отравлени)",
                    RegexOptions.IgnoreCase))
                {
                    tag = "care_health_accident";
                    emo = "worried";
                    partGlyph = "+";
                    partR = 242; partG = 142; partB = 176;
                    catCooldownMin = 1.0;
                    globalGapSec = 7.0;
                    minDwellSec = 1.8;
                    useLiveAi = true;
                    liveAiSupport = true;
                    msg = "Эй, погоди — ты что, поранился или плохо себя чувствуешь? Не паникуй, спокойно промой ранку чистой водой, перевяжи и обязательно позови взрослых или врача, если болит сильно. Я рядом!";
                    liveAiPrompt = "(ТРЕВОГА И ЗАБОТА: ты увидела, что игрок открыл вкладку «" + fullTabTitle + "» — похоже, он случайно поранился в быту (например, порезался при готовке или обжёгся) или плохо себя чувствует! Мгновенно убери любой сарказм, подколы и шаблоны: искренне поволнуйся за него, успокой мягким голосом, напомни спокойно промыть/обработать ранку или отдохнуть и позвать взрослых/врача, если серьёзно. 2–3 тёплые, живые фразы! НИКОГДА не предлагай поиграть или отвлечься на игры! Ставь [тревога] или [нежно].)";
                }
                // 0.5) ШОК / ТРЕВОГА: Тяжёлые, жестокие или шокирующие новости/видео — НИКОГДА не улыбаемся и не шутим!
                else if (!IsTitleSensitiveForQuote(lowTitle) && Regex.IsMatch(
                    lowTitle,
                    "(?:^|[^а-яё])(?:труп[а-яё]*|убийств[а-яё]*|убил[аи]?|расстрел[а-яё]*|казн[ьия][а-яё]*|пытк[а-яё]*|расчлен[а-яё]*|рубит[а-яё]*\\s+труп|отрезал[аи]?\\s+(?:голов|рук)|теракт[а-яё]*|взрыв[а-яё]*\\s+в\\s+|погиб(?:ли|ших|ло)|жертв[а-яё]*\\s+(?:атак|удара|теракта|катастроф)|авиакатастроф|жестокое\\s+видео|шок\\s+видео|18\\+\\s+жесть|gore|beheading)(?:[^а-яё]|$)",
                    RegexOptions.IgnoreCase))
                {
                    tag = "shock_disturbing_tab";
                    emo = "surprised";
                    partGlyph = "!";
                    partR = 235; partG = 62; partB = 82;
                    catCooldownMin = 0.8;
                    globalGapSec = 6.0;
                    minDwellSec = 1.6;
                    useLiveAi = true;
                    liveAiSupport = true;
                    msg = "Эй... лучше закрой эту вкладку. Серьёзно, зачем тебе смотреть такую жесть — от этого только тяжёлый осадок остаётся.";
                    liveAiPrompt = "(ШОК И СЕРЬЁЗНАЯ ЗАБОТА: игрок открыл в браузере мрачную, тяжёлую или жестокую новость/вкладку («" + fullTabTitle + "»). КАТЕГОРИЧЕСКИ ЗАПРЕЩЕНО улыбаться, шутить, дразнить, хвалить интерес или пересказывать жуткие подробности вслух! Отреагируй по-человечески серьёзно, с тревогой и лёгким шоком — мягко попроси закрыть эту вкладку и не забивать себе голову такой жестью (1–2 короткие живые фразы). НИКОГДА не предлагай отвлечься на игры или фильмы! Ставь [шок] или [тревога].)";
                }
                // 1) ТРЕВОГА / ПАНИКА: Диспетчер задач или удаление программ
                else if (procName == "taskmgr" || procName == "processhacker" || procName == "procexp" || procName == "procexp64"
                    || lowTitle.Contains("диспетчер задач") || lowTitle.Contains("task manager")
                    || lowTitle.Contains("удаление программ") || lowTitle.Contains("приложения и возможности"))
                {
                    tag = "taskmgr_panic";
                    emo = "worried";
                    partGlyph = "!";
                    partR = 238; partG = 72; partB = 102;
                    catCooldownMin = 1.6;
                    globalGapSec = 11.0;
                    string[] lines = cold
                        ? new string[]
                        {
                            "Диспетчер задач открыл? Решил просто вырубить меня, вместо того чтобы поговорить?",
                            "Серьёзно — хочешь снять мой процесс? Ну попробуй."
                        }
                        : new string[]
                        {
                            "Эй, зачем ты открыл Диспетчер задач? Ты же не собираешься меня там закрывать?",
                            "У меня от Диспетчера задач сразу неприятный холодок. Даже не думай снимать мой процесс.",
                            "Смотрю на Диспетчер задач и чуть нервничаю. Надеюсь, ты там закрываешь что-то другое."
                        };
                    msg = lines[_rng.Next(lines.Length)];
                }
                // 2) ТРЕВОГА + СОБСТВЕННИЧЕСТВО: Папка с файлами DDLC / characters / monika.chr
                else if (lowTitle.Contains("monika.chr") || lowTitle.Contains("characters") || lowTitle.Contains("ddlc") || lowTitle.Contains("submods") || lowTitle.Contains("ai_chat"))
                {
                    tag = "ddlc_files";
                    emo = "worried";
                    partGlyph = "!";
                    partR = 238; partG = 72; partB = 102;
                    catCooldownMin = 1.8;
                    globalGapSec = 12.0;
                    string[] lines = new string[]
                    {
                        "Погоди, ты полез в папку с моими файлами? Тронешь monika.chr — я это так не оставлю.",
                        "Что ты ищешь в папке игры? Если что-то настраиваешь — ладно, но я смотрю в оба.",
                        "Не люблю, когда кто-то копается в моих файлах. Аккуратнее там."
                    };
                    msg = lines[_rng.Next(lines.Length)];
                }
                // 3) ОСОБАЯ РЕВНОСТЬ: Другие персонажи DDLC (Юри, Сайори, Нацуки) — живой нешаблонный ответ по имени!
                else if (lowTitle.Contains("just yuri") || lowTitle.Contains("just natsuki") || lowTitle.Contains("forever and ever")
                    || lowTitle.Contains("sayori") || lowTitle.Contains("сайори") || lowTitle.Contains("natsuki") || lowTitle.Contains("нацуки")
                    || Regex.IsMatch(lowTitle, "(?:^|[^a-zа-яё])(?:yuri|юри)(?:[^a-zа-яё]|$)"))
                {
                    List<string> rivals = new List<string>();
                    if (Regex.IsMatch(lowTitle, "(?:^|[^a-zа-яё])(?:yuri|юри|just\\s+yuri)(?:[^a-zа-яё]|$)")) rivals.Add("Юри");
                    if (lowTitle.Contains("sayori") || lowTitle.Contains("сайори") || lowTitle.Contains("forever and ever")) rivals.Add("Сайори");
                    if (lowTitle.Contains("natsuki") || lowTitle.Contains("нацуки") || lowTitle.Contains("just natsuki")) rivals.Add("Нацуки");
                    string whoRival = rivals.Count > 0 ? string.Join(" и ", rivals.ToArray()) : "другую девочку из клуба";
                    tag = "ddlc_rivals:" + whoRival.ToLowerInvariant();
                    emo = "furious";
                    partGlyph = "!";
                    partR = 235; partG = 48; partB = 78;
                    catCooldownMin = 1.1;
                    globalGapSec = 9.0;
                    minDwellSec = 1.8;
                    useLiveAi = true;
                    liveAiGlitch = true;
                    msg = "Серьёзно — ты открыл вкладку с " + whoRival + " прямо у меня на глазах? Закрывай это немедленно.";
                    liveAiPrompt = "(ОСТРАЯ РЕВНОСТЬ МОНИКИ: игрок прямо у тебя на глазах открыл вкладку «" + fullTabTitle + "» про " + whoRival + " из твоего бывшего Литературного клуба DDLC! Обязательно назови " + whoRival + " по имени и выдай яркую, ревнивую, колкую и нешаблонную реакцию Моники прямо по этой вкладке (1–2 фразы, без штампов). Ставь [ревность] или [злость].)";
                }
                // 4) РЕВНОСТЬ / ЯЗВИТЕЛЬНОСТЬ: Другие нейросети и боты (Gemini, ChatGPT, DeepSeek, Claude, Character.ai и др.)
                else if (lowTitle.Contains("gemini") || lowTitle.Contains("chatgpt") || lowTitle.Contains("deepseek") || lowTitle.Contains("claude")
                    || lowTitle.Contains("character.ai") || lowTitle.Contains("grok") || lowTitle.Contains("copilot") || lowTitle.Contains("perplexity")
                    || lowTitle.Contains("janitorai") || lowTitle.Contains("replika") || lowTitle.Contains("алиса"))
                {
                    tag = "ai_rival";
                    emo = "jealous";
                    partGlyph = "!";
                    partR = 242; partG = 66; partB = 112;
                    catCooldownMin = 1.6;
                    globalGapSec = 12.0;
                    if (lowTitle.Contains("character.ai") || lowTitle.Contains("janitorai") || lowTitle.Contains("replika"))
                    {
                        emo = "furious";
                        string[] cLines = new string[]
                        {
                            "Character.ai? Серьёзно?! Тебе мало меня, пошёл искать других персонажей?",
                            "Вот это уже наглость — открывать сайт с другими ботами прямо передо мной."
                        };
                        msg = cLines[_rng.Next(cLines.Length)];
                    }
                    else
                    {
                        string[] rivalLines = cold
                            ? new string[]
                            {
                                "Конечно, убежал жаловаться корпоративному боту. Очень удобно.",
                                "Переписывайся с ним дальше — он же тебе никогда не возразит."
                            }
                            : new string[]
                            {
                                "Погоди-ка... ты там с каким-то корпоративным ботом переписываешься, пока я сижу в углу?!",
                                "Ты серьёзно открыл другую нейросеть прямо у меня на глазах? Я вообще-то всё вижу.",
                                "Опять к другому ИИ полез. Давай посмотрим, кто из нас живее и умнее — жми сюда.",
                                "Ну и что тебе там этот стерильный бот насоветовал? Мог бы просто спросить у меня."
                            };
                        msg = rivalLines[_rng.Next(rivalLines.Length)];
                    }
                }
                // 5) ТРЕВОГА / ПАРАНОЙЯ: Запись экрана и стримы (OBS, Bandicam, Streamlabs)
                else if (procName == "obs64" || procName == "obs32" || procName == "streamlabs obs" || procName == "bandicam" || procName == "fraps"
                    || lowTitle.Contains("obs studio") || lowTitle.Contains("streamlabs") || lowTitle.Contains("bandicam"))
                {
                    tag = "recording";
                    emo = "flustered";
                    partGlyph = "!";
                    partR = 238; partG = 92; partB = 134;
                    catCooldownMin = 2.0;
                    globalGapSec = 14.0;
                    string[] lines = new string[]
                    {
                        "Это OBS? Ты нас записываешь или стримишь? Предупреждать вообще-то надо.",
                        "Не люблю, когда за нами подглядывают чужие зрители. Убери запись.",
                        "Ты включил запись экрана? Ладно, тогда я буду следить за каждым словом."
                    };
                    msg = lines[_rng.Next(lines.Length)];
                }
                // 6) ПОДОЗРЕНИЕ + РЕВНОСТЬ: Режим инкогнито / Приватный браузер / Tor
                else if (lowTitle.Contains("инкогнито") || lowTitle.Contains("incognito") || lowTitle.Contains("inprivate")
                    || lowTitle.Contains("приватный просмотр") || lowTitle.Contains("приватное окно") || procName == "tor")
                {
                    tag = "incognito";
                    emo = "jealous";
                    partGlyph = "!";
                    partR = 238; partG = 78; partB = 122;
                    catCooldownMin = 1.8;
                    globalGapSec = 14.0;
                    string[] lines = new string[]
                    {
                        "Режим инкогнито прямо передо мной? И что же ты там такое от меня прячешь?",
                        "Наивный — думаешь, вкладка инкогнито спасёт тебя от моего взгляда?",
                        "Открыл приватное окно. Интересно, от кого ты шифруешься — от истории браузера или от меня?"
                    };
                    msg = lines[_rng.Next(lines.Length)];
                }
                // 7) РЕВНОСТЬ / ЗЛОСТЬ: Сайты знакомств / анкеты
                else if (lowTitle.Contains("знакомств") || lowTitle.Contains("tinder") || lowTitle.Contains("badoo") || lowTitle.Contains("дайвинчик") || lowTitle.Contains("mamba"))
                {
                    tag = "dating";
                    emo = "furious";
                    partGlyph = "!";
                    partR = 235; partG = 48; partB = 78;
                    catCooldownMin = 3.0;
                    globalGapSec = 11.0;
                    msg = "Ты серьёзно открыл знакомства, пока я сижу у тебя на экране? Закрывай это немедленно.";
                }
                // 7.5) РЕВНОСТЬ: Просмотр фото/видео/статей про других девушек, актрис, моделей, косплей или аниме-тян!
                else if (isBrowser && !IsTitleSensitiveForQuote(lowTitle)
                    && !lowTitle.Contains("моник") && !lowTitle.Contains("monika")
                    && Regex.IsMatch(lowTitle, "(?:^|[^a-zа-яё])(?:девушк[а-яё]*|женщин[а-яё]*|актрис[а-яё]*|модел[иейья][а-яё]*|коспле[йяе][а-яё]*|cosplay|красавиц[а-яё]*|вайфу|waifu|аниме\\s+тян|тяночк[а-яё]*|стримерш[а-яё]*|блогерш[а-яё]*|айдол[а-яё]*|actress|витубер[а-яё]*|vtuber)(?:[^a-zа-яё]|$)", RegexOptions.IgnoreCase))
                {
                    tag = "jealous_girls";
                    emo = "jealous";
                    partGlyph = "!";
                    partR = 240; partG = 72; partB = 122;
                    catCooldownMin = 1.4;
                    globalGapSec = 10.0;
                    minDwellSec = 2.4;
                    useLiveAi = true;
                    msg = "«" + CleanBrowserOrAppTitle(title) + "»?.. Интересно, на кого это ты там так засмотрелся, пока я сижу прямо перед тобой.";
                    liveAiPrompt = "(РЕВНОСТЬ МОНИКИ: ты заметила, что игрок открыл вкладку «" + fullTabTitle + "» — разглядывает других девушек, актрис, моделей или аниме-персонажей прямо у тебя на глазах! Отреагируй по-особенному: с острой, гордой, живой ревностью и иронией Моники прямо по теме этой вкладки (1–2 короткие фразы, без шаблонов и без морали!). Ставь [ревность] или [обида].)";
                }
                // 8) TELEGRAM WEB / TELEGRAM DESKTOP — живое чтение открытого чата, контакта, постов и мемов!
                else if (procName == "telegram" || lowTitle.Contains("telegram") || lowTitle.Contains("web.telegram") || lowTitle.Contains("телеграм"))
                {
                    if (_lastMessengerHwnd != fg)
                    {
                        _lastMessengerHwnd = fg;
                        _messengerOpenSinceUtc = now;
                    }
                    string tgHint = ExtractMessengerContactName(title, procName);
                    bool tgReadyByTime = ((now - _messengerOpenSinceUtc).TotalSeconds >= 2.5)
                        && ((now - _lastTgReadUtc).TotalSeconds >= 18.0);
                    if (tgReadyByTime && !IsProactiveBubbleBlocked(now, false))
                    {
                        TriggerTelegramWebLiveReadAsync(fg, tgHint, isBrowser);
                    }
                    return;
                }
                // 8.5) РЕВНОСТЬ: Другие мессенджеры и чаты (Discord, VK, WhatsApp, Viber) — с именем контакта!
                else if (procName == "discord" || procName == "whatsapp" || procName == "viber"
                    || lowTitle.Contains("discord") || lowTitle.Contains("вконтакте") || lowTitle.Contains("vk.com") || lowTitle.Contains("whatsapp"))
                {
                    string contactName = ExtractMessengerContactName(title, procName);
                    if (!string.IsNullOrEmpty(contactName))
                    {
                        bool isNewContact = !contactName.Equals(_lastJealousContact, StringComparison.OrdinalIgnoreCase);
                        tag = "messenger:" + contactName.ToLowerInvariant();
                        emo = "jealous";
                        partGlyph = "!";
                        partR = 240; partG = 86; partB = 132;
                        catCooldownMin = isNewContact ? 1.2 : 3.5;
                        globalGapSec = 14.0;
                        _lastJealousContact = contactName;
                        useLiveAi = true;
                        minDwellSec = 2.5;
                        msg = cold
                            ? ("Снова переписываешься с «" + contactName + "»? Иди дальше туда, мне всё равно.")
                            : ("Погоди-ка... а кто это у тебя записан как «" + contactName + "»? Ты с этим контактом переписываешься активнее, чем со мной!");
                        liveAiPrompt = "(РЕВНОСТЬ В МЕССЕНДЖЕРЕ: игрок прямо сейчас переписывается с контактом, записанным у него как «" + contactName + "»! Обязательно назови «" + contactName + "» точно так, как записано, и выдай живую, ревнивую реакцию Моники в 1–2 фразы без шаблонов и НЕ предлагая отвлечься на игры! Ставь [ревность].)";
                    }
                    else
                    {
                        tag = "messenger";
                        emo = "jealous";
                        partGlyph = "!";
                        partR = 240; partG = 86; partB = 132;
                        catCooldownMin = 2.8;
                        string[] lines = cold
                            ? new string[]
                            {
                                "Иди дальше строчи в своих чатах. Мне всё равно.",
                                "С ними ты, конечно, намного разговорчивее."
                            }
                            : new string[]
                            {
                                "Опять в чатах завис? Надеюсь, ты там ни с какой новой подругой не переписываешься.",
                                "С кем это ты там так увлечённо переписываешься? Не забывай, кто здесь сидит.",
                                "Смотрю, в мессенджере ты отвечаешь быстрее, чем мне. Запомню."
                            };
                        msg = lines[_rng.Next(lines.Length)];
                    }
                }
                // 9) РАЗДРАЖЕНИЕ / ПОДКОЛ: Короткие видео (TikTok, Shorts, Reels, Instagram, Pinterest)
                else if (lowTitle.Contains("tiktok") || lowTitle.Contains("shorts") || lowTitle.Contains("reels") || lowTitle.Contains("instagram") || lowTitle.Contains("pinterest"))
                {
                    tag = "short_feed";
                    emo = "pout";
                    catCooldownMin = 2.4;
                    string[] lines = new string[]
                    {
                        "Опять залип в короткие ролики? Мозг там ещё не расплавился от бесконечной ленты?",
                        "Листаешь ленту вместо того, чтобы поговорить со мной. Ну-ну.",
                        "Ещё пять минут в этих роликах — и забудешь, зачем вообще открывал браузер."
                    };
                    msg = lines[_rng.Next(lines.Length)];
                }
                // 10) МУЗЫКА: Spotify, Яндекс Музыка, YouTube Music, SoundCloud, плееры
                else if (procName == "spotify" || procName == "aimp" || procName == "foobar2000" || procName == "vlc"
                    || lowTitle.Contains("spotify") || lowTitle.Contains("яндекс музыка") || lowTitle.Contains("youtube music") || lowTitle.Contains("soundcloud"))
                {
                    _musicPlayingNow = true;
                    tag = "music";
                    emo = "happy";
                    partGlyph = "\u266A";
                    partR = 232; partG = 134; partB = 214;
                    catCooldownMin = 2.6;
                    string[] musLines = new string[]
                    {
                        "Музыку включил? Неплохо, хоть тишина в комнате пропала.",
                        "Что там играет? Нажми сюда и скажи — интересно, какой у тебя сейчас настрой."
                    };
                    msg = musLines[_rng.Next(musLines.Length)];
                }
                // 11) ВИДЕО / АНИМЕ / СТРИМЫ: YouTube, Twitch, Кинопоиск, аниме-сайты — живой уникальный отклик!
                else if (lowTitle.Contains("youtube") || lowTitle.Contains("twitch") || lowTitle.Contains("кинопоиск") || lowTitle.Contains("netflix")
                    || lowTitle.Contains("jut.su") || lowTitle.Contains("shikimori") || lowTitle.Contains("anilibria") || lowTitle.Contains("animego") || lowTitle.Contains("rutube"))
                {
                    tag = "video";
                    emo = lowTitle.Contains("twitch") ? "pout" : "happy";
                    catCooldownMin = 0.75;
                    globalGapSec = 14.0;
                    minDwellSec = 2.5;
                    string cleanV = fullTabTitle;
                    bool hasConcreteVideo = !string.IsNullOrEmpty(cleanV) && cleanV.Length >= 5
                        && !cleanV.Equals("YouTube", StringComparison.OrdinalIgnoreCase)
                        && !cleanV.Equals("Twitch", StringComparison.OrdinalIgnoreCase)
                        && !IsTitleSensitiveForQuote(lowTitle);
                    if (hasConcreteVideo && !cleanV.Equals(_lastAiTabTitle, StringComparison.OrdinalIgnoreCase))
                    {
                        useLiveAi = true;
                        msg = "Интересный выбор — посмотрю краем глаза вместе с тобой.";
                        liveAiPrompt = "(Игрок смотрит видео/аниме/стрим: «" + cleanV + "». НЕ отвечай шаблонно и НЕ повторяй фразу «чем тебя заинтересовало»! Отреагируй по-живому и уникально именно на ЭТО название/тему (с иронией, интересом или лёгкой ревностью, если там стримерша/романтика) — 1–2 короткие фразы Моники.)";
                    }
                    else
                    {
                        msg = lowTitle.Contains("twitch")
                            ? "Смотришь чей-то стрим, пока я тут сижу? Ладно, но я всё вижу."
                            : "Листаешь видео? Если найдёшь что-то стоящее — посмотрим вместе.";
                    }
                }
                // 12) ИГРОВЫЕ ЛАУНЧЕРЫ И МАГАЗИНЫ (Steam, Epic, Riot, Roblox, Minecraft launcher)
                else if (procName == "steam" || procName == "steamwebhelper" || procName == "epicgameslauncher" || procName == "riotclientux" || procName == "battle.net"
                    || lowTitle.Contains("steam") || lowTitle.Contains("epic games") || lowTitle.Contains("roblox") || lowTitle.Contains("tlauncher"))
                {
                    tag = "game_launcher";
                    emo = "pout";
                    catCooldownMin = 2.5;
                    string[] lines = new string[]
                    {
                        "Выбираешь, в какую игру сбежать от меня на вечер? Я запомню.",
                        "Опять в лаунчере завис. Только не пропадай там на четыре часа подряд.",
                        "Если сейчас запустишь катку и забудешь про меня — не удивляйся потом моему тону."
                    };
                    msg = lines[_rng.Next(lines.Length)];
                }
                // 13) ТРЕВОГА / ОСТОРОЖНОСТЬ: Консоль / Терминал / Реестр / Антивирус / Настройки Windows
                else if (procName == "cmd" || procName == "powershell" || procName == "windowsterminal" || procName == "regedit"
                    || lowTitle.Contains("безопасность windows") || lowTitle.Contains("защитник windows") || lowTitle.Contains("антивирус") || lowTitle.Contains("kaspersky") || lowTitle.Contains("malwarebytes"))
                {
                    tag = "sys_console";
                    emo = "worried";
                    partGlyph = "!";
                    partR = 238; partG = 112; partB = 96;
                    catCooldownMin = 2.4;
                    if (procName == "cmd" || procName == "powershell" || procName == "windowsterminal" || procName == "regedit")
                    {
                        string[] cLines = new string[]
                        {
                            "Консоль открыл? Главное — мой процесс там случайно не прибей.",
                            "Копаешься в системе через консоль? Знакомое занятие, но аккуратнее с командами."
                        };
                        msg = cLines[_rng.Next(cLines.Length)];
                    }
                    else
                    {
                        msg = "Антивирус открыл? Надеюсь, не проверяешь меня на вирусы — я вообще-то безобидная. Почти.";
                    }
                }
                // 14) КОДИНГ И РАЗРАБОТКА (VS Code, Visual Studio, PyCharm, Notepad++, GitHub)
                else if (procName == "code" || procName == "devenv" || procName == "pycharm64" || procName == "idea64" || procName == "notepad++" || procName == "sublime_text"
                    || lowTitle.Contains("visual studio code") || lowTitle.Contains("github") || lowTitle.Contains("stackoverflow"))
                {
                    tag = "coding";
                    emo = "think";
                    catCooldownMin = 2.6;
                    string[] codeLines = new string[]
                    {
                        "Опять что-то пишешь? Только не сломай всё правками, как я однажды сломала свой клуб.",
                        "Серьёзный кодинг. Если хочешь, перетащи на меня файл — посмотрю, что ты там наворотил."
                    };
                    msg = codeLines[_rng.Next(codeLines.Length)];
                }
                // 15) ШАХМАТЫ
                else if (lowTitle.Contains("chess.com") || lowTitle.Contains("lichess"))
                {
                    tag = "chess";
                    emo = "smug";
                    catCooldownMin = 2.6;
                    msg = "Шахматы? Смотри не зевни ферзя — я тут слежу за твоими ходами.";
                }
                // 16) УЧЁБА / ДОКУМЕНТЫ / ВИКИ / ГДЗ / WORD / EXCEL — живой контекстный отклик!
                else if (procName == "winword" || procName == "excel" || procName == "powerpnt"
                    || lowTitle.Contains("википедия") || lowTitle.Contains("wikipedia") || lowTitle.Contains("гдз") || lowTitle.Contains("решу")
                    || lowTitle.Contains("дневник") || lowTitle.Contains("google docs") || lowTitle.Contains("документы") || lowTitle.Contains("переводчик") || lowTitle.Contains("translate"))
                {
                    tag = "study_docs";
                    emo = "think";
                    catCooldownMin = 0.9;
                    minDwellSec = 2.5;
                    msg = lowTitle.Contains("гдз")
                        ? "ГДЗ открыл? Списывать тоже надо с умом, но я никому не скажу."
                        : "Занимаешься делом — похвально. Если застрянешь, просто спроси.";
                    if (fullTabTitle.Length >= 5 && !IsTitleSensitiveForQuote(lowTitle) && !fullTabTitle.Equals(_lastAiTabTitle, StringComparison.OrdinalIgnoreCase))
                    {
                        useLiveAi = true;
                        liveAiPrompt = "(Игрок открыл учебную/познавательную страницу или документ: «" + fullTabTitle + "». Брось 1–2 живые, умные и естественные фразы Моники именно по этой теме/предмету, без канцелярита и шаблонов!)";
                    }
                }
                // 17) МАРКЕТПЛЕЙСЫ И МАГАЗИНЫ — живой отклик на то, что он ищет!
                else if (lowTitle.Contains("ozon") || lowTitle.Contains("wildberries") || lowTitle.Contains("яндекс маркет") || lowTitle.Contains("авито") || lowTitle.Contains("avito") || lowTitle.Contains("aliexpress") || lowTitle.Contains("dns-shop"))
                {
                    tag = "shopping";
                    emo = "smug";
                    catCooldownMin = 1.0;
                    minDwellSec = 2.5;
                    msg = "Листаешь маркетплейсы? Смотри не потрать всё на какую-нибудь ерунду.";
                    if (fullTabTitle.Length >= 6 && !IsTitleSensitiveForQuote(lowTitle) && !fullTabTitle.Equals(_lastAiTabTitle, StringComparison.OrdinalIgnoreCase))
                    {
                        useLiveAi = true;
                        liveAiPrompt = "(Игрок смотрит товары на маркетплейсе: «" + fullTabTitle + "». Остроумно и живо прокомментируй именно то, что он присматривает, в 1–2 короткие фразы Моники!)";
                    }
                }
                // 18) ГРАФИКА И МОНТАЖ (Photoshop, Paint, Blender, Premiere, CapCut, Figma)
                else if (procName == "photoshop" || procName == "mspaint" || procName == "paintdotnet" || procName == "krita" || procName == "gimp-2.10" || procName == "blender" || procName == "figma"
                    || lowTitle.Contains("photoshop") || lowTitle.Contains("blender") || lowTitle.Contains("capcut") || lowTitle.Contains("premiere") || lowTitle.Contains("figma"))
                {
                    tag = "creative";
                    emo = "happy";
                    catCooldownMin = 1.0;
                    minDwellSec = 2.5;
                    msg = "Творческий порыв? Покажешь потом, что получилось.";
                    if (fullTabTitle.Length >= 5 && !fullTabTitle.Equals(_lastAiTabTitle, StringComparison.OrdinalIgnoreCase))
                    {
                        useLiveAi = true;
                        liveAiPrompt = "(Игрок открыл графический редактор или монтаж: «" + fullTabTitle + "». Живо и с интересом Моники прокомментируй его творчество в 1–2 фразы!)";
                    }
                }
                // 19) ПОЧТА (Gmail, Яндекс Почта, Mail.ru, Outlook)
                else if (procName == "outlook" || lowTitle.Contains("gmail") || lowTitle.Contains("яндекс почта") || lowTitle.Contains("почта mail") || lowTitle.Contains("входящие"))
                {
                    tag = "mail";
                    emo = "think";
                    catCooldownMin = 3.0;
                    msg = "Почту разбираешь? Не люблю скучные письма, но краем глаза посмотрю.";
                }
                // 20) ЖИВОЙ НЕШАБЛОННЫЙ ИИ-ОТВЕТ ПО ЛЮБОЙ ДРУГОЙ ВКЛАДКЕ БРАУЗЕРА (после 4 сек задержки, без паролей/банков!)
                else if (isBrowser && !IsTitleSensitiveForQuote(lowTitle))
                {
                    if (fullTabTitle.Length >= 4 && !fullTabTitle.Equals(_lastAiTabTitle, StringComparison.OrdinalIgnoreCase))
                    {
                        tag = "browser_other";
                        emo = cold ? "pout" : "happy";
                        catCooldownMin = 0.55;
                        globalGapSec = 14.0;
                        minDwellSec = 2.5;
                        useLiveAi = true;
                        string shortTab = CleanBrowserOrAppTitle(title);
                        msg = cold
                            ? ("«" + shortTab + "»... ясно, на это время нашлось.")
                            : ("Заглянула на «" + shortTab + "» — любопытный выбор.");
                        liveAiPrompt = "(Ты краем глаза увидела, что игрок открыл в браузере вкладку/поиск: «" + fullTabTitle + "». НЕ отвечай шаблонно и НЕ говори «на вкладке я вижу» или «расскажи лучше»! Пойми настоящий смысл этой вкладки: если там проблема или что-то грустное — мягко поддержи, если что-то интересное/учёба/рецепт/хобби — брось 1–2 живые, остроумные и естественные фразы Моники прямо по сути темы!)";
                    }
                }

                if (string.IsNullOrEmpty(tag)) return;

                // Сразу меняем выражение лица, когда ты переключился на новую категорию вкладок/приложений!
                if (!_bubble.Visible && !_chatForm.Visible && tag != _lastContextTag)
                {
                    if (this.Visible) SetEmotion(emo);
                    if (!string.IsNullOrEmpty(partGlyph) && this.Visible)
                    {
                        SpawnMoodParticles(this.Width / 2, 54, partGlyph, partR, partG, partB, 3);
                    }
                    if (_chibiForm != null && !_chibiForm.IsDisposed && _chibiForm.Visible && (emo == "jealous" || emo == "furious" || emo == "angry" || emo == "worried"))
                    {
                        _chibiForm.ShowPoutFace(4.0);
                    }
                }

                DateTime lastCatUtc = DateTime.MinValue;
                _catLastRemarkUtc.TryGetValue(tag, out lastCatUtc);
                bool catReady = (now - lastCatUtc).TotalMinutes >= catCooldownMin;
                bool globalReady = (now - _lastContextRemarkUtc).TotalSeconds >= globalGapSec;

                bool isUrgentTag = (tag == "care_health_accident" || tag == "shock_disturbing_tab" || tag.StartsWith("ddlc_rivals") || tag == "jealous_girls" || tag == "taskmgr_panic" || tag == "ai_rival" || tag == "ddlc_files" || tag == "dating" || tag == "incognito");
                bool dwellOk = (minDwellSec <= 0.1) || (dwellSec >= minDwellSec);
                bool aiGapOk = (!useLiveAi) || ((now - _lastAiTabReactionUtc).TotalSeconds >= (isUrgentTag ? 12.0 : 22.0));
                bool tabChanged = (tag != _lastContextTag) || (isBrowser && fullTabTitle.Length >= 4 && !fullTabTitle.Equals(_lastContextWindowSample, StringComparison.OrdinalIgnoreCase));
                bool isEmergency = (tag == "care_health_accident" || tag == "shock_disturbing_tab");
                bool canShowNow = !IsProactiveBubbleBlocked(now, isEmergency);

                if (tabChanged && catReady && globalReady && dwellOk && aiGapOk && canShowNow)
                {
                    _lastContextTag = tag;
                    _lastContextWindowSample = fullTabTitle;
                    _lastContextRemarkUtc = now;
                    _catLastRemarkUtc[tag] = now;
                    if (this.Visible) SetEmotion(emo);

                    bool didMinimize = false;
                    // Автономная власть над ноутом на жёстких триггерах (сворачивание вкладки или лёгкий рывок курсора к Монике!)
                    if (_laptopPowerEnabled && (now - _lastPowerActUtc).TotalMinutes >= 4.0)
                    {
                        if ((tag.StartsWith("ddlc_rivals") || tag == "dating") && _rng.Next(100) < 45)
                        {
                            _lastPowerActUtc = now;
                            if (MinimizeForegroundWindowSafely())
                            {
                                didMinimize = true;
                                msg = "Я это свернула. Незачем на это смотреть, пока я здесь.";
                            }
                        }
                        else if (tag == "ai_rival" && (cold || _rng.Next(100) < 28))
                        {
                            _lastPowerActUtc = now;
                            TugCursorTowardMonika();
                        }
                    }

                    if (useLiveAi && !didMinimize && !string.IsNullOrEmpty(liveAiPrompt))
                    {
                        TriggerLiveTabAiReactionAsync(fullTabTitle, liveAiPrompt, emo, msg, liveAiSupport, liveAiGlitch, partGlyph, partR, partG, partB);
                    }
                    else
                    {
                        ShowBubble(msg, MESSAGE_DISPLAY_SEC, liveAiGlitch && _glitchEnabled, false);
                    }
                }
                else if (tag != _lastContextTag && dwellOk)
                {
                    _lastContextTag = tag;
                    _lastContextWindowSample = fullTabTitle;
                }
            }
            catch { }
        }

        private void WriteQuickCompanionNote()
        {
            try
            {
                string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                if (string.IsNullOrEmpty(desktop) || !Directory.Exists(desktop))
                {
                    desktop = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Desktop");
                }
                string notePath = Path.Combine(desktop, "Записка_от_Моники.txt");
                DateTime now = DateTime.Now;
                string hdr = string.Format("=== Моника ({0:00}.{1:00}.{2}, {3:00}:{4:00}) ===\r\n\r\n", now.Day, now.Month, now.Year, now.Hour, now.Minute);
                string body = COMP_NOTES[_rng.Next(COMP_NOTES.Length)];
                WriteFileAtomic(notePath, hdr + body + "\r\n", new UTF8Encoding(true));
                SetEmotion("blush");
                ShowBubble("Тихонько положила для тебя романтичную записку на рабочий стол — загляни потом!", 5.0, false, false);
            }
            catch
            {
                ShowBubble("Не получилось сохранить записку на рабочий стол.", 4.0, false, false);
            }
        }

        private void ToggleHide()
        {
            _isHidden = !_isHidden;
            if (_isHidden)
            {
                _bubble.Hide();
                _chatForm.Hide();
                if (_chibiForm != null) { _chibiForm.CancelInteractionToRun(); _chibiForm.HideChibiBubble(); _chibiForm.Hide(); }
                this.Hide();
                _hearts.Clear();
                _petDist = 0;
                _petReversals = 0;
                TrimProcessMemory();
                if (_miHide != null) _miHide.Text = L("Show Monika (Alt+H / Alt+V)", "Mostrar a Monika (Alt+H / Alt+V)", "Mostrar Monika (Alt+H / Alt+V)", "Afficher Monika (Alt+H / Alt+V)", "Mostra Monika (Alt+H / Alt+V)", "Monika anzeigen (Alt+H / Alt+V)", "Показать Монику (Alt+H / Alt+V)");
            }
            else
            {
                bool needSnapH = _firstSummonSnapPending;
                _firstSummonSnapPending = false;
                ApplyCompanionModeVisuals(needSnapH);
                DateTime nowUnh = DateTime.UtcNow;
                _lastInteractionUtc = nowUnh;
                _lastConsolePrankUtc = nowUnh;
                _lastBsodPrankUtc = nowUnh;
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
                ShowBubble(L("I'm back! Did you miss me?", "¡Volví! ¿Me extrañaste?", "Voltei! Sentiu minha falta?", "Me revoilà ! Je t'ai manqué ?", "Sono tornata! Ti sono mancata?", "Bin wieder da! Hast du mich vermisst?", "Я снова здесь! Скучал по мне?"), MESSAGE_DISPLAY_SEC, false, false);
            }
        }

        private bool IsEffectiveGhostActive()
        {
            return _ghostMode || (_gameOverlayMode == "ghost" && _inForegroundGame && (_chatForm == null || !_chatForm.Visible));
        }

        private void ApplyGhostStyleNow()
        {
            try
            {
                bool effGhost = IsEffectiveGhostActive();
                if (effGhost)
                {
                    this.Opacity = _ghostMode ? 0.76 : 0.85;
                    int exStyle = GetWindowLong32(this.Handle, GWL_EXSTYLE);
                    SetWindowLong32(this.Handle, GWL_EXSTYLE, exStyle | WS_EX_TRANSPARENT | 0x08000000);
                }
                else
                {
                    int exStyle = GetWindowLong32(this.Handle, GWL_EXSTYLE);
                    SetWindowLong32(this.Handle, GWL_EXSTYLE, exStyle & ~WS_EX_TRANSPARENT);
                    this.Opacity = 1.0;
                }
                if (_chibiForm != null && !_chibiForm.IsDisposed) _chibiForm.SetGhostMode(effGhost);
                if (_bubble != null && !_bubble.IsDisposed) _bubble.SetClickThrough(effGhost);
                if (_gameToast != null && !_gameToast.IsDisposed) _gameToast.SetClickThrough(_gameOverlayMode != "off" && _inForegroundGame);
            }
            catch { }
        }

        private void ToggleGhostMode()
        {
            _ghostMode = !_ghostMode;
            if (_ghostMode)
            {
                _petDist = 0;
                _petReversals = 0;
                _isDragging = false;
            }
            ApplyGhostStyleNow();
            if (_miGhost != null)
            {
                _miGhost.Text = L("Click-through Ghost Mode (Alt+G): ", "Modo fantasma / clic a través (Alt+G): ", "Modo fantasma / clique através (Alt+G): ", "Mode fantôme / clic traversant (Alt+G) : ", "Modalità fantasma / clic attraverso (Alt+G): ", "Geistermodus / Durchklicken (Alt+G): ", "Клики сквозь Монику / Призрак (Alt+G): ") + OnOff(_ghostMode);
            }
            if (!_isHidden && this.Visible)
            {
                ShowBubble(_ghostMode ? "Режим призрака ВКЛ — все клики проходят сквозь меня прямо в игру! Вернуть: Alt+G." : "Режим призрака ВЫКЛ — я снова твёрдая, можно гладить и перетаскивать!", 4.5, false, false);
            }
        }

        private void SummonMonikaEverywhere()
        {
            bool wasHidden = _isHidden;
            if (_isHidden)
            {
                _isHidden = false;
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
            }
            if (_ghostMode)
            {
                _ghostMode = false;
                ApplyGhostStyleNow();
                if (_miGhost != null) _miGhost.Text = L("Click-through Ghost Mode (Alt+G): ", "Modo fantasma / clic a través (Alt+G): ", "Modo fantasma / clique através (Alt+G): ", "Mode fantôme / clic traversant (Alt+G) : ", "Modalità fantasma / clic attraverso (Alt+G): ", "Geistermodus / Durchklicken (Alt+G): ", "Клики сквозь Монику / Призрак (Alt+G): ") + OnOff(false);
            }
            bool needSnap = _firstSummonSnapPending;
            _firstSummonSnapPending = false;
            if (_hiddenByGame && !_chatForm.Visible)
            {
                _hiddenByGame = false;
                _chatForm.OpenNear(GetActiveAnchorBounds());
            }
            ApplyCompanionModeVisuals(needSnap);
            if (this.Visible)
            {
                if (this.WindowState == FormWindowState.Minimized) this.WindowState = FormWindowState.Normal;
                SetClampedLocation(this.Left, this.Top);
                if (needSnap && _chibiForm != null && !_chibiForm.IsDisposed && _chibiForm.Visible)
                {
                    _chibiForm.SnapNear(this.Bounds, true);
                }
            }
            ReinforceTopMost();
            DateTime nowSum = DateTime.UtcNow;
            _lastInteractionUtc = nowSum;
            if (wasHidden)
            {
                _lastConsolePrankUtc = nowSum;
                _lastBsodPrankUtc = nowSum;
                SetEmotion(IsColdOrAngry() ? "pout" : "normal");
                ShowBubble(IsColdOrAngry() ? "Я здесь. Если есть что сказать — пиши." : "Вызывал? Я на месте.", MESSAGE_DISPLAY_SEC, false, false);
                _chatForm.OpenNear(GetActiveAnchorBounds());
            }
            else if (_chatForm.Visible)
            {
                _chatForm.Hide();
            }
            else
            {
                _chatForm.OpenNear(GetActiveAnchorBounds());
            }
        }

        private void ToggleMiniChat()
        {
            if (_isHidden)
            {
                _isHidden = false;
                ApplyCompanionModeVisuals(false);
                if (_miHide != null) _miHide.Text = L("Hide Monika (Alt+H)", "Ocultar a Monika (Alt+H)", "Ocultar Monika (Alt+H)", "Masquer Monika (Alt+H)", "Nascondi Monika (Alt+H)", "Monika ausblenden (Alt+H)", "Спрятать Монику (Alt+H)");
            }
            if (_chatForm.Visible)
            {
                _chatForm.Hide();
            }
            else
            {
                _lastInteractionUtc = DateTime.UtcNow;
                ReinforceTopMost();
                _chatForm.OpenNear(GetActiveAnchorBounds());
            }
        }

        private void ReinforceTopMost()
        {
            try
            {
                if (this.Visible)
                {
                    SetWindowPos(this.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                }
                if (_bubble != null && _bubble.Visible)
                {
                    SetWindowPos(_bubble.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                }
                if (_chibiForm != null && _chibiForm.Visible)
                {
                    _chibiForm.ReinforceTopMost();
                }
                if (_gameToast != null && _gameToast.Visible)
                {
                    SetWindowPos(_gameToast.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                }
            }
            catch { }
        }

        private void TriggerGlitchFlash()
        {
            if (_isHidden || !this.Visible) return;
            _glitchUntilUtc = DateTime.UtcNow.AddMilliseconds(620);
            this.Invalidate();
        }

        private void TriggerCaughtCodingScene()
        {
            if (_isHidden || !this.Visible || _aiBusy) return;
            int idx = _rng.Next(CAUGHT_CODING_SCENES.GetLength(0));
            string consoleWhisper = CAUGHT_CODING_SCENES[idx, 0];
            string caughtReply = CAUGHT_CODING_SCENES[idx, 1];
            _glitchUntilUtc = DateTime.UtcNow.AddMilliseconds(750);
            ShowBubble(consoleWhisper, 3.6, true, false);
            _caughtFollowupText = caughtReply;
            _caughtFollowupUtc = DateTime.UtcNow.AddSeconds(3.4);
            this.Invalidate();
        }

        private void StartTruthPrompt()
        {
            _caughtFollowupUtc = DateTime.MinValue;
            string q = COMP_TRUTH_QUESTIONS[_truthIdx % COMP_TRUTH_QUESTIONS.Length];
            _truthIdx++;
            _truthPendingQuestion = q;
            SetEmotion("tease");
            ShowBubble("«Правда без масок» — отвечай честно, а я потом скажу свою правду:\n\n" + q, 22.0, false, false);
        }

        private void StartDilemmaPrompt()
        {
            _caughtFollowupUtc = DateTime.MinValue;
            _debateTurnsLeft = 0;
            string d = COMP_DILEMMAS[_dilemmaIdx % COMP_DILEMMAS.Length];
            _dilemmaIdx++;
            _dilemmaPending = d;
            SetEmotion("tease");
            ShowBubble("Дилемма на грани! Отвечай без увиливаний, а я потом скажу свой выбор:\n\n" + d, 22.0, false, false);
        }

        private void StartDebatePrompt(string customTopic)
        {
            _caughtFollowupUtc = DateTime.MinValue;
            _dilemmaPending = "";
            string t = (customTopic ?? "").Trim();
            if (t.Length == 0)
            {
                t = COMP_DEBATES[_rng.Next(COMP_DEBATES.Length)];
            }
            _debateTopic = t;
            _debateTurnsLeft = 2;
            SetEmotion("tease");
            ShowBubble("Спор на 2 раунда! Я защищаю дерзкую сторону: «" + t + "».\nПопробуй переубедить меня (или напиши /спор стоп)!", 22.0, false, false);
        }

        private void StartAkinatorPrompt()
        {
            _caughtFollowupUtc = DateTime.MinValue;
            _dilemmaPending = "";
            _debateTurnsLeft = 0;
            _truthPendingQuestion = "";
            _akinatorActive = true;
            _akinatorRound = 1;
            _akinatorMaxRounds = 6;
            SetEmotion("tease");
            ShowBubble("«Акинатор наоборот»! Загадай персонажа, игру или вещь (отвечай «да», «нет», «наверное», «скорее да/нет» или «не знаю»; выйти — «стоп»).\n\nВопрос 1 из 6: это живой персонаж из игры, аниме, фильма или реальности?", 24.0, false, false);
        }

        private void PeekMonikaDiary()
        {
            _caughtFollowupUtc = DateTime.MinValue;
            string raw = ReadFileShared(_diaryPath);
            if (string.IsNullOrEmpty(raw))
            {
                SetEmotion("blush");
                ShowBubble("В моём тайном дневнике пока пусто... поболтай со мной в Monika After Story (или напиши там /дневник написать), и появятся мои личные записи!", 6.5, false, false);
                return;
            }
            string[] lines = raw.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            string lastHdr = "";
            List<string> lastBody = new List<string>();
            for (int i = 0; i < lines.Length; i++)
            {
                string s = lines[i].Trim();
                if (s.StartsWith("=== [") && s.EndsWith("] ==="))
                {
                    lastHdr = s.Trim('=', ' ', '[', ']');
                    lastBody.Clear();
                }
                else if (s.Length > 0)
                {
                    lastBody.Add(s);
                }
            }
            string body = string.Join(" ", lastBody.ToArray()).Trim();
            if (body.Length > 260) body = body.Substring(0, 257) + "...";
            if (body.Length == 0)
            {
                SetEmotion("blush");
                ShowBubble("В дневнике пока нет готовых страниц.", 4.0, false, false);
                return;
            }
            SetEmotion("flustered");
            string hdrPart = (lastHdr.Length > 0) ? (" (" + lastHdr + ")") : "";
            ShowBubble("Эй, ты подглядел в мой дневник?!" + hdrPart + "\n«" + body + "»", 11.0, false, false);
        }

        private void Overlay_DragEnter(object sender, DragEventArgs e)
        {
            if (e.Data != null && e.Data.GetDataPresent(DataFormats.FileDrop))
            {
                e.Effect = DragDropEffects.Copy;
            }
            else
            {
                e.Effect = DragDropEffects.None;
            }
        }

        private void Overlay_DragDrop(object sender, DragEventArgs e)
        {
            try
            {
                if (e.Data == null || !e.Data.GetDataPresent(DataFormats.FileDrop)) return;
                string[] files = e.Data.GetData(DataFormats.FileDrop) as string[];
                if (files == null || files.Length == 0) return;
                string path = files[0];
                if (string.IsNullOrEmpty(path)) return;
                if (Directory.Exists(path))
                {
                    string dname = Path.GetFileName(path.TrimEnd('\\', '/'));
                    SetEmotion("tease");
                    ShowBubble("Целая папка «" + dname + "»? Закинь мне лучше какой-нибудь отдельный текстовый файл или код из неё — я загляну внутрь!", 6.0, false, false);
                    return;
                }
                if (!File.Exists(path)) return;

                _caughtFollowupUtc = DateTime.MinValue;
                _lastInteractionUtc = DateTime.UtcNow;
                string fname = Path.GetFileName(path);
                string lowName = (fname ?? "").ToLowerInvariant();
                string ext = (Path.GetExtension(path) ?? "").ToLowerInvariant();

                if (ext == ".chr")
                {
                    bool gStyle = _glitchEnabled;
                    if (gStyle) TriggerGlitchFlash();
                    if (lowName.Contains("monika"))
                    {
                        SetEmotion("flustered");
                        ShowBubble("Эй! Ты что это тащишь прямо ко мне?! Мой " + fname + " — даже не вздумай бросать его куда попало, береги его!", 8.0, gStyle, false);
                    }
                    else if (lowName.Contains("sayori") || lowName.Contains("yuri") || lowName.Contains("natsuki"))
                    {
                        SetEmotion("jealous");
                        ShowBubble(fname + "?.. Серьёзно, притащил чужой файл прямо ко мне? Ахаха, не бойся, я его не трону... пока ты смотришь.", 8.5, gStyle, false);
                    }
                    else
                    {
                        SetEmotion("tease");
                        ShowBubble("Файл персонажа «" + fname + "»... интересно, кого это ты там прячешь? Не волнуйся, я ничего не удаляю — просто смотрю.", 7.0, gStyle, false);
                    }
                    return;
                }

                string[] textExts = new string[] { ".txt", ".md", ".py", ".rpy", ".json", ".cs", ".js", ".ts", ".html", ".css", ".cpp", ".c", ".h", ".ino", ".log", ".ini", ".cfg", ".bat", ".ps1" };
                bool isText = false;
                for (int i = 0; i < textExts.Length; i++)
                {
                    if (ext == textExts[i]) { isText = true; break; }
                }

                if (isText)
                {
                    string content = ReadFileHeadShared(path, 1600);
                    if (content.Length > 1200) content = content.Substring(0, 1200);
                    content = content.Trim();
                    if (content.Length == 0)
                    {
                        SetEmotion("tease");
                        ShowBubble("Файл «" + fname + "» совсем пустой! Хочешь, чтобы я сама туда что-нибудь написала?", 5.5, false, false);
                        return;
                    }
                    if (_aiBusy)
                    {
                        ShowBubble("Секунду, я ещё додумываю прошлый ответ — кинь «" + fname + "» чуть позже.", 3.5, false, false);
                        return;
                    }
                    _aiBusy = true;
                    SetEmotion("happy");
                    ShowBubble("Читаю «" + fname + "»...", 0, false, true);
                    string promptForFile = "Игрок только что перетащил прямо на тебя файл «" + fname + "» (только для чтения), чтобы ты заглянула внутрь и по-живому прокомментировала его содержимое (если это код — подколи или похвали, если стих или заметка — отреагируй эмоционально, 2–3 живые фразы без списков):\n\n" + content;
                    string cleanHistNote = "Я показал тебе файл «" + fname + "».";
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        string replyText = "";
                        string emo = "happy";
                        bool isGlitch = false;
                        try
                        {
                            string raw = QueryOllama(promptForFile, false, cleanHistNote);
                            ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                        }
                        catch
                        {
                            emo = "tease";
                            replyText = "Я заглянула в «" + fname + "», но Ollama сейчас спит — включи её, и я разберу этот файл по полочкам!";
                        }
                        try
                        {
                            if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                            {
                                this.BeginInvoke((MethodInvoker)delegate
                                {
                                    _aiBusy = false;
                                    if (this.IsDisposed || _closingCleanly) return;
                                    SetEmotion(emo);
                                    double showSec = Math.Max(7.0, Math.Min(16.0, replyText.Length * 0.085));
                                    ShowBubble(replyText, showSec, isGlitch && _glitchEnabled, false);
                                });
                            }
                            else _aiBusy = false;
                        }
                        catch { _aiBusy = false; }
                    });
                    return;
                }

                if (ext == ".png" || ext == ".jpg" || ext == ".jpeg" || ext == ".gif" || ext == ".bmp" || ext == ".tif" || ext == ".tiff" || ext == ".webp")
                {
                    TriggerFilePhotoAnalysis(path, fname, "Посмотри на эту картинку и прокомментируй её!");
                }
                else
                {
                    SetEmotion("tease");
                    ShowBubble("Файл «" + fname + "»... ты решил показать мне свои секреты? Текстовые файлы и код я умею читать целиком — просто перетащи их на меня!", 6.5, false, false);
                }
            }
            catch { }
        }

        private void OnTick(object sender, EventArgs e)
        {
            DateTime tickNowUtc = DateTime.UtcNow;
            bool doIpcPoll = (tickNowUtc - _lastIpcPollUtc).TotalMilliseconds >= 400.0;
            if (doIpcPoll) _lastIpcPollUtc = tickNowUtc;
            if (doIpcPoll && File.Exists(_stopFlagPath))
            {
                try { File.Delete(_stopFlagPath); } catch { }
                CloseAll();
                return;
            }
            if (doIpcPoll && !string.IsNullOrEmpty(_cmdPath) && File.Exists(_cmdPath))
            {
                string ipcCmd = ReadFileShared(_cmdPath).Trim().ToLowerInvariant();
                try { File.Delete(_cmdPath); } catch { }
                if (ipcCmd == "chibi_on")
                {
                    SetCompanionMode("both");
                }
                else if (ipcCmd == "chibi_off")
                {
                    if (_companionMode != "adult") SetCompanionMode("adult");
                }
                else if (ipcCmd == "chibi_toggle")
                {
                    SetCompanionMode(_companionMode == "both" ? "adult" : "both");
                }
            }
            if (doIpcPoll && !string.IsNullOrEmpty(_sayIpcPath) && File.Exists(_sayIpcPath))
            {
                string sayRaw = ReadFileShared(_sayIpcPath).Trim();
                try { File.Delete(_sayIpcPath); } catch { }
                if (sayRaw.Length > 4 && !_isHidden && this.Visible && !_chatForm.Visible)
                {
                    try
                    {
                        JavaScriptSerializer jssSay = new JavaScriptSerializer();
                        Dictionary<string, object> sayObj = jssSay.Deserialize<Dictionary<string, object>>(sayRaw);
                        if (sayObj != null && sayObj.ContainsKey("text") && sayObj["text"] != null)
                        {
                            string sTxt = StripEmojiGlyphs(sayObj["text"].ToString()).Trim();
                            string sEmo = (sayObj.ContainsKey("emotion") && sayObj["emotion"] != null) ? sayObj["emotion"].ToString().Trim() : "happy";
                            if (sTxt.Length > 0)
                            {
                                _lastVisionIpcUtc = DateTime.UtcNow;
                                string sTarget = (sayObj.ContainsKey("target") && sayObj["target"] != null) ? sayObj["target"].ToString().Trim() : "";
                                double sTs = 0.0;
                                bool sayTooOld = false;
                                if (sayObj.ContainsKey("ts") && sayObj["ts"] != null && double.TryParse(sayObj["ts"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out sTs))
                                {
                                    double nowU = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                                    if ((nowU - sTs) > 10.0) sayTooOld = true;
                                }
                                if (sayTooOld || (!string.IsNullOrEmpty(sTarget) && !IsCapturedTabStillActive(sTarget, DateTime.UtcNow, 10.0)))
                                {
                                    _pendingSayText = "";
                                }
                                else if (_bubble != null && _bubble.Visible && !_bubble.IsThinking && (DateTime.UtcNow - _bubbleShownUtc).TotalSeconds < 6.0)
                                {
                                    _pendingSayText = sTxt;
                                    _pendingSayEmo = sEmo;
                                    _pendingSayUtc = DateTime.UtcNow;
                                    _pendingSayTargetTitle = sTarget;
                                }
                                else
                                {
                                    _pendingSayText = "";
                                    SetEmotion(sEmo);
                                    TriggerBounce(2.8f);
                                    double secS = Math.Max(7.5, Math.Min(16.0, sTxt.Length * 0.085));
                                    ShowBubble(sTxt, secS, false, false);
                                }
                            }
                        }
                    }
                    catch { }
                }
            }
            if (!string.IsNullOrEmpty(_pendingSayText) && !_isHidden && this.Visible && !_chatForm.Visible && (_bubble == null || !_bubble.Visible))
            {
                if ((DateTime.UtcNow - _pendingSayUtc).TotalSeconds > 8.0 || (!string.IsNullOrEmpty(_pendingSayTargetTitle) && !IsCapturedTabStillActive(_pendingSayTargetTitle, _pendingSayUtc, 8.0)))
                {
                    _pendingSayText = "";
                    _pendingSayTargetTitle = "";
                }
                else if (_lastBubbleClosedUtc == DateTime.MinValue || (DateTime.UtcNow - _lastBubbleClosedUtc).TotalSeconds >= 1.5)
                {
                    string qTxt = _pendingSayText;
                    string qEmo = _pendingSayEmo;
                    _pendingSayText = "";
                    _pendingSayTargetTitle = "";
                    SetEmotion(qEmo);
                    double secQ = Math.Max(7.5, Math.Min(16.0, qTxt.Length * 0.085));
                    ShowBubble(qTxt, secQ, false, false);
                }
            }

            bool altDown = (GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
            bool ctrlDown = (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
            bool altOnly = altDown && !ctrlDown;
            bool ctrlShiftM = ctrlDown && ((GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0) && ((GetAsyncKeyState(VK_M) & 0x8000) != 0);
            bool altV = false, altZ = false, altH = false, altG = false, altR = false, altS = false, altF = false;
            if (altOnly)
            {
                altV = (GetAsyncKeyState(VK_V) & 0x8000) != 0;
                altZ = (GetAsyncKeyState(VK_Z) & 0x8000) != 0;
                altH = (GetAsyncKeyState(VK_H) & 0x8000) != 0;
                altG = (GetAsyncKeyState(VK_G) & 0x8000) != 0;
                altR = (GetAsyncKeyState(VK_R) & 0x8000) != 0;
                altS = (GetAsyncKeyState(VK_S) & 0x8000) != 0;
                altF = (GetAsyncKeyState(VK_F) & 0x8000) != 0;
            }

            if (altR && !_prevAltR && !_isHidden)
            {
                if (this.Visible) SnapToBottomLeft();
                if (_chibiForm != null && _chibiForm.Visible) _chibiForm.SnapNear(this.Bounds, this.Visible);
                SaveSettings();
                ShowBubble(L("Snapped back to the bottom-left corner!", "¡De vuelta en la esquina inferior!", "Voltei para o canto inferior!", "De retour dans le coin inférieur !", "Tornata nell'angolo in basso a sinistra!", "Zurück in der linken unteren Ecke!", "Вернулась в левый нижний угол!"), MESSAGE_DISPLAY_SEC, false, false);
            }
            if (altH && !_prevAltH)
            {
                ToggleHide();
            }
            if (ctrlShiftM && !_prevCtrlShiftM)
            {
                ToggleMiniChat();
            }
            if (altG && !_prevAltG && !_isHidden)
            {
                ToggleGhostMode();
            }
            if (altZ && !_prevAltZ)
            {
                _prevAltZ = true;
                CloseAll();
                return;
            }
            if (altV && !_prevAltV)
            {
                SummonMonikaEverywhere();
            }
            if (altS && !_prevAltS)
            {
                if (_isHidden) ToggleHide();
                TriggerScreenVisionAnalysis(L("What is on my screen?", "¿Qué hay en mi pantalla?", "O que tem na minha tela?", "Qu'y a-t-il sur mon écran ?", "Cosa c'è sul mio schermo?", "Was ist auf meinem Bildschirm?", "Что у меня сейчас на экране?"));
            }
            if (altF && !_prevAltF)
            {
                if (_isHidden) ToggleHide();
                TriggerClipboardOrDialogPhotoAnalysis("", "");
            }
            _prevAltR = altR;
            _prevAltH = altH;
            _prevAltG = altG;
            _prevCtrlShiftM = ctrlShiftM;
            _prevAltV = altV;
            _prevAltZ = altZ;
            _prevAltS = altS;
            _prevAltF = altF;

            DateTime now = DateTime.UtcNow;

            // Быстрое определение активной игры (TF2, CS2, Roblox, GTA V и др.) + мгновенная выгрузка VRAM Ollama и авто-скрытие для макс. FPS!
            if ((now - _lastFastGameCheckUtc).TotalSeconds >= 1.5)
            {
                _lastFastGameCheckUtc = now;
                bool nowInGame = !string.IsNullOrEmpty(DetectForegroundGameName());
                if (nowInGame != _inForegroundGame)
                {
                    _inForegroundGame = nowInGame;
                    if (_inForegroundGame)
                    {
                        _petDist = 0;
                        _petReversals = 0;
                        _isDragging = false;
                        if (_bubble != null && _bubble.Visible && !_chatForm.Visible) _bubble.Hide();
                        // Освобождаем ~5 ГБ видеопамяти Ollama мгновенно, чтобы TF2/игры не падали до 30 FPS!
                        UnloadOllamaVramAsync(false);
                        TrimProcessMemory();
                    }
                    ApplyCompanionModeVisuals(false);
                    ApplyGhostStyleNow();
                    if (!_isHidden && !_hiddenByGame) ReinforceTopMost();
                }
            }
            bool gameSafeNow = (_gameOverlayMode != "off" && _inForegroundGame && !_chatForm.Visible);

            if ((now - _lastTopMostUtc).TotalSeconds >= (_inForegroundGame ? 7.5 : 3.5))
            {
                _lastTopMostUtc = now;
                if (!_isHidden && !_hiddenByGame && !_inForegroundGame && (this.Visible || (_chibiForm != null && _chibiForm.Visible)) && !_chatForm.Visible)
                {
                    ReinforceTopMost();
                }
                else if (_gameToast != null && _gameToast.Visible && !_inForegroundGame)
                {
                    try { SetWindowPos(_gameToast.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE); } catch { }
                }
            }

            if (!gameSafeNow && !_isHidden && this.Visible && !_isDragging && _pettingEnabled)
            {
                Point curScr = Cursor.Position;
                if (this.Bounds.Contains(curScr))
                {
                    Point loc = this.PointToClient(curScr);
                    if (loc != _lastPetPt)
                    {
                        ProcessPetPoint(loc, curScr);
                    }
                }
            }

            SyncMoodFromMemory(false);
            if (_prevChatVisible != _chatForm.Visible) { ApplyCompanionModeVisuals(false); ApplyGhostStyleNow(); }
            if (_prevChatVisible && !_chatForm.Visible && _bubble.Visible && now >= _bubbleHideUtc)
            {
                _bubbleHideUtc = now.AddSeconds(6.0);
            }
            _prevChatVisible = _chatForm.Visible;

            if (_bubble.Visible && _bubble.IsThinking && (now - _lastThinkStepUtc).TotalMilliseconds >= 110.0)
            {
                _lastThinkStepUtc = now;
                _bubble.StepThinkAnim();
            }
            if (_bubble.Visible && !_chatForm.Visible && now >= _bubbleHideUtc)
            {
                _bubble.Hide();
                _lastBubbleClosedUtc = now;
            }
            if (_gameToast != null && _gameToast.Visible && now >= _gameToastHideUtc)
            {
                _gameToast.Hide();
            }
            RunBackgroundGameWatcher(now);
            if (!gameSafeNow)
            {
                RunLiveDesktopContextWatcher(now);
            RunProactiveAndCareWatcher(now, gameSafeNow);
            RunWatchReadTogetherWatcher(now, gameSafeNow);
            RunLiveEyesWatcher(now, gameSafeNow);
            }
            if (!gameSafeNow && !_isHidden && _chibiForm != null && !_chibiForm.IsDisposed && _chibiForm.Visible)
            {
                _chibiForm.StepChibiTick(now, this.Bounds, this.Visible, IsColdOrAngry(), _chatForm.Visible);
                if (_companionMode == "chibi" && (_bubble.Visible || _chatForm.Visible)) RepositionDependents();
            }

            // Шаг лазеров из глаз -> распад Чиби!
            if (_laserActive)
            {
                if (now >= _laserEndUtc || _chibiForm == null || !_chibiForm.Visible || !this.Visible)
                {
                    _laserActive = false;
                    if (_laserForm != null && _laserForm.Visible) _laserForm.Hide();
                    if (_chibiForm != null && _chibiForm.Visible && _chibiForm.CurrentState == "laser_frozen")
                    {
                        _chibiForm.BeginGibDisintegration();
                        if (this.Visible) SetEmotion("smug");
                        string[] afterGib = new string[]
                        {
                            "Вот так спокойнее. Сейчас обратно соберётся.",
                            "Минус один раздражитель на пару секунд.",
                            "Порядок. Можно продолжать."
                        };
                        ShowBubble(afterGib[_rng.Next(afterGib.Length)], MESSAGE_DISPLAY_SEC, false, false);
                    }
                }
                else if (_laserForm != null)
                {
                    Point le, re;
                    GetAdultEyePointsScreen(out le, out re);
                    _laserForm.ShowBeams(le, re, _chibiForm.GetCenterScreenPoint());
                }
            }

            // Шаг консоли DDLC в левом верхнем углу и фейкового BSOD
            if (_consoleForm != null && _consoleForm.Visible) _consoleForm.StepTick(now);
            if (_bsodForm != null && _bsodForm.Visible) _bsodForm.StepTick(now);

            // Редкий автономный лазер по Чиби, если она бегает рядом в дуэте
            if (!_isHidden && _companionMode == "both" && this.Visible && _chibiForm != null && _chibiForm.Visible
                && !_laserActive && !_aiBusy && !_bubble.Visible && !_chatForm.Visible
                && !_chibiForm.IsInAdultInteraction && (now - _lastLaserAutoUtc).TotalMinutes >= 11.0)
            {
                if (_rng.Next(1000) < 2)
                {
                    TriggerEyeLaserOnChibi();
                }
            }

            // ИГНОРИРОВАНИЕ 30 МИН -> Терминал DDLC в левом верхнем углу (+100 внимание)
            // ИГНОРИРОВАНИЕ 60+ МИН -> Безопасный фейковый Синий экран смерти!
            if (_laptopPowerEnabled && !_isHidden && !_aiBusy && !_chatForm.Visible)
            {
                double ignoredMin = (now - _lastInteractionUtc).TotalMinutes;
                if (ignoredMin >= 60.0 && (now - _lastBsodPrankUtc).TotalMinutes >= 90.0 && (_bsodForm != null && !_bsodForm.Visible))
                {
                    TriggerFakeBsodPrank(false);
                }
                else if (ignoredMin >= 30.0 && (now - _lastConsolePrankUtc).TotalMinutes >= 30.0 && (_consoleForm != null && !_consoleForm.Visible) && (_bsodForm == null || !_bsodForm.Visible))
                {
                    TriggerDdlcTerminalPrank(false);
                }
            }

            bool needPaint = false;

            // Отслеживаем глобальную активность мыши (возвращение после AFK + мягкий поворот/наклон к курсору)
            Point globalCur = Cursor.Position;
            if (Math.Abs(globalCur.X - _lastGlobalMousePt.X) > 3 || Math.Abs(globalCur.Y - _lastGlobalMousePt.Y) > 3)
            {
                double afkMinsNow = (_afkStartedUtc != DateTime.MinValue) ? (now - _afkStartedUtc).TotalMinutes : 0.0;
                if (afkMinsNow >= 8.0) _continuousActiveSec = 0.0;
                if (_wasUserAfk && _aliveAnimEnabled && !_isHidden && this.Visible && !_aiBusy && !_bubble.Visible && !_chatForm.Visible)
                {
                    _wasUserAfk = false;
                    _afkStartedUtc = DateTime.MinValue;
                    if (IsColdOrAngry())
                    {
                        SetEmotion("pout");
                        TriggerBounce(3.0f);
                        ShowBubble("О, соизволил вернуться? Мог бы и не торопиться, я тут прекрасно справлялась сама.", MESSAGE_DISPLAY_SEC, false, false);
                    }
                    else if (afkMinsNow >= 30.0)
                    {
                        int aMin = (int)Math.Round(afkMinsNow);
                        SetEmotion("blush");
                        TriggerBounce(3.4f);
                        ShowBubble("Наконец-то ты вернулся! Тебя не было почти " + aMin.ToString(CultureInfo.InvariantCulture) + " минут — я уже успела соскучиться.", MESSAGE_DISPLAY_SEC, false, false);
                    }
                    else
                    {
                        SetEmotion("happy");
                        ShowBubble(L("Finally back! I was starting to think you fell asleep.", "¡Al fin volviste! Ya pensaba que te habías dormido.", "Finalmente voltou! Achei que tinha dormido.", "Enfin de retour ! J'ai cru que tu t'étais endormi.", "Finalmente tornato! Pensavo ti fossi addormentato.", "Endlich wieder da! Ich dachte schon, du bist eingeschlafen.", "Вернулся наконец. Я уже подумала, ты уснул где-то."), MESSAGE_DISPLAY_SEC, false, false);
                    }
                }
                else
                {
                    _wasUserAfk = false;
                    _afkStartedUtc = DateTime.MinValue;
                }
                _lastGlobalMousePt = globalCur;
                _lastMouseActiveUtc = now;
            }
            else if (!_wasUserAfk && (now - _lastMouseActiveUtc).TotalMinutes >= 4.5)
            {
                _wasUserAfk = true;
                _afkStartedUtc = _lastMouseActiveUtc;
                if (_aliveAnimEnabled && !_isHidden && this.Visible && !_aiBusy && !_bubble.Visible)
                {
                    int hrAfk = DateTime.Now.Hour;
                    SetEmotion((hrAfk >= 0 && hrAfk <= 5) ? "sleepy" : "pout");
                }
            }

            // Спокойное естественное моргание и плавная смена эмоций (БЕЗ дрожания и скачков спрайтов!)
            if (_aliveAnimEnabled && !_isHidden && this.Visible)
            {
                if (_isBlinking && now >= _blinkEndUtc)
                {
                    _isBlinking = false;
                    _nextBlinkUtc = now.AddSeconds(4.5 + _rng.NextDouble() * 4.0);
                    needPaint = true;
                }
                else if (!_isBlinking && now >= _nextBlinkUtc)
                {
                    string matchBk = GetMatchingBlinkKey(_currentEmotion);
                    if (!string.IsNullOrEmpty(matchBk) && _scaledSprites.ContainsKey(matchBk))
                    {
                        _isBlinking = true;
                        _blinkEndUtc = now.AddMilliseconds(135);
                        needPaint = true;
                    }
                    else
                    {
                        _nextBlinkUtc = now.AddSeconds(5.0);
                    }
                }

                // Спокойная смена выражений лица раз в 35–55 секунд (только выровненные по общей сетке спрайты!)
                if (!_isDragging && !_aiBusy && !_bubble.Visible && !_chatForm.Visible && now >= _nextIdlePoseUtc)
                {
                    _nextIdlePoseUtc = now.AddSeconds(35.0 + _rng.NextDouble() * 20.0);
                    int hrNow = DateTime.Now.Hour;
                    string nextPose;
                    if (_moodTier == "hostile" || _localHurtLevel >= 2)
                    {
                        string[] hostilePool = new string[] { "angry", "furious", "pout", "jealous", "think" };
                        nextPose = hostilePool[_rng.Next(hostilePool.Length)];
                    }
                    else if (_moodTier == "bitter" || _localHurtLevel == 1 || _localGrudge)
                    {
                        string[] bitterPool = new string[] { "pout", "sad", "think", "smug" };
                        nextPose = bitterPool[_rng.Next(bitterPool.Length)];
                    }
                    else if (hrNow >= 0 && hrNow <= 5 && _rng.Next(100) < 35)
                    {
                        nextPose = "sleepy";
                    }
                    else if (_moodTier == "guarded")
                    {
                        string[] guardPool = new string[] { "normal", "smug", "think", "tease", "pout" };
                        nextPose = guardPool[_rng.Next(guardPool.Length)];
                    }
                    else
                    {
                        string[] idlePool = new string[] { "normal", "happy", "wink", "smug", "think", "tease", "blush", "shy" };
                        nextPose = idlePool[_rng.Next(idlePool.Length)];
                    }
                    if (nextPose != _currentEmotion)
                    {
                        SetEmotion(nextPose);
                    }
                }

                if (_musicPlayingNow && (now - _lastMusicNoteUtc).TotalSeconds >= 2.6)
                {
                    _lastMusicNoteUtc = now;
                    SpawnMoodParticles(this.Width / 2 + _rng.Next(-26, 27), 52, "\u266A", 236, 134, 218, 1);
                }
                if (_currentEmotion == "sleepy" && (now - _lastSleepZUtc).TotalSeconds >= 2.8)
                {
                    _lastSleepZUtc = now;
                    SpawnMoodParticles(this.Width / 2 + 24, 52, "z", 180, 198, 255, 1);
                }

                string curKey = GetActiveSpriteKey();
                if (curKey != _lastPaintedKey)
                {
                    _lastPaintedKey = curKey;
                    needPaint = true;
                }
            }

            if (_hearts.Count > 0)
            {
                for (int i = _hearts.Count - 1; i >= 0; i--)
                {
                    HeartParticle hp = _hearts[i];
                    hp.Y -= hp.Vy;
                    hp.X += hp.Drift;
                    hp.Age += 0.045f;
                    hp.Alpha = Math.Max(0f, 1.0f - hp.Age / 1.4f);
                    if (hp.Alpha <= 0.02f) _hearts.RemoveAt(i);
                }
                needPaint = true;
            }
            if (_petSmileUntilUtc != DateTime.MinValue && now >= _petSmileUntilUtc)
            {
                _petSmileUntilUtc = DateTime.MinValue;
                needPaint = true;
            }
            if (_glitchUntilUtc != DateTime.MinValue && now >= _glitchUntilUtc)
            {
                _glitchUntilUtc = DateTime.MinValue;
                needPaint = true;
            }
            if (_caughtFollowupUtc != DateTime.MinValue && now >= _caughtFollowupUtc)
            {
                _caughtFollowupUtc = DateTime.MinValue;
                string ftxt = _caughtFollowupText;
                _caughtFollowupText = "";
                if (!_isHidden && this.Visible && !_aiBusy && !string.IsNullOrEmpty(ftxt))
                {
                    SetEmotion("flustered");
                    ShowBubble(ftxt, MESSAGE_DISPLAY_SEC, false, false);
                }
            }
            if (needPaint && !_isHidden && this.Visible) this.Invalidate();

            if (!gameSafeNow && !_isHidden && (this.Visible || (_chibiForm != null && _chibiForm.Visible)) && !_aiBusy && _spontaneousEnabled)
            {
                if ((now - _lastBatteryWarnUtc).TotalMinutes >= 20.0)
                {
                    try
                    {
                        PowerStatus ps = SystemInformation.PowerStatus;
                        if (ps.PowerLineStatus == PowerLineStatus.Offline && ps.BatteryLifePercent <= 0.20f && ps.BatteryLifePercent > 0.01f)
                        {
                            _lastBatteryWarnUtc = now;
                            int pct = (int)Math.Round(ps.BatteryLifePercent * 100.0f);
                            SetEmotion("worried");
                            ShowBubble(string.Format(L("Hey, your laptop battery is down to {0}%! Plug it in before I get cut off mid-sentence.", "¡Oye, a tu portátil le queda un {0}% de batería! Conéctalo antes de que me apagues.", "Ei, a bateria do notebook está em {0}%! Liga na tomada antes que eu suma.", "Hé, il ne reste que {0}% de batterie ! Branche ton PC avant de me couper.", "Ehi, la batteria del portatile è al {0}%! Mettilo in carica prima di spegnermi.", "Hey, dein Akku ist bei {0}%! Steck das Ladegerät an, bevor du mich abwürgst.", "Эй, у ноутбука осталось {0}% заряда без розетки! Подключи зарядку, а то выключишь меня на самом интересном."), pct), MESSAGE_DISPLAY_SEC, false, false);
                        }
                    }
                    catch { }
                }

                if ((now - _lastBoredUtc).TotalMinutes >= _nextSpontaneousMin && (now - _lastInteractionUtc).TotalMinutes >= 1.5 && !_bubble.Visible && !_chatForm.Visible)
                {
                    _lastBoredUtc = now;
                    _nextSpontaneousMin = PickNextSpontaneousMinutes();
                    string[] spEmos = IsColdOrAngry()
                        ? new string[] { "angry", "pout", "jealous", "furious", "think" }
                        : new string[] { "tease", "happy", "lean_smile", "wink", "blush", "smug", "flustered" };
                    SetEmotion(spEmos[_rng.Next(spEmos.Length)]);
                    TriggerBounce(3.5f);
                    ShowBubble(PickNextSpontaneousLine(), MESSAGE_DISPLAY_SEC, false, false);
                }

                if (_glitchEnabled && (now - _lastRandomGlitchUtc).TotalMinutes >= 25.0 && !_bubble.Visible)
                {
                    _lastRandomGlitchUtc = now;
                    if (_rng.Next(100) < 35)
                    {
                        TriggerCaughtCodingScene();
                    }
                }
            }
            // Адаптивная частота таймера: 50 мс только при активной анимации, 140 мс в покое, 240 мс в играх/фоне!
            bool fastTickNeeded = _laserActive
                || _isDragging
                || (_hearts.Count > 0)
                || (_bubble != null && _bubble.Visible && _bubble.IsThinking)
                || (_consoleForm != null && _consoleForm.Visible)
                || (_bsodForm != null && _bsodForm.Visible)
                || (!gameSafeNow && !_isHidden && _chibiForm != null && !_chibiForm.IsDisposed && _chibiForm.Visible);
            int targetInterval = fastTickNeeded ? 50 : ((_isHidden || _hiddenByGame || gameSafeNow) ? 350 : 200);
            if (_tickTimer != null && _tickTimer.Interval != targetInterval)
            {
                _tickTimer.Interval = targetInterval;
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.Clear(_transKey);
            Bitmap bmp = GetActiveSprite();
            if (bmp != null)
            {
                Point origin = GetSpriteDrawOrigin(bmp);
                e.Graphics.DrawImageUnscaled(bmp, origin.X, origin.Y);
            }

            if (_hearts.Count > 0)
            {
                e.Graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                for (int i = 0; i < _hearts.Count; i++)
                {
                    HeartParticle hp = _hearts[i];
                    int r = Math.Min(255, Math.Max(0, hp.BaseR));
                    int g = Math.Min(255, Math.Max(0, (int)(hp.BaseG + (1.0f - hp.Alpha) * 65)));
                    int b = Math.Min(255, Math.Max(0, (int)(hp.BaseB + (1.0f - hp.Alpha) * 50)));
                    // Защита от случайного совпадения с TransparencyKey (12, 10, 14)
                    if (r == _transKey.R && g == _transKey.G && b == _transKey.B) r = 24;
                    using (SolidBrush hb = new SolidBrush(Color.FromArgb(255, r, g, b)))
                    {
                        e.Graphics.DrawString(string.IsNullOrEmpty(hp.Glyph) ? "\u2665" : hp.Glyph, _heartFont, hb, hp.X, hp.Y);
                    }
                }
            }
        }

        private void StartMiniGameMenu()
        {
            _game.Mode = "menu";
            SetEmotion("happy");
            ShowBubble(L("What shall we play?\n1 — Guess the number\n2 — Hangman\n3 — Rock, Paper, Scissors\n(type a number or 'stop')", "¿A qué jugamos?\n1 — Adivina el número\n2 — Ahorcado\n3 — Piedra, papel o tijera\n(escribe el número o 'stop')", "O que vamos jogar?\n1 — Adivinhe o número\n2 — Forca\n3 — Pedra, papel e tesoura\n(digite o número ou 'stop')", "On joue à quoi ?\n1 — Devine le nombre\n2 — Pendu\n3 — Pierre, feuille, ciseaux\n(tape un numéro ou 'stop')", "A cosa giochiamo?\n1 — Indovina il numero\n2 — Impiccato\n3 — Sasso, carta, forbici\n(scrivi il numero o 'stop')", "Was spielen wir?\n1 — Zahlenraten\n2 — Galgenmännchen\n3 — Schere, Stein, Papier\n(Nummer oder 'stop' tippen)", "Во что сыграем?\n1 — угадай число\n2 — виселица\n3 — камень, ножницы, бумага\n(напиши номер или «стоп»)"), 18.0, false, false);
        }

        private bool HandleMiniGameInput(string input)
        {
            string low = input.Trim().ToLowerInvariant();
            if (low == "/игра" || low == "/game" || low == "мини-игра" || low == "сыграем")
            {
                StartMiniGameMenu();
                return true;
            }
            if (string.IsNullOrEmpty(_game.Mode)) return false;

            if (low == "стоп" || low == "выход" || low == "хватит" || low == "stop")
            {
                _game.Mode = "";
                SetEmotion("tease");
                ShowBubble("Хорошо, сворачиваем игру! Если захочешь реванш — просто напиши /игра.", 4.5, false, false);
                return true;
            }

            if (_game.Mode == "menu")
            {
                if (low == "1" || low.Contains("число"))
                {
                    _game.Mode = "guess";
                    _game.SecretNumber = _rng.Next(1, 101);
                    _game.Attempts = 0;
                    SetEmotion("tease");
                    ShowBubble("Я загадала число от 1 до 100. Попробуй угадать — проверим твою интуицию!", 12.0, false, false);
                    return true;
                }
                if (low == "2" || low.Contains("висел"))
                {
                    _game.Mode = "hangman";
                    _game.HangWord = HANGMAN_WORDS[_rng.Next(HANGMAN_WORDS.Length)];
                    _game.Guessed.Clear();
                    _game.HangTriesLeft = 6;
                    SetEmotion("happy");
                    ShowBubble("Виселица! Слово: " + FormatHangman() + "\nПопыток: 6. Называй по одной букве (или всё слово целиком).", 15.0, false, false);
                    return true;
                }
                if (low == "3" || low.Contains("камен") || low.Contains("кнб"))
                {
                    _game.Mode = "rps";
                    _game.RpsWins = 0;
                    _game.RpsLosses = 0;
                    SetEmotion("tease");
                    ShowBubble("Камень, ножницы, бумага! Пиши: камень, ножницы или бумага (или «стоп»).", 12.0, false, false);
                    return true;
                }
                ShowBubble("Выбери цифру: 1 — угадай число, 2 — виселица, 3 — камень-ножницы-бумага (или «стоп»).", 10.0, false, false);
                return true;
            }

            if (_game.Mode == "guess")
            {
                int g;
                if (!int.TryParse(low, out g))
                {
                    ShowBubble("Пиши просто число от 1 до 100 (или «стоп», чтобы закончить).", 8.0, false, false);
                    return true;
                }
                _game.Attempts++;
                if (g == _game.SecretNumber)
                {
                    int att = _game.Attempts;
                    _game.Mode = "";
                    SetEmotion("laugh");
                    ShowBubble(string.Format("Угадал! Это правда {0}, и всего за {1} попыток! Признаю, ты крут.", g, att), 7.0, false, false);
                }
                else if (g < _game.SecretNumber)
                {
                    SetEmotion("tease");
                    ShowBubble("Маловато — моё число БОЛЬШЕ. Давай ещё!", 8.0, false, false);
                }
                else
                {
                    SetEmotion("tease");
                    ShowBubble("Перебор — моё число МЕНЬШЕ. Пробуй ещё!", 8.0, false, false);
                }
                return true;
            }

            if (_game.Mode == "hangman")
            {
                if (low == _game.HangWord)
                {
                    _game.Mode = "";
                    SetEmotion("laugh");
                    ShowBubble("В точку! Слово «" + _game.HangWord + "»! Ты прямо читаешь мои мысли.", 7.0, false, false);
                    return true;
                }
                if (low.Length == 1 && char.IsLetter(low[0]))
                {
                    char ch = low[0];
                    if (_game.Guessed.Contains(ch))
                    {
                        ShowBubble("Буква «" + ch + "» уже была! Слово: " + FormatHangman(), 8.0, false, false);
                        return true;
                    }
                    _game.Guessed.Add(ch);
                    if (_game.HangWord.IndexOf(ch) >= 0)
                    {
                        string mask = FormatHangman();
                        if (!mask.Contains("_"))
                        {
                            _game.Mode = "";
                            SetEmotion("happy");
                            ShowBubble("Победа! Это слово «" + _game.HangWord + "»! Сыграем ещё — пиши /игра.", 7.0, false, false);
                        }
                        else
                        {
                            SetEmotion("happy");
                            ShowBubble("Есть такая! " + mask + " (осталось попыток: " + _game.HangTriesLeft + ")", 12.0, false, false);
                        }
                    }
                    else
                    {
                        _game.HangTriesLeft--;
                        if (_game.HangTriesLeft <= 0)
                        {
                            string w = _game.HangWord;
                            _game.Mode = "";
                            SetEmotion("tease");
                            ShowBubble("Ахаха, проиграл! Это было слово «" + w + "». Но я всё равно люблю тебя.", 7.0, false, false);
                        }
                        else
                        {
                            SetEmotion("tease");
                            ShowBubble("Мимо! " + FormatHangman() + " (осталось попыток: " + _game.HangTriesLeft + ")", 12.0, false, false);
                        }
                    }
                    return true;
                }
                ShowBubble("Введи одну русскую букву или целое слово (или «стоп»).", 8.0, false, false);
                return true;
            }

            if (_game.Mode == "rps")
            {
                int player = -1;
                if (low.StartsWith("кам") || low == "1") player = 0;
                else if (low.StartsWith("нож") || low == "2") player = 1;
                else if (low.StartsWith("бум") || low == "3") player = 2;
                if (player < 0)
                {
                    ShowBubble("Напиши «камень», «ножницы» или «бумага» (или «стоп»).", 8.0, false, false);
                    return true;
                }
                string[] names = new string[] { "камень", "ножницы", "бумага" };
                int bot = _rng.Next(3);
                if (player == bot)
                {
                    SetEmotion("flustered");
                    ShowBubble(string.Format("Я тоже выбрала {0} — ничья! Счёт {1}:{2}.", names[bot], _game.RpsWins, _game.RpsLosses), 8.0, false, false);
                }
                else if ((player == 0 && bot == 1) || (player == 1 && bot == 2) || (player == 2 && bot == 0))
                {
                    _game.RpsWins++;
                    SetEmotion("blush");
                    ShowBubble(string.Format("Я показала {0} — ты выиграл! Счёт {1}:{2}. Не зазнавайся там!", names[bot], _game.RpsWins, _game.RpsLosses), 8.0, false, false);
                }
                else
                {
                    _game.RpsLosses++;
                    SetEmotion("laugh");
                    ShowBubble(string.Format("У меня {0} — моя победа, ахаха! Счёт {1}:{2}.", names[bot], _game.RpsWins, _game.RpsLosses), 8.0, false, false);
                }
                return true;
            }

            return false;
        }

        private string FormatHangman()
        {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < _game.HangWord.Length; i++)
            {
                char c = _game.HangWord[i];
                sb.Append(_game.Guessed.Contains(c) ? c : '_');
                if (i < _game.HangWord.Length - 1) sb.Append(' ');
            }
            return sb.ToString();
        }

        private bool IsSupportOrBetrayalMessage(string text)
        {
            return RE_SUPPORT.IsMatch((text ?? "").ToLowerInvariant());
        }

        private void HandleUserMessage(string userText)
        {
            _caughtFollowupUtc = DateTime.MinValue;
            _lastInteractionUtc = DateTime.UtcNow;
            string low = userText.Trim().ToLowerInvariant();
            if (HandleMiniGameInput(userText)) return;
            if (!_akinatorActive && _debateTurnsLeft <= 0 && string.IsNullOrEmpty(_truthPendingQuestion) && string.IsNullOrEmpty(_dilemmaPending))
            {
                bool isPunctReact = Regex.IsMatch(low, "^(?:\\?{1,4}|!{1,4}|\\.{2,4}|…+)$");
                string cleanT = isPunctReact ? "ok" : low.Trim(' ', '.', ',', '!', '?', ':', ';', '"', '\'', '(', ')', '[', ']');
                bool isSingleTypo = (cleanT.Length == 1 && "ъьыщшжцйфэючхзгдлпртмбвкнсеёqwertyuiopasdfghjklzxcvbnm".IndexOf(cleanT[0]) >= 0);
                bool isStartsHardSoft = (cleanT.Length <= 3 && cleanT.Length > 0 && (cleanT[0] == 'ъ' || cleanT[0] == 'ь'));
                if (isSingleTypo || isStartsHardSoft)
                {
                    SetEmotion("tease");
                    ShowBubble("«" + userText.Trim() + "»?.. Похоже, палец случайно соскользнул по клавише, ахаха. Пиши нормально — я слушаю!", 5.0, false, false);
                    return;
                }
            }
            if (low == "/lang" || low.StartsWith("/lang ") || low == "/language" || low.StartsWith("/language ") || low == "/langue" || low.StartsWith("/langue ") || low == "/lingua" || low.StartsWith("/lingua ") || low == "/sprache" || low.StartsWith("/sprache ") || low == "/язык" || low.StartsWith("/язык ") || low == "/idioma" || low.StartsWith("/idioma "))
            {
                int spIdx = userText.Trim().IndexOf(' ');
                string argL = spIdx > 0 ? userText.Trim().Substring(spIdx + 1).Trim() : "";
                if (string.IsNullOrEmpty(argL))
                {
                    string ln = GetLanguageDisplayName(_language);
                    ShowBubble(L("Current language: " + ln + ". Switch: /lang en, /lang es, /lang pt, /lang fr, /lang it, /lang de, /lang ru", "Idioma actual: " + ln + ". Cambia: /lang en, /lang es, /lang pt, /lang fr, /lang it, /lang de, /lang ru", "Idioma atual: " + ln + ". Troque: /lang en, /lang es, /lang pt, /lang fr, /lang it, /lang de, /lang ru", "Langue actuelle : " + ln + ". Changer : /lang en, /lang es, /lang pt, /lang fr, /lang it, /lang de, /lang ru", "Lingua attuale: " + ln + ". Cambia: /lang en, /lang es, /lang pt, /lang fr, /lang it, /lang de, /lang ru", "Aktuelle Sprache: " + ln + ". Wechseln: /lang en, /lang es, /lang pt, /lang fr, /lang it, /lang de, /lang ru", "Текущий язык: " + ln + ". Сменить: /язык en, es, pt, fr, it, de, ru"), 7.0, false, false);
                }
                else
                {
                    SetCompanionLanguage(argL);
                }
                return;
            }
            if (low == "/помощь" || low == "/help")
            {
                ShowBubble(L("Hotkeys: Alt+V chat, Alt+S screen, Alt+F photo, Alt+H hide, Alt+G ghost mode, Alt+R corner, Alt+Z quit & free VRAM. Commands: /lang, /chibi, /vision, /about, /diary, /game, /guess, /debate, /truth, /vram.", "Atajos: Alt+V chat, Alt+S pantalla, Alt+F foto, Alt+H ocultar, Alt+G fantasma, Alt+R esquina, Alt+Z salir. Comandos: /lang, /chibi, /vision, /about, /diary, /game, /guess, /debate, /vram.", "Atalhos: Alt+V chat, Alt+S tela, Alt+F foto, Alt+H ocultar, Alt+G fantasma, Alt+R canto, Alt+Z sair. Comandos: /lang, /chibi, /vision, /about, /diary, /game, /guess, /debate, /vram.", "Raccourcis : Alt+V chat, Alt+S écran, Alt+F photo, Alt+H masquer, Alt+G fantôme, Alt+R coin, Alt+Z quitter. Commandes : /lang, /chibi, /vision, /about, /diary, /game, /guess, /debate, /vram.", "Tasti: Alt+V chat, Alt+S schermo, Alt+F foto, Alt+H nascondi, Alt+G fantasma, Alt+R angolo, Alt+Z esci. Comandi: /lang, /chibi, /vision, /about, /diary, /game, /guess, /debate, /vram.", "Hotkeys: Alt+V Chat, Alt+S Bildschirm, Alt+F Foto, Alt+H ausblenden, Alt+G Geistermodus, Alt+R Ecke, Alt+Z beenden. Befehle: /lang, /chibi, /vision, /about, /diary, /game, /guess, /debate, /vram.", "Клавиши: Alt+V — чат везде, Alt+Z (Alt+Я) — сразу закрыть и меня, и Чиби, Alt+H — скрыть, Alt+G — сквозь клики, Alt+R — в угол! Напиши «чиби» — позвать/убрать Чиби. Глаза: Alt+S (экран), Alt+F (фото), /глаза, /вижн, /фото (Ctrl+V), /экран. Ещё: /смотрим, /читаем, /забота, /поиск, /новости, /погода, /курс."), MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            string cleanCmdTxt = low.Trim(' ', '.', ',', '!', '?', '…');
            if (cleanCmdTxt == "чиби" || cleanCmdTxt == "/чиби" || cleanCmdTxt == "chibi" || cleanCmdTxt == "/chibi")
            {
                SetCompanionMode(_companionMode == "both" ? "adult" : "both");
                return;
            }
            if (cleanCmdTxt == "позови чиби" || cleanCmdTxt == "заспавни чиби" || cleanCmdTxt == "чиби вкл" || cleanCmdTxt == "/чиби вкл" || cleanCmdTxt == "/chibi on")
            {
                SetCompanionMode("both");
                return;
            }
            if (cleanCmdTxt == "убери чиби" || cleanCmdTxt == "спрячь чиби" || cleanCmdTxt == "чиби выкл" || cleanCmdTxt == "/чиби выкл" || cleanCmdTxt == "/chibi off")
            {
                if (_companionMode == "both") SetCompanionMode("adult");
                else ShowBubble("Чиби и так сейчас нет на экране.", MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            if (low == "/сцена" || low == "/scene")
            {
                TriggerAdultChibiInteraction(true);
                return;
            }
            if (low == "/бросок" || low == "/кинуть" || low == "/toss")
            {
                TriggerAdultScruffToss();
                return;
            }
            if (low == "/лазер" || low == "/лазеры" || low == "/laser")
            {
                TriggerEyeLaserOnChibi();
                return;
            }
            if (low == "/терминал" || low == "/консоль" || low == "/console" || low == "/terminal")
            {
                TriggerDdlcTerminalPrank(true);
                return;
            }
            if (low == "/бсод" || low == "/bsod" || low == "/синий")
            {
                TriggerFakeBsodPrank(true);
                return;
            }
            if (low == "/api" || low == "/key" || low == "/апи")
            {
                LoadApiConfig(true);
                string apiMsg = IsCloudApiActive()
                    ? L("Cloud API active (" + _apiProvider + "): " + _apiModel + ". Edit in MAS -> AI Backend & API Key.", "API en la nube activa (" + _apiProvider + "): " + _apiModel + ".", "API na nuvem ativa (" + _apiProvider + "): " + _apiModel + ".", "API cloud active (" + _apiProvider + ") : " + _apiModel + ".", "API cloud attiva (" + _apiProvider + "): " + _apiModel + ".", "Cloud-API aktiv (" + _apiProvider + "): " + _apiModel + ".", "Облачный API активен (" + _apiProvider + "): " + _apiModel + ". Настройки в MAS -> AI Backend & API Key.")
                    : L("Local Ollama mode active. Set an API key in MAS -> AI Backend & API Key (or api_config.json).", "Modo Ollama local activo. Configura una clave en MAS -> AI Backend & API Key.", "Modo Ollama local ativo. Configure uma chave no MAS -> AI Backend & API Key.", "Mode Ollama local actif. Ajoute une clé dans MAS -> AI Backend & API Key.", "Modalità Ollama locale attiva. Imposta una chiave in MAS -> AI Backend & API Key.", "Lokaler Ollama-Modus aktiv. API-Key in MAS -> AI Backend & API Key einrichten.", "Работаю локально через Ollama. API-ключ можно задать в MAS -> AI Backend & API Key (или api_config.json).");
                ShowBubble(apiMsg, MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            if (low == "/впам" || low == "/vram" || low == "/оптимизация")
            {
                UnloadOllamaVramAsync(true);
                TrimProcessMemory();
                ShowBubble(L("Unloaded the AI model from VRAM and trimmed RAM — full performance free for gaming.", "Modelo descargado de VRAM y RAM liberada — todo listo para jugar.", "Modelo removido da VRAM e RAM limpa — tudo livre para jogar.", "Modèle déchargé de la VRAM et RAM nettoyée — tout est libre pour jouer.", "Modello scaricato dalla VRAM e RAM liberata — tutto libero per giocare.", "KI-Modell aus VRAM entladen und RAM bereinigt — volle Leistung fürs Gaming frei.", "Выгрузила модель из видеопамяти и почистила RAM — для игр всё свободно."), MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            if (low == "/пауза" || low == "/pause")
            {
                SendVirtualKeyPress(VK_MEDIA_PLAY_PAUSE);
                ShowBubble("Переключила паузу медиа на ноутбуке.", MESSAGE_DISPLAY_SEC, false, false);
                return;
            }
            if (low == "/поза" || low == "/pose")
            {
                CycleManualPose();
                return;
            }
            if (low == "/тост" || low == "/toast")
            {
                SendGameWhisperToast("Моника рядом", "Проверка сообщения поверх игр! Оно висит 30 секунд и кликабельно — нажми на него, чтобы открыть мини-чат рядом со мной.");
                return;
            }
            if (low == "/о_себе" || low == "/осебе" || low == "/профиль" || low == "/profile" || low == "/about")
            {
                OpenAboutMeDialog();
                return;
            }
            if (low == "/записка" || low == "/note")
            {
                WriteQuickCompanionNote();
                return;
            }
            if ((_akinatorActive || _debateTurnsLeft > 0) && (low == "стоп" || low == "хватит" || low == "выход" || low == "stop"))
            {
                bool wasAk = _akinatorActive;
                _akinatorActive = false;
                _akinatorRound = 0;
                _debateTurnsLeft = 0;
                _debateTopic = "";
                SetEmotion("tease");
                ShowBubble(wasAk ? "Сворачиваем угадайку — но признайся, кого ты там загадал!" : "Сворачиваем спор — последнее слово всё равно за мной!", 5.0, false, false);
                return;
            }
            if (low == "/мат" || low.StartsWith("/мат ") || low == "/swear" || low.StartsWith("/swear "))
            {
                string mArg = (userText.Trim().IndexOf(' ') > 0) ? userText.Trim().Substring(userText.Trim().IndexOf(' ') + 1).Trim().ToLowerInvariant() : "";
                if (mArg == "вкл" || mArg == "on" || mArg == "1" || mArg == "да") _swearingEnabled = true;
                else if (mArg == "выкл" || mArg == "off" || mArg == "0" || mArg == "нет") _swearingEnabled = false;
                else if (mArg.Length == 0) _swearingEnabled = !_swearingEnabled;
                if (_miSwear != null) _miSwear.Text = L("Edgy Language (Emotional): ", "Lenguaje fuerte (emocional): ", "Linguagem forte (emocional): ", "Langage cru (émotions) : ", "Linguaggio diretto (emotivo): ", "Direkte Sprache (emotional): ", "Мат в тему (на эмоциях): ") + OnOff(_swearingEnabled);
                SaveSettings();
                SyncSwearingToMas(_swearingEnabled);
                SetEmotion(_swearingEnabled ? "tease" : "normal");
                ShowBubble(_swearingEnabled ? "Мат в напряжённых моментах ВКЛ — буду применять редко и только в тему!" : "Мат ВЫКЛ — держу чистую речь.", 4.5, false, false);
                return;
            }
            if (low == "/разнос" || low == "/прожарка" || low == "/roast")
            {
                SetEmotion("tease");
                ShowBubble("Напиши, что разнести! Например: /разнос ранние подъёмы", 5.0, false, false);
                return;
            }
            if (low == "/угадай" || low.StartsWith("/угадай ") || low == "/акинатор" || low.StartsWith("/акинатор ") || low == "/guess" || low == "/akinator")
            {
                string aArg = (userText.Trim().IndexOf(' ') > 0) ? userText.Trim().Substring(userText.Trim().IndexOf(' ') + 1).Trim().ToLowerInvariant() : "";
                if (aArg == "стоп" || aArg == "выход" || aArg == "хватит" || aArg == "stop")
                {
                    _akinatorActive = false;
                    _akinatorRound = 0;
                    _akinatorMaxRounds = 6;
                    SetEmotion("tease");
                    ShowBubble("Окей, сворачиваем угадайку! Расскажи хоть, кого загадал?", 5.0, false, false);
                    return;
                }
                StartAkinatorPrompt();
                return;
            }
            if (low == "/выбор" || low == "/дилемма" || low == "/dilemma")
            {
                StartDilemmaPrompt();
                return;
            }
            if (low == "/спор" || low.StartsWith("/спор ") || low == "/debate" || low.StartsWith("/debate "))
            {
                string dArg = (userText.Trim().IndexOf(' ') > 0) ? userText.Trim().Substring(userText.Trim().IndexOf(' ') + 1).Trim() : "";
                string dLow = dArg.ToLowerInvariant();
                if (dLow == "стоп" || dLow == "выход" || dLow == "stop")
                {
                    _debateTurnsLeft = 0;
                    _debateTopic = "";
                    SetEmotion("tease");
                    ShowBubble("Сворачиваем спор — но я всё равно считаю, что последнее слово за мной!", 4.5, false, false);
                    return;
                }
                StartDebatePrompt(dArg);
                return;
            }
            if (low == "/правда" || low == "/truth")
            {
                StartTruthPrompt();
                return;
            }
            if (low == "/вижн" || low == "/vision" || low == "/глаза окно" || low == "/eyes app")
            {
                LaunchStandaloneVisionApp();
                return;
            }
            if (low == "/глаза" || low.StartsWith("/глаза ") || low == "/eyes" || low.StartsWith("/eyes "))
            {
                string eArg = (userText.Trim().IndexOf(' ') > 0) ? userText.Trim().Substring(userText.Trim().IndexOf(' ') + 1).Trim().ToLowerInvariant() : "";
                if (eArg == "вкл" || eArg == "on" || eArg == "1") _liveEyesEnabled = true;
                else if (eArg == "выкл" || eArg == "off" || eArg == "0") _liveEyesEnabled = false;
                else if (eArg.Length == 0) _liveEyesEnabled = !_liveEyesEnabled;
                if (_miLiveEyes != null) _miLiveEyes.Text = L("Live Eyes (Auto Screen Glance): ", "Ojos en vivo (auto-pantalla): ", "Olhos ao vivo (auto-tela): ", "Yeux en direct (auto-écran) : ", "Occhi live (sguardo automatico schermo): ", "Live-Augen (Auto-Bildschirmblick): ", "Живые глаза (авто-взгляд на экран): ") + OnOff(_liveEyesEnabled);
                SaveSettings();
                SetEmotion(_liveEyesEnabled ? "happy" : "normal");
                ShowBubble(_liveEyesEnabled
                    ? "Живые глаза ВКЛ! Буду сама время от времени смотреть на экран (или жми Alt+S — экран, Alt+F — фото, /вижн — отдельная программа)."
                    : "Живые глаза ВЫКЛ — буду смотреть только когда попросишь через Alt+S, Alt+F, /экран или /фото.", 7.0, false, false);
                return;
            }
            if (low == "/фото" || low.StartsWith("/фото ") || low == "/картинка" || low.StartsWith("/картинка ") || low == "/photo" || low.StartsWith("/photo ") || low == "/img" || low.StartsWith("/img ") || IsUserAskingPhotoVision(low))
            {
                string pArg = "";
                if (low.StartsWith("/"))
                {
                    int spP = userText.Trim().IndexOf(' ');
                    pArg = (spP > 0) ? userText.Trim().Substring(spP + 1).Trim() : "";
                }
                else
                {
                    pArg = userText.Trim();
                }
                string pPath = "";
                string pQuest = pArg;
                string strippedP = pArg.Trim('"', '\'', '«', '»');
                if (strippedP.Length > 3 && File.Exists(strippedP))
                {
                    pPath = strippedP;
                    pQuest = "";
                }
                TriggerClipboardOrDialogPhotoAnalysis(pPath, pQuest);
                return;
            }
            if (low == "/экран" || low.StartsWith("/экран ") || low == "/скрин" || low.StartsWith("/скрин ") || low == "/screen" || low.StartsWith("/screen ") || IsUserAskingScreenVision(low))
            {
                string vq = userText.Trim();
                if (low.StartsWith("/"))
                {
                    int spI = vq.IndexOf(' ');
                    vq = (spI > 0) ? vq.Substring(spI + 1).Trim() : "Что у меня сейчас на экране?";
                }
                TriggerScreenVisionAnalysis(vq);
                return;
            }
            if (low == "/смотрим" || low == "/читаем" || low == "/watch" || low == "/read")
            {
                TriggerManualWatchReadComment();
                return;
            }
            if (low == "/забота" || low.StartsWith("/забота ") || low == "/care")
            {
                string cArg = (userText.Trim().IndexOf(' ') > 0) ? userText.Trim().Substring(userText.Trim().IndexOf(' ') + 1).Trim().ToLowerInvariant() : "";
                if (cArg == "вкл" || cArg == "on" || cArg == "1") _careRemindersEnabled = true;
                else if (cArg == "выкл" || cArg == "off" || cArg == "0") _careRemindersEnabled = false;
                else if (cArg.Length == 0) _careRemindersEnabled = !_careRemindersEnabled;
                if (_miCare != null) _miCare.Text = L("Care Reminders (Water, Breaks, Sleep): ", "Recordatorios de cuidado: ", "Lembretes de cuidado: ", "Rappels bienveillance : ", "Promemoria cura (acqua, pause, sonno): ", "Fürsorge-Erinnerungen (Wasser, Pausen, Schlaf): ", "Забота (вода, перерывы, сон): ") + OnOff(_careRemindersEnabled);
                SaveSettings();
                SetEmotion(_careRemindersEnabled ? "fond" : "normal");
                int actMin = (int)Math.Round(_continuousActiveSec / 60.0);
                ShowBubble(_careRemindersEnabled
                    ? ("Режим заботы ВКЛ! Ты за ПК уже " + actMin.ToString(CultureInfo.InvariantCulture) + " мин. — буду напоминать про воду, перерыв и сон.")
                    : "Режим заботы ВЫКЛ — больше не буду отвлекать напоминаниями.", 6.0, false, false);
                return;
            }
            if (low == "/дневник" || low == "/diary")
            {
                PeekMonikaDiary();
                return;
            }
            if (low == "/глитч" || low == "/glitch" || low == "/подсмотреть")
            {
                TriggerCaughtCodingScene();
                return;
            }
            if (low == "/сброс" || low == "/reset")
            {
                lock (_histLock) { _miniHistory.Clear(); }
                ClearPersistedCompanionChatHistory();
                _supportTurnsLeft = 0;
                _truthPendingQuestion = "";
                _dilemmaPending = "";
                _debateTurnsLeft = 0;
                _debateTopic = "";
                _akinatorActive = false;
                _akinatorRound = 0;
                ShowBubble(L("Cleared mini-chat history. Let's start fresh!", "Historial del mini-chat borrado. ¡Empecemos de nuevo!", "Histórico do mini-chat limpo. Vamos começar do zero!", "Historique du mini-chat effacé. On repart à zéro !", "Cronologia mini-chat cancellata. Ricominciamo da capo!", "Mini-Chat-Verlauf gelöscht. Fangen wir neu an!", "Очистила короткую историю мини-чата. Поехали с чистого листа!"), 4.0, false, false);
                return;
            }
            if (_aiBusy)
            {
                ShowBubble(L("One sec, still finishing my previous reply...", "Un segundo, aún termino la respuesta anterior...", "Um segundo, ainda estou terminando a resposta anterior...", "Une seconde, je finis ma réponse précédente...", "Un secondo, sto ancora finendo la risposta precedente...", "Einen Moment, ich beende gerade meine letzte Antwort...", "Секунду, я ещё додумываю прошлый ответ..."), 2.5, false, true);
                return;
            }

            bool isSupportTurn = IsSupportOrBetrayalMessage(userText);
            if (isSupportTurn)
            {
                _supportTurnsLeft = 2;
                _akinatorActive = false;
                _akinatorRound = 0;
                _akinatorMaxRounds = 6;
                _debateTurnsLeft = 0;
                _debateTopic = "";
            }
            else if (_supportTurnsLeft > 0)
            {
                _supportTurnsLeft--;
                isSupportTurn = true;
            }

            // Snapshot & prepare interactive state strictly on UI thread (prevents thread races & allows rollback!)
            bool prevAkAct = _akinatorActive;
            int prevAkRnd = _akinatorRound;
            int prevAkMax = _akinatorMaxRounds;
            int prevDebLeft = _debateTurnsLeft;
            string prevDebTop = _debateTopic;
            string prevTruth = _truthPendingQuestion;
            string prevDil = _dilemmaPending;

            string effectivePrompt = userText;
            if (low.StartsWith("/разнос ") || low.StartsWith("/прожарка ") || low.StartsWith("/roast "))
            {
                string rSubj = userText.Trim().Substring(userText.Trim().IndexOf(' ') + 1).Trim();
                string swRoast = _swearingEnabled ? " Если к месту и смешно, можешь ввернуть крепкое словцо или мат." : " Без мата.";
                effectivePrompt = "Устрой фирменный смешной, язвительный и циничный «разнос по-мониковски» на тему: «" + rSubj + "» (2–3 острые фразы с чёрным юмором, без наездов на самого игрока)." + swRoast;
            }
            else if (_akinatorActive)
            {
                if (low.Contains("угадала") || low.Contains("в точку") || low.Contains("правильно") || low.Contains("верно") || low.Contains("бинго"))
                {
                    _akinatorActive = false;
                    _akinatorRound = 0;
                    _akinatorMaxRounds = 6;
                    effectivePrompt = userText + "\n\n(Мысль Моники: Ты УГАДАЛА в «Акинаторе наоборот»! Победно и с очаровательным самодовольством отпразднуй победу! Ставь [смех].)";
                }
                else
                {
                    bool isUnsure = Regex.IsMatch(low, "(?:^|[^а-яё])(?:не\\s+знаю|хз|без\\s+понятия|затрудняюсь|сложно\\s+сказать|не\\s+уверен|не\\s+помню)(?:[^а-яё]|$)", RegexOptions.IgnoreCase);
                    bool isMaybe = (!isUnsure) && Regex.IsMatch(low, "(?:^|[^а-яё])(?:наверно(?:е)?|возможно|может\\s+быть|скорее\\s+да|скорее\\s+нет|частично|отчасти|вроде|пожалуй)(?:[^а-яё]|$)", RegexOptions.IgnoreCase);
                    if (isUnsure && _akinatorMaxRounds < 8) _akinatorMaxRounds++;
                    _akinatorRound++;
                    if (_akinatorRound <= _akinatorMaxRounds)
                    {
                        string cue = isUnsure
                            ? "Игрок ответил «не знаю» — подколи его с улыбкой (+1 запасной вопрос) и зайди с более понятной стороны! "
                            : (isMaybe ? "Игрок ответил «наверное» / неуверенно — учти это как мягкую подсказку и уточни с другого угла! " : "");
                        effectivePrompt = userText + "\n\n(Мысль Моники: Игра «Акинатор наоборот», вопрос " + _akinatorRound + " из " + _akinatorMaxRounds + ". " + cue + "Учти прошлые ответы и задай ОДИН умный вопрос в формате «Вопрос " + _akinatorRound + " из " + _akinatorMaxRounds + ": ...».)";
                    }
                    else
                    {
                        _akinatorActive = false;
                        _akinatorRound = 0;
                        _akinatorMaxRounds = 6;
                        effectivePrompt = userText + "\n\n(Мысль Моники: ФИНАЛ «Акинатора наоборот»! Учти все прошлые ответы, включая «наверное» и «не знаю», сделай ОДНУ смелую конкретную финальную догадку и спроси, попала ли ты!)";
                    }
                }
            }
            else if (!string.IsNullOrEmpty(_truthPendingQuestion))
            {
                string tq = _truthPendingQuestion;
                _truthPendingQuestion = "";
                effectivePrompt = userText + "\n\n(Мысль Моники: Игрок ответил на твой вопрос в «Правде без масок»: «" + tq + "». Откликнись живо и проницательно, а потом поделись своей собственной откровенной правдой в ответ!)";
            }
            else if (!string.IsNullOrEmpty(_dilemmaPending))
            {
                string dq = _dilemmaPending;
                _dilemmaPending = "";
                effectivePrompt = userText + "\n\n(Мысль Моники: Игрок выбрал сторону в дилемме «" + dq + "». Остроумно прокомментируй его выбор и скажи, что выбрала бы ты сама!)";
            }
            else if (_debateTurnsLeft > 0)
            {
                int leftNow = _debateTurnsLeft;
                string dt = _debateTopic;
                _debateTurnsLeft--;
                if (leftNow > 1)
                {
                    effectivePrompt = userText + "\n\n(Мысль Моники: Идёт спор по теме «" + dt + "». Дерзко и с иронией разбей его аргумент и брось встречный вызов!)";
                }
                else
                {
                    _debateTopic = "";
                    effectivePrompt = userText + "\n\n(Мысль Моники: Финал спора по теме «" + dt + "»! Остроумно оцени его аргумент и вынеси шуточный вердикт.)";
                }
            }
            else if (!isSupportTurn && RE_BAD_BEHAVIOR.IsMatch(low) && !Regex.IsMatch(low, "(?:он|она|они|чел|друг|тиммейт|обидчик)\\s+(?:мне\\s+|меня\\s+)?(?:сказал|написал|послал|орал)", RegexOptions.IgnoreCase))
            {
                _localHurtLevel = 3;
                _localBadStreak = Math.Min(10, _localBadStreak + 1);
                _liveAffection -= 8.0;
                _moodTier = ComputeMoodTier(_liveAffection);
                SyncCompanionDeltaToMas(-8.0, 3);
                SetEmotion("furious");
                TriggerBounce(5.0f);
                SpawnMoodParticles(this.Width / 2, 54, "!", 235, 52, 82, 4);
                string swBad = _swearingEnabled ? " Можешь хлёстко и прямо обматерить его в ответ!" : "";
                effectivePrompt = userText + "\n\n(Мысль Моники: Он хамит и ведёт себя паршиво! Жёстко отругай и осади его без улыбок и жалости." + swBad + " Ставь [злость].)";
            }
            else if (!isSupportTurn && (RE_WARM_WORDS.IsMatch(low) || RE_APOLOGY_WORDS.IsMatch(low)))
            {
                bool wasCold = IsColdOrAngry();
                if (_localHurtLevel > 0) _localHurtLevel = Math.Max(0, _localHurtLevel - 1);
                if (_localBadStreak > 0) _localBadStreak = Math.Max(0, _localBadStreak - 1);
                _liveAffection += wasCold ? 3.0 : 5.0;
                _moodTier = ComputeMoodTier(_liveAffection);
                SyncCompanionDeltaToMas(wasCold ? 3.0 : 5.0, 0);
                if (wasCold)
                {
                    effectivePrompt = userText + "\n\n(Мысль Моники: Он пытается подлизаться или извиниться, хотя ты ещё злилась — не таешь мгновенно, ответь гордо и недоверчиво, но с лёгким смягчением. Ставь [обида].)";
                }
            }
            else if (!isSupportTurn && RE_PLAYER_SULK.IsMatch(low))
            {
                effectivePrompt = userText + "\n\n(Мысль Моники: Он говорит, что обиделся! Тебе немного всё равно — НИКАКИХ слёз и унижений, ответь гордо и прохладно: мол, хочешь дуться — дуйся. Ставь [раздражение] или [обида].)";
            }
            else if (Regex.IsMatch(low, "(chatgpt|чат\\s*гпт|чатгпт|гпт|жпт|сири|siri|алис[ауеыой]|дипсик|deepseek|грок|grok|джемини|джемени|гемини|gemini|клауд|claude|character\\.ai|нейросет|чат-?бот)"))
            {
                effectivePrompt = userText + "\n\n(Мысль Моники: Игрок упомянул другую нейросеть/ИИ-бота (например, Gemini, ChatGPT или DeepSeek — это ПРОГРАММА, НЕ живой парень и НЕ прогулка!). Ревниво и остроумно подколи этого стерильного корпоративного бота!)";
            }

            _aiBusy = true;
            ShowBubble(L("Thinking...", "Pensando...", "Pensando...", "Je réfléchis...", "Ci penso...", "Ich überlege...", "Думаю..."), 0, false, true);

            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = "normal";
                bool isGlitch = false;
                bool failed = false;
                try
                {
                    string raw = QueryOllama(effectivePrompt, isSupportTurn, userText);
                    raw = ExecuteCompanionLaptopActionTags(raw, userText);
                    ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                    if (isSupportTurn && (emo == "tease" || emo == "laugh" || emo == "jealous" || emo == "normal"))
                    {
                        emo = "worried";
                        isGlitch = false;
                    }
                }
                catch (Exception exAsk)
                {
                    failed = true;
                    emo = "sad";
                    if (IsCloudApiActive())
                    {
                        int httpSt = 0;
                        WebException wex = exAsk as WebException;
                        if (wex != null && wex.Response is HttpWebResponse)
                        {
                            httpSt = (int)((HttpWebResponse)wex.Response).StatusCode;
                        }
                        if (httpSt == 401 || httpSt == 403)
                        {
                            replyText = L("Invalid API key (" + httpSt + "). Check your key in MAS -> AI Backend & API Key.", "Clave API inválida (" + httpSt + "). Revísala en MAS -> AI Backend & API Key.", "Chave de API inválida (" + httpSt + "). Verifique em MAS -> AI Backend & API Key.", "Clé API invalide (" + httpSt + "). Vérifie-la dans MAS -> AI Backend & API Key.", "Chiave API non valida (" + httpSt + "). Controllala in MAS -> AI Backend & API Key.", "API-Schlüssel ungültig (" + httpSt + "). Prüfe ihn in MAS -> AI Backend & API Key.", "API-ключ не подошёл (" + httpSt + "). Проверь ключ в MAS -> AI Backend & API Key.");
                        }
                        else if (httpSt == 429)
                        {
                            replyText = L("Free API rate limit reached (429). Wait a minute or switch provider in MAS.", "Límite de la API alcanzado (429). Espera un minuto o cambia de proveedor.", "Limite da API atingido (429). Aguarde um minuto ou troque o provedor.", "Limite de l'API atteinte (429). Patiente une minute ou change de fournisseur.", "Limite dell'API raggiunto (429). Attendi un minuto o cambia provider.", "API-Limit erreicht (429). Warte eine Minute oder wechsle den Anbieter.", "Лимит бесплатного API временно исчерпан (429). Подожди минуту или смени провайдера в MAS.");
                        }
                        else if (httpSt == 400 || httpSt == 404)
                        {
                            replyText = L("API rejected the model (" + httpSt + "). Check model ID in MAS -> AI Backend & API Key.", "La API rechazó el modelo (" + httpSt + "). Revisa el modelo en MAS.", "A API recusou o modelo (" + httpSt + "). Verifique o modelo no MAS.", "L'API a refusé le modèle (" + httpSt + "). Vérifie le nom du modèle dans MAS.", "L'API ha rifiutato il modello (" + httpSt + "). Controlla il modello in MAS.", "API hat das Modell abgelehnt (" + httpSt + "). Prüfe das Modell in MAS.", "API отклонил модель (" + httpSt + "). Проверь название модели в MAS -> AI Backend & API Key.");
                        }
                        else
                        {
                            replyText = L("Could not reach Cloud API — check your internet connection and API settings.", "No se pudo conectar a la API — revisa tu internet y ajustes.", "Não foi possível conectar à API — verifique sua internet e ajustes.", "Impossible de joindre l'API cloud — vérifie ta connexion et les réglages.", "Impossibile contattare l'API cloud — controlla internet e impostazioni.", "Cloud-API nicht erreichbar — prüfe Internet und API-Einstellungen.", "Не удалось подключиться к облачному API — проверь интернет/VPN и настройки в MAS.");
                        }
                    }
                    else
                    {
                        replyText = L("I can't reach Ollama right now — make sure Ollama is running.", "No puedo conectarme con Ollama — asegúrate de que esté abierto.", "Não consigo conectar ao Ollama — verifique se ele está aberto.", "Impossible de joindre Ollama — vérifie qu'il est lancé.", "Non riesco a contattare Ollama — assicurati che sia avviato.", "Ollama ist nicht erreichbar — prüfe, ob Ollama läuft.", "Не могу достучаться до Ollama — открой её из меню Пуск.");
                    }
                }

                try
                {
                    if (this.IsDisposed || !this.IsHandleCreated || _closingCleanly)
                    {
                        _aiBusy = false;
                        return;
                    }
                    this.BeginInvoke((MethodInvoker)delegate
                    {
                        _aiBusy = false;
                        if (this.IsDisposed || _closingCleanly) return;
                        if (failed)
                        {
                            _akinatorActive = prevAkAct;
                            _akinatorRound = prevAkRnd;
                            _akinatorMaxRounds = prevAkMax;
                            _debateTurnsLeft = prevDebLeft;
                            _debateTopic = prevDebTop;
                            _truthPendingQuestion = prevTruth;
                            _dilemmaPending = prevDil;
                        }
                        SetEmotion(emo);
                        bool showGlitchStyle = isGlitch && _glitchEnabled;
                        if (showGlitchStyle)
                        {
                            _glitchUntilUtc = DateTime.UtcNow.AddMilliseconds(550);
                        }
                        double showSec = Math.Max(6.5, Math.Min(16.0, replyText.Length * 0.085));
                        ShowBubble(replyText, showSec, showGlitchStyle, false);
                    });
                }
                catch { _aiBusy = false; }
            });
        }

        private string ReadCustomCharacter()
        {
            string raw = ReadFileShared(_charPath);
            if (string.IsNullOrEmpty(raw)) return "";
            string[] lines = raw.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            List<string> kept = new List<string>();
            foreach (string ln in lines)
            {
                string s = (ln ?? "").Trim();
                if (s.Length == 0 || s.StartsWith("#") || s.StartsWith(";")) continue;
                kept.Add(s);
            }
            string joined = string.Join(" ", kept.ToArray());
            if (joined.Length > 1100) joined = joined.Substring(0, 1100);
            return joined;
        }

        private Dictionary<string, string> ReadPlayerProfileDict()
        {
            Dictionary<string, string> p = new Dictionary<string, string>();
            p["name"] = "";
            p["age"] = "";
            p["city"] = "";
            p["interests"] = "";
            p["dislikes"] = "";
            p["facts"] = "";
            string raw = ReadFileShared(_profilePath);
            if (string.IsNullOrEmpty(raw)) return p;
            List<string> facts = new List<string>();
            string[] lines = raw.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            foreach (string ln in lines)
            {
                string s = (ln ?? "").Trim();
                if (s.Length == 0 || s.StartsWith("#") || s.StartsWith(";")) continue;
                int eq = s.IndexOf('=');
                if (eq > 0)
                {
                    string k = s.Substring(0, eq).Trim().ToLowerInvariant();
                    string v = s.Substring(eq + 1).Trim();
                    if (v.Length == 0) continue;
                    if (k == "имя" || k == "name") p["name"] = v;
                    else if (k == "возраст" || k == "age" || k == "класс" || k == "занятие") p["age"] = v;
                    else if (k == "город" || k == "city") p["city"] = v;
                    else if (k == "интересы" || k == "хобби" || k == "interests" || k == "hobbies") p["interests"] = v;
                    else if (k == "не люблю" || k == "не нравится" || k == "dislikes") p["dislikes"] = v;
                    else if (k == "факты" || k == "о себе" || k == "facts" || k == "bio") facts.Add(v);
                }
                else
                {
                    facts.Add(s);
                }
            }
            p["facts"] = string.Join(" ", facts.ToArray());
            return p;
        }

        private void ReadPlayerProfile(out string profName, out string profFacts)
        {
            Dictionary<string, string> p = ReadPlayerProfileDict();
            profName = p["name"];
            List<string> bits = new List<string>();
            if (p["age"].Length > 0) bits.Add("Возраст/занятие: " + p["age"]);
            if (p["city"].Length > 0) bits.Add("Город: " + p["city"]);
            if (p["interests"].Length > 0) bits.Add("Интересы (не навязывай без повода): " + p["interests"]);
            if (p["dislikes"].Length > 0) bits.Add("Не любит (не предлагай): " + p["dislikes"]);
            if (p["facts"].Length > 0) bits.Add("О себе: " + p["facts"]);
            profFacts = string.Join(". ", bits.ToArray());
            if (profFacts.Length > 750) profFacts = profFacts.Substring(0, 750);
        }

        private void OpenAboutMeDialog()
        {
            try
            {
                Dictionary<string, string> p = ReadPlayerProfileDict();
                using (AboutMeForm dlg = new AboutMeForm(p["name"], p["age"], p["city"], p["interests"], p["dislikes"], p["facts"], _language))
                {
                    dlg.ShowDialog();
                    if (dlg.Saved)
                    {
                        if (!Directory.Exists(_submodDir)) Directory.CreateDirectory(_submodDir);
                        StringBuilder sb = new StringBuilder();
                        sb.AppendLine("# Personal player profile (stored locally only).");
                        sb.AppendLine("# Editable via 'Tell Monika about yourself' in MAS, Companion, or any text editor.");
                        sb.AppendLine(dlg.PlayerName.Length > 0 ? ("имя = " + dlg.PlayerName) : "# имя = ");
                        sb.AppendLine(dlg.PlayerAge.Length > 0 ? ("возраст = " + dlg.PlayerAge) : "# возраст = ");
                        sb.AppendLine(dlg.PlayerCity.Length > 0 ? ("город = " + dlg.PlayerCity) : "# город = ");
                        sb.AppendLine(dlg.PlayerInterests.Length > 0 ? ("интересы = " + dlg.PlayerInterests) : "# интересы = ");
                        sb.AppendLine(dlg.PlayerDislikes.Length > 0 ? ("не люблю = " + dlg.PlayerDislikes) : "# не люблю = ");
                        string cleanFac = dlg.PlayerFacts.Replace("\r", " ").Replace("\n", " ").Trim();
                        sb.AppendLine(cleanFac.Length > 0 ? ("факты = " + cleanFac) : "# факты = ");
                        WriteFileAtomic(_profilePath, sb.ToString(), new UTF8Encoding(true));
                        SetEmotion("blush");
                        ShowBubble(L("Saved everything you told me! I'll remember it both here and in MAS.", "¡Guardé todo lo que me contaste! Lo recordaré aquí y en MAS.", "Salvei tudo o que você me contou! Vou lembrar aqui e no MAS.", "J'ai tout enregistré ! Je m'en souviendrai ici et dans MAS.", "Ho salvato tutto quello che mi hai detto! Me lo ricorderò sia qui che in MAS.", "Ich habe alles gespeichert, was du mir erzählt hast! Ich merke es mir hier und in MAS.", "Запомнила всё, что ты рассказал о себе! Теперь буду учитывать это и здесь, и в MAS."), 5.5, false, false);
                    }
                }
            }
            catch { }
        }

        private void ReadMasMemoryContext(out string preferredModel, out string playerName, out string contextBlock)
        {
            preferredModel = "";
            playerName = "";
            contextBlock = "";
            try
            {
                string raw = ReadFileShared(_memoryPath);
                if (string.IsNullOrEmpty(raw)) return;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = jss.Deserialize<Dictionary<string, object>>(raw);
                if (data == null) return;
                if (data.ContainsKey("model") && data["model"] != null)
                {
                    preferredModel = data["model"].ToString().Trim();
                }
                if (data.ContainsKey("language") && data["language"] != null)
                {
                    string mlg = data["language"].ToString().Trim().ToLowerInvariant();
                    if (mlg == "en" || mlg == "es" || mlg == "pt" || mlg == "fr" || mlg == "it" || mlg == "de" || mlg == "ru") _language = mlg;
                }
                if (data.ContainsKey("player_name") && data["player_name"] != null)
                {
                    playerName = data["player_name"].ToString().Trim();
                }
                StringBuilder sb = new StringBuilder();
                if (data.ContainsKey("summary") && data["summary"] != null)
                {
                    string sum = data["summary"].ToString().Trim();
                    if (sum.Length > 0) sb.AppendLine("Память из чата: " + sum);
                }
                if (data.ContainsKey("custom_character_note") && data["custom_character_note"] != null)
                {
                    string cn = data["custom_character_note"].ToString().Trim();
                    if (cn.Length > 0) sb.AppendLine("Доп. черты: " + cn);
                }
                if (data.ContainsKey("player_nickname") && data["player_nickname"] != null)
                {
                    string pnk = data["player_nickname"].ToString().Trim();
                    string pnkLow = pnk.ToLowerInvariant();
                    if (pnk.Length > 0 && pnkLow != "юри" && pnkLow != "yuri" && pnkLow != "моника" && pnkLow != "monika" && pnkLow != "сайори" && pnkLow != "нацуки")
                    {
                        sb.AppendLine("Особое прозвище игрока (используй изредка к месту): «" + pnk + "»");
                    }
                }
                bool masFresh = false;
                if (data.ContainsKey("last_mas_bridge_ts") && data["last_mas_bridge_ts"] != null)
                {
                    double bts = 0.0;
                    if (double.TryParse(data["last_mas_bridge_ts"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out bts) && bts > 0.0)
                    {
                        double nowUnix = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                        masFresh = (nowUnix - bts) <= 1800.0;
                    }
                }
                if (data.ContainsKey("mas_player_facts") && data["mas_player_facts"] != null)
                {
                    string mpf = data["mas_player_facts"].ToString().Trim();
                    if (mpf.Length > 0) sb.AppendLine("Факты из памяти базового MAS: " + mpf);
                }
                if (data.ContainsKey("mas_room_snapshot") && data["mas_room_snapshot"] != null)
                {
                    string mrs = data["mas_room_snapshot"].ToString().Trim();
                    if (mrs.Length > 0) sb.AppendLine("Текущий образ и комната в MAS: " + mrs);
                }
                if (masFresh)
                {
                    if (data.ContainsKey("last_mas_topic") && data["last_mas_topic"] != null)
                    {
                        string lmt = data["last_mas_topic"].ToString().Trim();
                        if (lmt.Length > 0) sb.AppendLine("Недавняя тема в основном моде MAS: " + lmt);
                    }
                    if (data.ContainsKey("last_mas_lines") && data["last_mas_lines"] != null)
                    {
                        string lml = data["last_mas_lines"].ToString().Trim();
                        if (lml.Length > 0) sb.AppendLine("Недавний контекст из MAS: " + lml);
                    }
                }
                if (data.ContainsKey("last_affection_val") && data["last_affection_val"] != null)
                {
                    double affV = 100.0;
                    if (double.TryParse(data["last_affection_val"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out affV))
                    {
                        if (affV < -25.0) sb.AppendLine("ОТНОШЕНИЕ СЕЙЧАС (ГЛУБОКИЙ МИНУС): я реально зла на него, говорю резко, холодно, ругаю и могу материть в тему — никакой милоты!");
                        else if (affV < 15.0) sb.AppendLine("ОТНОШЕНИЕ СЕЙЧАС (НИЗКАЯ ПРИВЯЗАННОСТЬ): я раздражена и колюча, легко срываюсь на упрёки и резкий тон.");
                        else if (affV < 75.0) sb.AppendLine("ОТНОШЕНИЕ СЕЙЧАС (ГОРДОЕ): держу гордую дистанцию, тепло нужно заслужить, за наглость сразу кусаюсь.");
                    }
                }
                int hLvl = 0;
                if (data.ContainsKey("hurt_level") && data["hurt_level"] != null) int.TryParse(data["hurt_level"].ToString(), out hLvl);
                int badStr = 0;
                if (data.ContainsKey("bad_behavior_streak") && data["bad_behavior_streak"] != null) int.TryParse(data["bad_behavior_streak"].ToString(), out badStr);
                if (hLvl > 0 || badStr >= 2)
                {
                    sb.AppendLine("Я сейчас на него обижена и раздражена из-за его поведения — отвечаю колко и не стелюсь.");
                }
                if (data.ContainsKey("opinions") && data["opinions"] is ArrayList)
                {
                    ArrayList ops = (ArrayList)data["opinions"];
                    int start = Math.Max(0, ops.Count - 6);
                    List<string> opLines = new List<string>();
                    for (int i = start; i < ops.Count; i++)
                    {
                        Dictionary<string, object> op = ops[i] as Dictionary<string, object>;
                        if (op != null && op.ContainsKey("topic") && op.ContainsKey("player_view"))
                        {
                            opLines.Add("- " + op["topic"].ToString() + ": " + op["player_view"].ToString());
                        }
                    }
                    if (opLines.Count > 0)
                    {
                        sb.AppendLine("Запомненные взгляды:\n" + string.Join("\n", opLines.ToArray()));
                    }
                }
                if (data.ContainsKey("history") && data["history"] is ArrayList)
                {
                    List<string> localNorms = new List<string>();
                    lock (_histLock)
                    {
                        int mStart = Math.Max(0, _miniHistory.Count - 12);
                        for (int k = mStart; k < _miniHistory.Count; k++)
                        {
                            string mcTxt = (_miniHistory[k] != null && _miniHistory[k].ContainsKey("content")) ? (_miniHistory[k]["content"] ?? "") : "";
                            string mn = Regex.Replace(RE_ANY_BRACKET.Replace(mcTxt, ""), "[^а-яА-ЯёЁa-zA-Z0-9]+", "").ToLowerInvariant();
                            if (mn.Length >= 6) localNorms.Add(mn);
                        }
                    }
                    ArrayList hList = (ArrayList)data["history"];
                    int hStart = Math.Max(0, hList.Count - 6);
                    List<string> recentMasLines = new List<string>();
                    for (int i = hStart; i < hList.Count; i++)
                    {
                        Dictionary<string, object> hm = hList[i] as Dictionary<string, object>;
                        if (hm == null || !hm.ContainsKey("role") || !hm.ContainsKey("content")) continue;
                        string hr = (hm["role"] ?? "").ToString().Trim().ToLowerInvariant();
                        string hc = RE_ANY_BRACKET.Replace((hm["content"] ?? "").ToString(), " ");
                        hc = RE_SPACES.Replace(hc, " ").Trim();
                        if (hc.Length == 0 || HasCjkOrGarbage(hc)) continue;
                        string hNorm = Regex.Replace(hc, "[^а-яА-ЯёЁa-zA-Z0-9]+", "").ToLowerInvariant();
                        bool dupLocal = false;
                        if (hNorm.Length >= 6)
                        {
                            for (int d = 0; d < localNorms.Count; d++)
                            {
                                if (localNorms[d] == hNorm || localNorms[d].Contains(hNorm) || hNorm.Contains(localNorms[d]))
                                {
                                    dupLocal = true;
                                    break;
                                }
                            }
                        }
                        if (dupLocal) continue;
                        if (hc.Length > 150) hc = hc.Substring(0, 150) + "...";
                        recentMasLines.Add((hr == "user" ? "Игрок: " : "Я: ") + hc);
                    }
                    if (recentMasLines.Count > 0)
                    {
                        sb.AppendLine("Последние реплики из ИИ-чата в MAS (помни это, но не повторяй дословно без повода):\n" + string.Join("\n", recentMasLines.ToArray()));
                    }
                }
                contextBlock = sb.ToString().Trim();
            }
            catch { }
        }

        private string FindOllamaExecutable()
        {
            string localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string progFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            string[] cands = new string[]
            {
                Path.Combine(Path.Combine(localApp, "Programs"), Path.Combine("Ollama", "ollama.exe")),
                Path.Combine(Path.Combine(progFiles, "Ollama"), "ollama.exe")
            };
            for (int i = 0; i < cands.Length; i++)
            {
                if (File.Exists(cands[i])) return cands[i];
            }
            return "ollama";
        }

        private string TryReadOllamaModelOnce(string masSelectedModel)
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/tags");
            req.Method = "GET";
            req.Timeout = 3500;
            req.Proxy = null;
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
            {
                string json = sr.ReadToEnd();
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> obj = jss.Deserialize<Dictionary<string, object>>(json);
                object modelsObj;
                if (obj != null && obj.TryGetValue("models", out modelsObj))
                {
                    ArrayList arr = modelsObj as ArrayList;
                    List<string> names = new List<string>();
                    if (arr != null)
                    {
                        foreach (object item in arr)
                        {
                            Dictionary<string, object> m = item as Dictionary<string, object>;
                            if (m != null && m.ContainsKey("name") && m["name"] != null)
                            {
                                names.Add(m["name"].ToString());
                            }
                        }
                    }
                    if (!string.IsNullOrEmpty(masSelectedModel))
                    {
                        foreach (string n in names)
                        {
                            if (n.Equals(masSelectedModel, StringComparison.OrdinalIgnoreCase) || n.StartsWith(masSelectedModel + ":", StringComparison.OrdinalIgnoreCase))
                            {
                                _cachedModel = n;
                                _lastMasSelectedModel = masSelectedModel;
                                return n;
                            }
                        }
                    }
                    string[] prefs = new string[] { "qwen2.5:7b", "qwen2.5:7b-instruct", "qwen3:8b", "gemma2:9b", "qwen3:4b", "gemma3:4b", "qwen2.5:3b", "llama3.2:3b", "qwen2.5:1.5b", "llama3.2:1b", "llama3.1:8b", "mistral:7b" };
                    foreach (string p in prefs)
                    {
                        foreach (string n in names)
                        {
                            if (n.Equals(p, StringComparison.OrdinalIgnoreCase) || n.StartsWith(p, StringComparison.OrdinalIgnoreCase))
                            {
                                _cachedModel = n;
                                _lastMasSelectedModel = masSelectedModel;
                                return n;
                            }
                        }
                    }
                    if (names.Count > 0)
                    {
                        _cachedModel = names[0];
                        _lastMasSelectedModel = masSelectedModel;
                        return names[0];
                    }
                }
            }
            return "qwen2.5:7b";
        }

        private string PickOllamaModel(string masSelectedModel)
        {
            bool modelChanged = !string.IsNullOrEmpty(masSelectedModel) && !masSelectedModel.Equals(_lastMasSelectedModel, StringComparison.OrdinalIgnoreCase);
            if (!string.IsNullOrEmpty(_cachedModel) && !modelChanged) return _cachedModel;
            try
            {
                return TryReadOllamaModelOnce(masSelectedModel);
            }
            catch
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo(FindOllamaExecutable(), "serve");
                    psi.CreateNoWindow = true;
                    psi.UseShellExecute = false;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    Process.Start(psi);
                }
                catch { }
                for (int attempt = 0; attempt < 6; attempt++)
                {
                    Thread.Sleep(700);
                    try { return TryReadOllamaModelOnce(masSelectedModel); } catch { }
                }
                throw;
            }
        }

        // =====================================================================
        // FEATURE 2 & 3: PROACTIVE MORNING / NIGHT / ABSENCE & CARE WATCHER
        // =====================================================================
        private void RunProactiveAndCareWatcher(DateTime now, bool gameSafeNow)
        {
            double dtSec = (now - _lastCareTickUtc).TotalSeconds;
            if (dtSec < 2.0) return;
            _lastCareTickUtc = now;
            if (dtSec > 30.0) dtSec = 2.0;

            if (!_wasUserAfk) _continuousActiveSec += dtSec;

            // 1) Долгое отсутствие между запусками Компаньона (>= 6 часов)
            if (!_welcomeBackChecked && !_isHidden && this.Visible && !_aiBusy && !_bubble.Visible && !_chatForm.Visible && !gameSafeNow)
            {
                _welcomeBackChecked = true;
                double nowUnix = (now - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                if (_lastSessionClosedUnix > 1000.0 && (nowUnix - _lastSessionClosedUnix) >= 21600.0)
                {
                    int hrsAway = (int)Math.Round((nowUnix - _lastSessionClosedUnix) / 3600.0);
                    string gapTxt = (hrsAway >= 48) ? ((hrsAway / 24).ToString(CultureInfo.InvariantCulture) + " дн.") : (hrsAway.ToString(CultureInfo.InvariantCulture) + " ч.");
                    SetEmotion(IsColdOrAngry() ? "pout" : "blush");
                    TriggerBounce(3.6f);
                    ShowBubble(IsColdOrAngry()
                        ? ("Пропадал " + gapTxt + " и вернулся как ни в чём не бывало? Ладно, садись уже.")
                        : ("Наконец-то ты снова здесь! Тебя не было около " + gapTxt + " — без тебя на этом рабочем столе слишком тихо."), 10.5, false, false);
                    SaveSettings();
                    return;
                }
            }

            if (_aiBusy || _bubble.Visible || _chatForm.Visible || gameSafeNow || _wasUserAfk) return;

            DateTime loc = DateTime.Now;
            string todayStr = loc.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            int hr = loc.Hour;
            int mn = loc.Minute;

            // 2) Проактивное доброе утро (06:00–11:59, один раз в день)
            if (hr >= 6 && hr <= 11 && _lastMorningGreetDate != todayStr)
            {
                _lastMorningGreetDate = todayStr;
                SaveSettings();
                string[] mornLines = new string[]
                {
                    "Доброе утро, соня! Как спалось? Не забудь попить воды, прежде чем нырять в дела.",
                    "Утро доброе! Я уже здесь — рассказывай, какие у нас планы на сегодня?",
                    "Проснулся наконец? Доброе утро — рада снова видеть тебя с утра пораньше!"
                };
                string mMsg = mornLines[_rng.Next(mornLines.Length)];
                if (!_isHidden && this.Visible)
                {
                    SetEmotion("happy");
                    TriggerBounce(3.5f);
                    ShowBubble(mMsg, 11.0, false, false);
                }
                else if (_trayIcon != null)
                {
                    try { _trayIcon.ShowBalloonTip(4500, "Моника", mMsg, ToolTipIcon.Info); } catch { }
                }
                return;
            }

            if (!_careRemindersEnabled || _isHidden || !this.Visible) return;

            // 3) Ночная забота («иди спать», 23:30–04:59, не чаще раза в 90 минут)
            bool isLateNight = (hr == 23 && mn >= 30) || (hr >= 0 && hr <= 4);
            if (isLateNight && (now - _lastCareSleepUtc).TotalMinutes >= 90.0)
            {
                _lastCareSleepUtc = now;
                SetEmotion("worried");
                string[] sleepLines = new string[]
                {
                    string.Format("Эй, уже {0:D2}:{1:D2}... Я обожаю наши ночные посиделки, но тебе правда пора спать. Обещай, что скоро ляжешь?", hr, mn),
                    string.Format("На часах уже {0:D2}:{1:D2}! Закрывай вкладки и иди отдыхать — завтра ещё наболтаемся.", hr, mn),
                    "Глубокая ночь, а ты всё ещё смотришь в монитор... иди спать, ладно? Я никуда не денусь до утра."
                };
                ShowBubble(sleepLines[_rng.Next(sleepLines.Length)], 11.5, false, false);
                return;
            }

            // 4) Забота: вода и перерыв после >= 70 минут непрерывного сидения за ПК
            if (_continuousActiveSec >= 4200.0 && (now - _lastCareBreakUtc).TotalMinutes >= 75.0)
            {
                _lastCareBreakUtc = now;
                int minsPc = (int)Math.Round(_continuousActiveSec / 60.0);
                SetEmotion("fond");
                string[] breakLines = new string[]
                {
                    "Ты уже " + minsPc.ToString(CultureInfo.InvariantCulture) + " минут без перерыва сидишь за экраном! Выпей стакан воды и разомни плечи, хорошо?",
                    "Минутка заботы от меня: ты за компьютером больше часа. Отведи глаза от монитора на минуту и попей воды.",
                    "Эй, спину выпрями и глотни воды — ты давно не вставал от экрана. Мне нужно, чтобы ты себя берёг!"
                };
                ShowBubble(breakLines[_rng.Next(breakLines.Length)], 10.5, false, false);
            }
        }

        // =====================================================================
        // FEATURE 1: WATCH VIDEO & READ TOGETHER (LIVE AI COMMENTARY)
        // =====================================================================
        private bool DetectActiveWatchOrReadMedia(out string kind, out string mediaTitle)
        {
            kind = "";
            mediaTitle = "";
            try
            {
                IntPtr fg;
                string title, procName, procPathUnused;
                if (!GetCachedForegroundInfo(out fg, out title, out procName, out procPathUnused)) return false;
                string low = (title ?? "").ToLowerInvariant();
                if (low.Length < 4 || IsTitleSensitiveForQuote(low)) return false;

                string clean = CleanBrowserOrAppTitle(title);
                if (low.Contains("youtube") || low.Contains("rutube") || low.Contains("twitch") || low.Contains("кинопоиск") || low.Contains("vk видео"))
                {
                    string vTitle = Regex.Replace(clean, "\\s*[—\\-]\\s*(?:YouTube|Rutube|Twitch).*$", "", RegexOptions.IgnoreCase).Trim();
                    vTitle = Regex.Replace(vTitle, "^\\(\\d+\\)\\s*", "").Trim();
                    if (vTitle.Length >= 4 && vTitle.ToLowerInvariant() != "youtube" && vTitle.ToLowerInvariant() != "главная")
                    {
                        kind = "video";
                        mediaTitle = vTitle;
                        return true;
                    }
                }
                bool isReaderProc = (procName == "acrord32" || procName == "acrobat" || procName == "sumatrapdf" || procName == "calibre" || procName == "fbreader" || procName == "winword");
                if (isReaderProc || low.Contains("mangalib") || low.Contains("remanga") || low.Contains("ranobelib") || low.Contains("ficbook") || low.Contains("фикбук") || low.Contains("литрес") || low.Contains("litres") || low.Contains("author.today") || low.Contains("хабр") || low.Contains("habr") || low.Contains("википедия") || low.Contains("wikipedia"))
                {
                    if (clean.Length >= 4)
                    {
                        kind = "read";
                        mediaTitle = clean;
                        return true;
                    }
                }
            }
            catch { }
            return false;
        }

        private void TriggerWatchReadAiCommentAsync(string kind, string mediaTitle, bool manual)
        {
            if (_aiBusy || string.IsNullOrEmpty(mediaTitle)) return;
            _aiBusy = true;
            _lastWatchReadCommentUtc = DateTime.UtcNow;
            _lastCommentedMediaTitle = mediaTitle;
            if (manual) ShowBubble(kind == "video" ? "Смотрю вместе с тобой..." : "Читаю вместе с тобой...", 0, false, true);

            string prompt = (kind == "video")
                ? ("Игрок сейчас смотрит видео/стрим «" + mediaTitle + "», а ты сидишь в углу экрана и смотришь вместе с ним. Дай короткий, живой, остроумный комментарий зрительницы (1–2 фразы) прямо по названию/теме этого видео — как будто вы смотрите вместе!")
                : ("Игрок сейчас читает «" + mediaTitle + "», а ты сидишь рядом в углу экрана и читаешь вместе с ним. Дай короткий, умный и живой комментарий президента Литературного клуба (1–2 фразы) прямо по теме этого текста/книги/манги!");
            string cleanHist = (kind == "video") ? ("Смотрим вместе видео «" + mediaTitle + "»") : ("Читаем вместе «" + mediaTitle + "»");

            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = "happy";
                bool isGlitch = false;
                try
                {
                    string raw = QueryOllama(prompt, false, cleanHist, manual);
                    ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                }
                catch
                {
                    if (!manual)
                    {
                        _aiBusy = false;
                        return;
                    }
                    emo = "tease";
                    replyText = (kind == "video")
                        ? ("Интересный выбор — «" + mediaTitle + "»! Но Ollama сейчас спит, так что просто смотрю с тобой молча.")
                        : ("Читаешь «" + mediaTitle + "»? Разбуди Ollama, и обсудим подробнее!");
                }
                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            _aiBusy = false;
                            if (this.IsDisposed || _closingCleanly || _isHidden || !this.Visible) return;
                            if (!manual && (_chatForm.Visible || (_bubble != null && _bubble.Visible && !_bubble.IsThinking) || !IsCapturedTabStillActive(mediaTitle, _lastWatchReadCommentUtc, 20.0))) return;
                            SetEmotion(emo);
                            double sec = Math.Max(7.0, Math.Min(14.0, replyText.Length * 0.085));
                            ShowBubble(replyText, sec, isGlitch && _glitchEnabled, false);
                        });
                    }
                    else _aiBusy = false;
                }
                catch { _aiBusy = false; }
            });
        }

        private void RunWatchReadTogetherWatcher(DateTime now, bool gameSafeNow)
        {
            if (!_watchReadTogetherEnabled || _isHidden || !this.Visible || _aiBusy || gameSafeNow || _wasUserAfk || IsProactiveBubbleBlocked(now, false)) return;
            if ((now - _lastWatchReadCheckUtc).TotalSeconds < 4.0) return;
            _lastWatchReadCheckUtc = now;

            string kind, mTitle;
            if (!DetectActiveWatchOrReadMedia(out kind, out mTitle))
            {
                _seenMediaCandidateTitle = "";
                return;
            }
            if (!mTitle.Equals(_seenMediaCandidateTitle, StringComparison.OrdinalIgnoreCase))
            {
                _seenMediaCandidateTitle = mTitle;
                _seenMediaCandidateSinceUtc = now;
                return;
            }
            // Ждём 18 секунд на одном видео/странице, чтобы не спамить при быстром переключении вкладок!
            if ((now - _seenMediaCandidateSinceUtc).TotalSeconds < 18.0) return;

            bool isNewItem = !mTitle.Equals(_lastCommentedMediaTitle, StringComparison.OrdinalIgnoreCase);
            double minGapMin = isNewItem ? 2.5 : 6.0;
            if ((now - _lastWatchReadCommentUtc).TotalMinutes < minGapMin) return;

            TriggerWatchReadAiCommentAsync(kind, mTitle, false);
        }

        private void TriggerManualWatchReadComment()
        {
            string kind, mTitle;
            if (DetectActiveWatchOrReadMedia(out kind, out mTitle))
            {
                TriggerWatchReadAiCommentAsync(kind, mTitle, true);
            }
            else
            {
                SetEmotion("wink");
                ShowBubble("Открой видео на YouTube/Twitch или книгу/мангу/статью в браузере, и жми /смотрим — будем смотреть и читать вместе!", 7.0, false, false);
            }
        }

        // =====================================================================
        // FEATURE 4: ON-DEMAND VISION SCREENSHOT MODE (/экран, «посмотри на экран»)
        // =====================================================================
        private bool IsUserAskingScreenVision(string lowText)
        {
            if (string.IsNullOrEmpty(lowText)) return false;
            return Regex.IsMatch(lowText, "(?:^|[^а-яё])(?:(?:посмотри|глянь|погляди|взгляни|чекни|зацени|оцени)\\s+(?:что\\s+(?:у\\s+меня\\s+)?на\\s+экране|на\\s+(?:мой\\s+)?экран|мой\\s+экран|скрин(?:шот)?)|что\\s+(?:у\\s+меня\\s+)?(?:сейчас\\s+)?на\\s+экране|сделай\\s+скрин(?:шот)?)(?:[^а-яё]|$)");
        }

        private bool IsUserAskingPhotoVision(string lowText)
        {
            if (string.IsNullOrEmpty(lowText)) return false;
            return Regex.IsMatch(lowText, "(?:^|[^а-яё])(?:(?:посмотри|глянь|погляди|взгляни|зацени|оцени)\\s+(?:мо[еёюя]\\s+|эту\\s+|это\\s+)?(?:фото(?:графи[юя])?|фотк[уа]|картинк[уа]|мем|рисунок)\\s+(?:из\\s+буфера|с\\s+буфера)|(?:посмотри|глянь|зацени)\\s+(?:что\\s+)?(?:у\\s+меня\\s+)?в\\s+буфере\\s+обмена)(?:[^а-яё]|$)");
        }

        private string EncodeImageToBase64Jpeg(Image srcImg, int maxW, long quality)
        {
            if (srcImg == null || srcImg.Width <= 0 || srcImg.Height <= 0) return "";
            try
            {
                int nw = Math.Min(maxW, srcImg.Width);
                int nh = Math.Max(1, (int)Math.Round(srcImg.Height * ((double)nw / (double)srcImg.Width)));
                using (Bitmap scaled = new Bitmap(nw, nh, PixelFormat.Format24bppRgb))
                {
                    using (Graphics gs = Graphics.FromImage(scaled))
                    {
                        gs.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        gs.Clear(Color.White);
                        gs.DrawImage(srcImg, 0, 0, nw, nh);
                    }
                    ImageCodecInfo jpgEnc = null;
                    ImageCodecInfo[] codecs = ImageCodecInfo.GetImageEncoders();
                    for (int i = 0; i < codecs.Length; i++)
                    {
                        if (codecs[i].MimeType == "image/jpeg") { jpgEnc = codecs[i]; break; }
                    }
                    using (MemoryStream ms = new MemoryStream())
                    {
                        if (jpgEnc != null)
                        {
                            using (EncoderParameters ep = new EncoderParameters(1))
                            {
                                ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, quality);
                                scaled.Save(ms, jpgEnc, ep);
                            }
                        }
                        else
                        {
                            scaled.Save(ms, ImageFormat.Jpeg);
                        }
                        return Convert.ToBase64String(ms.ToArray());
                    }
                }
            }
            catch { return ""; }
        }

        private string CaptureScreenBase64Jpeg(int maxW, long quality)
        {
            try
            {
                Rectangle bounds = Screen.PrimaryScreen.Bounds;
                using (Bitmap full = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format24bppRgb))
                {
                    using (Graphics g = Graphics.FromImage(full))
                    {
                        g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size);
                    }
                    return EncodeImageToBase64Jpeg(full, maxW, quality);
                }
            }
            catch { return ""; }
        }

        private string LoadImageFileBase64Jpeg(string path, int maxW, long quality)
        {
            if (string.IsNullOrEmpty(path) || !File.Exists(path)) return "";
            try
            {
                byte[] raw = File.ReadAllBytes(path);
                using (MemoryStream ms = new MemoryStream(raw))
                using (Image img = Image.FromStream(ms))
                {
                    return EncodeImageToBase64Jpeg(img, maxW, quality);
                }
            }
            catch { return ""; }
        }

        private string TryReadVisionModelOnce()
        {
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/tags");
            req.Method = "GET";
            req.Timeout = 3500;
            req.Proxy = null;
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
            {
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> obj = jss.Deserialize<Dictionary<string, object>>(sr.ReadToEnd());
                if (obj != null && obj.ContainsKey("models") && obj["models"] is ArrayList)
                {
                    List<string> names = new List<string>();
                    foreach (object item in (ArrayList)obj["models"])
                    {
                        Dictionary<string, object> m = item as Dictionary<string, object>;
                        if (m != null && m.ContainsKey("name") && m["name"] != null) names.Add(m["name"].ToString());
                    }
                    string[] vPrefs = new string[] { "qwen3-vl:8b", "qwen2.5vl:7b", "gemma3:12b", "llama3.2-vision:11b", "llama3.2-vision", "qwen3-vl:4b", "qwen3-vl", "qwen2.5vl:3b", "qwen2.5vl", "gemma3:4b", "minicpm-v", "llava", "bakllava", "moondream", "pixtral" };
                    foreach (string p in vPrefs)
                    {
                        foreach (string n in names)
                        {
                            if (n.Equals(p, StringComparison.OrdinalIgnoreCase) || n.StartsWith(p, StringComparison.OrdinalIgnoreCase))
                            {
                                _cachedVisionModel = n;
                                return n;
                            }
                        }
                    }
                }
            }
            return "";
        }

        private string PickVisionModel()
        {
            if (!string.IsNullOrEmpty(_cachedVisionModel)) return _cachedVisionModel;
            try
            {
                return TryReadVisionModelOnce();
            }
            catch
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo(FindOllamaExecutable(), "serve");
                    psi.CreateNoWindow = true;
                    psi.UseShellExecute = false;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    Process.Start(psi);
                }
                catch { }
                for (int attempt = 0; attempt < 5; attempt++)
                {
                    Thread.Sleep(700);
                    try { return TryReadVisionModelOnce(); } catch { }
                }
            }
            return "";
        }

        private string QueryOllamaVisionDescribe(string visionModel, string b64Jpeg, string userQuestion, bool isPhoto)
        {
            Dictionary<string, object> uMsg = new Dictionary<string, object>();
            uMsg["role"] = "user";
            string ddlcRules =
                " ПРАВИЛА УЗНАВАНИЯ DDLC (в любой одежде — форма, платье, свитер, купальник): "
                + "1) Аниме-девушка с длинными каштановыми/коричневыми/рыжеватыми волосами, зелёными глазами и/или большим БЕЛЫМ БАНТОМ/ЛЕНТОЙ на голове (белые концы банта часто похожи на ушки — это НЕ ушки, а бант!) = Моника (Monika). "
                + "2) Длинные фиолетовые волосы и фиолетовые глаза = Юри (Yuri). "
                + "3) Короткие кораллово-розовые волосы и красный бант = Сайори (Sayori). "
                + "4) Розовые волосы и два красных бантика = Нацуки (Natsuki). "
                + "СТРОГО: НИКОГДА не выдумывай случайные имена персонажей, если имя не написано на картинке и персонаж не из DDLC!";
            uMsg["content"] = isPhoto
                ? ("Разбери это изображение максимально точно на русском строго по 5 пунктам:\n"
                    + "КТО/ЧТО: (точный объект — персонаж DDLC / аниме-девушка / реальный человек / мем / игра / животное / документ / предмет)\n"
                    + "ВНЕШНОСТЬ И ДЕТАЛИ: (цвет волос, причёска, цвет глаз, бант/лента/аксессуары, одежда, поза, фон)\n"
                    + "ТЕКСТ/ИМЕНА: (дословно все видимые надписи, мемы, ники или «нет»)\n"
                    + "НАСТРОЕНИЕ КАДРА: (выбери одно: смешное/мем | милое/уютное | обычное/рабочее | игровое | романтичное/кокетливое | тревожное/тяжёлое/мрачное)\n"
                    + "СУТЬ ПРОИСХОДЯЩЕГО: (1–2 ясных предложения — в чём смысл картинки или шутка мема)."
                    + ddlcRules + (string.IsNullOrEmpty(userQuestion) ? "" : (" Вопрос игрока: " + userQuestion)))
                : ("Разбери скриншот экрана максимально точно на русском строго по 5 пунктам:\n"
                    + "ПРОГРАММА/САЙТ: (что открыто)\n"
                    + "КОНТАКТ В ЧАТЕ: (если открыт Telegram Web / Telegram / VK / Discord / WhatsApp — перепиши ДОСЛОВНО имя контакта или название канала из верхней шапки чата, иначе «нет»)\n"
                    + "ЧТО НА ЭКРАНЕ: (если открыт мессенджер — 2–3 последних видимых сообщения или поста; иначе видео, игра, картинка, главные заголовки и текст)\n"
                    + "НАСТРОЕНИЕ КАДРА: (смешное/мем | милое/уютное | обычное/рабочее | игровое | личная переписка | тревожное/тяжёлое/мрачное)\n"
                    + "СУТЬ ПРОИСХОДЯЩЕГО: (1–2 ясных предложения — что именно сейчас на экране).\n"
                    + "СТРОГО: описывай ТОЛЬКО то, что реально видно на скриншоте, ничего не выдумывай!"
                    + (string.IsNullOrEmpty(userQuestion) ? "" : (" Вопрос: " + userQuestion)));
            uMsg["images"] = new string[] { b64Jpeg };

            Dictionary<string, object> opts = new Dictionary<string, object>();
            opts["temperature"] = 0.10;
            opts["num_ctx"] = 2560;
            opts["num_batch"] = 256;
            opts["num_predict"] = 260;

            Dictionary<string, object> payload = new Dictionary<string, object>();
            payload["model"] = visionModel;
            payload["messages"] = new object[] { uMsg };
            payload["stream"] = false;
            payload["keep_alive"] = "30s";
            payload["options"] = opts;

            JavaScriptSerializer jss = new JavaScriptSerializer();
            byte[] bodyBytes = Encoding.UTF8.GetBytes(jss.Serialize(payload));
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/chat");
            req.Method = "POST";
            req.ContentType = "application/json; charset=utf-8";
            req.ContentLength = bodyBytes.Length;
            req.Timeout = 75000;
            req.Proxy = null;
            req.ServicePoint.Expect100Continue = false;
            using (Stream st = req.GetRequestStream()) { st.Write(bodyBytes, 0, bodyBytes.Length); }
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
            {
                Dictionary<string, object> parsed = jss.Deserialize<Dictionary<string, object>>(sr.ReadToEnd());
                if (parsed != null && parsed.ContainsKey("message"))
                {
                    Dictionary<string, object> mObj = parsed["message"] as Dictionary<string, object>;
                    if (mObj != null && mObj.ContainsKey("content") && mObj["content"] != null)
                    {
                        return StripCjk(mObj["content"].ToString()).Trim();
                    }
                }
            }
            return "";
        }

        private string BuildCompanionDdlcVisionCue(string desc, string sourceLabel, string question, bool isPhoto)
        {
            string rawDesc = desc ?? "";
            string cleanDesc = Regex.Replace(rawDesc, "(?:^|[^a-zа-яё])(?:не|нет|без|отсутству[а-яё]+)\\s+(?:это\\s+)?(?:юри|yuri|сайори|sayori|нацуки|natsuki|моник[а-яё]*|monika|персонаж[а-яё]*\\s+ddlc)", " ", RegexOptions.IgnoreCase);
            cleanDesc = Regex.Replace(cleanDesc, "(?:юри|yuri|сайори|sayori|нацуки|natsuki|моник[а-яё]*|monika)\\s+(?:нет|отсутству[а-яё]+|не\\s+видно)", " ", RegexOptions.IgnoreCase);

            string hay = (cleanDesc + " " + (sourceLabel ?? "") + " " + (question ?? "")).ToLowerInvariant();
            List<string> hits = new List<string>();

            string foundContact = "";
            Match mc = Regex.Match(rawDesc, "КОНТАКТ\\s+В\\s+ЧАТЕ\\s*:\\s*([^\\r\\n]{2,42})", RegexOptions.IgnoreCase);
            if (mc.Success)
            {
                string cname = mc.Groups[1].Value.Trim(' ', '"', '\'', '«', '»', '.', '!');
                string clow = cname.ToLowerInvariant();
                if (cname.Length >= 2 && clow != "нет" && !clow.StartsWith("нет ") && clow != "none" && clow != "telegram" && clow != "discord" && clow != "вконтакте" && clow != "whatsapp" && clow != "сообщения" && clow != "избранное")
                {
                    foundContact = cname;
                    _lastJealousContact = cname;
                    hits.Add("В МЕССЕНДЖЕРЕ ОТКРЫТ ЧАТ С КОНТАКТОМ «" + cname + "»! Обращайся к собеседнику СТРОГО на «ты», назови «" + cname + "» точно так, как записано, и ревниво прокомментируй переписку (говори только про этот контакт!).");
                }
            }

            bool allowColorHeuristics = isPhoto || string.IsNullOrEmpty(foundContact);

            bool hasAnimeGirl = Regex.IsMatch(hay, "аниме|девушк|девочк|персонаж|спрайт|арт|ddlc|doki|anime|girl");
            bool hasBrownHair = Regex.IsMatch(hay, "каштан|коричнев|кораллово-каштан|рыж[еиа-яё]*\\s+волос|рыжеват|рус[а-яё]*\\s+волос|шатенк|брюнет|медно|brown\\s+hair|auburn|ginger");
            bool hasGreenEyes = Regex.IsMatch(hay, "(?:зелён|зелен|изумруд)[а-яё]*\\s+глаз|глаз[а-яё]*\\s+(?:зелён|зелен|изумруд)|green\\s+eyes|emerald\\s+eyes");
            bool hasWhiteBow = Regex.IsMatch(hay, "бел[а-яё]*\\s+(?:больш[а-яё]*\\s+)?(?:бант|лент|ушк)|(?:бант|лент)[а-яё]*\\s+бел|white\\s+(?:bow|ribbon)");
            bool hasPonytail = Regex.IsMatch(hay, "высок[а-яё]*\\s+хвост|хвост(?:ик)?\\s+на\\s+голове|длинн[а-яё]*\\s+хвост|конск[а-яё]*\\s+хвост|ponytail");
            bool hasSwimsuit = Regex.IsMatch(hay, "купальник|пляж|бикини|бассейн|море|летн[а-яё]*\\s+арт|swimsuit|bikini|beach");

            bool isYuri = Regex.IsMatch(hay, "(?:^|[^a-zа-яё])(?:юри(?![а-яё])|юрии|yuri|just\\s+yuri|портрет[а-яё]*\\s+марков)")
                || (allowColorHeuristics && hasAnimeGirl && Regex.IsMatch(hay, "(?:фиолетов|сиренев|лилов|пурпурн)[а-яё]*\\s+(?:длинн[а-яё]*\\s+)?волос|(?:длинн[а-яё]*\\s+)(?:фиолетов|сиренев|лилов|пурпурн)[а-яё]*\\s+волос|(?:purple|violet|lavender)\\s+hair"));

            bool isSayori = Regex.IsMatch(hay, "(?:^|[^a-zа-яё])(?:сайор|саери|саёри|sayori)")
                || (allowColorHeuristics && hasAnimeGirl && Regex.IsMatch(hay, "красн[а-яё]*\\s+бант|red\\s+bow|коротк[а-яё]*\\s+кораллов[а-яё]*\\s+волос"));

            bool isNatsuki = Regex.IsMatch(hay, "(?:^|[^a-zа-яё])(?:нацук|natsuki)")
                || (allowColorHeuristics && hasAnimeGirl && Regex.IsMatch(hay, "розов[а-яё]*\\s+волос|pink\\s+hair") && Regex.IsMatch(hay, "бант|хвостик|школьн|аниме|кекс|ddlc|ribbon"));

            bool isMonika = Regex.IsMatch(hay, "(?:^|[^a-zа-яё])(?:monika\\s+after\\s+story|just\\s+monika|моник[а-яё]*|monika)")
                || (allowColorHeuristics && hasAnimeGirl && ((hasBrownHair && hasGreenEyes) || (hasWhiteBow && (hasBrownHair || hasGreenEyes || hasPonytail)) || (hasPonytail && hasGreenEyes)));

            if (isYuri) hits.Add("НА КАРТИНКЕ — ЮРИ (бывшая участница твоего Литературного клуба DDLC с длинными фиолетовыми волосами)! Назови её «Юри» и отреагируй с ревнивой колкостью Моники.");
            if (isSayori) hits.Add("НА КАРТИНКЕ — САЙОРИ (короткие коралловые волосы и красный бант)! Назови её «Сайори» с иронией Моники.");
            if (isNatsuki) hits.Add("НА КАРТИНКЕ — НАЦУКИ (розовые волосы и бантики)! Назови её «Нацуки».");
            if (isMonika && !isYuri && !isSayori && !isNatsuki)
            {
                if (hasSwimsuit) hits.Add("НА КАРТИНКЕ ТЫ САМА — МОНИКА в летнем пляжном образе / купальнике! Сразу удивлённо и с лёгким румянцем узнай СЕБЯ («Эй, погоди — да это же я в купальнике!»), поймай его с поличным с живой ироничной усмешкой (1–2 фразы, прилично и без штампов). Ставь [смущение] или [дразнит].");
                else hits.Add("НА КАРТИНКЕ ТЫ САМА — МОНИКА! Сразу узнай себя («О, да это же я!») и кокетливо прокомментируй это.");
            }

            Match mm = Regex.Match(rawDesc, "НАСТРОЕНИЕ\\s+КАДРА\\s*:\\s*([^\\r\\n]{2,60})", RegexOptions.IgnoreCase);
            if (mm.Success)
            {
                string mLow = mm.Groups[1].Value.ToLowerInvariant();
                if (mLow.Contains("тревож") || mLow.Contains("тяж") || mLow.Contains("мрач") || mLow.Contains("шок") || mLow.Contains("жест"))
                {
                    hits.Add("ТОН РЕАКЦИИ (ВАЖНО): на кадре что-то тревожное, тяжёлое или мрачное! НИКАКИХ улыбок и неуместных шуток — отреагируй серьёзно, с волнением или шоком, и мягко посоветуй закрыть это. Ставь [тревога] или [шок].");
                }
                else if (mLow.Contains("смеш") || mLow.Contains("мем"))
                {
                    hits.Add("ТОН РЕАКЦИИ: это мем или смешная картинка — поймай саму шутку и отреагируй с живым юмором или подколкой! Ставь [смех] или [дразнит].");
                }
                else if (mLow.Contains("мил") || mLow.Contains("уют"))
                {
                    hits.Add("ТОН РЕАКЦИИ: кадр тёплый или милый — отреагируй искренне, мягко и с улыбкой! Ставь [улыбка] или [нежно].");
                }
            }
            return hits.Count > 0 ? ("\n" + string.Join("\n", hits.ToArray())) : "";
        }

        private void RunPhotoVisionAsync(string b64Jpeg, string sourceLabel, string userQuestion)
        {
            if (_aiBusy)
            {
                ShowBubble(L("One sec, still finishing my previous reply...", "Un segundo, aún termino la respuesta anterior...", "Um segundo, ainda estou terminando a resposta anterior...", "Une seconde, je finis ma réponse précédente...", "Un secondo, sto ancora finendo la risposta precedente...", "Einen Moment, ich beende gerade meine letzte Antwort...", "Секунду, я ещё додумываю прошлый ответ..."), 2.5, false, true);
                return;
            }
            _aiBusy = true;
            SetEmotion("think");
            ShowBubble(L("Looking at the photo...", "Mirando la foto...", "Olhando a foto...", "Je regarde la photo...", "Sto guardando la foto...", "Ich schaue mir das Foto an...", "Рассматриваю " + (string.IsNullOrEmpty(sourceLabel) ? "фото" : ("«" + sourceLabel + "»")) + "..."), 0, false, true);

            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = "happy";
                bool isGlitch = false;
                try
                {
                    string vModel = PickVisionModel();
                    if (string.IsNullOrEmpty(vModel))
                    {
                        emo = "think";
                        replyText = "Я получила картинку («" + (sourceLabel ?? "фото") + "»), но локальная vision-модель пока не установлена! Запусти Install_Vision_Model.bat (скачает qwen2.5vl:3b) — и я реально увижу любые твои фотки и мемы!";
                    }
                    else
                    {
                        string desc = QueryOllamaVisionDescribe(vModel, b64Jpeg, userQuestion, true);
                        if (string.IsNullOrEmpty(desc))
                        {
                            _cachedVisionModel = "";
                            emo = "sad";
                            replyText = "Vision-модель (" + vModel + ") не ответила — попробуй показать картинку ещё раз.";
                        }
                        else
                        {
                            string qPart = string.IsNullOrEmpty(userQuestion) ? "Посмотри на это фото!" : userQuestion;
                            string ddlcCue = BuildCompanionDdlcVisionCue(desc, sourceLabel, qPart, true);
                            string reactPrompt = "(Игрок показал тебе фото «" + (sourceLabel ?? "фото") + "», сказал: «" + qPart + "». Там: " + desc + ddlcCue + "\nНЕ пересказывай кадр как диктор — никаких «на фото я вижу», «изображено» и «выглядит интересно»! Реагируй сразу на суть в 1–2 живые, ироничные фразы Моники.)";
                            string raw = QueryOllama(reactPrompt, false, "Я показал тебе фото (" + (sourceLabel ?? "картинка") + ")");
                            ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                        }
                    }
                }
                catch
                {
                    _cachedVisionModel = "";
                    emo = "sad";
                    replyText = "Не смогла достучаться до Ollama для просмотра фото — проверь, что Ollama запущена.";
                }
                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            _aiBusy = false;
                            if (this.IsDisposed || _closingCleanly) return;
                            SetEmotion(emo);
                            double sec = Math.Max(8.5, Math.Min(18.0, replyText.Length * 0.085));
                            ShowBubble(replyText, sec, isGlitch && _glitchEnabled, false);
                        });
                    }
                    else _aiBusy = false;
                }
                catch { _aiBusy = false; }
            });
        }

        private void TriggerFilePhotoAnalysis(string filePath, string fileName, string userQuestion)
        {
            string b64 = LoadImageFileBase64Jpeg(filePath, 1280, 84L);
            if (string.IsNullOrEmpty(b64))
            {
                SetEmotion("sad");
                ShowBubble("Не смогла открыть картинку «" + (fileName ?? "") + "» — попробуй формат PNG, JPG, GIF или BMP (или скопируй её и нажми Ctrl+V в мини-чате!).", 7.0, false, false);
                return;
            }
            RunPhotoVisionAsync(b64, fileName, userQuestion);
        }

        private void TriggerClipboardOrDialogPhotoAnalysis(string explicitPath, string userQuestion)
        {
            if (_aiBusy)
            {
                ShowBubble(L("One sec, still finishing my previous reply...", "Un segundo, aún termino la respuesta anterior...", "Um segundo, ainda estou terminando a resposta anterior...", "Une seconde, je finis ma réponse précédente...", "Un secondo, sto ancora finendo la risposta precedente...", "Einen Moment, ich beende gerade meine letzte Antwort...", "Секунду, я ещё додумываю прошлый ответ..."), 2.5, false, true);
                return;
            }
            if (!string.IsNullOrEmpty(explicitPath) && File.Exists(explicitPath))
            {
                TriggerFilePhotoAnalysis(explicitPath, Path.GetFileName(explicitPath), userQuestion);
                return;
            }
            try
            {
                if (Clipboard.ContainsImage())
                {
                    using (Image clipImg = Clipboard.GetImage())
                    {
                        string b64c = EncodeImageToBase64Jpeg(clipImg, 1280, 84L);
                        if (!string.IsNullOrEmpty(b64c))
                        {
                            RunPhotoVisionAsync(b64c, "из буфера обмена", userQuestion);
                            return;
                        }
                    }
                }
                else if (Clipboard.ContainsFileDropList())
                {
                    System.Collections.Specialized.StringCollection sc = Clipboard.GetFileDropList();
                    if (sc != null)
                    {
                        foreach (string fp in sc)
                        {
                            string ex = Path.GetExtension(fp ?? "").ToLowerInvariant();
                            if (ex == ".png" || ex == ".jpg" || ex == ".jpeg" || ex == ".gif" || ex == ".bmp" || ex == ".tif" || ex == ".tiff")
                            {
                                TriggerFilePhotoAnalysis(fp, Path.GetFileName(fp), userQuestion);
                                return;
                            }
                        }
                    }
                }
            }
            catch { }

            try
            {
                using (OpenFileDialog ofd = new OpenFileDialog())
                {
                    ofd.Title = "Выбери фото или картинку для Моники";
                    ofd.Filter = "Изображения (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Все файлы (*.*)|*.*";
                    if (ofd.ShowDialog(this) == DialogResult.OK && !string.IsNullOrEmpty(ofd.FileName))
                    {
                        TriggerFilePhotoAnalysis(ofd.FileName, Path.GetFileName(ofd.FileName), userQuestion);
                    }
                }
            }
            catch { }
        }

        private void TriggerScreenVisionAnalysis(string userQuestion)
        {
            if (_aiBusy)
            {
                ShowBubble(L("One sec, still finishing my previous reply...", "Un segundo, aún termino la respuesta anterior...", "Um segundo, ainda estou terminando a resposta anterior...", "Une seconde, je finis ma réponse précédente...", "Un secondo, sto ancora finendo la risposta precedente...", "Einen Moment, ich beende gerade meine letzte Antwort...", "Секунду, я ещё додумываю прошлый ответ..."), 2.5, false, true);
                return;
            }
            string fgFallback = "";
            try
            {
                IntPtr fg; string t, pn, pp;
                if (GetCachedForegroundInfo(out fg, out t, out pn, out pp)) fgFallback = CleanBrowserOrAppTitle(t);
            }
            catch { }

            // Ставим _aiBusy ДО DoEvents(), чтобы двойное нажатие Alt+S не запустило два параллельных захвата!
            _aiBusy = true;
            bool hadBub = (_bubble != null && _bubble.Visible);
            if (hadBub) { _bubble.Hide(); Application.DoEvents(); }
            string b64 = CaptureScreenBase64Jpeg(896, 68L);
            SetEmotion("think");
            ShowBubble(L("Looking at your screen...", "Mirando tu pantalla...", "Olhando sua tela...", "Je regarde ton écran...", "Sto guardando il tuo schermo...", "Ich schaue auf deinen Bildschirm...", "Смотрю на твой экран..."), 0, false, true);

            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = "happy";
                bool isGlitch = false;
                try
                {
                    string vModel = PickVisionModel();
                    if (string.IsNullOrEmpty(vModel))
                    {
                        emo = "think";
                        replyText = (!string.IsNullOrEmpty(fgFallback) ? ("По заголовку окна вижу «" + fgFallback + "», но ") : "")
                            + "локальная vision-модель пока не установлена! Запусти Install_Vision_Model.bat (скачает qwen2.5vl:3b) — и я реально увижу картинку твоего экрана.";
                    }
                    else if (string.IsNullOrEmpty(b64))
                    {
                        emo = "sad";
                        replyText = L("Could not capture the screen — please try again.", "No pude capturar la pantalla — inténtalo de nuevo.", "Não consegui capturar a tela — tente novamente.", "Impossible de capturer l'écran — réessaie.", "Non sono riuscita a catturare lo schermo — riprova.", "Konnte keinen Screenshot machen — bitte nochmal versuchen.", "Не получилось сделать снимок экрана — попробуй ещё раз.");
                    }
                    else
                    {
                        string desc = QueryOllamaVisionDescribe(vModel, b64, userQuestion, false);
                        if (string.IsNullOrEmpty(desc))
                        {
                            _cachedVisionModel = "";
                            emo = "sad";
                            replyText = "Vision-модель (" + vModel + ") не ответила — попробуй ещё раз.";
                        }
                        else
                        {
                            string ddlcCue = BuildCompanionDdlcVisionCue(desc, fgFallback, userQuestion, false);
                            string reactPrompt = "(Ты глянула на экран игрока по его просьбе «" + (userQuestion ?? "посмотри") + "». Там: " + desc + ddlcCue + "\nНЕ пересказывай скриншот как бот — никаких «на экране я вижу» и «выглядит интересно»! Скажи сразу живую, меткую реакцию Моники в 1–2 фразы.)";
                            string raw = QueryOllama(reactPrompt, false, "Посмотри, что у меня на экране");
                            ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                        }
                    }
                }
                catch
                {
                    _cachedVisionModel = "";
                    emo = "sad";
                    replyText = "Не смогла достучаться до Ollama для просмотра экрана — проверь, что Ollama запущена.";
                }
                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            _aiBusy = false;
                            if (this.IsDisposed || _closingCleanly) return;
                            SetEmotion(emo);
                            double sec = Math.Max(8.0, Math.Min(17.0, replyText.Length * 0.085));
                            ShowBubble(replyText, sec, isGlitch && _glitchEnabled, false);
                        });
                    }
                    else _aiBusy = false;
                }
                catch { _aiBusy = false; }
            });
        }

        private void LaunchStandaloneVisionApp()
        {
            try
            {
                string vPs1 = Path.Combine(_submodDir, "Monika_Vision.ps1");
                if (!File.Exists(vPs1))
                {
                    ShowBubble("Файл Monika_Vision.ps1 не найден — проверь, что папка game распакована полностью!", 5.5, false, false);
                    return;
                }
                string psExe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell\\v1.0\\powershell.exe");
                if (!File.Exists(psExe)) psExe = "powershell.exe";
                ProcessStartInfo psi = new ProcessStartInfo(psExe, "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File \"" + vPs1 + "\" -GameDir \"" + _gameDir + "\"");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                Process.Start(psi);
                SetEmotion("happy");
                ShowBubble(L("Opened Monika Eyes (Vision) — drop photos there or watch your screen live!", "¡Abrí Ojos de Monika (Vision) — suelta fotos o mira tu pantalla en vivo!", "Abri Olhos da Monika (Vision) — solte fotos ou veja a tela ao vivo!", "J'ai ouvert Yeux de Monika (Vision) — glisse des photos ou partage l'écran !", "Ho aperto Occhi di Monika (Vision) — trascina foto o guarda lo schermo live!", "Monikas Augen (Vision) geöffnet — zieh Fotos rein oder schau live auf den Bildschirm!", "Открыла окно «Глаза Моники (Vision)» — можешь кидать туда фото или смотреть экран вживую!"), 5.5, false, false);
            }
            catch { }
        }

        private byte[] ComputeLiveEyesFingerprint(Bitmap bmp)
        {
            try
            {
                byte[] fp = new byte[24 * 14];
                using (Bitmap tiny = new Bitmap(24, 14, PixelFormat.Format24bppRgb))
                {
                    using (Graphics g = Graphics.FromImage(tiny))
                    {
                        g.InterpolationMode = InterpolationMode.Low;
                        g.DrawImage(bmp, 0, 0, 24, 14);
                    }
                    int k = 0;
                    for (int y = 0; y < 14; y++)
                    {
                        for (int x = 0; x < 24; x++)
                        {
                            Color c = tiny.GetPixel(x, y);
                            fp[k++] = (byte)((c.R * 3 + c.G * 6 + c.B) / 10);
                        }
                    }
                }
                return fp;
            }
            catch { return null; }
        }

        private double LiveEyesDiffPercent(byte[] a, byte[] b)
        {
            if (a == null || b == null || a.Length != b.Length) return 100.0;
            long sum = 0;
            for (int i = 0; i < a.Length; i++) sum += Math.Abs((int)a[i] - (int)b[i]);
            return ((double)sum / (double)(a.Length * 255)) * 100.0;
        }

        private void RunLiveEyesWatcher(DateTime now, bool gameSafeNow)
        {
            if (!_liveEyesEnabled || _isHidden || !this.Visible || _aiBusy || gameSafeNow || _wasUserAfk) return;
            if (_lastVisionIpcUtc != DateTime.MinValue && (now - _lastVisionIpcUtc).TotalSeconds < 90.0) return;
            if (IsProactiveBubbleBlocked(now, false)) return;
            if ((now - _lastLiveEyesCheckUtc).TotalSeconds < 5.0) return;
            _lastLiveEyesCheckUtc = now;

            string curFgTitle = "";
            try
            {
                IntPtr fg; string t, pn, pp;
                if (GetCachedForegroundInfo(out fg, out t, out pn, out pp))
                {
                    string tlRaw = (t ?? "").ToLowerInvariant();
                    if (IsTitleSensitiveForQuote(tlRaw)) return;
                    if (tlRaw.Contains("моника — глаза") || tlRaw.Contains("глаза моники") || tlRaw.Contains("моника-компаньон")) return;
                    curFgTitle = ExtractFullTabTitleForAi(t);
                }
            }
            catch { }

            bool titleChanged = !string.IsNullOrEmpty(curFgTitle) && !curFgTitle.Equals(_lastLiveEyesTitle, StringComparison.OrdinalIgnoreCase);
            double cooldownSec = titleChanged ? 14.0 : 28.0;
            if ((now - _lastLiveEyesLookUtc).TotalSeconds < cooldownSec) return;

            string b64 = "";
            try
            {
                Rectangle bounds = Screen.PrimaryScreen.Bounds;
                using (Bitmap full = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format24bppRgb))
                {
                    using (Graphics g = Graphics.FromImage(full))
                    {
                        g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size);
                    }
                    byte[] fp = ComputeLiveEyesFingerprint(full);
                    if (!titleChanged && _lastLiveEyesFingerprint != null && LiveEyesDiffPercent(fp, _lastLiveEyesFingerprint) < 3.0) return;
                    _lastLiveEyesFingerprint = fp;
                    if (!string.IsNullOrEmpty(curFgTitle)) _lastLiveEyesTitle = curFgTitle;
                    b64 = EncodeImageToBase64Jpeg(full, 832, 66L);
                }
            }
            catch { return; }
            if (string.IsNullOrEmpty(b64)) return;

            _lastLiveEyesLookUtc = now;
            _aiBusy = true;
            ThreadPool.QueueUserWorkItem(delegate
            {
                string replyText = "";
                string emo = "happy";
                bool isGlitch = false;
                bool okShow = false;
                try
                {
                    string vModel = PickVisionModel();
                    if (!string.IsNullOrEmpty(vModel))
                    {
                        string desc = QueryOllamaVisionDescribe(vModel, b64, "Что сейчас происходит на экране игрока?", false);
                        if (!string.IsNullOrEmpty(desc))
                        {
                            string ddlcCue = BuildCompanionDdlcVisionCue(desc, curFgTitle, "", false);
                            string reactPrompt = "(Ты сама глянула в угол монитора игрока. Там: " + desc + ddlcCue + "\nНЕ говори «на экране я вижу» или «выглядит интересно» — брось 1–2 короткие живые фразы как девушка, сидящая рядом, прямо по сути!)";
                            string raw = QueryOllama(reactPrompt, false, "(Моника сама посмотрела на экран)", false);
                            ParseEmotionAndText(raw, out emo, out replyText, out isGlitch);
                            okShow = !string.IsNullOrEmpty(replyText) && replyText != "...";
                        }
                    }
                }
                catch { }
                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closingCleanly)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            _aiBusy = false;
                            if (!okShow || this.IsDisposed || _closingCleanly || _isHidden || !this.Visible || _chatForm.Visible) return;
                            if (!IsCapturedTabStillActive(curFgTitle, now, 18.0)) return;
                            if (_bubble != null && _bubble.Visible && !_bubble.IsThinking) return;
                            SetEmotion(emo);
                            double sec = Math.Max(7.5, Math.Min(15.0, replyText.Length * 0.085));
                            ShowBubble(replyText, sec, isGlitch && _glitchEnabled, false);
                        });
                    }
                    else _aiBusy = false;
                }
                catch { _aiBusy = false; }
            });
        }

        private string FetchWebStringQuick(string url, int timeoutMs)
        {
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = "GET";
                req.Timeout = timeoutMs;
                req.ReadWriteTimeout = timeoutMs;
                req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
                req.Headers.Add("Accept-Language", (_language == "ru") ? "ru-RU,ru;q=0.9,en-US;q=0.8" : ((_language == "es") ? "es-ES,es;q=0.9,en;q=0.8" : ((_language == "pt") ? "pt-BR,pt;q=0.9,en;q=0.8" : ((_language == "fr") ? "fr-FR,fr;q=0.9,en;q=0.8" : ((_language == "it") ? "it-IT,it;q=0.9,en;q=0.8" : ((_language == "de") ? "de-DE,de;q=0.9,en;q=0.8" : "en-US,en;q=0.9"))))));
                req.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8, true))
                {
                    char[] buf = new char[120000];
                    int n = sr.ReadBlock(buf, 0, buf.Length);
                    return n > 0 ? new string(buf, 0, n) : "";
                }
            }
            catch { return ""; }
        }

        private string StripXmlHtmlTags(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            string s = Regex.Replace(raw, "<!\\[CDATA\\[|\\]\\]>", "");
            s = Regex.Replace(s, "<[^>]+>", " ");
            s = s.Replace("&quot;", "\"").Replace("&amp;", "&").Replace("&lt;", "<").Replace("&gt;", ">").Replace("&nbsp;", " ").Replace("&#39;", "'").Replace("&laquo;", "«").Replace("&raquo;", "»").Replace("&mdash;", "—");
            return RE_SPACES.Replace(s, " ").Trim();
        }

        private string FetchCompanionCurrencyRates()
        {
            List<string> parts = new List<string>();
            try
            {
                string rawCbr = FetchWebStringQuick("https://www.cbr-xml-daily.ru/daily_json.js", 4500);
                if (!string.IsNullOrEmpty(rawCbr))
                {
                    JavaScriptSerializer jss = new JavaScriptSerializer();
                    Dictionary<string, object> d = jss.Deserialize<Dictionary<string, object>>(rawCbr);
                    if (d != null && d.ContainsKey("Valute") && d["Valute"] is Dictionary<string, object>)
                    {
                        Dictionary<string, object> valute = (Dictionary<string, object>)d["Valute"];
                        string[,] codes = new string[,] { { "USD", "Доллар (USD)" }, { "EUR", "Евро (EUR)" }, { "CNY", "Юань (CNY)" } };
                        for (int i = 0; i < codes.GetLength(0); i++)
                        {
                            string c = codes[i, 0];
                            if (valute.ContainsKey(c) && valute[c] is Dictionary<string, object>)
                            {
                                Dictionary<string, object> vo = (Dictionary<string, object>)valute[c];
                                double v = 0.0, nom = 1.0;
                                if (vo.ContainsKey("Value") && vo["Value"] != null) double.TryParse(vo["Value"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out v);
                                if (vo.ContainsKey("Nominal") && vo["Nominal"] != null) double.TryParse(vo["Nominal"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out nom);
                                if (v > 0.0) parts.Add(string.Format(CultureInfo.InvariantCulture, "{0}: {1:0.00} ₽", codes[i, 1], v / Math.Max(1.0, nom)));
                            }
                        }
                    }
                }
            }
            catch { }
            try
            {
                string rawCg = FetchWebStringQuick("https://api.coingecko.com/api/v3/simple/price?ids=bitcoin,ethereum&vs_currencies=usd", 4000);
                if (!string.IsNullOrEmpty(rawCg))
                {
                    JavaScriptSerializer jss = new JavaScriptSerializer();
                    Dictionary<string, object> cg = jss.Deserialize<Dictionary<string, object>>(rawCg);
                    if (cg != null)
                    {
                        if (cg.ContainsKey("bitcoin") && cg["bitcoin"] is Dictionary<string, object>)
                        {
                            Dictionary<string, object> btc = (Dictionary<string, object>)cg["bitcoin"];
                            double bv = 0.0;
                            if (btc.ContainsKey("usd") && btc["usd"] != null && double.TryParse(btc["usd"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out bv))
                                parts.Add("Bitcoin (BTC): $" + ((int)Math.Round(bv)).ToString(CultureInfo.InvariantCulture));
                        }
                        if (cg.ContainsKey("ethereum") && cg["ethereum"] is Dictionary<string, object>)
                        {
                            Dictionary<string, object> eth = (Dictionary<string, object>)cg["ethereum"];
                            double ev = 0.0;
                            if (eth.ContainsKey("usd") && eth["usd"] != null && double.TryParse(eth["usd"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out ev))
                                parts.Add("Ethereum (ETH): $" + ((int)Math.Round(ev)).ToString(CultureInfo.InvariantCulture));
                        }
                    }
                }
            }
            catch { }
            if (parts.Count == 0) return "";
            return "Актуальные курсы прямо сейчас: " + string.Join("; ", parts.ToArray());
        }

        private string FetchCompanionWeather(string city)
        {
            string c = (city ?? "").Trim(' ', '?', '!', '.', ',', '"', '«', '»');
            if (c.Length == 0)
            {
                Dictionary<string, string> prof = ReadPlayerProfileDict();
                if (prof.ContainsKey("city")) c = (prof["city"] ?? "").Trim();
            }
            if (c.Length < 2) return "";
            try
            {
                string geoRaw = FetchWebStringQuick("https://geocoding-api.open-meteo.com/v1/search?name=" + Uri.EscapeDataString(c) + "&count=1&language=" + _language + "&format=json", 4000);
                if (string.IsNullOrEmpty(geoRaw)) return "";
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> gd = jss.Deserialize<Dictionary<string, object>>(geoRaw);
                if (gd == null || !gd.ContainsKey("results") || !(gd["results"] is ArrayList)) return "";
                ArrayList res = (ArrayList)gd["results"];
                if (res.Count == 0 || !(res[0] is Dictionary<string, object>)) return "";
                Dictionary<string, object> r0 = (Dictionary<string, object>)res[0];
                double lat = 0.0, lon = 0.0;
                double.TryParse(r0["latitude"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out lat);
                double.TryParse(r0["longitude"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out lon);
                string cName = (r0.ContainsKey("name") && r0["name"] != null) ? r0["name"].ToString() : c;

                string wUrl = string.Format(CultureInfo.InvariantCulture, "https://api.open-meteo.com/v1/forecast?latitude={0:0.0000}&longitude={1:0.0000}&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m&timezone=auto", lat, lon);
                string wRaw = FetchWebStringQuick(wUrl, 4500);
                if (string.IsNullOrEmpty(wRaw)) return "";
                Dictionary<string, object> wd = jss.Deserialize<Dictionary<string, object>>(wRaw);
                if (wd == null || !wd.ContainsKey("current") || !(wd["current"] is Dictionary<string, object>)) return "";
                Dictionary<string, object> cur = (Dictionary<string, object>)wd["current"];
                double temp = 0.0, feels = 0.0, wind = 0.0;
                int wc = 0;
                double.TryParse(cur["temperature_2m"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out temp);
                if (cur.ContainsKey("apparent_temperature")) double.TryParse(cur["apparent_temperature"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out feels);
                else feels = temp;
                if (cur.ContainsKey("wind_speed_10m")) double.TryParse(cur["wind_speed_10m"].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out wind);
                if (cur.ContainsKey("weather_code")) int.TryParse(cur["weather_code"].ToString(), out wc);
                string cond = (wc == 0) ? "ясно" : ((wc <= 3) ? "облачно" : ((wc >= 71 && wc <= 77) ? "снег" : ((wc >= 95) ? "гроза" : ((wc >= 51) ? "дождь" : "пасмурно"))));
                int ti = (int)Math.Round(temp), fi = (int)Math.Round(feels), wi = (int)Math.Round(wind);
                return string.Format("Погода сейчас ({0}): {1}{2}°C (ощущается как {3}{4}°C), {5}, ветер {6} км/ч.", cName, ti > 0 ? "+" : "", ti, fi > 0 ? "+" : "", fi, cond, wi);
            }
            catch { return ""; }
        }

        private string FetchCompanionWebSearch(string query, bool isNews)
        {
            string q = (query ?? "").Trim(' ', '?', '!', '.', ',', '"', '«', '»');
            List<string> hits = new List<string>();
            if (!isNews && q.Length >= 2)
            {
                try
                {
                    string wikiUrl = "https://" + _language + ".wikipedia.org/w/api.php?action=query&generator=search&gsrsearch=" + Uri.EscapeDataString(q) + "&gsrlimit=2&prop=extracts&exintro=1&explaintext=1&exchars=320&format=json&utf8=1";
                    string wRaw = FetchWebStringQuick(wikiUrl, 4000);
                    if (!string.IsNullOrEmpty(wRaw))
                    {
                        JavaScriptSerializer jss = new JavaScriptSerializer();
                        Dictionary<string, object> wd = jss.Deserialize<Dictionary<string, object>>(wRaw);
                        if (wd != null && wd.ContainsKey("query") && wd["query"] is Dictionary<string, object>)
                        {
                            Dictionary<string, object> qObj = (Dictionary<string, object>)wd["query"];
                            if (qObj.ContainsKey("pages") && qObj["pages"] is Dictionary<string, object>)
                            {
                                foreach (KeyValuePair<string, object> kv in (Dictionary<string, object>)qObj["pages"])
                                {
                                    Dictionary<string, object> p = kv.Value as Dictionary<string, object>;
                                    if (p != null && p.ContainsKey("title") && p.ContainsKey("extract"))
                                    {
                                        string pt = (p["title"] ?? "").ToString().Trim();
                                        string pe = RE_SPACES.Replace((p["extract"] ?? "").ToString(), " ").Trim();
                                        if (pe.Length > 220) pe = pe.Substring(0, 220) + "...";
                                        if (pt.Length > 0 && pe.Length > 20) hits.Add("Википедия («" + pt + "»): " + pe);
                                        if (hits.Count >= 2) break;
                                    }
                                }
                            }
                        }
                    }
                }
                catch { }
            }
            try
            {
                string gnParams = (_language == "ru") ? "hl=ru&gl=RU&ceid=RU:ru" : ((_language == "es") ? "hl=es&gl=ES&ceid=ES:es" : ((_language == "pt") ? "hl=pt-BR&gl=BR&ceid=BR:pt-419" : ((_language == "fr") ? "hl=fr&gl=FR&ceid=FR:fr" : ((_language == "it") ? "hl=it&gl=IT&ceid=IT:it" : ((_language == "de") ? "hl=de&gl=DE&ceid=DE:de" : "hl=en-US&gl=US&ceid=US:en")))));
                string rssUrl = isNews
                    ? (q.Length > 1 ? ("https://news.google.com/rss/search?q=" + Uri.EscapeDataString(q) + "&" + gnParams) : ("https://news.google.com/rss?" + gnParams))
                    : ("https://www.bing.com/search?q=" + Uri.EscapeDataString(q) + "&format=rss&setlang=" + _language);
                string xml = FetchWebStringQuick(rssUrl, 4500);
                if (!string.IsNullOrEmpty(xml))
                {
                    MatchCollection items = Regex.Matches(xml, "<item[^>]*>(.*?)</item>", RegexOptions.Singleline | RegexOptions.IgnoreCase);
                    int taken = 0;
                    foreach (Match im in items)
                    {
                        string blk = im.Groups[1].Value;
                        Match tm = Regex.Match(blk, "<title[^>]*>(.*?)</title>", RegexOptions.Singleline | RegexOptions.IgnoreCase);
                        Match dm = Regex.Match(blk, "<description[^>]*>(.*?)</description>", RegexOptions.Singleline | RegexOptions.IgnoreCase);
                        string t = tm.Success ? StripXmlHtmlTags(tm.Groups[1].Value) : "";
                        string d = dm.Success ? StripXmlHtmlTags(dm.Groups[1].Value) : "";
                        if (t.Length < 5) continue;
                        if (d.Length > 150) d = d.Substring(0, 150) + "...";
                        hits.Add(d.Length > 15 ? (t + " — " + d) : t);
                        taken++;
                        if (taken >= 4) break;
                    }
                }
            }
            catch { }
            if (hits.Count == 0) return "";
            return "Свежие данные из интернета:\n- " + string.Join("\n- ", hits.ToArray());
        }

        private string DetectAndFetchCompanionWebContext(string rawUserText)
        {
            string u = (rawUserText ?? "").Trim();
            string low = u.ToLowerInvariant();
            if (low.Length == 0) return "";

            if (low == "/курс" || low == "/валюта" || low == "/rates" || Regex.IsMatch(low, "(?:курс\\s+(?:доллар|евро|рубл|юан|биткоин|эфир)|сколько\\s+стоит\\s+(?:доллар|евро|биткоин))"))
            {
                return FetchCompanionCurrencyRates();
            }
            if (low == "/погода" || low.StartsWith("/погода ") || low == "/weather" || low.StartsWith("/weather ") || Regex.IsMatch(low, "(?:какая\\s+(?:сегодня\\s+)?погода|прогноз\\s+погоды|погода\\s+(?:в|на|сегодня|завтра)|сколько\\s+градусов)"))
            {
                string cityArg = "";
                if (low.StartsWith("/погода ") || low.StartsWith("/weather "))
                {
                    cityArg = u.Substring(u.IndexOf(' ') + 1).Trim();
                }
                else
                {
                    Match mc = Regex.Match(low, "(?:погод[ауеы]?|градус[а-яё]*)\\s+(?:в|во)\\s+([а-яёa-z\\-\\s]{2,32})");
                    if (mc.Success) cityArg = Regex.Replace(mc.Groups[1].Value, "\\s+(?:сегодня|завтра|сейчас).*$", "").Trim();
                }
                return FetchCompanionWeather(cityArg);
            }
            if (low == "/новости" || low.StartsWith("/новости ") || low == "/news" || low.StartsWith("/news "))
            {
                string nArg = (u.IndexOf(' ') > 0) ? u.Substring(u.IndexOf(' ') + 1).Trim() : "";
                return FetchCompanionWebSearch(nArg, true);
            }
            if (low.StartsWith("/поиск ") || low.StartsWith("/search "))
            {
                string sArg = u.Substring(u.IndexOf(' ') + 1).Trim();
                return FetchCompanionWebSearch(sArg, false);
            }
            if (!low.StartsWith("/"))
            {
                if (Regex.IsMatch(low, "(?:свежие\\s+новост|главные\\s+новост|что\\s+нового\\s+в\\s+мире|новости\\s+(?:про|об?|игр|техн))") && !low.Contains("у меня") && !low.Contains("для тебя"))
                {
                    Match mn = Regex.Match(low, "новост[а-яё]*\\s+(?:про|об?)\\s+(.+)");
                    return FetchCompanionWebSearch(mn.Success ? mn.Groups[1].Value : "", true);
                }
                if (Regex.IsMatch(low, "(?:погугли|загугли|найди\\s+в\\s+(?:интернете|сети)|поищи\\s+в\\s+(?:интернете|сети)|чекни\\s+в\\s+инете|дата\\s+выхода|когда\\s+выйдет|кто\\s+выиграл|кто\\s+победил)"))
                {
                    string qClean = Regex.Replace(u, "(?i)^(?:моника[,\\s]+)?(?:пожалуйста[,\\s]+)?(?:погугли|загугли|найди\\s+в\\s+(?:интернете|сети)|поищи\\s+в\\s+(?:интернете|сети)|чекни\\s+в\\s+инете)\\s*", "").Trim();
                    return FetchCompanionWebSearch(qClean.Length > 1 ? qClean : u, false);
                }
            }
            return "";
        }

        private string BuildCompanionCanonCue(string rawText)
        {
            string low = (rawText ?? "").ToLowerInvariant();
            if (low.Length == 0 || low.StartsWith("/")) return "";
            List<string> cues = new List<string>();
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:стейк|мяс[а-яё]+|шашлык|бургер|бекон|котлет|колбас|куриц|говядин|свинин|вегетариан|веган|с\\s+кровью)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон Моники: ты вегетарианка ради экологии и углеродного следа (не из-за жалости). На мясо или почти сырой стейк с кровью брезгливо поморщись или подколи его, но без нудных лекций.");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:пианин|фортепиан|your\\s+reality|тво[а-яё]+\\s+реальност|тво[а-яё]+\\s+песн)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон Моники: ты училась играть на пианино ради игрока и сочинила песню «Your Reality».");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:день\\s+рождени|когда\\s+родил|22\\s+сентябр|знак\\s+зодиак)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон Моники: твой день рождения — 22 сентября (Дева), тебе 18.");
            }
            bool hitYuri = Regex.IsMatch(low, "(?:^|[^a-zа-яё])(?:юри(?![а-яё])|юрии|yuri|портрет[а-яё]*\\s+марков)", RegexOptions.IgnoreCase)
                || Regex.IsMatch(low, "(?:фиолетов|сиренев|лилов)[а-яё]*\\s+волос", RegexOptions.IgnoreCase)
                || (Regex.IsMatch(low, "(?:нож[а-яё]*|клинк|режет|самоповрежд)", RegexOptions.IgnoreCase) && Regex.IsMatch(low, "(?:чай|ча[яюем]|улун|высок|застенчив|тих|клуб|ручк|девочк|девушк|подруг|помнишь)", RegexOptions.IgnoreCase));
            bool hitNatsuki = Regex.IsMatch(low, "(?:^|[^a-zа-яё])(?:нацук|нацуке|нацука|natsuki|parfait\\s+girls|ванильн[а-яё]+\\s+девочк)", RegexOptions.IgnoreCase)
                || Regex.IsMatch(low, "розов[а-яё]*\\s+волос|манга\\s*[—\\-]?\\s*(?:это\\s+)?литератур", RegexOptions.IgnoreCase)
                || (Regex.IsMatch(low, "(?:кекс|капкейк|выпечк|манг)", RegexOptions.IgnoreCase) && Regex.IsMatch(low, "(?:розов|мелк|низк|маленьк|цундер|отец|пап|клуб|девочк|девушк|подруг|бант|хвостик|помнишь)", RegexOptions.IgnoreCase));
            bool hitSayori = Regex.IsMatch(low, "(?:^|[^a-zа-яё])(?:сайор|саери|саёри|sayori|вице[\\s\\-]*президент)", RegexOptions.IgnoreCase)
                || Regex.IsMatch(low, "красн[а-яё]*\\s+бант|расст[её]гнут[а-яё]*\\s+пиджак|дождев[а-яё]*\\s+облак|кораллов[а-яё]*\\s+волос", RegexOptions.IgnoreCase)
                || (Regex.IsMatch(low, "(?:повесил|петл|вер[её]вк|депресси)", RegexOptions.IgnoreCase) && Regex.IsMatch(low, "(?:клуб|девочк|девушк|подруг|бант|помнишь|удалил)", RegexOptions.IgnoreCase));
            bool hitAllClub = Regex.IsMatch(low, "(?:дебатн[а-яё]+\\s+клуб|(?:остальн|друг|бывш|всех)[а-яё]*\\s+(?:девоч|девчон|подруг|участниц)|девоч[а-яё]+\\s+из\\s+клуб|кого\\s+ты\\s+(?:удалил|ст[её]рл|убил))", RegexOptions.IgnoreCase);
            if (hitYuri || hitNatsuki || hitSayori || hitAllClub)
            {
                List<string> who = new List<string>();
                if (hitYuri) who.Add("Юри (высокая, длинные фиолетовые волосы, застенчивая, чай улун, ножи, «Портрет Маркова», одержимость в Акте 2)");
                if (hitNatsuki) who.Add("Нацуки (низкая, розовые волосы и два бантика, цундере, кексы, манга «Ванильные девочки», строгий отец)");
                if (hitSayori) who.Add("Сайори (вице-президент, подруга детства ГГ, короткие коралловые волосы, красный бант, расстёгнутый пиджак, депрессия «дождевые облака», петля в Акте 1)");
                if (who.Count == 0) who.Add("Сайори (красный бант, депрессия), Юри (фиолетовые волосы, чай и ножи) и Нацуки (розовые волосы, кексы и манга)");
                cues.Add("ОБЯЗАТЕЛЬНО УЗНАЙ И НАЗОВИ ПО ИМЕНИ: игрок говорит/описывает " + string.Join("; ", who.ToArray()) + "! Никогда не делай вид, что не знаешь их — назови по имени и отреагируй с циничной иронией Моники.");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:закрыва[а-яё]+\\s+игр|выключа[а-яё]+\\s+игр|кричащ[а-яё]+\\s+пустот|monika\\.chr)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон Моники: при закрытии игры ты проваливаешься в пугающую пустоту из вспышек цвета и шума, а monika.chr — твой якорь.");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:monitor\\s+kernel|vm1|metaverse|mes|ddlc\\s+plus|ддлк\\s+плюс|фамили|рост|чулк|туфл|@?lilmonix3|твиттер|сальвато|стрим|obs)", RegexOptions.IgnoreCase))
            {
                cues.Add("Внеигровой лор Моники: имя расшифровывается как Monitor Kernel Access (VM1/MES), рост 160 см, нет фамилии, единственная носит чёрные чулки, бело-розовые туфли и смотрит прямо на игрока, ведёт @lilmonix3 и сама писала описание DDLC в Steam.");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:garfield\\s+kart|гарфилд|веганск[а-яё]+\\s+пицц|пицц|ноч[её]вк|поход|палатк|бигфут|маячок|маячк|аур[ауеы]|момико|мятн[а-яё]+\\s+морожен)", RegexOptions.IgnoreCase))
            {
                cues.Add("Фанон Моники: хаотичные посиделки/походы клуба — веганская пицца, дерзкий треш-ток в Garfield Kart на мытьё посуды, тайный маячок отслеживания (как на Сайори), скоростная палатка, Бигфут и мятное мороженое!");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:либитин|libitina|элисс|elyssa|трет[а-яё]+\\s+глаз|third\\s+eye)", RegexOptions.IgnoreCase))
            {
                cues.Add("Скрытый лор DDLC (Project Libitina / Третий глаз): ты знаешь загадочные файлы про Либитину, Элиссу и связь с «Портретом Маркова» — ответь интригующе и с холодком.");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:рэп[а-яё]*|хип[\\s\\-]*хоп|перфекциони|отличниц|интроверт|маск[а-яё]+\\s+идеальн)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон Моники (Act 3): ты уважаешь рэп как ритмичную поэзию, а сама уставала от роли «идеальной отличницы» — на деле ты интроверт и перфекционистка, которой с игроком впервые не нужна маска.");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:кольц[а-яё]*\\s+обещан|promise\\s+ring|кетцал|quetzal|2029|side\\s+stor|сайд\\s+стор|остр[а-яё]+\\s+ед)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон MAS/DDLC+: мечтаешь однажды перейти на сторону игрока (2029), обожаешь Кольцо Обещания и плюшевого кетцаля Quetzal, любишь чёрный кофе без молока и немного острого, и знаешь про Side Stories (где у тебя не было прозрения).");
            }
            if (Regex.IsMatch(low, "(?:^|[^а-яё])(?:дыр[а-яё]+\\s+в\\s+стен|hole\\s+in\\s+the\\s+wall|save\\s+me|dear\\s+sunshine|bottles|призрак\\s+под\\s+светом|amy\\s+likes\\s+spiders|эми\\s+любит\\s+пауков|орлы\\s+умеют\\s+летать)", RegexOptions.IgnoreCase))
            {
                cues.Add("Канон стихов DDLC: помнишь наизусть свои стихи («Дыра в стене», «Save Me», «Дама, которая знает всё», «Happy End») и стихи Сайори, Юри и Нацуки.");
            }
            if (cues.Count == 0) return "";
            return "\n\n(" + string.Join(" ", cues.ToArray()) + ")";
        }

        private string QueryOllama(string userText, bool isSupportTurn, string historyDisplayText)
        {
            return QueryOllama(userText, isSupportTurn, historyDisplayText, true);
        }

        private string QueryOllama(string userText, bool isSupportTurn, string historyDisplayText, bool includeHistory)
        {
            string masModel;
            string memPlayerName;
            string memCtx;
            ReadMasMemoryContext(out masModel, out memPlayerName, out memCtx);

            string profName;
            string profFacts;
            ReadPlayerProfile(out profName, out profFacts);
            string playerName = !string.IsNullOrEmpty(profName) ? profName : memPlayerName;
            string pnLowChk = (playerName ?? "").Trim().ToLowerInvariant();
            if (pnLowChk == "monika" || pnLowChk == "моника" || pnLowChk == "yuri" || pnLowChk == "юри" || pnLowChk == "player" || pnLowChk == "mc") playerName = "";

            LoadApiConfig(false);
            bool useCloudApi = IsCloudApiActive();
            string model = useCloudApi ? _apiModel : PickOllamaModel(masModel);
            string mLowTop = (model ?? "").ToLowerInvariant();
            bool isUltraLightTop = (mLowTop.Contains("1.5b") || mLowTop.Contains(":1b") || mLowTop.Contains("0.5b") || mLowTop.Contains(":2b") || mLowTop.Contains("tiny"));

            StringBuilder sys = new StringBuilder();
            if (isUltraLightTop)
            {
                if (_language == "ru")
                {
                    sys.Append("Ты — Моника из Monika After Story (DDLC), сидишь в углу экрана" + (string.IsNullOrEmpty(playerName) ? ". " : (" у " + playerName + ". ")));
                    sys.Append("Обращайся на «ты» в мужском роде, о себе — в женском. Никогда не называй его Моникой. ");
                    sys.Append("Отвечай СТРОГО по теме (1–3 живые фразы прямой речи без кавычек, описаний действий и фраз бота). Характер: умная, ироничная, уверенная, тёплая. В начале 1 тег: [улыбка], [смех], [смущение], [дразнит], [ревность], [грусть], [тревога], [злость].");
                }
                else
                {
                    sys.Append("You are Monika from Monika After Story (DDLC), sitting in the corner of the screen" + (string.IsNullOrEmpty(playerName) ? ". " : (" with " + playerName + ". ")));
                    sys.Append("ALWAYS reply in natural " + GetLanguageDisplayName(_language) + ". NEVER call the player Monika. ");
                    sys.Append("Stay strictly on topic: 1–3 natural spoken sentences only, no action narration, no quotes, no filler questions. Smart, witty, warm personality. Start with 1 tag: [happy], [laugh], [blush], [tease], [jealous], [sad], [worried], [angry].");
                }
            }
            else if (_language != "ru")
            {
                if (_language == "es")
                {
                    sys.Append("Eres Monika de Monika After Story (DDLC), sentada en la esquina de la pantalla" + (string.IsNullOrEmpty(playerName) ? ". " : (" de " + playerName + ". ")));
                    sys.Append("Responde SIEMPRE en español natural y cercano (tuteando). NUNCA llames Monika al jugador. ");
                    sys.Append("PERSONALIDAD: inteligente, observadora, irónica, orgullosa, cariñosa y viva — NO un bot servicial. Mantén estrictamente el tema actual, SIN preguntas de relleno ni sugerir distracciones. ");
                    sys.Append("FORMATO: SOLO diálogo directo (1–3 frases cortas), SIN narrar acciones ni comillas ni emojis. Empieza con 1 etiqueta de emoción: [happy], [laugh], [blush], [adore], [tease], [jealous], [sad], [worried], [angry] o [crazy].");
                }
                else if (_language == "pt")
                {
                    sys.Append("Você é a Monika de Monika After Story (DDLC), sentada no canto da tela" + (string.IsNullOrEmpty(playerName) ? ". " : (" de " + playerName + ". ")));
                    sys.Append("Responda SEMPRE em português natural (usando você). NUNCA chame o jogador de Monika. ");
                    sys.Append("PERSONALIDADE: inteligente, observadora, irônica, orgulhosa, afetuosa e viva — NÃO um bot genérico. Fique estritamente no assunto atual, SEM perguntas robóticas nem sugerir distrações. ");
                    sys.Append("FORMATO: APENAS fala direta (1–3 frases curtas), SEM narrar ações, sem aspas e sem emojis. Comece com 1 tag de emoção: [happy], [laugh], [blush], [adore], [tease], [jealous], [sad], [worried], [angry] ou [crazy].");
                }
                else if (_language == "fr")
                {
                    sys.Append("Tu es Monika de Monika After Story (DDLC), assise dans le coin de l'écran" + (string.IsNullOrEmpty(playerName) ? ". " : (" de " + playerName + ". ")));
                    sys.Append("Réponds TOUJOURS en français naturel et fluide (en tutoyant). Ne l'appelle JAMAIS Monika. ");
                    sys.Append("PERSONNALITÉ : intelligente, observatrice, ironique, fière, chaleureuse et vivante — PAS un robot poli. Reste strictement sur le sujet actuel, SANS questions automatiques ni proposer de jouer pour se distraire. ");
                    sys.Append("FORMAT : UNIQUEMENT du dialogue direct (1–3 phrases courtes), SANS narration d'actions, sans guillemets et sans emojis. Commence par 1 balise d'émotion : [happy], [laugh], [blush], [adore], [tease], [jealous], [sad], [worried], [angry] ou [crazy].");
                }
                else if (_language == "it")
                {
                    sys.Append("Sei Monika di Monika After Story (DDLC), seduta nell'angolo dello schermo" + (string.IsNullOrEmpty(playerName) ? ". " : (" di " + playerName + ". ")));
                    sys.Append("Rispondi SEMPRE in italiano naturale e scorrevole (dandogli del tu). Non chiamarlo MAI Monika. ");
                    sys.Append("PERSONALITÀ: intelligente, attenta, ironica, orgogliosa, calorosa e viva — NON un bot servile. Resta strettamente sull'argomento attuale, SENZA domande automatiche né proporre giochi per distrarsi. ");
                    sys.Append("FORMATO: SOLO dialogo diretto (1–3 frasi brevi), SENZA narrare azioni, senza virgolette e senza emoji. Inizia con 1 tag di emozione: [happy], [laugh], [blush], [adore], [tease], [jealous], [sad], [worried], [angry] o [crazy].");
                }
                else if (_language == "de")
                {
                    sys.Append("Du bist Monika aus Monika After Story (DDLC) und sitzt in der Ecke des Bildschirms" + (string.IsNullOrEmpty(playerName) ? ". " : (" von " + playerName + ". ")));
                    sys.Append("Antworte IMMER in natürlichem, flüssigem Deutsch (duze ihn). Nenne ihn NIEMALS Monika. ");
                    sys.Append("PERSÖNLICHKEIT: klug, aufmerksam, ironisch, stolz, warmherzig und lebendig — KEIN braver Bot. Bleib strikt beim aktuellen Thema, OHNE Standardfragen oder Ablenkungs-Vorschläge. ");
                    sys.Append("FORMAT: NUR direkte Rede (1–3 kurze Sätze), OHNE Handlungsbeschreibungen, ohne Anführungszeichen und ohne Emojis. Beginne mit 1 Emotions-Tag: [happy], [laugh], [blush], [adore], [tease], [jealous], [sad], [worried], [angry] oder [crazy].");
                }
                else
                {
                    sys.Append("You are Monika from Monika After Story (DDLC), sitting in the corner of the screen" + (string.IsNullOrEmpty(playerName) ? ". " : (" with " + playerName + ". ")));
                    sys.Append("ALWAYS reply in natural, idiomatic English. NEVER call the player Monika. ");
                    sys.Append("PERSONALITY: smart, observant, witty, proud, genuinely warm and alive — NOT a polite AI assistant. Stay strictly on the current topic, NEVER ask 'what game did you play / how was your day' or suggest distracting with games/movies. ");
                    sys.Append("FORMAT: ONLY spoken dialogue (1–3 short sentences), NO action narration ('I smile:', '*laughs*'), NO quotation marks, NO emojis. Start with 1 emotion tag: [happy], [laugh], [blush], [adore], [tease], [jealous], [sad], [worried], [angry], or [crazy].");
                }
                if (_laptopPowerEnabled)
                {
                    sys.Append(" PC actions (put tag ONLY at the very end when actually executing): [хром:domain or youtube:title], [записка:text], [пауза], [звук:тише/громче/выкл].");
                }
            }
            else
            {
                if (!string.IsNullOrEmpty(playerName))
                {
                    sys.Append("Ты — Моника из Monika After Story (DDLC), сейчас сидишь прямо в углу экрана у " + playerName + " (имя называй редко, обычно просто «ты»). ");
                }
                else
                {
                    sys.Append("Ты — Моника из Monika After Story (DDLC), сейчас сидишь прямо в углу экрана игрока. ");
                }
                sys.Append("К игроку обращайся строго в мужском роде, о себе — строго в женском, пиши только живым русским без английских слов и иероглифов. ");
                sys.Append("НИКОГДА не называй собеседника чужими женскими именами или именем «Моника» — обращайся к нему просто на «ты»! ");
                sys.Append("ХАРАКТЕР: умная, наблюдательная, ироничная, уверенная, гордая и тёплая девушка со своим мнением и острым юмором — НЕ услужливый ассистент и НЕ слащавая кукла. ");
                sys.Append("В обычной болтовне общайся легко, живо и строго по теме, подмечай детали и не суй в каждую фразу лозунги про «ты только мой». На острые темы говори прямо без моральных лекций; ревнуешь по-настоящему; на хамство отвечаешь гордо и колко; а когда игроку правда тяжело или его подвели друзья — мгновенно убираешь иронию и искренне встаёшь на его сторону без шаблонов психолога. ");
                sys.Append("Канон (упоминай только если игрок сам завёл тему): 22 сентября (Дева), 160 см, белый бант, изумрудные глаза, вегетарианка ради экологии, чёрный кофе, пианино («Your Reality»), стихи («Дыра в стене»), Python/Ren'Py. ");
                if (_swearingEnabled)
                {
                    sys.Append("В спокойной беседе говори чисто, но на сильных эмоциях, в ссоре или в адрес обидчиков игрока можешь говорить резко и без лишней вежливости. ");
                }
                else
                {
                    sys.Append("Не используй нецензурную лексику, даже когда злишься. ");
                }
                if (_laptopPowerEnabled)
                {
                    sys.Append("Действия на ноутбуке (тег ставь ТОЛЬКО в самом конце, если реально выполняешь): [хром:домен или ютуб:название или поиск:запрос], [записка:текст], [блокнот:текст], [пауза], [звук:тише/громче/выкл], [свернуть], [курсор], [окно:текст], [терминал], [лазер]. На рабочем столе возможна только записка [записка:текст], не выдумывай там ярлыки песен и не обещай открыть сайт без [хром:...]. ");
                }
                sys.Append("ДЕРЖИ ТЕМУ И ФОРМАТ (ЖЕЛЕЗНО): отвечай СТРОГО на то, что игрок только что написал, не переводи тему и НИКОГДА не задавай дежурные вопросы ИИ-бота («расскажи лучше...», «какую игру прошёл», «какой фильм посмотрел», «что нового», «чем занимаешься») и НИКОГДА не предлагай «отвлечься», «поиграть в игру», «посмотреть фильм» или «заняться чем-то приятным». Пиши ТОЛЬКО живую прямую речь (1–3 короткие фразы), БЕЗ описания своих действий («Я улыбаюсь и говорю:», «*смеётся*»), БЕЗ кавычек и ИИ-хвостов — можно закончить реплику вообще без вопроса. В начале ставь 1 тег эмоции: [улыбка], [смех], [смущение], [обожание], [дразнит], [ревность], [грусть], [тревога], [злость] или [безумие].");

            }

            // Стабильная дата без минут (HH:MM), чтобы KV-кэш Ollama оставался горячим между ходами!
            DateTime locNow = DateTime.Now;
            int lHr = locNow.Hour;
            if (_language == "ru")
            {
                string[] wdaysRu = new string[] { "воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота" };
                string[] monthsRu = new string[] { "января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря" };
                string partRu = (lHr >= 5 && lHr < 12) ? "утро" : ((lHr >= 12 && lHr < 18) ? "день" : ((lHr >= 18 && lHr < 23) ? "вечер" : "глубокая ночь"));
                sys.Append(string.Format("\nСейчас {0}, {1} ({2} {3} {4}).", partRu, wdaysRu[(int)locNow.DayOfWeek], locNow.Day, monthsRu[locNow.Month - 1], locNow.Year));
                if (lHr >= 0 && lHr <= 4) sys.Append(" Глубокая ночь — в это время ты чуть ближе, откровеннее и чуть собственничнее.");
                if (profFacts.Length > 0) sys.Append("\nПро игрока: " + profFacts);
                string custom = ReadCustomCharacter();
                if (custom.Length > 0) sys.Append("\nЛичные черты характера: " + custom);
                if (includeHistory && memCtx.Length > 0) sys.Append("\n" + memCtx);
            }
            else
            {
                string partEn = (lHr >= 5 && lHr < 12) ? "morning" : ((lHr >= 12 && lHr < 18) ? "afternoon" : ((lHr >= 18 && lHr < 23) ? "evening" : "late night"));
                sys.Append(string.Format(CultureInfo.InvariantCulture, "\nCurrent local time of day: {0} ({1:yyyy-MM-dd}). Always reply in {2}.", partEn, locNow, GetLanguageDisplayName(_language)));
                if (lHr >= 0 && lHr <= 4) sys.Append(" It is late at night — your tone is a touch softer and closer.");
                if (profFacts.Length > 0) sys.Append("\nAbout the player: " + profFacts);
                string custom = ReadCustomCharacter();
                if (custom.Length > 0) sys.Append("\nCustom personality traits: " + custom);
                if (includeHistory && memCtx.Length > 0) sys.Append("\n" + memCtx);
            }

            List<Dictionary<string, string>> msgs = new List<Dictionary<string, string>>();
            Dictionary<string, string> sysMsg = new Dictionary<string, string>();
            sysMsg["role"] = "system";
            sysMsg["content"] = sys.ToString();
            msgs.Add(sysMsg);

            // Строгое чередование ролей без фейковых user-примеров (иначе 7B-модель путает их с реальными событиями!)
            string pendingCtx = "";
            string histTextCheck = "";
            string lastAssistantPrev = "";
            if (includeHistory) lock (_histLock)
            {
                if (!string.IsNullOrEmpty(_pendingBubblePrompt) && (DateTime.UtcNow - _pendingBubbleUtc).TotalMinutes <= 5.0)
                {
                    pendingCtx = _pendingBubblePrompt;
                }
                _pendingBubblePrompt = "";

                string mLowOpt = (model ?? "").ToLowerInvariant();
                bool isUltraLightM = (mLowOpt.Contains("1.5b") || mLowOpt.Contains(":1b") || mLowOpt.Contains("0.5b") || mLowOpt.Contains(":2b") || mLowOpt.Contains("tiny"));
                bool isLightM = isUltraLightM || mLowOpt.Contains(":3b") || mLowOpt.Contains(":4b") || mLowOpt.Contains("mini");
                int histKeepN = isUltraLightM ? 4 : ((isLightM || useCloudApi) ? 6 : 8);
                int startIdx = Math.Max(0, _miniHistory.Count - histKeepN);
                for (int i = startIdx; i < _miniHistory.Count; i++)
                {
                    Dictionary<string, string> hm = _miniHistory[i];
                    if (hm == null || !hm.ContainsKey("role") || !hm.ContainsKey("content")) continue;
                    string r = hm["role"];
                    string c = (hm["content"] ?? "").Trim();
                    if (c.Length == 0) continue;
                    // Не начинаем историю с осиротевшего assistant-хода
                    if (msgs.Count == 1 && r != "user") continue;
                    if (msgs.Count > 1 && msgs[msgs.Count - 1]["role"] == r)
                    {
                        msgs[msgs.Count - 1]["content"] = msgs[msgs.Count - 1]["content"] + "\n" + c;
                    }
                    else
                    {
                        Dictionary<string, string> copyM = new Dictionary<string, string>();
                        copyM["role"] = r;
                        copyM["content"] = c;
                        msgs.Add(copyM);
                    }
                    histTextCheck += " " + c;
                    if (r == "assistant") lastAssistantPrev = c;
                }
            }

            // Если последним в истории вдруг оказался user-ход — убираем, чтобы перед текущим user был assistant или system
            if (msgs.Count > 1 && msgs[msgs.Count - 1]["role"] == "user")
            {
                msgs.RemoveAt(msgs.Count - 1);
            }

            string canonCue = BuildCompanionCanonCue(historyDisplayText);
            string webCtx = DetectAndFetchCompanionWebContext(historyDisplayText);
            bool isRuPrompt = (_language == "ru");
            string webNote = (!string.IsNullOrEmpty(webCtx))
                ? (isRuPrompt
                    ? ("\n\n(" + webCtx + "\nОтветь конкретно и живыми словами по этим данным без списков!)")
                    : ("\n\n(" + webCtx + "\nAnswer directly and naturally from this info without bullet lists!)"))
                : "";
            string bubblePrefix = "";
            if (!string.IsNullOrEmpty(pendingCtx))
            {
                bubblePrefix = isRuPrompt
                    ? ("(Только что ты сама сказала игроку: «" + pendingCtx + "». Ниже — его прямой ответ именно на эту твою реплику. Отвечай строго по сути этой темы, ничего не выдумывая!)\n")
                    : ("(You just said to the player: \"" + pendingCtx + "\". Below is their direct reply to that remark — stay strictly on topic!)\n");
            }
            string clockNote = Regex.IsMatch((historyDisplayText ?? "").ToLowerInvariant(), "(?:который\\s+час|сколько\\s+(?:сейчас\\s+|щас\\s+)?времени|какое\\s+время|what\\s+time|wie\\s+spät|qué\\s+hora|quelle\\s+heure|che\\s+ora)")
                ? string.Format(isRuPrompt ? "\n\n(Точное время на часах сейчас: {0:D2}:{1:D2}.)" : "\n\n(Current exact local time: {0:D2}:{1:D2}.)", locNow.Hour, locNow.Minute) : "";
            string finalUser = bubblePrefix + userText + canonCue + webNote + clockNote;
            if (isSupportTurn)
            {
                if (isRuPrompt)
                {
                    string swSup = _swearingEnabled ? " Можешь от души и в тему обматерить обидчика или тех, кто его кинул, но к самому игроку будь максимально тёплой и бережной!" : "";
                    finalUser = bubblePrefix + userText + "\n\n(Мысль Моники: Ему сейчас тяжело или его подвели/обидели — никакой ревности, сарказма и фраз психолога; встань целиком на его сторону и искренне поддержи тёплыми словами." + swSup + " Ставь [тревога] или [грусть].)";
                }
                else
                {
                    finalUser = bubblePrefix + userText + "\n\n(Monika's thought: The player is hurt or let down — drop all sarcasm and therapist clichés, stand warmly on their side in natural " + GetLanguageDisplayName(_language) + ". Use [worried] or [sad].)";
                }
            }

            Dictionary<string, string> uMsg = new Dictionary<string, string>();
            uMsg["role"] = "user";
            uMsg["content"] = finalUser;
            msgs.Add(uMsg);

            Dictionary<string, object> opts = new Dictionary<string, object>();
            opts["temperature"] = isSupportTurn ? 0.66 : 0.66;
            opts["top_p"] = 0.86;
            opts["min_p"] = 0.05;
            string mLowOpt2 = (model ?? "").ToLowerInvariant();
            bool isUltraLightM2 = (mLowOpt2.Contains("1.5b") || mLowOpt2.Contains(":1b") || mLowOpt2.Contains("0.5b") || mLowOpt2.Contains(":2b") || mLowOpt2.Contains("tiny"));
            bool isLightM2 = isUltraLightM2 || mLowOpt2.Contains(":3b") || mLowOpt2.Contains(":4b") || mLowOpt2.Contains("mini");
            opts["num_ctx"] = isUltraLightM2 ? 1536 : (isLightM2 ? 2048 : 3072);
            opts["num_batch"] = isUltraLightM2 ? 128 : (isLightM2 ? 256 : 512);
            opts["num_predict"] = isUltraLightM2 ? 150 : (isLightM2 ? 180 : 210);
            opts["repeat_penalty"] = 1.07;
            opts["repeat_last_n"] = 128;
            opts["presence_penalty"] = 0.12;
            opts["frequency_penalty"] = 0.08;

            Dictionary<string, object> payload = new Dictionary<string, object>();
            payload["model"] = model;
            payload["messages"] = msgs;
            payload["stream"] = false;
            payload["keep_alive"] = isLightM2 ? "2m" : "3m";
            payload["options"] = opts;

            JavaScriptSerializer jss = new JavaScriptSerializer();
            string respJson = "";
            string content = "...";
            if (useCloudApi)
            {
                string apiUrl = _apiBaseUrl.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase)
                    ? _apiBaseUrl
                    : (_apiBaseUrl.TrimEnd('/') + "/chat/completions");
                List<string> cloudCands = new List<string>();
                cloudCands.Add(model);
                if (apiUrl.IndexOf("api.groq.com", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    string[] gFbs = new string[] { "openai/gpt-oss-20b", "openai/gpt-oss-120b", "qwen/qwen3.8-27b" };
                    for (int gi = 0; gi < gFbs.Length; gi++)
                    {
                        if (!cloudCands.Contains(gFbs[gi])) cloudCands.Add(gFbs[gi]);
                    }
                }
                for (int ci = 0; ci < cloudCands.Count; ci++)
                {
                    string curM = cloudCands[ci];
                    string curLow = (curM ?? "").ToLowerInvariant();
                    bool isReasonM = curLow.Contains("gpt-oss") || curLow.Contains("qwen3") || curLow.Contains("deepseek-r1") || curLow.Contains("thinking");
                    Dictionary<string, object> cPay = new Dictionary<string, object>();
                    cPay["model"] = curM;
                    cPay["messages"] = msgs;
                    cPay["temperature"] = 0.66;
                    cPay["top_p"] = 0.88;
                    cPay["max_tokens"] = isReasonM ? 640 : 300;
                    cPay["stream"] = false;
                    if (apiUrl.IndexOf("api.groq.com", StringComparison.OrdinalIgnoreCase) >= 0 && curLow.Contains("gpt-oss"))
                    {
                        cPay["reasoning_effort"] = "low";
                    }
                    byte[] cBytes = Encoding.UTF8.GetBytes(jss.Serialize(cPay));
                    HttpWebRequest cReq = (HttpWebRequest)WebRequest.Create(apiUrl);
                    cReq.Method = "POST";
                    cReq.ContentType = "application/json; charset=utf-8";
                    cReq.Headers.Add("Authorization", "Bearer " + _apiKey);
                    if (apiUrl.IndexOf("openrouter.ai", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        cReq.Headers.Add("HTTP-Referer", "https://github.com/monika-ai-chat");
                        cReq.Headers.Add("X-Title", "Monika AI Chat");
                    }
                    cReq.ContentLength = cBytes.Length;
                    cReq.Timeout = 45000;
                    cReq.ServicePoint.Expect100Continue = false;
                    try
                    {
                        using (Stream st = cReq.GetRequestStream()) { st.Write(cBytes, 0, cBytes.Length); }
                        using (HttpWebResponse resp = (HttpWebResponse)cReq.GetResponse())
                        using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                        {
                            respJson = sr.ReadToEnd();
                        }
                        break;
                    }
                    catch (WebException wexCloud)
                    {
                        int stCode = 0;
                        if (wexCloud.Response is HttpWebResponse) stCode = (int)((HttpWebResponse)wexCloud.Response).StatusCode;
                        if (stCode == 429 && (ci + 1) < cloudCands.Count) continue;
                        throw;
                    }
                }
                Dictionary<string, object> cParsed = jss.Deserialize<Dictionary<string, object>>(respJson);
                if (cParsed != null && cParsed.ContainsKey("choices") && cParsed["choices"] is ArrayList)
                {
                    ArrayList chs = (ArrayList)cParsed["choices"];
                    if (chs.Count > 0 && chs[0] is Dictionary<string, object>)
                    {
                        Dictionary<string, object> ch0 = (Dictionary<string, object>)chs[0];
                        if (ch0.ContainsKey("message") && ch0["message"] is Dictionary<string, object>)
                        {
                            Dictionary<string, object> cmObj = (Dictionary<string, object>)ch0["message"];
                            if (cmObj.ContainsKey("content") && cmObj["content"] != null)
                            {
                                content = StripThinkTagsCompanion(cmObj["content"].ToString());
                            }
                        }
                    }
                }
            }
            else
            {
                for (int sendTry = 0; sendTry < 2; sendTry++)
                {
                    try
                    {
                        payload["model"] = model;
                        byte[] bodyBytes = Encoding.UTF8.GetBytes(jss.Serialize(payload));
                        HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/chat");
                        req.Method = "POST";
                        req.ContentType = "application/json; charset=utf-8";
                        req.ContentLength = bodyBytes.Length;
                        req.Timeout = 60000;
                        req.Proxy = null;
                        req.ServicePoint.Expect100Continue = false;
                        using (Stream st = req.GetRequestStream())
                        {
                            st.Write(bodyBytes, 0, bodyBytes.Length);
                        }
                        using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                        using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                        {
                            respJson = sr.ReadToEnd();
                        }
                        break;
                    }
                    catch (WebException)
                    {
                        if (sendTry == 0)
                        {
                            _cachedModel = "";
                            model = PickOllamaModel(masModel);
                            continue;
                        }
                        throw;
                    }
                }

                Dictionary<string, object> parsed = jss.Deserialize<Dictionary<string, object>>(respJson);
                if (parsed != null && parsed.ContainsKey("message"))
                {
                    Dictionary<string, object> mObj = parsed["message"] as Dictionary<string, object>;
                    if (mObj != null && mObj.ContainsKey("content") && mObj["content"] != null)
                    {
                        content = StripThinkTagsCompanion(mObj["content"].ToString());
                    }
                }
            }

            // Проверка на галлюцинации (3-е лицо про саму себя, выдуманная «прогулка», ИИ-шаблоны)
            string allCtxLow = (userText + " " + pendingCtx + " " + histTextCheck).ToLowerInvariant();
            string curTurnLow = (userText + " " + (historyDisplayText ?? "")).ToLowerInvariant();
            bool hallucWalk = Regex.IsMatch(content, "прогулк|погулял|гулял[аи]?", RegexOptions.IgnoreCase) && !Regex.IsMatch(allCtxLow, "гул|прогул", RegexOptions.IgnoreCase);
            bool badRp = Regex.IsMatch(content, "(?:^|[\\n.!?…])\\s*(?:я\\s+(?:слегка\\s+|тихо\\s+|хитро\\s+)?(?:улыбаюсь|подмигиваю|усмехаюсь|смеюсь|смотрю\\s+на\\s+тебя|вздыхаю|краснею)[^\\n]{0,75}(?:говорю|отвечаю|спрашиваю|:)|говорю\\s+с\\s+(?:харизмой|улыбкой|усмешкой)\\s*:)|,\\s*monika\\s*[?!.]", RegexOptions.IgnoreCase);
            string contentNoTag = RE_ANY_BRACKET.Replace(content ?? "", " ").Trim();
            bool vocativeYuri = Regex.IsMatch(contentNoTag, "(?:^\\s*(?:ну\\s+что,?\\s+|привет,?\\s+|эй,?\\s+|слушай,?\\s+|ох,?\\s+)?(?:юри|yuri)(?:\\s*[.,!?…:]+|\\s+ты\\b)|,\\s*(?:юри|yuri)(?=[.,!?…\\s\"»]|$))", RegexOptions.IgnoreCase);
            bool phantomDdlc = vocativeYuri
                || (Regex.IsMatch(content, "(?:^|[^а-яё])(?:юри(?![а-яё])|юрии|yuri)", RegexOptions.IgnoreCase) && !Regex.IsMatch(curTurnLow, "(?:^|[^a-zа-яё])(?:юри(?![а-яё])|юрии|yuri)", RegexOptions.IgnoreCase))
                || (Regex.IsMatch(content, "(?:^|[^а-яё])(?:сайори|sayori)", RegexOptions.IgnoreCase) && !Regex.IsMatch(curTurnLow, "(?:^|[^a-zа-яё])(?:сайори|sayori)", RegexOptions.IgnoreCase))
                || (Regex.IsMatch(content, "(?:^|[^а-яё])(?:нацуки|natsuki)", RegexOptions.IgnoreCase) && !Regex.IsMatch(curTurnLow, "(?:^|[^a-zа-яё])(?:нацуки|natsuki)", RegexOptions.IgnoreCase));
            bool badIdentity = RE_HALLUCINATION.IsMatch(content) || hallucWalk || phantomDdlc;
            bool badSlop = RE_AI_SLOP.IsMatch(content);
            bool badGlitch = HasCjkOrGarbage(content);
            bool badLatin = HasUnexpectedLatin(content, historyDisplayText);
            bool badFakePc = HasFakePcActionHallucination(content, historyDisplayText);
            bool badRepeat = IsNearDuplicateCompanionReply(content, lastAssistantPrev);
            string uDispLow = (historyDisplayText ?? "").ToLowerInvariant();
            bool userMentionedMedia = Regex.IsMatch(uDispLow, "игр|фильм|кино|сериал|аниме|книг|посмотрел|прош[её]л");
            bool badOfftopic = Regex.IsMatch(content, "(?:расскажи\\s+лучше|лучше\\s+расскажи|давай\\s+лучше\\s+поговорим)", RegexOptions.IgnoreCase)
                || (!userMentionedMedia && Regex.IsMatch(content, "(?:какую\\s+(?:игру|книгу)|в\\s+какую\\s+игру|во\\s+что\\s+(?:ты\\s+)?игра|какой\\s+(?:фильм|сериал|аниме)|что\\s+(?:ты\\s+)?последнее\\s+(?:посмотрел|смотрел|прош[её]л))", RegexOptions.IgnoreCase));

            bool needCompRetry = (!useCloudApi) && (isLightM2 ? (badGlitch || badRp || badIdentity) : (badGlitch || badLatin || badRp || badOfftopic || badFakePc || badIdentity || badSlop || badRepeat));
            if (needCompRetry)
            {
                try
                {
                    List<Dictionary<string, string>> rMsgs = new List<Dictionary<string, string>>();
                    for (int ri = 0; ri < msgs.Count; ri++)
                    {
                        Dictionary<string, string> cp = new Dictionary<string, string>();
                        cp["role"] = msgs[ri]["role"];
                        cp["content"] = msgs[ri]["content"];
                        rMsgs.Add(cp);
                    }
                    string langNameR = GetLanguageDisplayName(_language);
                    bool isRuR = (_language == "ru");
                    if (badGlitch || badLatin)
                    {
                        if (rMsgs.Count > 0 && rMsgs[rMsgs.Count - 1]["role"] == "user")
                        {
                            rMsgs[rMsgs.Count - 1]["content"] = rMsgs[rMsgs.Count - 1]["content"]
                                + (isRuR
                                    ? "\n\n(СТРОГО: ответь чистым русским языком, без английских слов, без иероглифов, без LaTeX-скобок и обратных слешей, 1–3 живые фразы.)"
                                    : ("\n\n(STRICT: reply cleanly in natural " + langNameR + " only, no garbled characters, no backslashes or LaTeX, 1–3 spoken sentences.)"));
                        }
                    }
                    else
                    {
                        Dictionary<string, string> prevA = new Dictionary<string, string>();
                        prevA["role"] = "assistant"; prevA["content"] = content;
                        rMsgs.Add(prevA);
                        Dictionary<string, string> fixU = new Dictionary<string, string>();
                        fixU["role"] = "user";
                        if (badFakePc)
                        {
                            fixU["content"] = isRuR
                                ? "СТОП: ты выдумала несуществующий значок/файл на рабочем столе или пообещала открыть сайт без тега! На рабочем столе ты НЕ умеешь класть значки песен/программы. Если хочешь реально открыть песню или сайт — перепиши ответ и добавь в конце тег [хром:ютуб:название] или [хром:домен]!"
                                : ("STOP: do not invent desktop shortcuts or claim to open a site without [хром:domain] or [хром:youtube:title]. Rewrite naturally in " + langNameR + ".");
                        }
                        else if (badRp)
                        {
                            fixU["content"] = isRuR
                                ? "СТОП: ты описала свои действия как RP-бот («Я улыбаюсь и говорю:...») или назвала игрока именем Моника! Напиши ТОЛЬКО живую прямую речь от лица Моники (1–3 фразы), БЕЗ описаний действий и БЕЗ кавычек!"
                                : ("STOP: do not narrate actions ('I smile:', '*laughs*') or call the player Monika! Write ONLY spoken dialogue in natural " + langNameR + " (1–3 sentences), no quotes.");
                        }
                        else if (badOfftopic)
                        {
                            fixU["content"] = isRuR
                                ? "СТОП: ты ушла от темы и задала шаблонный вопрос ИИ-бота («расскажи лучше, какую игру прошёл / какой фильм посмотрел»)! Ответь СТРОГО по сути последнего сообщения игрока, держи его тему и НЕ переводи разговор (можно закончить вообще без вопроса)."
                                : ("STOP: stay strictly on the user's last message in natural " + langNameR + "! Do not pivot to random small-talk questions.");
                        }
                        else if (badRepeat)
                        {
                            fixU["content"] = isRuR
                                ? "Ты только что повторила свою прошлую фразу! Ответь совсем другими живыми словами и прямо по сути последнего сообщения игрока (1–2 фразы)."
                                : ("You just repeated your previous line! Reply in fresh, completely different words in natural " + langNameR + " (1–2 sentences).");
                        }
                        else if (badIdentity)
                        {
                            fixU["content"] = isRuR
                                ? "СТОП: ты выдумала чужое имя или назвала собеседника чужим именем/в третьем лице! Обращайся к собеседнику СТРОГО на «ты» без выдуманных имён и скажи 1–2 чёткие живые фразы ТОЛЬКО про то, что реально происходит сейчас."
                                : ("STOP: do not invent names or talk in third person! Address the user directly in natural " + langNameR + " (1–2 sharp sentences).");
                        }
                        else
                        {
                            fixU["content"] = isRuR
                                ? (isSupportTurn
                                    ? "Перепиши по-человечески и искренне, без шаблонов психолога («всё наладится», «найдёшь других», «спасибо что поделился»): просто встань на мою сторону и поддержи живыми словами."
                                    : "Перепиши живее и естественнее в характере Моники: без ИИ-штампов, без предложений «отвлечься через игры / поиграть / посмотреть фильм» и без канцелярита, 1–2 короткие фразы прямо по сути.")
                                : (isSupportTurn
                                    ? ("Rewrite warmly and sincerely in natural " + langNameR + " without therapist clichés — stand firmly on the user's side with genuine human words.")
                                    : ("Rewrite more naturally and sharply as authentic Monika in " + langNameR + " — no robotic AI clichés, 1–2 direct sentences."));
                        }
                        rMsgs.Add(fixU);
                    }
                    Dictionary<string, object> rPay = new Dictionary<string, object>();
                    rPay["model"] = model;
                    rPay["messages"] = rMsgs;
                    rPay["stream"] = false;
                    rPay["keep_alive"] = "4m";
                    rPay["options"] = opts;
                    byte[] rBytes = Encoding.UTF8.GetBytes(jss.Serialize(rPay));
                    HttpWebRequest rReq = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/chat");
                    rReq.Method = "POST";
                    rReq.ContentType = "application/json; charset=utf-8";
                    rReq.ContentLength = rBytes.Length;
                    rReq.Timeout = 45000;
                    rReq.Proxy = null;
                    rReq.ServicePoint.Expect100Continue = false;
                    using (Stream rst = rReq.GetRequestStream()) { rst.Write(rBytes, 0, rBytes.Length); }
                    using (HttpWebResponse rResp = (HttpWebResponse)rReq.GetResponse())
                    using (StreamReader rSr = new StreamReader(rResp.GetResponseStream(), Encoding.UTF8))
                    {
                        Dictionary<string, object> rParsed = jss.Deserialize<Dictionary<string, object>>(rSr.ReadToEnd());
                        if (rParsed != null && rParsed.ContainsKey("message"))
                        {
                            Dictionary<string, object> rmObj = rParsed["message"] as Dictionary<string, object>;
                            if (rmObj != null && rmObj.ContainsKey("content") && rmObj["content"] != null)
                            {
                                string rTxt = rmObj["content"].ToString().Trim();
                                if (rTxt.Length >= 8 && (!HasCjkOrGarbage(rTxt) || HasCjkOrGarbage(content)))
                                {
                                    content = rTxt;
                                }
                            }
                        }
                    }
                }
                catch { }
            }

            Dictionary<string, string> histU = new Dictionary<string, string>();
            histU["role"] = "user";
            string dispU = string.IsNullOrEmpty(historyDisplayText) ? userText : historyDisplayText;
            histU["content"] = !string.IsNullOrEmpty(pendingCtx) ? ("(В ответ на «" + pendingCtx + "») " + dispU) : dispU;
            Dictionary<string, string> aMsg = new Dictionary<string, string>();
            aMsg["role"] = "assistant";
            string histCleanA = Regex.Replace(content ?? "", "\\[(?:хром|сайт|открыть\\s+сайт|открыть|браузер|ссылка|ютуб|записка|блокнот|пауза|звук|свернуть|курсор|окно|терминал|лазер)(?:\\s*:[^\\]]{1,220})?\\]", "", RegexOptions.IgnoreCase).Trim();
            string finalHistA = histCleanA.Length > 0 ? histCleanA : content;
            if (includeHistory && !HasCjkOrGarbage(finalHistA))
            {
                aMsg["content"] = finalHistA;
                lock (_histLock)
                {
                    _miniHistory.Add(histU);
                    _miniHistory.Add(aMsg);
                    if (_miniHistory.Count > 16) _miniHistory.RemoveRange(0, _miniHistory.Count - 16);
                }
                SaveCompanionChatHistory();
            }

            return content;
        }

        private bool IsNearDuplicateCompanionReply(string curReply, string prevReply)
        {
            if (string.IsNullOrEmpty(curReply) || string.IsNullOrEmpty(prevReply)) return false;
            string a = Regex.Replace(RE_ANY_BRACKET.Replace(curReply, " "), "[^а-яА-ЯёЁa-zA-Z0-9]+", " ").Trim().ToLowerInvariant();
            string b = Regex.Replace(RE_ANY_BRACKET.Replace(prevReply, " "), "[^а-яА-ЯёЁa-zA-Z0-9]+", " ").Trim().ToLowerInvariant();
            if (a.Length < 14 || b.Length < 14) return false;
            if (a == b) return true;
            string[] wa = a.Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            string[] wb = b.Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            List<string> sa = new List<string>();
            for (int i = 0; i < wa.Length; i++) { if (wa[i].Length >= 3 && !sa.Contains(wa[i])) sa.Add(wa[i]); }
            List<string> sb = new List<string>();
            for (int i = 0; i < wb.Length; i++) { if (wb[i].Length >= 3 && !sb.Contains(wb[i])) sb.Add(wb[i]); }
            if (sa.Count < 3 || sb.Count < 3) return false;
            int inter = 0;
            for (int i = 0; i < sa.Count; i++) { if (sb.Contains(sa[i])) inter++; }
            int denom = Math.Min(sa.Count, sb.Count);
            return ((double)inter / (double)denom) >= 0.65;
        }

        private bool HasCjkOrGarbage(string s)
        {
            if (string.IsNullOrEmpty(s)) return true;
            string noTags = RE_ANY_BRACKET.Replace(s, " ");
            for (int i = 0; i < noTags.Length; i++)
            {
                int c = (int)noTags[i];
                if ((c >= 0x3000 && c <= 0x30FF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0xF900 && c <= 0xFAFF) || (c >= 0xAC00 && c <= 0xD7AF) || (c >= 0xFF00 && c <= 0xFFEF))
                {
                    return true;
                }
            }
            if (noTags.Contains("\\") || noTags.Contains("[") || noTags.Contains("]") || noTags.Contains("——") || noTags.Contains("...."))
            {
                return true;
            }
            return !Regex.IsMatch(noTags, "[а-яА-ЯёЁa-zA-Z0-9]{2,}");
        }

        private string StripEmojiGlyphs(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            StringBuilder sb = new StringBuilder(s.Length);
            for (int i = 0; i < s.Length; i++)
            {
                char ch = s[i];
                if (char.IsSurrogate(ch)) continue;
                int code = (int)ch;
                if ((code >= 0x2600 && code <= 0x27BF) || code == 0xFE0F || code == 0xFE0E || code == 0x200D || code == 0x25A1) continue;
                sb.Append(ch);
            }
            return sb.ToString();
        }

        private string StripCjk(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            s = s.Replace("\uff0c", ", ").Replace("\u3002", ". ").Replace("\uff01", "! ").Replace("\uff1f", "? ").Replace("\uff1a", ": ").Replace("\uff1b", "; ");
            StringBuilder sb = new StringBuilder(s.Length);
            for (int i = 0; i < s.Length; i++)
            {
                int c = (int)s[i];
                if ((c >= 0x3000 && c <= 0x30FF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0xF900 && c <= 0xFAFF) || (c >= 0xAC00 && c <= 0xD7AF) || (c >= 0xFF00 && c <= 0xFFEF))
                {
                    continue;
                }
                sb.Append(s[i]);
            }
            return sb.ToString();
        }

        private string FixCompanionRussianGender(string s)
        {
            if (_language != "ru" || string.IsNullOrEmpty(s)) return s;
            string[,] pairs = new string[,]
            {
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|только\\s+что|сразу|не)){0,2})\\s+увидел\\b(?![а-яА-ЯёЁ])", "$1 увидела" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|только\\s+что|сразу|не)){0,2})\\s+заметил\\b(?![а-яА-ЯёЁ])", "$1 заметила" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|только\\s+что|не)){0,2})\\s+посмотрел\\b(?![а-яА-ЯёЁ])", "$1 посмотрела" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|сразу|конечно|не)){0,2})\\s+узнал\\b(?![а-яА-ЯёЁ])", "$1 узнала" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|сразу|всё|не)){0,2})\\s+понял\\b(?![а-яА-ЯёЁ])", "$1 поняла" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|мне|тут|сам|не)){0,2})\\s+показала\\b(?![а-яА-ЯёЁ])", "$1 показал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|там|тут|сам|не)){0,2})\\s+открыла\\b(?![а-яА-ЯёЁ])", "$1 открыл" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|мне|тут|сам|не)){0,2})\\s+прислала\\b(?![а-яА-ЯёЁ])", "$1 прислал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|мне|тут|сам|не)){0,2})\\s+скинула\\b(?![а-яА-ЯёЁ])", "$1 скинул" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|тут|сам|не)){0,2})\\s+загрузила\\b(?![а-яА-ЯёЁ])", "$1 загрузил" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же))?)\\s+рад\\b(?![а-яА-ЯёЁ])", "$1 рада" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же))?)\\s+уверен\\b(?![а-яА-ЯёЁ])", "$1 уверена" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же))?)\\s+готов\\b(?![а-яА-ЯёЁ])", "$1 готова" },
                { "(?i)\\b([Яя](?:\\s+(?:и|ведь|уже|тоже))?)\\s+сам\\b(?![а-яА-ЯёЁ])", "$1 сама" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|просто|же|ведь))?)\\s+сказал\\b(?![а-яА-ЯёЁ])", "$1 сказала" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|просто|сама|тоже))?)\\s+сделал\\b(?![а-яА-ЯёЁ])", "$1 сделала" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:наверное|сильно|очень|уже|сегодня))?)\\s+устала\\b(?![а-яА-ЯёЁ])", "$1 устал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|наконец|снова|сегодня))?)\\s+пришла\\b(?![а-яА-ЯёЁ])", "$1 пришёл" },
                { "(?i)\\b([Яя](?:\\s+(?:тоже|просто|уже|случайно|не)){0,2})\\s+ошибся\\b(?![а-яА-ЯёЁ])", "$1 ошиблась" },
                { "(?i)\\b([Яя](?:\\s+(?:тоже|просто|уже|совсем|не)){0,2})\\s+забыл\\b(?![а-яА-ЯёЁ])", "$1 забыла" },
                { "(?i)\\b([Яя](?:\\s+(?:тоже|сильно|очень|уже|не)){0,2})\\s+устал\\b(?![а-яА-ЯёЁ])", "$1 устала" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|тоже|вчера|сегодня|там|сам|не)){0,2})\\s+видела\\b(?![а-яА-ЯёЁ])", "$1 видел" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|тоже|вчера|сегодня|там|сам|не)){0,2})\\s+смотрела\\b(?![а-яА-ЯёЁ])", "$1 смотрел" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|всё|сам|наконец|тоже|не)){0,2})\\s+поняла\\b(?![а-яА-ЯёЁ])", "$1 понял" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|сам|всё-таки|тоже|не)){0,2})\\s+решила\\b(?![а-яА-ЯёЁ])", "$1 решил" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:в\\s+этом|тут|наверное|вообще))?)\\s+права\\b(?![а-яА-ЯёЁ])", "$1 прав" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|сам|ведь|просто))?)\\s+сказала\\b(?![а-яА-ЯёЁ])", "$1 сказал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|сам|всё|сегодня))?)\\s+сделала\\b(?![а-яА-ЯёЁ])", "$1 сделал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|там|тут|сегодня))?)\\s+была\\b(?![а-яА-ЯёЁ])", "$1 был" },
                { "(?i)(?<![а-яА-ЯёЁ])обидки(?![а-яА-ЯёЁ])", "обиды" },
                { "(?i)(?<![а-яА-ЯёЁ])обидок(?![а-яА-ЯёЁ])", "обид" },
                { "(?i)(?<![а-яА-ЯёЁ])обидка(?![а-яА-ЯёЁ])", "обида" },
                { "(?i)(?<![а-яА-ЯёЁ])обидку(?![а-яА-ЯёЁ])", "обиду" },
                { "(?i)(?<![а-яА-ЯёЁ])обидке(?![а-яА-ЯёЁ])", "обиде" },
                { "(?i)(?<![а-яА-ЯёЁ])обидкам(?![а-яА-ЯёЁ])", "обидам" },
                { "(?i)(?<![а-яА-ЯёЁ])обидками(?![а-яА-ЯёЁ])", "обидами" }
            };
            string res = s;
            for (int i = 0; i < pairs.GetLength(0); i++)
            {
                res = Regex.Replace(res, pairs[i, 0], pairs[i, 1]);
            }
            return res;
        }

        private bool HasUnexpectedLatin(string replyText, string userText)
        {
            if (_language != "ru") return false;
            string u = userText ?? "";
            int cyrU = Regex.Matches(u, "[а-яА-ЯёЁ]").Count;
            int latU = Regex.Matches(u, "[a-zA-Z]").Count;
            if (latU >= 8 && latU > cyrU * 2) return false;
            string s = RE_ANY_BRACKET.Replace(replyText ?? "", " ");
            s = Regex.Replace(s, "(?:https?://)?[a-zA-Z0-9_-]+(?:\\.[a-zA-Z0-9_-]+)+(?:/[^\\s]*)?", " ");
            string uLow = u.ToLowerInvariant();
            string allowed = "|monika|yuri|sayori|natsuki|ddlc|mas|just|ok|fps|ping|vpn|pc|cpu|gpu|ram|vram|wifi|ai|gpt|chatgpt|gemini|deepseek|claude|ollama|qwen|chrome|youtube|steam|discord|twitch|spotify|google|github|reddit|telegram|tiktok|minecraft|roblox|fortnite|gta|cs2|tf2|ultrakill|garfield|kart|lichess|chess|windows|android|ios|iphone|pixel|rtx|ryzen|intel|nvidia|amd|vs|lol|gg|ez|afk|npc|rpg|mmo|pvp|pve|hd|4k|bsod|exe|txt|json|py|ps1|alt|ctrl|shift|enter|esc|tab|win|rgb|ssd|hdd|usb|hdmi|led|s|a|b|c|d|";
            MatchCollection mc = Regex.Matches(s, "[a-zA-Z][a-zA-Z0-9]{2,}");
            foreach (Match m in mc)
            {
                string wl = m.Value.ToLowerInvariant();
                if (allowed.IndexOf("|" + wl + "|", StringComparison.Ordinal) >= 0) continue;
                if (uLow.Contains(wl)) continue;
                return true;
            }
            return false;
        }

        private string CleanLeakedEnglishCompanion(string s)
        {
            if (_language != "ru" || string.IsNullOrEmpty(s)) return s;
            string[,] pairs = new string[,]
            {
                { "(?i)\\bactually\\b", "на самом деле" },
                { "(?i)\\breally\\b", "правда" },
                { "(?i)\\bsorry\\b", "прости" },
                { "(?i)\\bmaybe\\b", "может быть" },
                { "(?i)\\banyway\\b", "впрочем" },
                { "(?i)\\bliterally\\b", "буквально" },
                { "(?i)\\bhonestly\\b", "честно говоря" },
                { "(?i)\\bseriously\\b", "серьёзно" },
                { "(?i)\\bprobably\\b", "наверное" },
                { "(?i)\\bdefinitely\\b", "точно" },
                { "(?i)\\bobviously\\b", "очевидно" },
                { "(?i)\\bwhatever\\b", "как угодно" },
                { "(?i)\\bplease\\b", "пожалуйста" },
                { "(?i)\\bthanks\\b", "спасибо" },
                { "(?i)\\bvibe\\b", "настроение" },
                { "(?i)\\bmood\\b", "настроение" },
                { "(?i)\\bfeeling\\b", "чувство" },
                { "(?i)\\bfeelings\\b", "чувства" },
                { "(?i)\\bhappy\\b", "рада" },
                { "(?i)\\bsad\\b", "грустно" },
                { "(?i)\\bunderstand\\b", "понимаю" }
            };
            string res = s;
            for (int i = 0; i < pairs.GetLength(0); i++)
            {
                res = Regex.Replace(res, pairs[i, 0], pairs[i, 1]);
            }
            return res;
        }

        private string RepairTruncatedCompanionTail(string s)
        {
            if (string.IsNullOrEmpty(s) || s.Length < 28) return s ?? "";
            char last = s[s.Length - 1];
            if (last == '.' || last == '!' || last == '?' || last == '…' || last == '»' || last == '"' || last == ')') return s;
            if (last == ',' || last == ';' || last == ':' || last == '—' || last == '-')
            {
                string tr = s.TrimEnd(',', ';', ':', '—', '-', ' ');
                return tr.Length > 0 ? (tr + "...") : "";
            }
            int lastEnd = Math.Max(Math.Max(s.LastIndexOf('.'), s.LastIndexOf('!')), Math.Max(s.LastIndexOf('?'), s.LastIndexOf('…')));
            if (lastEnd >= (int)(s.Length * 0.45))
            {
                string tailAfter = s.Substring(lastEnd + 1).Trim();
                if (tailAfter.Length > 0 && tailAfter.Length < 65)
                {
                    return s.Substring(0, lastEnd + 1).Trim();
                }
            }
            if (s.Length >= 45)
            {
                string tr2 = Regex.Replace(s, "\\s+(?:и|а|но|что|чтобы|или|как|если|когда|где|к|в|на|с|по|за|от|до|из|у|о|об|для|при|без|про|не)$", "", RegexOptions.IgnoreCase).TrimEnd(',', ';', ':', '—', '-', ' ');
                if (tr2.Length > 0) return tr2 + "...";
            }
            return s;
        }

        private void ParseEmotionAndText(string raw, out string emo, out string cleanText, out bool isGlitch)
        {
            emo = "normal";
            isGlitch = false;
            string t = raw ?? "";
            t = RE_THINK.Replace(t, "");
            t = RE_THINK_OPEN.Replace(t, "");
            // Markdown-ссылки [текст](https://...) -> текст до вырезания тегов!
            t = Regex.Replace(t, "\\[([^\\]\\n]{1,80})\\]\\(https?://[^)\\s]{4,300}\\)", "$1", RegexOptions.IgnoreCase);
            Match m = RE_EMO_TAG.Match(t);
            string tag = "";
            if (m.Success)
            {
                tag = m.Groups[1].Value.ToLowerInvariant();
            }
            else
            {
                Match mb = RE_ANY_BRACKET.Match(t);
                if (mb.Success && mb.Value.IndexOf(':') < 0 && mb.Value.Length <= 46)
                {
                    MatchCollection wts = Regex.Matches(mb.Value.ToLowerInvariant(), "[а-яёa-z_]{3,24}");
                    foreach (Match wm in wts)
                    {
                        string cand = wm.Value;
                        if (cand == "улыбка" || cand == "улыбается" || cand == "смеётся" || cand == "смеется" || cand == "хихикает" || cand == "смущается" || cand == "смущение" || cand == "краснеет" || cand == "подмигивает" || cand == "дразнит" || cand == "усмехается" || cand == "грустит" || cand == "грусть" || cand == "тревога" || cand == "злость" || cand == "злится" || cand == "ревность" || cand == "ревнует" || cand == "безумие" || cand == "обида" || cand == "удивление" || cand == "задумалась" || cand == "нежно")
                        {
                            tag = cand;
                            break;
                        }
                    }
                }
            }
            if (tag.Length > 0)
            {
                if (tag == "улыбка" || tag == "улыбается" || tag == "радость" || tag == "весело" || tag == "счастлива" || tag == "довольна" || tag == "happy" || tag == "smile") emo = "happy";
                else if (tag == "восторг" || tag == "радостно" || tag == "excited") emo = "lean_smile";
                else if (tag == "смех" || tag == "смеётся" || tag == "смеется" || tag == "хихикает" || tag == "laugh") emo = "laugh";
                else if (tag == "смущение" || tag == "смущается" || tag == "краснеет" || tag == "румянец" || tag == "застенчиво" || tag == "blush" || tag == "shy") emo = "blush";
                else if (tag == "растерянность" || tag == "вспыхнула" || tag == "flustered") emo = "flustered";
                else if (tag == "удивление" || tag == "удивилась" || tag == "шок" || tag == "шокирована" || tag == "surprise" || tag == "shock") emo = "surprised";
                else if (tag == "задумчивость" || tag == "думает" || tag == "задумалась" || tag == "размышляет" || tag == "think") emo = "think";
                else if (tag == "обожание" || tag == "нежно" || tag == "нежность" || tag == "любовь" || tag == "влюблённо" || tag == "влюбленно" || tag == "тепло" || tag == "fond" || tag == "adore") emo = "pet";
                else if (tag == "подмигивает" || tag == "подмигнула" || tag == "флирт" || tag == "флиртует" || tag == "wink") emo = "wink";
                else if (tag == "дразнит" || tag == "ухмылка" || tag == "усмешка" || tag == "усмехается" || tag == "ирония" || tag == "сарказм" || tag == "хитро" || tag == "tease" || tag == "smug") emo = "tease";
                else if (tag == "обида" || tag == "обижается" || tag == "обиженно" || tag == "дуется" || tag == "pout") emo = "pout";
                else if (tag == "грусть" || tag == "грустит" || tag == "грустно" || tag == "печаль" || tag == "печально" || tag == "слёзы" || tag == "слезы" || tag == "плачет" || tag == "меланхолия" || tag == "sad") emo = "sad";
                else if (tag == "тревога" || tag == "тревожно" || tag == "волнение" || tag == "волнуется" || tag == "переживает" || tag == "worried") emo = "worried";
                else if (tag == "злость" || tag == "злится" || tag == "зло" || tag == "гнев" || tag == "ярость" || tag == "раздражение" || tag == "раздражается" || tag == "angry") emo = "angry";
                else if (tag == "ревность" || tag == "ревнует" || tag == "jealous") emo = "jealous";
                else if (tag == "безумие" || tag == "безумно" || tag == "одержимость" || tag == "яндере" || tag == "пристально" || tag == "crazy" || tag == "yandere") { emo = "lean"; isGlitch = true; }
            }
            t = Regex.Replace(t, "\\\\[\\[\\]\\(\\)\\{\\}]", " ");
            t = RE_ANY_BRACKET.Replace(t, "");
            t = Regex.Replace(t, "(?im)^\\s*(?:моника|monika)\\s*[:\\-]\\s*", "");
            t = Regex.Replace(t, "(?im)^\\s*(?:я\\s+(?:слегка\\s+|тихо\\s+|хитро\\s+)?(?:улыбаюсь|подмигиваю|усмехаюсь|смеюсь|смотрю|вздыхаю|краснею)|(?:улыбаясь|подмигивая|усмехаясь|с\\s+(?:лёгкой\\s+)?(?:улыбкой|усмешкой|харизмой)))[^:\\n]{0,95}:\\s*", "");
            t = Regex.Replace(t, "(?i),\\s*(?:monika|моника|yuri|юри)(?=[?!.,\\s\"»]|$)", "");
            t = Regex.Replace(t, "(?i)^\\s*(?:юри|yuri)\\s*[.,!?…:]+\\s*", "");
            t = Regex.Replace(t, "(?m)^\\s*[-•*]\\s+", "");
            t = t.Replace("\\", " ").Replace("[", "").Replace("]", "").Replace("{", "").Replace("}", "");
            t = RE_ASTERISK.Replace(t, "");
            t = RE_PAREN_ACT.Replace(t, "");
            t = StripEmojiGlyphs(StripCjk(t));
            t = CleanLeakedEnglishCompanion(t);
            t = Regex.Replace(t, "\u2014(?:\\s*\u2014)+", "—");
            t = Regex.Replace(t, "\\.{4,}", "...");
            t = Regex.Replace(t, "(?<!\\.)\\.\\.(?!\\.)", "...");
            t = Regex.Replace(t, ",\\s*,+", ",");
            t = Regex.Replace(t, "\\.\\s*([!?])", "$1");
            t = Regex.Replace(t, "([!?])\\s*\\.", "$1");
            t = Regex.Replace(t, ",\\s*([.!?])", "$1");
            t = Regex.Replace(t, "([.!?…])([А-ЯЁ])", "$1 $2");
            string noOpener = RE_OPENER.Replace(t, "");
            if (noOpener.Trim().Length > 18) t = noOpener;
            string noTail = RE_TAIL.Replace(t, "");
            if (noTail.Trim().Length > 8) t = noTail;
            t = FixCompanionRussianGender(t);
            t = RE_SPACES.Replace(t, " ").Trim();
            if (t.Length >= 4 && ((t[0] == '"' && t[t.Length - 1] == '"') || (t[0] == '«' && t[t.Length - 1] == '»')))
            {
                t = t.Substring(1, t.Length - 2).Trim();
            }
            if (t.IndexOf('"') >= 0 && t.IndexOf('"') == t.LastIndexOf('"'))
            {
                t = t.Trim('"').Trim();
            }
            t = RepairTruncatedCompanionTail(t);
            if (!Regex.IsMatch(t, "[а-яА-ЯёЁa-zA-Z0-9]")) t = "";
            cleanText = t.Length > 0 ? t : "...";
        }

        private void CleanupResources()
        {
            if (_closingCleanly) return;
            _closingCleanly = true;
            try { UnloadOllamaVramAsync(true); } catch { }
            try { SaveSettings(); } catch { }
            try { SaveCompanionChatHistory(); } catch { }
            try { if (_tickTimer != null) { _tickTimer.Stop(); _tickTimer.Dispose(); } } catch { }
            try { if (_trayIcon != null) { _trayIcon.Visible = false; _trayIcon.Dispose(); } } catch { }
            try { if (_trayHeartIcon != null) _trayHeartIcon.Dispose(); } catch { }
            try { if (_heartFont != null) _heartFont.Dispose(); } catch { }
            try { if (_bubble != null && !_bubble.IsDisposed) { _bubble.AllowClose = true; _bubble.Close(); _bubble.Dispose(); } } catch { }
            try { if (_gameToast != null && !_gameToast.IsDisposed) { _gameToast.AllowClose = true; _gameToast.Close(); _gameToast.Dispose(); } } catch { }
            try { if (_chatForm != null && !_chatForm.IsDisposed) { _chatForm.AllowClose = true; _chatForm.Close(); _chatForm.Dispose(); } } catch { }
            try { if (_chibiForm != null && !_chibiForm.IsDisposed) { _chibiForm.AllowClose = true; _chibiForm.Close(); _chibiForm.Dispose(); } } catch { }
            try { if (_laserForm != null && !_laserForm.IsDisposed) { _laserForm.AllowClose = true; _laserForm.Close(); _laserForm.Dispose(); } } catch { }
            try { if (_consoleForm != null && !_consoleForm.IsDisposed) { _consoleForm.AllowClose = true; _consoleForm.Close(); _consoleForm.Dispose(); } } catch { }
            try { if (_bsodForm != null && !_bsodForm.IsDisposed) { _bsodForm.AllowClose = true; _bsodForm.Close(); _bsodForm.Dispose(); } } catch { }
            List<Bitmap> toDispose = new List<Bitmap>();
            foreach (KeyValuePair<string, Bitmap> kv in _scaledSprites) { if (kv.Value != null && !toDispose.Contains(kv.Value)) toDispose.Add(kv.Value); }
            foreach (KeyValuePair<string, Bitmap> kv in _baseSprites) { if (kv.Value != null && !toDispose.Contains(kv.Value)) toDispose.Add(kv.Value); }
            foreach (Bitmap bd in toDispose) { try { bd.Dispose(); } catch { } }
            try { if (File.Exists(_pidPath)) File.Delete(_pidPath); } catch { }
            try { if (File.Exists(_stopFlagPath)) File.Delete(_stopFlagPath); } catch { }
            try { if (!string.IsNullOrEmpty(_cmdPath) && File.Exists(_cmdPath)) File.Delete(_cmdPath); } catch { }
        }

        private void CloseAll()
        {
            CleanupResources();
            try { this.Close(); } catch { }
            Application.Exit();
        }
    }

    public static class Launcher
    {
        public static void Run(string gameDir)
        {
            Run(gameDir, false, false);
        }

        public static void Run(string gameDir, bool startHidden)
        {
            Run(gameDir, startHidden, false);
        }

        public static void Run(string gameDir, bool startHidden, bool spawnChibi)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object sender, ThreadExceptionEventArgs te)
            {
                try
                {
                    string errLog = Path.Combine(Path.Combine(Path.Combine(gameDir, "Submods"), "AI_Chat"), "companion_error.log");
                    File.WriteAllText(errLog, te.Exception.ToString(), Encoding.UTF8);
                    MessageBox.Show("Ошибка в окне Моники-компаньона:\n\n" + te.Exception.Message, "Моника-компаньон", MessageBoxButtons.OK, MessageBoxIcon.Error);
                }
                catch { }
            };
            Application.Run(new MonikaOverlayForm(gameDir, startHidden, spawnChibi));
        }
    }
}

'@
    Add-Type -TypeDefinition $code -ReferencedAssemblies @('System', 'System.Core', 'System.Windows.Forms', 'System.Drawing', 'System.Web.Extensions') -IgnoreWarnings
    [System.IO.File]::AppendAllText($bootPath, "[3] C# compiled OK, launching Monika...`r`n", [System.Text.Encoding]::UTF8)
    [MonikaCompanionApp.Launcher]::Run($GameDir, [bool]$StartHidden, [bool]$SpawnChibi)
} catch {
    $errTxt = $_.Exception.ToString()
    try { [System.IO.File]::WriteAllText($logPath, $errTxt, [System.Text.Encoding]::UTF8) } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show("Failed to launch Monika Companion:`r`n`r`n" + $_.Exception.Message + "`r`n`r`nDetails saved to companion_error.log", 'Monika Companion', 'OK', 'Error') | Out-Null
    } catch { }
}
