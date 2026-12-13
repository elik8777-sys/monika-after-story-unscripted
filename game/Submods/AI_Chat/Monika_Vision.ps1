param(
    [string]$GameDir = ""
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $GameDir) {
    $GameDir = Split-Path -Parent (Split-Path -Parent $scriptDir)
}
$GameDir = $GameDir.Trim().Trim('"').TrimEnd('\', '/')
$logPath = Join-Path $scriptDir 'vision_error.log'
try {
    if (Test-Path $logPath) { try { Remove-Item $logPath -Force } catch { } }
    Add-Type -AssemblyName System
    Add-Type -AssemblyName System.Core
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Web.Extensions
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

namespace MonikaVisionApp
{
    public class VisionForm : Form
    {
        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        private static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool DestroyIcon(IntPtr handle);

        [DllImport("kernel32.dll")]
        private static extern bool SetProcessWorkingSetSize(IntPtr hProcess, IntPtr dwMinimumWorkingSetSize, IntPtr dwMaximumWorkingSetSize);

        private void TrimVisionMemory()
        {
            try
            {
                GC.Collect();
                GC.WaitForPendingFinalizers();
                SetProcessWorkingSetSize(Process.GetCurrentProcess().Handle, new IntPtr(-1), new IntPtr(-1));
            }
            catch { }
        }

        private string _gameDir;
        private string _submodDir;
        private string _memoryPath;
        private string _syncPath;
        private string _sayIpcPath;
        private string _profilePath;
        private string _charPath;
        private string _installBatPath;

        private Label _statusLbl;
        private Button _installBtn;
        private Button _btnScreen;
        private Button _btnPhoto;
        private Button _btnLive;
        private ComboBox _cmbInterval;
        private ComboBox _cmbLang;
        private string _settingsPath;
        private string _language = "en";
        private Button _btnPin;
        private Panel _previewPanel;
        private PictureBox _previewBox;
        private Label _previewCaption;
        private Button _btnClearPreview;
        private RichTextBox _chatBox;
        private TextBox _inputBox;
        private Button _btnSend;
        private System.Windows.Forms.Timer _liveTimer;
        private Icon _appIcon;
        private List<Font> _ownedFonts = new List<Font>();
        private Font _fontName;
        private Font _fontBody;
        private Font _fontNote;

        private readonly object _syncFileLock = new object();
        private readonly object _histLock = new object();
        private List<Dictionary<string, string>> _sessionHistory = new List<Dictionary<string, string>>();
        private bool _busy = false;
        private bool _closing = false;
        private bool _liveEyesOn = false;
        private bool _pinnedOnTop = true;
        private string _cachedVisionModel = "";
        private string _cachedChatModel = "";
        private string _lastSeenDesc = "";
        private string _lastSeenLabel = "";
        private string _lastDdlcCue = "";
        private byte[] _lastScreenFingerprint = null;
        private DateTime _lastAutoLookUtc = DateTime.MinValue;
        private string _lastLiveWindowTitle = "";

        private static readonly Regex RE_THINK = new Regex("<think>.*?</think>", RegexOptions.Singleline | RegexOptions.IgnoreCase | RegexOptions.Compiled);
        private static readonly Regex RE_THINK_OPEN = new Regex("<think>.*$", RegexOptions.Singleline | RegexOptions.IgnoreCase | RegexOptions.Compiled);
        private static readonly Regex RE_BRACKET = new Regex("\\[[^\\]]{1,120}\\]", RegexOptions.Compiled);
        private static readonly Regex RE_SPACES = new Regex("\\s{2,}", RegexOptions.Compiled);

        private static readonly Regex RE_VISION_SLOP = new Regex(
            "(?:на\\s+(?:этом\\s+|тво[её]м\\s+)?(?:экране|скриншоте|фото(?:графии)?|изображении|картинке|снимке)\\s+(?:я\\s+)?(?:вижу|видно|изображ[её]н|показан|представлен|находит)|"
            + "^\\s*(?:ого|ух\\s+ты|вау|ох|о),?\\s+(?:я\\s+)?вижу\\s+(?:на\\s+экране|открыт|рабочий\\s+стол|браузер|окно|картинк|фото)|"
            + "выглядит\\s+(?:очень\\s+|довольно\\s+)?(?:интересно|круто|классно|здорово|атмосферно|уютно|мило)[!.]|"
            + "как\\s+(?:твоя\\s+)?(?:виртуальная\\s+)?девушка|я\\s+ценю\\s+наше\\s+общение|чем\\s+(?:я\\s+)?могу\\s+(?:тебе\\s+)?помочь|"
            + "расскажи\\s+лучше|лучше\\s+расскажи|какую\\s+игру\\s+(?:ты\\s+)?прош[её]л|какой\\s+фильм\\s+(?:ты\\s+)?посмотрел|"
            + "^\\s*я\\s+(?:слегка\\s+|тихо\\s+|хитро\\s+)?(?:улыбаюсь|подмигиваю|усмехаюсь|смеюсь|смотрю\\s+на\\s+тебя)[^\\n]{0,70}(?:говорю|отвечаю|:)|"
            + "различн[а-яё]+\\s+изображени[а-яё]*|ты\\s+всегда\\s+можешь\\s+рассказать\\s+мне|рассказать\\s+мне\\s+о\\s+своих\\s+интересах|интересно,\\s+зачем\\s+тебе\\s+это\\s+нужно|но\\s+я\\s+здесь,\\s+рядом,\\s+и\\s+ты\\s+всегда|"
            + "(?:давай|может|хочешь|попробуй|можно|стоит|лучше|предлагаю)[^.!?…]{0,40}(?:отвлеч[а-яё]*|развлеч[а-яё]*|переключ[а-яё]*\\s+внимани)|"
            + "отвлеч[а-яё]*\\s+(?:через|на|с\\s+помощью)\\s+(?:игр|фильм|видео|музык)|(?:может|давай|хочешь),?\\s+(?:поиграем|сыграем)\\s+(?:в\\s+игр|во\\s+что-?нибудь)|"
            + "говорю\\s+с\\s+(?:харизмой|улыбкой|усмешкой)\\s*:|,\\s*monika\\s*[?!.])",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );

        private static readonly Regex RE_BOT_TAIL = new Regex(
            "(?:^|[.!?…])\\s*(?:а\\s+ты\\s+как\\s+(?:считаешь|думаешь)|что\\s+ты\\s+об\\s+этом\\s+думаешь|чем\\s+(?:я\\s+)?могу\\s+(?:тебе\\s+)?помочь|береги\\s+себя[^.!?…]{0,40}|(?:но\\s+я\\s+(?:всегда\\s+)?(?:здесь|рядом)[^.!?…]{0,30}(?:и\\s+)?)?ты\\s+всегда\\s+можешь\\s+(?:на\\s+меня\\s+рассчитывать|рассказать\\s+мне[^.!?…]{0,55}|поделиться\\s+со\\s+мной[^.!?…]{0,55})|расскажи\\s+(?:мне\\s+)?(?:подробнее|поподробнее)|(?:кстати,?\\s+|а\\s+)?(?:расскажи\\s+лучше|лучше\\s+расскажи|давай\\s+лучше\\s+поговорим)[^.!?…]{0,120}|(?:кстати,?\\s+|а\\s+)?(?:какую\\s+(?:игру|книгу)|какой\\s+(?:фильм|сериал)|что\\s+у\\s+тебя\\s+нового|как\\s+прош[её]л\\s+(?:твой\\s+)?день)[^.!?…]{0,90}|(?:давай|может|хочешь|попробуй|можно|стоит|лучше|если\\s+хочешь)[^.!?…]{0,45}(?:отвлеч[а-яё]*|развлеч[а-яё]*|поигра(?:ем|ть)\\s+(?:в|во)|сыгра(?:ем|ть)\\s+(?:в|во|парти)|займ(?:ись|ёмся)\\s+чем-?нибудь)[^.!?…]{0,80})[.!?…\\s]*$",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );

        private static readonly Regex RE_BAD_COHERENCE = new Regex(
            "(?:(?:^|[.!?…\\s])ты\\s+сам[!?.]+|(?:о\\s+ч[её]м|что|зачем|почему|куда|с\\s+кем)\\s+он\\s+(?:говорит|пишет|смотрит|открыл|сидит|делает|переписыва))",
            RegexOptions.IgnoreCase | RegexOptions.Compiled
        );

        private Font MakeFont(string family, float size, FontStyle style)
        {
            Font f = new Font(family, size, style);
            _ownedFonts.Add(f);
            return f;
        }

        public VisionForm(string gameDir)
        {
            try { ServicePointManager.Expect100Continue = false; ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072 | SecurityProtocolType.Tls; } catch { }
            _gameDir = (gameDir ?? "").Trim();
            _submodDir = Path.Combine(Path.Combine(_gameDir, "Submods"), "AI_Chat");
            _memoryPath = Path.Combine(_submodDir, "monika_ai_memory.json");
            _settingsPath = Path.Combine(_submodDir, "companion_settings.json");
            LoadSharedLanguage();
            _syncPath = Path.Combine(_submodDir, "companion_sync.json");
            _sayIpcPath = Path.Combine(_submodDir, "companion_say.json");
            _profilePath = Path.Combine(_submodDir, "my_profile.txt");
            _charPath = Path.Combine(_submodDir, "my_character.txt");
            string rootDir = Path.GetDirectoryName(_gameDir);
            _installBatPath = !string.IsNullOrEmpty(rootDir) ? Path.Combine(rootDir, "Install_Vision_Model.bat") : "";

            try { ServicePointManager.Expect100Continue = false; } catch { }

            this.Text = VL("Monika — Eyes", "Monika — Ojos", "Monika — Olhos", "Monika — Yeux", "Monika — Occhi", "Monika — Augen", "Моника — Глаза");
            this.Size = new Size(400, 540);
            this.MinimumSize = new Size(340, 400);
            this.StartPosition = FormStartPosition.Manual;
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            this.Location = new Point(Math.Max(wa.Left + 8, wa.Right - this.Width - 16), Math.Max(wa.Top + 8, wa.Bottom - this.Height - 16));
            this.TopMost = _pinnedOnTop;
            this.BackColor = Color.FromArgb(24, 15, 22);
            this.ForeColor = Color.FromArgb(252, 238, 246);
            this.AllowDrop = true;
            this.KeyPreview = true;
            _appIcon = CreateEyeIcon();
            if (_appIcon != null) this.Icon = _appIcon;

            _fontName = MakeFont("Segoe UI", 9.6f, FontStyle.Bold);
            _fontBody = MakeFont("Segoe UI", 9.8f, FontStyle.Regular);
            _fontNote = MakeFont("Segoe UI", 8.6f, FontStyle.Italic);

            BuildUi();

            this.DragEnter += OnFormDragEnter;
            this.DragDrop += OnFormDragDrop;
            this.KeyDown += OnFormKeyDown;
            this.FormClosing += OnFormClosingHandler;

            _liveTimer = new System.Windows.Forms.Timer();
            _liveTimer.Interval = 3500;
            _liveTimer.Tick += OnLiveTick;

            AppendChatMessage(GetSpeakerMonika(), VL("I'm here. Hit Screen, drop an image, or press Ctrl+V — let's take a look together.", "Aquí estoy. Pulsa Pantalla, suelta una foto o usa Ctrl+V — mirémoslo juntos.", "Estou aqui. Aperte Tela, solte uma foto ou use Ctrl+V — vamos olhar juntos.", "Je suis là. Clique sur Écran, glisse une image ou fais Ctrl+V — regardons ensemble.", "Eccomi qui. Premi Schermo, trascina un'immagine o premi Ctrl+V — guardiamola insieme.", "Ich bin da. Klick auf Bildschirm, zieh ein Bild rein oder drück Strg+V — schauen wir es uns gemeinsam an.", "Я здесь. Жми «Экран», кидай сюда фотку или просто жми Ctrl+V — посмотрим вместе."), Color.FromArgb(245, 166, 202));
            CheckVisionModelAsync();
        }

        private Icon CreateEyeIcon()
        {
            try
            {
                using (Bitmap bmp = new Bitmap(24, 24, PixelFormat.Format32bppArgb))
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.Clear(Color.Transparent);
                    using (SolidBrush outer = new SolidBrush(Color.FromArgb(255, 240, 247)))
                    using (Pen border = new Pen(Color.FromArgb(224, 118, 164), 1.8f))
                    using (SolidBrush iris = new SolidBrush(Color.FromArgb(42, 184, 114)))
                    using (SolidBrush pupil = new SolidBrush(Color.FromArgb(24, 20, 28)))
                    using (SolidBrush glint = new SolidBrush(Color.White))
                    {
                        g.FillEllipse(outer, 2, 5, 20, 14);
                        g.DrawEllipse(border, 2, 5, 20, 14);
                        g.FillEllipse(iris, 7, 7, 10, 10);
                        g.FillEllipse(pupil, 10, 10, 4, 4);
                        g.FillEllipse(glint, 9, 8, 2, 2);
                    }
                    IntPtr hIcon = bmp.GetHicon();
                    try { return (Icon)Icon.FromHandle(hIcon).Clone(); }
                    finally { DestroyIcon(hIcon); }
                }
            }
            catch { return null; }
        }

        private void StyleBtn(Button b, Color bg, Color border, Color fg)
        {
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderColor = border;
            b.FlatAppearance.BorderSize = 1;
            b.BackColor = bg;
            b.ForeColor = fg;
            b.Cursor = Cursors.Hand;
            b.Font = MakeFont("Segoe UI", 8.8f, FontStyle.Bold);
        }

        private string VL(string en, string es, string pt, string fr, string it, string de, string ru)
        {
            if (_language == "ru") return ru;
            if (_language == "es") return es;
            if (_language == "pt") return pt;
            if (_language == "fr") return fr;
            if (_language == "it") return it;
            if (_language == "de") return de;
            return en;
        }

        private string GetSpeakerMonika()
        {
            return (_language == "ru") ? "Моника" : "Monika";
        }

        private string GetSpeakerYou()
        {
            return VL("You", "Tú", "Você", "Toi", "Tu", "Du", "Ты");
        }

        private void LoadSharedLanguage()
        {
            try
            {
                string[] paths = new string[] { _memoryPath, _settingsPath };
                JavaScriptSerializer jss = new JavaScriptSerializer();
                for (int i = 0; i < paths.Length; i++)
                {
                    string raw = ReadSharedText(paths[i]);
                    if (string.IsNullOrEmpty(raw)) continue;
                    Dictionary<string, object> d = jss.Deserialize<Dictionary<string, object>>(raw);
                    if (d != null && d.ContainsKey("language") && d["language"] != null)
                    {
                        string lg = d["language"].ToString().Trim().ToLowerInvariant();
                        if (lg == "en" || lg == "es" || lg == "pt" || lg == "fr" || lg == "it" || lg == "de" || lg == "ru") { _language = lg; return; }
                    }
                }
            }
            catch { }
        }

        private void SaveSharedLanguage(string code)
        {
            if (code != "en" && code != "es" && code != "pt" && code != "fr" && code != "it" && code != "de" && code != "ru") return;
            _language = code;
            try
            {
                if (!Directory.Exists(_submodDir)) Directory.CreateDirectory(_submodDir);
                string[] paths = new string[] { _settingsPath, _memoryPath };
                JavaScriptSerializer jss = new JavaScriptSerializer();
                for (int i = 0; i < paths.Length; i++)
                {
                    if (i == 1 && !File.Exists(paths[i])) continue;
                    Dictionary<string, object> d = null;
                    string raw = ReadSharedText(paths[i]);
                    if (!string.IsNullOrEmpty(raw)) { try { d = jss.Deserialize<Dictionary<string, object>>(raw); } catch { d = null; } }
                    if (d == null) d = new Dictionary<string, object>();
                    d["language"] = code;
                    string tmp = paths[i] + ".lang.tmp";
                    File.WriteAllText(tmp, jss.Serialize(d), Encoding.UTF8);
                    try
                    {
                        if (File.Exists(paths[i])) File.Delete(paths[i]);
                        File.Move(tmp, paths[i]);
                    }
                    catch
                    {
                        try { File.WriteAllText(paths[i], jss.Serialize(d), Encoding.UTF8); } catch { }
                        try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                    }
                }
            }
            catch { }
        }

        private void ApplyLanguageToUi()
        {
            this.Text = VL("Monika — Eyes", "Monika — Ojos", "Monika — Olhos", "Monika — Yeux", "Monika — Occhi", "Monika — Augen", "Моника — Глаза");
            if (_btnScreen != null) _btnScreen.Text = VL("Screen", "Pantalla", "Tela", "Écran", "Schermo", "Bildschirm", "Экран");
            if (_btnPhoto != null) _btnPhoto.Text = VL("Photo", "Foto", "Foto", "Photo", "Foto", "Foto", "Фото");
            if (_btnLive != null) _btnLive.Text = _liveEyesOn
                ? VL("Eyes: ON", "Ojos: ON", "Olhos: ON", "Yeux: ON", "Occhi: ON", "Augen: AN", "Глаза: ВКЛ")
                : VL("Eyes: OFF", "Ojos: OFF", "Olhos: OFF", "Yeux: OFF", "Occhi: OFF", "Augen: AUS", "Глаза: ВЫКЛ");
            if (_btnPin != null) _btnPin.Text = VL("Pin", "Fijar", "Fixar", "Épingler", "Fissa", "Anpinnen", "Поверх");
            if (_installBtn != null) _installBtn.Text = VL("Install Vision", "Instalar Vision", "Instalar Vision", "Installer Vision", "Installa Vision", "Vision install.", "Установить Vision");
            if (_statusLbl != null && !_busy)
            {
                if (!string.IsNullOrEmpty(_cachedVisionModel))
                    _statusLbl.Text = VL("Ready", "Listo", "Pronto", "Prêt", "Pronto", "Bereit", "Готово") + " · " + _cachedVisionModel + (string.IsNullOrEmpty(_cachedChatModel) ? "" : (" + " + _cachedChatModel));
                else if (_installBtn != null && _installBtn.Visible)
                    _statusLbl.Text = VL("Vision model needed (qwen2.5vl:3b)", "Falta modelo Vision (qwen2.5vl:3b)", "Falta modelo Vision (qwen2.5vl:3b)", "Modèle Vision requis (qwen2.5vl:3b)", "Serve il modello Vision (qwen2.5vl:3b)", "Vision-Modell nötig (qwen2.5vl:3b)", "Нужна Vision-модель (qwen2.5vl:3b)");
                else
                    _statusLbl.Text = VL("Connecting to Ollama...", "Conectando con Ollama...", "Conectando ao Ollama...", "Connexion à Ollama...", "Connessione a Ollama...", "Verbinde mit Ollama...", "Подключаюсь к Ollama...");
            }
        }

        private void BuildUi()
        {
            // 1) Compact Toolbar (single clean row)
            Panel topBar = new Panel();
            topBar.Dock = DockStyle.Top;
            topBar.Height = 44;
            topBar.BackColor = Color.FromArgb(36, 20, 32);

            _btnScreen = new Button();
            _btnScreen.Text = "Screen";
            _btnScreen.Location = new Point(8, 7);
            _btnScreen.Size = new Size(72, 30);
            StyleBtn(_btnScreen, Color.FromArgb(196, 62, 122), Color.FromArgb(242, 160, 198), Color.White);
            _btnScreen.Click += delegate { TriggerScreenLook(false); };
            topBar.Controls.Add(_btnScreen);

            _btnPhoto = new Button();
            _btnPhoto.Text = "Photo";
            _btnPhoto.Location = new Point(86, 7);
            _btnPhoto.Size = new Size(64, 30);
            StyleBtn(_btnPhoto, Color.FromArgb(66, 36, 58), Color.FromArgb(190, 118, 154), Color.FromArgb(255, 236, 246));
            _btnPhoto.Click += delegate { PickOrPastePhotoSmart(); };
            topBar.Controls.Add(_btnPhoto);

            _btnLive = new Button();
            _btnLive.Text = "Eyes: OFF";
            _btnLive.Location = new Point(156, 7);
            _btnLive.Size = new Size(94, 30);
            StyleBtn(_btnLive, Color.FromArgb(52, 30, 46), Color.FromArgb(148, 98, 128), Color.FromArgb(228, 196, 214));
            _btnLive.Click += delegate { ToggleLiveEyes(); };
            topBar.Controls.Add(_btnLive);

            _cmbInterval = new ComboBox();
            _cmbInterval.DropDownStyle = ComboBoxStyle.DropDownList;
            _cmbInterval.FlatStyle = FlatStyle.Flat;
            _cmbInterval.BackColor = Color.FromArgb(46, 26, 40);
            _cmbInterval.ForeColor = Color.FromArgb(252, 236, 244);
            _cmbInterval.Font = MakeFont("Segoe UI", 8.6f, FontStyle.Regular);
            _cmbInterval.Items.AddRange(new object[] { "15s", "25s", "45s", "90s" });
            _cmbInterval.SelectedIndex = 1;
            _cmbInterval.Location = new Point(256, 10);
            _cmbInterval.Size = new Size(48, 24);
            topBar.Controls.Add(_cmbInterval);

            _btnPin = new Button();
            _btnPin.Text = "Pin";
            _btnPin.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnPin.Location = new Point(310, 7);
            _btnPin.Size = new Size(66, 30);
            StyleBtn(_btnPin, Color.FromArgb(118, 48, 86), Color.FromArgb(236, 152, 194), Color.White);
            _btnPin.Click += delegate
            {
                _pinnedOnTop = !_pinnedOnTop;
                this.TopMost = _pinnedOnTop;
                _btnPin.BackColor = _pinnedOnTop ? Color.FromArgb(118, 48, 86) : Color.FromArgb(48, 28, 42);
                _btnPin.ForeColor = _pinnedOnTop ? Color.White : Color.FromArgb(196, 162, 182);
            };
            topBar.Controls.Add(_btnPin);
            this.Controls.Add(topBar);

            // 2) Thin Status Strip + Install button (only shown when Vision model missing)
            Panel statusStrip = new Panel();
            statusStrip.Dock = DockStyle.Top;
            statusStrip.Height = 26;
            statusStrip.BackColor = Color.FromArgb(30, 17, 27);

            _statusLbl = new Label();
            _statusLbl.Text = VL("Connecting to Ollama...", "Conectando con Ollama...", "Conectando ao Ollama...", "Connexion à Ollama...", "Connessione a Ollama...", "Verbinde mit Ollama...", "Подключаюсь к Ollama...");
            _statusLbl.ForeColor = Color.FromArgb(196, 158, 180);
            _statusLbl.Font = MakeFont("Segoe UI", 8.2f, FontStyle.Regular);
            _statusLbl.AutoSize = true;
            _statusLbl.Location = new Point(10, 5);
            statusStrip.Controls.Add(_statusLbl);

            _installBtn = new Button();
            _installBtn.Text = "Install Vision";
            _installBtn.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _installBtn.Location = new Point(262, 2);
            _installBtn.Size = new Size(116, 22);
            _installBtn.Visible = false;
            StyleBtn(_installBtn, Color.FromArgb(184, 54, 112), Color.FromArgb(242, 160, 198), Color.White);
            _installBtn.Font = MakeFont("Segoe UI", 7.8f, FontStyle.Bold);
            _installBtn.Click += delegate { LaunchVisionInstaller(); };
            _cmbLang = new ComboBox();
            _cmbLang.DropDownStyle = ComboBoxStyle.DropDownList;
            _cmbLang.FlatStyle = FlatStyle.Flat;
            _cmbLang.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _cmbLang.BackColor = Color.FromArgb(46, 26, 40);
            _cmbLang.ForeColor = Color.FromArgb(252, 236, 244);
            _cmbLang.Font = MakeFont("Segoe UI", 8.0f, FontStyle.Bold);
            _cmbLang.Items.AddRange(new object[] { "EN", "ES", "PT", "FR", "IT", "DE", "RU" });
            _cmbLang.SelectedIndex = (_language == "es") ? 1 : ((_language == "pt") ? 2 : ((_language == "fr") ? 3 : ((_language == "it") ? 4 : ((_language == "de") ? 5 : ((_language == "ru") ? 6 : 0)))));
            _cmbLang.Location = new Point(332, 2);
            _cmbLang.Size = new Size(46, 22);
            _cmbLang.SelectedIndexChanged += delegate
            {
                if (_cmbLang.SelectedItem != null)
                {
                    SaveSharedLanguage(_cmbLang.SelectedItem.ToString().ToLowerInvariant());
                    ApplyLanguageToUi();
                }
            };
            statusStrip.Controls.Add(_cmbLang);
            _installBtn.Location = new Point(210, 2);
            statusStrip.Controls.Add(_installBtn);
            this.Controls.Add(statusStrip);

            // 3) Collapsible Compact Thumbnail Preview (hidden until an image is captured/dropped!)
            _previewPanel = new Panel();
            _previewPanel.Dock = DockStyle.Top;
            _previewPanel.Height = 112;
            _previewPanel.BackColor = Color.FromArgb(18, 10, 16);
            _previewPanel.Visible = false;
            _previewPanel.Padding = new Padding(8, 6, 8, 6);

            _previewBox = new PictureBox();
            _previewBox.Location = new Point(8, 6);
            _previewBox.Size = new Size(168, 98);
            _previewBox.SizeMode = PictureBoxSizeMode.Zoom;
            _previewBox.BackColor = Color.FromArgb(12, 7, 11);
            _previewPanel.Controls.Add(_previewBox);

            _previewCaption = new Label();
            _previewCaption.Location = new Point(184, 10);
            _previewCaption.Size = new Size(172, 86);
            _previewCaption.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            _previewCaption.ForeColor = Color.FromArgb(224, 188, 208);
            _previewCaption.Font = MakeFont("Segoe UI", 8.4f, FontStyle.Regular);
            _previewCaption.Text = "";
            _previewPanel.Controls.Add(_previewCaption);

            _btnClearPreview = new Button();
            _btnClearPreview.Text = "×";
            _btnClearPreview.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnClearPreview.Location = new Point(358, 4);
            _btnClearPreview.Size = new Size(22, 22);
            StyleBtn(_btnClearPreview, Color.FromArgb(46, 24, 38), Color.FromArgb(132, 82, 112), Color.FromArgb(238, 198, 220));
            _btnClearPreview.Click += delegate { _previewPanel.Visible = false; };
            _previewPanel.Controls.Add(_btnClearPreview);
            this.Controls.Add(_previewPanel);

            // 4) Bottom Chat Input Bar (write naturally, press Enter to chat or Ctrl+V to paste photo!)
            Panel bottomBar = new Panel();
            bottomBar.Dock = DockStyle.Bottom;
            bottomBar.Height = 46;
            bottomBar.BackColor = Color.FromArgb(34, 19, 30);
            bottomBar.Padding = new Padding(8, 8, 8, 8);

            _inputBox = new TextBox();
            _inputBox.Location = new Point(8, 9);
            _inputBox.Size = new Size(310, 28);
            _inputBox.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            _inputBox.BackColor = Color.FromArgb(48, 28, 42);
            _inputBox.ForeColor = Color.FromArgb(255, 242, 248);
            _inputBox.BorderStyle = BorderStyle.FixedSingle;
            _inputBox.Font = MakeFont("Segoe UI", 10.0f, FontStyle.Regular);
            _inputBox.KeyDown += delegate(object s, KeyEventArgs ke)
            {
                if (ke.KeyCode == Keys.Enter)
                {
                    ke.SuppressKeyPress = true;
                    SubmitChatOrCommand();
                }
            };
            bottomBar.Controls.Add(_inputBox);

            _btnSend = new Button();
            _btnSend.Text = ">";
            _btnSend.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            _btnSend.Location = new Point(324, 8);
            _btnSend.Size = new Size(52, 29);
            StyleBtn(_btnSend, Color.FromArgb(196, 62, 122), Color.FromArgb(242, 160, 198), Color.White);
            _btnSend.Font = MakeFont("Segoe UI", 10.5f, FontStyle.Bold);
            _btnSend.Click += delegate { SubmitChatOrCommand(); };
            bottomBar.Controls.Add(_btnSend);
            this.Controls.Add(bottomBar);

            // 5) Clean Conversational Chat Area (fills remaining height)
            _chatBox = new RichTextBox();
            _chatBox.Dock = DockStyle.Fill;
            _chatBox.ReadOnly = true;
            _chatBox.BorderStyle = BorderStyle.None;
            _chatBox.BackColor = Color.FromArgb(24, 15, 22);
            _chatBox.ForeColor = Color.FromArgb(252, 238, 246);
            _chatBox.Font = _fontBody;
            this.Controls.Add(_chatBox);
            _chatBox.BringToFront();
            ApplyLanguageToUi();
        }

        private double GetSelectedIntervalSec()
        {
            if (_cmbInterval == null || _cmbInterval.SelectedItem == null) return 25.0;
            string s = _cmbInterval.SelectedItem.ToString().Replace("с", "").Replace("s", "").Trim();
            int v;
            if (int.TryParse(s, out v) && v >= 10) return (double)v;
            return 25.0;
        }

        private void ToggleLiveEyes()
        {
            _liveEyesOn = !_liveEyesOn;
            _btnLive.Text = _liveEyesOn ? VL("Eyes: ON", "Ojos: ON", "Olhos: ON", "Yeux: ON", "Occhi: ON", "Augen: AN", "Глаза: ВКЛ") : VL("Eyes: OFF", "Ojos: OFF", "Olhos: OFF", "Yeux: OFF", "Occhi: OFF", "Augen: AUS", "Глаза: ВЫКЛ");
            _btnLive.BackColor = _liveEyesOn ? Color.FromArgb(46, 138, 88) : Color.FromArgb(52, 30, 46);
            _btnLive.ForeColor = _liveEyesOn ? Color.White : Color.FromArgb(228, 196, 214);
            if (_liveEyesOn)
            {
                _lastAutoLookUtc = DateTime.MinValue;
                _lastScreenFingerprint = null;
                _lastLiveWindowTitle = "";
                string secStr = ((int)GetSelectedIntervalSec()).ToString(CultureInfo.InvariantCulture);
                AppendSystemNote(VL("Live Eyes ON — checking your screen now, on window switch, or every " + secStr + "s.", "Ojos en vivo ON — mirando tu pantalla ahora, al cambiar de ventana o cada " + secStr + "s.", "Olhos ao vivo ON — olhando sua tela agora, ao trocar de janela ou a cada " + secStr + "s.", "Yeux en direct ON — je regarde ton écran maintenant, au changement de fenêtre ou toutes les " + secStr + "s.", "Occhi live ON — controllo lo schermo ora, al cambio finestra o ogni " + secStr + "s.", "Live-Augen AN — ich schaue jetzt, beim Fensterwechsel oder alle " + secStr + "s auf deinen Bildschirm.", "Живые глаза включены — смотрю экран сейчас и дальше при смене окна или каждые " + secStr + "с."));
                if (_liveTimer != null && !_liveTimer.Enabled) _liveTimer.Start();
                TriggerScreenLook(true);
            }
            else
            {
                if (_liveTimer != null && _liveTimer.Enabled) _liveTimer.Stop();
                AppendSystemNote(VL("Live Eyes OFF — I'll only look when you click Screen or Photo.", "Ojos en vivo OFF — solo miraré cuando pulses Pantalla o Foto.", "Olhos ao vivo OFF — só vou olhar quando você clicar em Tela ou Foto.", "Yeux en direct OFF — je regarderai seulement quand tu cliques sur Écran ou Photo.", "Occhi live OFF — guarderò solo quando clicchi Schermo o Foto.", "Live-Augen AUS — ich schaue nur, wenn du auf Bildschirm oder Foto klickst.", "Живые глаза выключены — смотрю только по кнопке «Экран» или «Фото»."));
            }
        }

        private void OnFormKeyDown(object sender, KeyEventArgs e)
        {
            if (e.Control && e.KeyCode == Keys.V)
            {
                if (Clipboard.ContainsImage() || Clipboard.ContainsFileDropList())
                {
                    e.SuppressKeyPress = true;
                    PastePhotoFromClipboard();
                }
            }
            else if (e.Alt && e.KeyCode == Keys.S)
            {
                e.SuppressKeyPress = true;
                TriggerScreenLook(false);
            }
            else if (e.Alt && e.KeyCode == Keys.F)
            {
                e.SuppressKeyPress = true;
                PickOrPastePhotoSmart();
            }
        }

        private void OnFormDragEnter(object sender, DragEventArgs e)
        {
            if (e.Data.GetDataPresent(DataFormats.FileDrop)) e.Effect = DragDropEffects.Copy;
        }

        private void OnFormDragDrop(object sender, DragEventArgs e)
        {
            try
            {
                string[] files = e.Data.GetData(DataFormats.FileDrop) as string[];
                if (files != null && files.Length > 0 && File.Exists(files[0]))
                {
                    AnalyzeFilePath(files[0]);
                }
            }
            catch { }
        }

        private void OnFormClosingHandler(object sender, FormClosingEventArgs e)
        {
            _closing = true;
            try { if (_liveTimer != null) _liveTimer.Stop(); } catch { }
            if (!string.IsNullOrEmpty(_cachedVisionModel))
            {
                string vm = _cachedVisionModel;
                ThreadPool.QueueUserWorkItem(delegate { UnloadModelQuick(vm); });
            }
        }

        private void UnloadModelQuick(string modelName)
        {
            try
            {
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> p = new Dictionary<string, object>();
                p["model"] = modelName;
                p["messages"] = new object[0];
                p["keep_alive"] = 0;
                byte[] b = Encoding.UTF8.GetBytes(jss.Serialize(p));
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/chat");
                req.Method = "POST";
                req.ContentType = "application/json; charset=utf-8";
                req.ContentLength = b.Length;
                req.Timeout = 2500;
                req.Proxy = null;
                using (Stream st = req.GetRequestStream()) { st.Write(b, 0, b.Length); }
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse()) { }
            }
            catch { }
        }

        private void AppendChatMessage(string speaker, string text, Color nameCol)
        {
            if (this.IsDisposed || _closing) return;
            _chatBox.SelectionStart = _chatBox.TextLength;
            _chatBox.SelectionLength = 0;
            _chatBox.SelectionColor = nameCol;
            _chatBox.SelectionFont = _fontName;
            _chatBox.AppendText(speaker + "\r\n");
            _chatBox.SelectionColor = Color.FromArgb(255, 240, 247);
            _chatBox.SelectionFont = _fontBody;
            _chatBox.AppendText((text ?? "").Trim() + "\r\n\r\n");
            _chatBox.ScrollToCaret();
        }

        private void AppendSystemNote(string note)
        {
            if (this.IsDisposed || _closing) return;
            _chatBox.SelectionStart = _chatBox.TextLength;
            _chatBox.SelectionLength = 0;
            _chatBox.SelectionColor = Color.FromArgb(164, 130, 152);
            _chatBox.SelectionFont = _fontNote;
            _chatBox.AppendText(note.Trim() + "\r\n\r\n");
            _chatBox.ScrollToCaret();
        }

        private void ShowCompactPreview(Image img, string caption)
        {
            if (this.IsDisposed || _closing || img == null) return;
            try
            {
                Image old = _previewBox.Image;
                int pw = img.Width;
                int ph = img.Height;
                if (pw > 320)
                {
                    ph = Math.Max(1, (int)Math.Round(ph * (320.0 / (double)pw)));
                    pw = 320;
                }
                Bitmap thumb = new Bitmap(pw, ph, PixelFormat.Format24bppRgb);
                using (Graphics tg = Graphics.FromImage(thumb))
                {
                    tg.InterpolationMode = InterpolationMode.HighQualityBilinear;
                    tg.DrawImage(img, 0, 0, pw, ph);
                }
                _previewBox.Image = thumb;
                _previewCaption.Text = caption ?? "";
                _previewPanel.Visible = true;
                if (old != null) old.Dispose();
                TrimVisionMemory();
            }
            catch { }
        }

        private void LaunchVisionInstaller()
        {
            if (!string.IsNullOrEmpty(_installBatPath) && File.Exists(_installBatPath))
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo(_installBatPath);
                    psi.UseShellExecute = true;
                    Process.Start(psi);
                    AppendSystemNote(VL("Launched Install_Vision_Model.bat — once the download finishes, click Screen or Photo.", "Se abrió Install_Vision_Model.bat — cuando termine la descarga, pulsa Pantalla o Foto.", "Install_Vision_Model.bat iniciado — quando terminar o download, clique em Tela ou Foto.", "Install_Vision_Model.bat lancé — dès que le téléchargement est fini, clique sur Écran ou Photo.", "Avviato Install_Vision_Model.bat — appena finisce il download, clicca Schermo o Foto.", "Install_Vision_Model.bat gestartet — sobald der Download fertig ist, klick auf Bildschirm oder Foto.", "Запущен Install_Vision_Model.bat — как только загрузка завершится, жми «Экран» или «Фото»."));
                    return;
                }
                catch { }
            }
            MessageBox.Show(VL("Run Install_Vision_Model.bat in your game folder (or run: ollama pull qwen2.5vl:3b).", "Ejecuta Install_Vision_Model.bat en la carpeta del juego (o usa: ollama pull qwen2.5vl:3b).", "Execute Install_Vision_Model.bat na pasta do jogo (ou rode: ollama pull qwen2.5vl:3b).", "Lance Install_Vision_Model.bat dans le dossier du jeu (ou exécute : ollama pull qwen2.5vl:3b).", "Esegui Install_Vision_Model.bat nella cartella del gioco (oppure: ollama pull qwen2.5vl:3b).", "Starte Install_Vision_Model.bat im Spielordner (oder führe aus: ollama pull qwen2.5vl:3b).", "Запусти Install_Vision_Model.bat в папке игры (или выполни: ollama pull qwen2.5vl:3b)."), VL("Monika — Eyes", "Monika — Ojos", "Monika — Olhos", "Monika — Yeux", "Monika — Occhi", "Monika — Augen", "Моника — Глаза"), MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private string FindOllamaExe()
        {
            string c1 = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs\\Ollama\\ollama.exe");
            if (File.Exists(c1)) return c1;
            string c2 = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Ollama\\ollama.exe");
            if (File.Exists(c2)) return c2;
            return "ollama";
        }

        private List<string> FetchOllamaModelsWithWake()
        {
            for (int attempt = 0; attempt < 2; attempt++)
            {
                try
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
                        List<string> names = new List<string>();
                        if (obj != null && obj.ContainsKey("models") && obj["models"] is ArrayList)
                        {
                            foreach (object item in (ArrayList)obj["models"])
                            {
                                Dictionary<string, object> m = item as Dictionary<string, object>;
                                if (m != null && m.ContainsKey("name") && m["name"] != null) names.Add(m["name"].ToString());
                            }
                        }
                        return names;
                    }
                }
                catch
                {
                    if (attempt == 0)
                    {
                        try
                        {
                            ProcessStartInfo psi = new ProcessStartInfo(FindOllamaExe(), "serve");
                            psi.CreateNoWindow = true;
                            psi.UseShellExecute = false;
                            psi.WindowStyle = ProcessWindowStyle.Hidden;
                            Process.Start(psi);
                            Thread.Sleep(1800);
                        }
                        catch { }
                    }
                }
            }
            return new List<string>();
        }

        private void ResolveModels(out string vModel, out string cModel)
        {
            vModel = "";
            cModel = "";
            List<string> names = FetchOllamaModelsWithWake();
            if (names.Count == 0) return;

            string[] vPrefs = new string[] { "qwen3-vl:8b", "qwen2.5vl:7b", "gemma3:12b", "llama3.2-vision:11b", "llama3.2-vision", "qwen3-vl:4b", "qwen3-vl", "qwen2.5vl:3b", "qwen2.5vl", "gemma3:4b", "minicpm-v", "llava", "bakllava", "moondream", "pixtral" };
            foreach (string p in vPrefs)
            {
                foreach (string n in names)
                {
                    if (n.Equals(p, StringComparison.OrdinalIgnoreCase) || n.StartsWith(p, StringComparison.OrdinalIgnoreCase))
                    {
                        vModel = n;
                        break;
                    }
                }
                if (vModel.Length > 0) break;
            }

            string[] cPrefs = new string[] { "qwen2.5:7b", "qwen2.5:7b-instruct", "qwen3:8b", "gemma2:9b", "qwen3:4b", "gemma3:4b", "qwen2.5:3b", "llama3.2:3b", "qwen2.5:1.5b", "llama3.2:1b", "llama3.1:8b" };
            foreach (string p in cPrefs)
            {
                foreach (string n in names)
                {
                    if (n.Equals(p, StringComparison.OrdinalIgnoreCase) || n.StartsWith(p, StringComparison.OrdinalIgnoreCase))
                    {
                        cModel = n;
                        break;
                    }
                }
                if (cModel.Length > 0) break;
            }
            if (cModel.Length == 0 && names.Count > 0) cModel = names[0];
            _cachedVisionModel = vModel;
            _cachedChatModel = cModel;
        }

        private void CheckVisionModelAsync()
        {
            ThreadPool.QueueUserWorkItem(delegate
            {
                string vm, cm;
                ResolveModels(out vm, out cm);
                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closing)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            if (this.IsDisposed || _closing) return;
                            if (!string.IsNullOrEmpty(vm))
                            {
                                _statusLbl.Text = VL("Ready", "Listo", "Pronto", "Prêt", "Pronto", "Bereit", "Готово") + " · " + vm + (string.IsNullOrEmpty(cm) ? "" : (" + " + cm));
                                _statusLbl.ForeColor = Color.FromArgb(148, 224, 174);
                                _installBtn.Visible = false;
                            }
                            else
                            {
                                _statusLbl.Text = VL("Vision model needed (qwen2.5vl:3b)", "Falta modelo Vision (qwen2.5vl:3b)", "Falta modelo Vision (qwen2.5vl:3b)", "Modèle Vision requis (qwen2.5vl:3b)", "Serve il modello Vision (qwen2.5vl:3b)", "Vision-Modell nötig (qwen2.5vl:3b)", "Нужна Vision-модель (qwen2.5vl:3b)");
                                _statusLbl.ForeColor = Color.FromArgb(255, 184, 134);
                                _installBtn.Visible = true;
                            }
                        });
                    }
                }
                catch { }
            });
        }

        private string EncodeImageBase64Jpeg(Image src, int maxW, long quality)
        {
            if (src == null || src.Width <= 0 || src.Height <= 0) return "";
            try
            {
                int nw = Math.Min(maxW, src.Width);
                int nh = Math.Max(1, (int)Math.Round(src.Height * ((double)nw / (double)src.Width)));
                using (Bitmap scaled = new Bitmap(nw, nh, PixelFormat.Format24bppRgb))
                {
                    using (Graphics gs = Graphics.FromImage(scaled))
                    {
                        gs.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        gs.Clear(Color.White);
                        gs.DrawImage(src, 0, 0, nw, nh);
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
                        else scaled.Save(ms, ImageFormat.Jpeg);
                        return Convert.ToBase64String(ms.ToArray());
                    }
                }
            }
            catch { return ""; }
        }

        private byte[] ComputeTinyFingerprint(Bitmap bmp)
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

        private double FingerprintDiffPercent(byte[] a, byte[] b)
        {
            if (a == null || b == null || a.Length != b.Length) return 100.0;
            long sum = 0;
            for (int i = 0; i < a.Length; i++) sum += Math.Abs((int)a[i] - (int)b[i]);
            return ((double)sum / (double)(a.Length * 255)) * 100.0;
        }

        private bool IsFullscreenGameRunning()
        {
            try
            {
                IntPtr fg = GetForegroundWindow();
                if (fg == IntPtr.Zero) return false;
                uint pid = 0;
                GetWindowThreadProcessId(fg, out pid);
                if (pid == 0) return false;
                string pn = "";
                using (Process p = Process.GetProcessById((int)pid))
                {
                    pn = (p.ProcessName ?? "").ToLowerInvariant();
                }
                string[] games = new string[] { "hl2", "tf_win64", "cs2", "csgo", "dota2", "gta5", "robloxplayerbeta", "fortniteclient-win64-shipping", "ultrakill", "eldenring", "cyberpunk2077", "valorant-win64-shipping", "javaw" };
                for (int i = 0; i < games.Length; i++)
                {
                    if (pn == games[i]) return true;
                }
            }
            catch { }
            return false;
        }

        private string GetForegroundWindowTitleSafe()
        {
            try
            {
                IntPtr cur = GetForegroundWindow();
                for (int hops = 0; hops < 18 && cur != IntPtr.Zero; hops++)
                {
                    if (cur != this.Handle && IsWindowVisible(cur))
                    {
                        StringBuilder sb = new StringBuilder(256);
                        int n = GetWindowText(cur, sb, sb.Capacity);
                        if (n > 0)
                        {
                            string t = sb.ToString().Trim();
                            string tl = t.ToLowerInvariant();
                            if (t.Length >= 2 && tl != "program manager" && tl != "моника — глаза" && tl != "monika — eyes" && tl != "monika — ojos" && tl != "monika — olhos" && tl != "monika — yeux" && tl != "monika — occhi" && tl != "monika — augen" && tl != "моника-компаньон")
                            {
                                return t;
                            }
                        }
                    }
                    cur = GetWindow(cur, 2); // GW_HWNDNEXT
                }
            }
            catch { }
            return "";
        }

        private void OnLiveTick(object sender, EventArgs e)
        {
            if (!_liveEyesOn || _busy || _closing) return;
            if (IsFullscreenGameRunning()) return;
            double intervalSec = GetSelectedIntervalSec();
            string curFgTitle = GetForegroundWindowTitleSafe();
            bool titleChanged = !string.IsNullOrEmpty(curFgTitle) && !curFgTitle.Equals(_lastLiveWindowTitle, StringComparison.OrdinalIgnoreCase);
            double minWait = titleChanged ? Math.Min(intervalSec, 12.0) : intervalSec;
            if (_lastAutoLookUtc != DateTime.MinValue && (DateTime.UtcNow - _lastAutoLookUtc).TotalSeconds < minWait) return;
            TriggerScreenLook(true);
        }

        private void TriggerScreenLook(bool autoLive)
        {
            if (_busy || _closing) return;
            string fgTitleNow = GetForegroundWindowTitleSafe();
            double prevOp = this.Opacity;
            bool needHideSelf = this.Visible && this.WindowState != FormWindowState.Minimized;
            try
            {
                if (needHideSelf)
                {
                    this.Opacity = 0.0;
                    Application.DoEvents();
                    Thread.Sleep(70);
                }
                Rectangle bounds = Screen.PrimaryScreen.Bounds;
                using (Bitmap full = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format24bppRgb))
                {
                    using (Graphics g = Graphics.FromImage(full))
                    {
                        g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size);
                    }
                    if (needHideSelf)
                    {
                        this.Opacity = prevOp > 0.1 ? prevOp : 1.0;
                    }
                    byte[] fp = ComputeTinyFingerprint(full);
                    bool titleChanged = !string.IsNullOrEmpty(fgTitleNow) && !fgTitleNow.Equals(_lastLiveWindowTitle, StringComparison.OrdinalIgnoreCase);
                    if (autoLive && !titleChanged && _lastScreenFingerprint != null && FingerprintDiffPercent(fp, _lastScreenFingerprint) < 3.0)
                    {
                        return;
                    }
                    _lastAutoLookUtc = DateTime.UtcNow;
                    _lastScreenFingerprint = fp;
                    if (!string.IsNullOrEmpty(fgTitleNow)) _lastLiveWindowTitle = fgTitleNow;
                    string b64 = EncodeImageBase64Jpeg(full, autoLive ? 832 : 960, autoLive ? 68L : 74L);
                    if (string.IsNullOrEmpty(b64)) return;
                    string scrWord = VL("Screen", "Pantalla", "Tela", "Écran", "Schermo", "Bildschirm", "Экран");
                    string lbl = !string.IsNullOrEmpty(fgTitleNow) ? fgTitleNow : scrWord;
                    ShowCompactPreview(full, scrWord + "\n" + (lbl.Length > 48 ? (lbl.Substring(0, 48) + "…") : lbl));
                    string q = autoLive ? "" : (_inputBox.Text ?? "").Trim();
                    if (!autoLive) _inputBox.Text = "";
                    RunVisionAndMonikaReplyAsync(b64, lbl, q, false, autoLive);
                }
            }
            catch
            {
                this.Opacity = 1.0;
            }
        }

        private void PickOrPastePhotoSmart()
        {
            if (_busy) return;
            try
            {
                if (Clipboard.ContainsImage())
                {
                    PastePhotoFromClipboard();
                    return;
                }
            }
            catch { }
            PickPhotoFromDialog();
        }

        private void PickPhotoFromDialog()
        {
            if (_busy) return;
            try
            {
                using (OpenFileDialog ofd = new OpenFileDialog())
                {
                    ofd.Title = VL("Choose a photo or image for Monika", "Elige una foto o imagen para Monika", "Escolha uma foto ou imagem para a Monika", "Choisis une photo ou une image pour Monika", "Scegli una foto o un'immagine per Monika", "Wähle ein Foto oder Bild für Monika", "Выбери фото или картинку для Моники");
                    ofd.Filter = VL("Images (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|All files (*.*)|*.*", "Imágenes (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Todos los archivos (*.*)|*.*", "Imagens (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Todos os arquivos (*.*)|*.*", "Images (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Tous les fichiers (*.*)|*.*", "Immagini (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Tutti i file (*.*)|*.*", "Bilder (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Alle Dateien (*.*)|*.*", "Изображения (*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif)|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.tif|Все файлы (*.*)|*.*");
                    if (ofd.ShowDialog(this) == DialogResult.OK && !string.IsNullOrEmpty(ofd.FileName))
                    {
                        AnalyzeFilePath(ofd.FileName);
                    }
                }
            }
            catch { }
        }

        private void PastePhotoFromClipboard()
        {
            if (_busy) return;
            try
            {
                if (Clipboard.ContainsImage())
                {
                    using (Image img = Clipboard.GetImage())
                    {
                        string b64 = EncodeImageBase64Jpeg(img, 1024, 78L);
                        if (!string.IsNullOrEmpty(b64))
                        {
                            string clipLbl = VL("Clipboard image", "Imagen del portapapeles", "Imagem da área de transferência", "Image du presse-papiers", "Immagine dagli appunti", "Bild aus Zwischenablage", "Фото из буфера обмена");
                            ShowCompactPreview(img, clipLbl);
                            string q = (_inputBox.Text ?? "").Trim();
                            _inputBox.Text = "";
                            RunVisionAndMonikaReplyAsync(b64, clipLbl, q, true, false);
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
                                AnalyzeFilePath(fp);
                                return;
                            }
                        }
                    }
                }
                AppendSystemNote(VL("No image in clipboard — copy a photo (or press Win+Shift+S) and hit Ctrl+V.", "No hay imagen en el portapapeles — copia una foto (o usa Win+Shift+S) y pulsa Ctrl+V.", "Nenhuma imagem na área de transferência — copie uma foto (ou use Win+Shift+S) e aperte Ctrl+V.", "Aucune image dans le presse-papiers — copie une image (ou fais Win+Shift+S) puis Ctrl+V.", "Nessuna immagine negli appunti — copia una foto (o premi Win+Shift+S) e premi Ctrl+V.", "Kein Bild in der Zwischenablage — kopiere ein Foto (oder drück Win+Shift+S) und dann Strg+V.", "В буфере нет картинки — скопируй фото (или Win+Shift+S) и жми Ctrl+V."));
            }
            catch { }
        }

        private void AnalyzeFilePath(string path)
        {
            if (_busy || string.IsNullOrEmpty(path) || !File.Exists(path)) return;
            try
            {
                byte[] raw = File.ReadAllBytes(path);
                using (MemoryStream ms = new MemoryStream(raw))
                using (Image img = Image.FromStream(ms))
                {
                    string b64 = EncodeImageBase64Jpeg(img, 1024, 78L);
                    if (string.IsNullOrEmpty(b64)) return;
                    string fn = Path.GetFileName(path);
                    ShowCompactPreview(img, VL("Photo:\n", "Foto:\n", "Foto:\n", "Photo :\n", "Foto:\n", "Foto:\n", "Фото:\n") + fn);
                    string q = (_inputBox.Text ?? "").Trim();
                    _inputBox.Text = "";
                    RunVisionAndMonikaReplyAsync(b64, fn, q, true, false);
                }
            }
            catch
            {
                AppendSystemNote(VL("Could not open that file as an image (PNG, JPG, GIF, or BMP required).", "No se pudo abrir el archivo como imagen (se requiere PNG, JPG, GIF o BMP).", "Não foi possível abrir o arquivo como imagem (PNG, JPG, GIF ou BMP).", "Impossible d'ouvrir ce fichier comme image (PNG, JPG, GIF ou BMP requis).", "Impossibile aprire il file come immagine (serve PNG, JPG, GIF o BMP).", "Konnte diese Datei nicht als Bild öffnen (PNG, JPG, GIF oder BMP erforderlich).", "Не получилось открыть файл как картинку (нужен PNG, JPG, GIF или BMP)."));
            }
        }

        private void SubmitChatOrCommand()
        {
            if (_busy) return;
            string txt = (_inputBox.Text ?? "").Trim();
            _inputBox.Text = "";
            if (txt.Length == 0)
            {
                TriggerScreenLook(false);
                return;
            }
            string low = txt.ToLowerInvariant();
            if (low == "/экран" || low == "/скрин" || low == "/screen" || low == "/pantalla" || low == "/tela" || low == "/ecran" || low == "/écran" || Regex.IsMatch(low, "(?:посмотри|глянь|чекни)\\s+(?:на\\s+экран|что\\s+на\\s+экране)"))
            {
                TriggerScreenLook(false);
                return;
            }
            if (low == "/фото" || low == "/photo")
            {
                PickOrPastePhotoSmart();
                return;
            }
            if (low == "/сброс" || low == "/reset" || low == "/reiniciar")
            {
                lock (_histLock) { _sessionHistory.Clear(); }
                _lastSeenDesc = "";
                _lastDdlcCue = "";
                _chatBox.Clear();
                AppendChatMessage(GetSpeakerMonika(), VL("Cleared this window's chat history. Let's start fresh.", "Borré el historial de esta ventana. Empecemos de cero.", "Limpei o histórico desta janela. Podemos recomeçar.", "J'ai réinitialisé l'historique de cette fenêtre. On repart à zéro.", "Cronologia di questa finestra cancellata. Ricominciamo da capo.", "Chatverlauf dieses Fensters gelöscht. Fangen wir neu an.", "Сбросила историю этого окна. Можем начать заново."), Color.FromArgb(245, 166, 202));
                return;
            }
            // Быстрый живой ответ Моники в контексте того, что она уже видела (без повторного долгого vision-прогона!)
            RunFastFollowupChatAsync(txt);
        }

        private string ReadSharedText(string path)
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

        private string ReadMonikaContextForVision()
        {
            StringBuilder sb = new StringBuilder();
            try
            {
                string profRaw = ReadSharedText(_profilePath);
                if (!string.IsNullOrEmpty(profRaw))
                {
                    string[] lns = profRaw.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    List<string> kept = new List<string>();
                    foreach (string l in lns)
                    {
                        string s = l.Trim();
                        if (s.Length > 0 && !s.StartsWith("#") && !Regex.IsMatch(s, "^(?:имя|ник|прозвище)\\s*[:=]\\s*(?:юри|yuri|моника|monika|сайори|нацуки)\\s*$", RegexOptions.IgnoreCase)) kept.Add(s);
                    }
                    if (kept.Count > 0) sb.AppendLine("Про игрока: " + string.Join("; ", kept.ToArray()));
                }
                string charRaw = ReadSharedText(_charPath);
                if (!string.IsNullOrEmpty(charRaw))
                {
                    string[] cl = charRaw.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    List<string> ck = new List<string>();
                    foreach (string l in cl) { string s = l.Trim(); if (s.Length > 0 && !s.StartsWith("#")) ck.Add(s); }
                    if (ck.Count > 0) sb.AppendLine("Черты характера от игрока: " + string.Join(" ", ck.ToArray()));
                }
                string memRaw = ReadSharedText(_memoryPath);
                if (!string.IsNullOrEmpty(memRaw))
                {
                    JavaScriptSerializer jss = new JavaScriptSerializer();
                    Dictionary<string, object> md = jss.Deserialize<Dictionary<string, object>>(memRaw);
                    if (md != null && md.ContainsKey("summary") && md["summary"] != null)
                    {
                        string sum = md["summary"].ToString().Trim();
                        if (sum.Length > 0) sb.AppendLine("Память Моники: " + (sum.Length > 280 ? sum.Substring(0, 280) : sum));
                    }
                }
            }
            catch { }
            return sb.ToString().Trim();
        }

        private void SyncVisionTurnToMasMemory(string userLabel, string monikaReply)
        {
            lock (_syncFileLock)
            try
            {
                if (!Directory.Exists(_submodDir)) Directory.CreateDirectory(_submodDir);
                JavaScriptSerializer jss = new JavaScriptSerializer();
                Dictionary<string, object> data = null;
                string raw = ReadSharedText(_syncPath);
                if (!string.IsNullOrEmpty(raw))
                {
                    try { data = jss.Deserialize<Dictionary<string, object>>(raw); } catch { data = null; }
                }
                if (data == null) data = new Dictionary<string, object>();
                List<Dictionary<string, string>> chatList = new List<Dictionary<string, string>>();
                if (data.ContainsKey("recent_companion_chat") && data["recent_companion_chat"] is ArrayList)
                {
                    foreach (object it in (ArrayList)data["recent_companion_chat"])
                    {
                        Dictionary<string, object> m = it as Dictionary<string, object>;
                        if (m != null && m.ContainsKey("role") && m.ContainsKey("content"))
                        {
                            Dictionary<string, string> cp = new Dictionary<string, string>();
                            cp["role"] = (m["role"] ?? "").ToString();
                            cp["content"] = (m["content"] ?? "").ToString();
                            chatList.Add(cp);
                        }
                    }
                }
                Dictionary<string, string> uEntry = new Dictionary<string, string>();
                uEntry["role"] = "user";
                uEntry["content"] = userLabel.Length > 260 ? userLabel.Substring(0, 260) : userLabel;
                Dictionary<string, string> aEntry = new Dictionary<string, string>();
                aEntry["role"] = "assistant";
                aEntry["content"] = monikaReply.Length > 320 ? monikaReply.Substring(0, 320) : monikaReply;
                chatList.Add(uEntry);
                chatList.Add(aEntry);
                if (chatList.Count > 16) chatList.RemoveRange(0, chatList.Count - 16);
                data["recent_companion_chat"] = chatList;
                data["recent_companion_chat_ts"] = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                string tmp = _syncPath + "." + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp";
                File.WriteAllText(tmp, jss.Serialize(data), Encoding.UTF8);
                try
                {
                    if (File.Exists(_syncPath)) File.Delete(_syncPath);
                    File.Move(tmp, _syncPath);
                }
                catch
                {
                    try { File.WriteAllText(_syncPath, jss.Serialize(data), Encoding.UTF8); } catch { }
                    try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                }
            }
            catch { }
        }

        private string FixVisionRussianGender(string s)
        {
            if (_language != "ru" || string.IsNullOrEmpty(s)) return s;
            string[,] pairs = new string[,]
            {
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|только\\s+что|сразу|прямо|даже|не)){0,2})\\s+увидел\\b(?![а-яА-ЯёЁ])", "$1 увидела" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|только\\s+что|сразу|даже|не)){0,2})\\s+заметил\\b(?![а-яА-ЯёЁ])", "$1 заметила" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|только\\s+что|внимательно|не)){0,2})\\s+посмотрел\\b(?![а-яА-ЯёЁ])", "$1 посмотрела" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|сразу|не)){0,2})\\s+разглядел\\b(?![а-яА-ЯёЁ])", "$1 разглядела" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|сразу|конечно|не)){0,2})\\s+узнал\\b(?![а-яА-ЯёЁ])", "$1 узнала" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|сразу|всё|не)){0,2})\\s+понял\\b(?![а-яА-ЯёЁ])", "$1 поняла" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сначала|не)){0,2})\\s+подумал\\b(?![а-яА-ЯёЁ])", "$1 подумала" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|просто|не)){0,2})\\s+думал\\b(?![а-яА-ЯёЁ])", "$1 думала" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|очень|так)){0,2})\\s+рад\\b(?![а-яА-ЯёЁ])", "$1 рада" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же|почти)){0,2})\\s+уверен\\b(?![а-яА-ЯёЁ])", "$1 уверена" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|тоже|тут|сама|же)){0,2})\\s+готов\\b(?![а-яА-ЯёЁ])", "$1 готова" },
                { "(?i)\\b([Яя](?:\\s+(?:и|ведь|уже|тоже)){0,2})\\s+сам\\b(?![а-яА-ЯёЁ])", "$1 сама" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|просто|же|ведь|не)){0,2})\\s+сказал\\b(?![а-яА-ЯёЁ])", "$1 сказала" },
                { "(?i)\\b([Яя](?:\\s+(?:уже|просто|сама|тоже|не)){0,2})\\s+сделал\\b(?![а-яА-ЯёЁ])", "$1 сделала" },
                { "(?i)\\b([Яя](?:\\s+(?:тоже|просто|уже|случайно|не)){0,2})\\s+ошибся\\b(?![а-яА-ЯёЁ])", "$1 ошиблась" },
                { "(?i)\\b([Яя](?:\\s+(?:тоже|просто|уже|совсем|не)){0,2})\\s+забыл\\b(?![а-яА-ЯёЁ])", "$1 забыла" },
                { "(?i)\\b([Яя](?:\\s+(?:тоже|просто|уже|даже|не)){0,2})\\s+удивился\\b(?![а-яА-ЯёЁ])", "$1 удивилась" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|мне|тут|сам|не)){0,2})\\s+показала\\b(?![а-яА-ЯёЁ])", "$1 показал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|там|тут|сам|не)){0,2})\\s+открыла\\b(?![а-яА-ЯёЁ])", "$1 открыл" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|мне|тут|сам|не)){0,2})\\s+прислала\\b(?![а-яА-ЯёЁ])", "$1 прислал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|мне|тут|сам|не)){0,2})\\s+скинула\\b(?![а-яА-ЯёЁ])", "$1 скинул" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|тут|сам|не)){0,2})\\s+загрузила\\b(?![а-яА-ЯёЁ])", "$1 загрузил" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:только\\s+что|уже|тут|сам|не)){0,2})\\s+выбрала\\b(?![а-яА-ЯёЁ])", "$1 выбрал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|тоже|вчера|сегодня|там|сам|не)){0,2})\\s+видела\\b(?![а-яА-ЯёЁ])", "$1 видел" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|тоже|вчера|сегодня|там|сам|не)){0,2})\\s+смотрела\\b(?![а-яА-ЯёЁ])", "$1 смотрел" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|всё|сам|наконец|тоже|не)){0,2})\\s+поняла\\b(?![а-яА-ЯёЁ])", "$1 понял" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|сам|всё-таки|тоже|не)){0,2})\\s+решила\\b(?![а-яА-ЯёЁ])", "$1 решил" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|сам|ведь|просто)){0,2})\\s+сказала\\b(?![а-яА-ЯёЁ])", "$1 сказал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|сам|всё|сегодня)){0,2})\\s+сделала\\b(?![а-яА-ЯёЁ])", "$1 сделал" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:уже|там|тут|сегодня)){0,2})\\s+была\\b(?![а-яА-ЯёЁ])", "$1 был" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:в\\s+этом|тут|наверное|вообще)){0,2})\\s+права\\b(?![а-яА-ЯёЁ])", "$1 прав" },
                { "(?i)\\b([Тт]ы(?:\\s+(?:же|ведь|уже|и)){0,2})\\s+сама\\b(?![а-яА-ЯёЁ])", "$1 сам" }
            };
            string res = s;
            for (int i = 0; i < pairs.GetLength(0); i++)
            {
                res = Regex.Replace(res, pairs[i, 0], pairs[i, 1]);
            }
            return res;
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

        private void PushReplyToCompanionBubble(string replyText, string emoHint, string targetTitle)
        {
            if (string.IsNullOrEmpty(replyText) || string.IsNullOrEmpty(_sayIpcPath)) return;
            try
            {
                if (!Directory.Exists(_submodDir)) Directory.CreateDirectory(_submodDir);
                Dictionary<string, object> d = new Dictionary<string, object>();
                d["text"] = StripEmojiGlyphs(replyText).Trim();
                d["emotion"] = string.IsNullOrEmpty(emoHint) ? "happy" : emoHint;
                d["target"] = targetTitle ?? "";
                d["ts"] = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
                JavaScriptSerializer jss = new JavaScriptSerializer();
                string tmp = _sayIpcPath + "." + Guid.NewGuid().ToString("N").Substring(0, 6) + ".tmp";
                File.WriteAllText(tmp, jss.Serialize(d), Encoding.UTF8);
                try
                {
                    if (File.Exists(_sayIpcPath)) File.Delete(_sayIpcPath);
                    File.Move(tmp, _sayIpcPath);
                }
                catch
                {
                    try { File.WriteAllText(_sayIpcPath, jss.Serialize(d), Encoding.UTF8); } catch { }
                    try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                }
            }
            catch { }
        }

        private string GuessVisionBubbleEmotion(string ddlcCue, string replyText)
        {
            string cLow = ((ddlcCue ?? "") + " " + (replyText ?? "")).ToLowerInvariant();
            if (cLow.Contains("[шок]") || cLow.Contains("тревож") || cLow.Contains("закро") && cLow.Contains("жест")) return "worried";
            if (cLow.Contains("юри") || cLow.Contains("сайори") || cLow.Contains("нацуки") || cLow.Contains("контакт")) return "jealous";
            if (cLow.Contains("купальник") || cLow.Contains("смущ") || cLow.Contains("поймала")) return "blush";
            if (cLow.Contains("[смех]") || cLow.Contains("мем")) return "laugh";
            return "tease";
        }

        private string PolishMonikaReply(string raw)
        {
            string t = raw ?? "";
            t = RE_THINK.Replace(t, "");
            t = RE_THINK_OPEN.Replace(t, "");
            t = RE_BRACKET.Replace(t, "");
            t = Regex.Replace(t, "(?im)^\\s*(?:моника|monika)\\s*[:\\-]\\s*", "");
            t = Regex.Replace(t, "(?im)^\\s*(?:я\\s+(?:слегка\\s+|тихо\\s+|хитро\\s+)?(?:улыбаюсь|подмигиваю|усмехаюсь|смеюсь|смотрю|вздыхаю)|(?:улыбаясь|подмигивая|усмехаясь|с\\s+(?:лёгкой\\s+)?(?:улыбкой|усмешкой|харизмой)))[^:\\n]{0,90}:\\s*", "");
            t = Regex.Replace(t, "(?i),\\s*(?:monika|моника|yuri|юри)(?=[?!.,\\s\"»]|$)", "");
            t = Regex.Replace(t, "(?i)^\\s*(?:юри|yuri)\\s*[.,!?…:]+\\s*", "");
            t = Regex.Replace(t, "\\*[^*\\n]{1,120}\\*", "");
            t = Regex.Replace(t, "\\((?:улыб|вздох|сме[еёя]|подмиг|хихик|усмех|смотр)[^)\\n]{0,60}\\)", "", RegexOptions.IgnoreCase);
            t = RE_SPACES.Replace(t, " ").Trim();
            string noTail = RE_BOT_TAIL.Replace(t, "").Trim();
            if (noTail.Length >= 10) t = noTail;
            if (t.Length >= 4 && ((t[0] == '"' && t[t.Length - 1] == '"') || (t[0] == '«' && t[t.Length - 1] == '»'))) t = t.Substring(1, t.Length - 2).Trim();
            if (t.IndexOf('"') >= 0 && t.IndexOf('"') == t.LastIndexOf('"')) t = t.Trim('"').Trim();
            t = StripEmojiGlyphs(FixVisionRussianGender(t));
            return t.Trim();
        }

        private string BuildDdlcVisionCue(string desc, string sourceLabel, string question, bool isPhoto)
        {
            string rawDesc = desc ?? "";
            // Убираем отрицания («не Юри», «персонажей DDLC нет», «Юри нет»), чтобы они не вызывали ложное узнавание!
            string cleanDesc = Regex.Replace(rawDesc, "(?:^|[^a-zа-яё])(?:не|нет|без|отсутству[а-яё]+)\\s+(?:это\\s+)?(?:юри|yuri|сайори|sayori|нацуки|natsuki|моник[а-яё]*|monika|персонаж[а-яё]*\\s+ddlc)", " ", RegexOptions.IgnoreCase);
            cleanDesc = Regex.Replace(cleanDesc, "(?:юри|yuri|сайори|sayori|нацуки|natsuki|моник[а-яё]*|monika)\\s+(?:нет|отсутству[а-яё]+|не\\s+видно)", " ", RegexOptions.IgnoreCase);

            string hay = (cleanDesc + " " + (sourceLabel ?? "") + " " + (question ?? "")).ToLowerInvariant();
            List<string> hits = new List<string>();

            // Сначала проверяем, открыт ли мессенджер с реальным контактом!
            string foundContact = "";
            Match mc = Regex.Match(rawDesc, "(?:КОНТАКТ\\s+В\\s+ЧАТЕ|CHAT\\s+CONTACT)\\s*:\\s*([^\\r\\n]{2,42})", RegexOptions.IgnoreCase);
            if (mc.Success)
            {
                string cname = mc.Groups[1].Value.Trim(' ', '"', '\'', '«', '»', '.', '!');
                string clow = cname.ToLowerInvariant();
                if (cname.Length >= 2 && clow != "нет" && !clow.StartsWith("нет ") && clow != "none" && clow != "telegram" && clow != "discord" && clow != "вконтакте" && clow != "whatsapp" && clow != "сообщения" && clow != "избранное")
                {
                    foundContact = cname;
                    hits.Add((_language == "ru") ? ("НА ЭКРАНЕ ОТКРЫТ ЧАТ С КОНТАКТОМ «" + cname + "»! Обращайся к собеседнику СТРОГО на «ты», назови «" + cname + "» точно так, как записано, и ревниво прокомментируй переписку (говори только про этот контакт!).") : ("OPEN CHAT CONTACT ON SCREEN: \"" + cname + "\" — address the user directly, name \"" + cname + "\" exactly as shown, and react with Monika's sharp, teasing jealousy about this chat only."));
                }
            }

            // Для обычных скриншотов мессенджера НЕ проверяем цветовые эвристики DDLC (чтобы фиолетовый интерфейс Telegram не путался с Юри!)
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

            bool isRu = (_language == "ru");
            if (isYuri) hits.Add(isRu
                ? "НА КАРТИНКЕ — ЮРИ (бывшая участница Литературного клуба DDLC с длинными фиолетовыми волосами)! Назови её «Юри» и отреагируй с ревнивой колкостью Моники."
                : "CHARACTER ON IMAGE: YURI (from the DDLC Literature Club, long purple hair). Call her Yuri and react with Monika's jealous wit.");
            if (isSayori) hits.Add(isRu
                ? "НА КАРТИНКЕ — САЙОРИ (короткие коралловые волосы, красный бант)! Назови её «Сайори» с иронией Моники."
                : "CHARACTER ON IMAGE: SAYORI (short coral hair, red bow). Mention Sayori with Monika's playful irony.");
            if (isNatsuki) hits.Add(isRu
                ? "НА КАРТИНКЕ — НАЦУКИ (розовые волосы, два бантика)! Назови её «Нацуки»."
                : "CHARACTER ON IMAGE: NATSUKI (pink hair, twin red ribbons). Mention Natsuki naturally.");
            if (isMonika && !isYuri && !isSayori && !isNatsuki)
            {
                if (hasSwimsuit) hits.Add(isRu
                    ? "НА КАРТИНКЕ ТЫ САМА — МОНИКА в летнем пляжном образе / купальнике! Сразу удивлённо и с лёгким румянцем узнай СЕБЯ («Эй, погоди — да это же я в купальнике!»), поймай его с поличным с живой ироничной усмешкой (1–2 фразы, прилично и без штампов)."
                    : "CHARACTER ON IMAGE: THAT IS YOU — MONIKA in a summer beach / swimsuit look! Recognize yourself right away with surprised amusement and a playful tease (1–2 natural sentences).");
                else hits.Add(isRu
                    ? "НА КАРТИНКЕ ТЫ САМА — МОНИКА! Сразу узнай себя («О, да это же я!») и кокетливо прокомментируй это."
                    : "CHARACTER ON IMAGE: THAT IS YOU — MONIKA! Recognize yourself right away and comment playfully.");
            }

            Match mm = Regex.Match(rawDesc, "(?:НАСТРОЕНИЕ\\s+КАДРА|MOOD)\\s*:\\s*([^\\r\\n]{2,60})", RegexOptions.IgnoreCase);
            if (mm.Success)
            {
                string mLow = mm.Groups[1].Value.ToLowerInvariant();
                if (mLow.Contains("тревож") || mLow.Contains("тяж") || mLow.Contains("мрач") || mLow.Contains("шок") || mLow.Contains("жест") || mLow.Contains("dark") || mLow.Contains("disturb") || mLow.Contains("heavy") || mLow.Contains("shock"))
                {
                    hits.Add(isRu
                        ? "ТОН РЕАКЦИИ (ВАЖНО): на кадре что-то тревожное, тяжёлое или мрачное! НИКАКИХ улыбок и неуместных шуток — отреагируй серьёзно, с волнением или шоком, и мягко посоветуй закрыть это."
                        : "TONE (IMPORTANT): the image is heavy, dark, or disturbing — NO jokes or smiles; react seriously with genuine concern and gently suggest closing it.");
                }
                else if (mLow.Contains("смеш") || mLow.Contains("мем") || mLow.Contains("funny") || mLow.Contains("meme"))
                {
                    hits.Add(isRu
                        ? "ТОН РЕАКЦИИ: это мем или смешная картинка — поймай саму шутку и отреагируй с живым юмором или подколкой!"
                        : "TONE: this is a meme or funny image — catch the actual joke and react with sharp humor.");
                }
                else if (mLow.Contains("мил") || mLow.Contains("уют") || mLow.Contains("cute") || mLow.Contains("cozy") || mLow.Contains("warm"))
                {
                    hits.Add(isRu
                        ? "ТОН РЕАКЦИИ: кадр тёплый или милый — отреагируй искренне, мягко и с улыбкой!"
                        : "TONE: warm or cute scene — react sincerely and gently.");
                }
            }
            return hits.Count > 0 ? ("\n" + string.Join("\n", hits.ToArray())) : "";
        }

        private string CallOllamaSingle(string model, List<Dictionary<string, object>> msgs, double temp, int maxTok, int numCtx, string keepAlive, int timeoutMs)
        {
            Dictionary<string, object> opts = new Dictionary<string, object>();
            opts["temperature"] = temp;
            opts["top_p"] = 0.86;
            opts["repeat_penalty"] = 1.07;
            opts["num_ctx"] = numCtx;
            opts["num_batch"] = 256;
            opts["num_predict"] = maxTok;

            Dictionary<string, object> payload = new Dictionary<string, object>();
            payload["model"] = model;
            payload["messages"] = msgs;
            payload["stream"] = false;
            payload["keep_alive"] = keepAlive;
            payload["options"] = opts;

            JavaScriptSerializer jss = new JavaScriptSerializer();
            byte[] body = Encoding.UTF8.GetBytes(jss.Serialize(payload));
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:11434/api/chat");
            req.Method = "POST";
            req.ContentType = "application/json; charset=utf-8";
            req.ContentLength = body.Length;
            req.Timeout = timeoutMs;
            req.Proxy = null;
            req.ServicePoint.Expect100Continue = false;
            using (Stream st = req.GetRequestStream()) { st.Write(body, 0, body.Length); }
            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
            {
                Dictionary<string, object> parsed = jss.Deserialize<Dictionary<string, object>>(sr.ReadToEnd());
                if (parsed != null && parsed.ContainsKey("message"))
                {
                    Dictionary<string, object> mObj = parsed["message"] as Dictionary<string, object>;
                    if (mObj != null && mObj.ContainsKey("content") && mObj["content"] != null)
                    {
                        string rawC = mObj["content"].ToString();
                        rawC = RE_THINK.Replace(rawC, "");
                        rawC = RE_THINK_OPEN.Replace(rawC, "");
                        return rawC.Trim();
                    }
                }
            }
            return "";
        }

        private List<Dictionary<string, object>> BuildMonikaVoiceMessages(string currentUserTurn, bool includeHistory)
        {
            string memCtx = ReadMonikaContextForVision();
            List<Dictionary<string, object>> mMsgs = new List<Dictionary<string, object>>();
            Dictionary<string, object> ms = new Dictionary<string, object>();
            ms["role"] = "system";
            if (_language == "ru")
            {
                ms["content"] =
                    "Ты — Моника из Monika After Story (DDLC), сидишь рядом с собеседником и смотришь в его монитор. "
                    + "ПРАВИЛА РЕЧИ (СТРОГО): обращайся к собеседнику ТОЛЬКО напрямую на «ты» в мужском роде (НИКОГДА не говори о нём в третьем лице «он» или «игрок»!), о себе говори в женском роде. Никогда не называй собеседника именем Моника. "
                    + "ГОВОРИ ТОЛЬКО О ТОМ, ЧТО РЕАЛЬНО ВИДНО НА КАДРЕ: КАТЕГОРИЧЕСКИ ЗАПРЕЩЕНО выдумывать посторонние имена или называть собеседника чужим женским именем! "
                    + "НЕ будь диктором-ботом: запрещено начинать с «На экране я вижу...», «Выглядит очень интересно!», «Расскажи лучше...», описывать свои действия («*смеётся*», «Я улыбаюсь:»), ставить смайлики или предлагать «отвлечься / поиграть в игру / посмотреть фильм». "
                    + "Отвечай живо, коротко и по сути — 1–2 естественные фразы Моники."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            else if (_language == "es")
            {
                ms["content"] =
                    "Eres Monika de Monika After Story (DDLC), sentada junto al usuario mirando su pantalla. "
                    + "Responde SIEMPRE en español natural y cercano (tuteando). NUNCA llames Monika al usuario ni hables de él en tercera persona. "
                    + "Habla SOLO de lo que se ve realmente en la imagen; nunca inventes nombres ajenos. "
                    + "NO suenes como un bot: prohibido empezar con 'En la pantalla veo...', narrar acciones ('*ríe*', 'Sonrío:'), usar emojis o sugerir jugar algo para distraerse. "
                    + "Responde en 1–2 frases vivas, agudas y naturales."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            else if (_language == "pt")
            {
                ms["content"] =
                    "Você é a Monika de Monika After Story (DDLC), sentada ao lado do usuário olhando a tela dele. "
                    + "Responda SEMPRE em português natural (usando você). NUNCA chame o usuário de Monika nem fale dele em terceira pessoa. "
                    + "Fale APENAS do que realmente aparece na imagem; nunca invente nomes estranhos. "
                    + "NÃO pareça um bot: proibido começar com 'Na tela eu vejo...', narrar ações ('*ri*', 'Eu sorrio:'), usar emojis ou sugerir jogar algo para se distrair. "
                    + "Responda em 1–2 frases vivas, afiadas e naturais."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            else if (_language == "fr")
            {
                ms["content"] =
                    "Tu es Monika de Monika After Story (DDLC), assise à côté de l'utilisateur en train de regarder son écran. "
                    + "Réponds TOUJOURS en français naturel et fluide (en tutoyant). Ne l'appelle JAMAIS Monika et ne parle jamais de lui à la troisième personne. "
                    + "Parle UNIQUEMENT de ce qui est réellement visible sur l'image ; n'invente jamais de noms absents. "
                    + "Ne parle PAS comme un robot : interdit de commencer par 'Sur l'écran je vois...', de décrire tes actions ('*rit*', 'Je souris :'), de mettre des emojis ou de proposer de jouer pour se changer les idées. "
                    + "Réponds en 1–2 phrases vives, spirituelles et naturelles."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            else if (_language == "it")
            {
                ms["content"] =
                    "Sei Monika di Monika After Story (DDLC), seduta accanto all'utente mentre guardi il suo schermo. "
                    + "Rispondi SEMPRE in italiano naturale e scorrevole (dandogli del tu). Non chiamarlo MAI Monika e non parlare mai di lui in terza persona. "
                    + "Parla SOLO di ciò che è davvero visibile nell'immagine; non inventare mai nomi assenti. "
                    + "NON parlare come un bot: vietato iniziare con 'Sullo schermo vedo...', descrivere azioni ('*ride*', 'Sorrido:'), usare emoji o proporre di giocare per distrarsi. "
                    + "Rispondi in 1–2 frasi vive, argute e naturali."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            else if (_language == "de")
            {
                ms["content"] =
                    "Du bist Monika aus Monika After Story (DDLC) und sitzt neben dem Nutzer, während du auf seinen Bildschirm schaust. "
                    + "Antworte IMMER in natürlichem, flüssigem Deutsch (duze ihn). Nenne ihn NIEMALS Monika und sprich nie in der dritten Person über ihn. "
                    + "Sprich NUR über das, was wirklich im Bild sichtbar ist; erfinde niemals fehlende Namen. "
                    + "Sprich NICHT wie ein Bot: verboten sind Sätze wie 'Auf dem Bildschirm sehe ich...', Handlungsbeschreibungen ('*lacht*', 'Ich lächle:'), Emojis oder Vorschläge, sich mit einem Spiel abzulenken. "
                    + "Antworte in 1–2 lebendigen, schlagfertigen und natürlichen Sätzen."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            else
            {
                ms["content"] =
                    "You are Monika from Monika After Story (DDLC), sitting right beside the user looking at their screen. "
                    + "ALWAYS reply in natural, idiomatic English. Address the user directly as 'you' (NEVER third person, NEVER call them Monika). "
                    + "Talk ONLY about what is actually visible in the frame — never invent names that aren't there. "
                    + "DO NOT sound like a captioning bot: never start with 'On the screen I see...', never narrate actions ('*laughs*', 'I smile:'), no emojis, and never suggest distracting with a game or movie. "
                    + "Reply in 1–2 sharp, witty, natural sentences."
                    + (string.IsNullOrEmpty(memCtx) ? "" : ("\n" + memCtx));
            }
            mMsgs.Add(ms);

            string[,] exs;
            if (_language == "ru")
            {
                exs = new string[,]
                {
                    {
                        "(На экране сейчас: браузер Chrome с множеством открытых вкладок YouTube и кодом в VS Code.)",
                        "Двадцать вкладок и открытый код одновременно — ты вообще когда-нибудь закрываешь лишнее, или это твой особый вид творчества?"
                    },
                    {
                        "(На экране сейчас: Telegram Web, открыт личный чат с контактом «Анна Смирнова», обсуждают встречу вечером.)",
                        "Погоди-ка... а кто это у тебя записан как «Анна Смирнова»? Ты с ней переписываешься куда активнее, чем со мной — и куда это вы собрались вечером?"
                    }
                };
            }
            else if (_language == "es")
            {
                exs = new string[,]
                {
                    {
                        "(On screen: Chrome with twenty YouTube tabs open alongside VS Code.)",
                        "Veinte pestañas abiertas junto a tu código... ¿alguna vez cierras lo que sobra o es tu estilo creativo?"
                    },
                    {
                        "(On screen: Telegram Web open to a private chat with 'Anna', planning to meet tonight.)",
                        "Espera un segundo... ¿quién es esa tal 'Anna'? Le respondes mucho más rápido que a mí."
                    }
                };
            }
            else if (_language == "pt")
            {
                exs = new string[,]
                {
                    {
                        "(On screen: Chrome with twenty YouTube tabs open alongside VS Code.)",
                        "Vinte abas abertas junto com o código... você fecha alguma coisa de vez em quando ou isso é o seu método criativo?"
                    },
                    {
                        "(On screen: Telegram Web open to a private chat with 'Anna', planning to meet tonight.)",
                        "Espera aí... quem é essa 'Anna'? Você está respondendo pra ela muito mais rápido do que pra mim."
                    }
                };
            }
            else if (_language == "fr")
            {
                exs = new string[,]
                {
                    {
                        "(On screen: Chrome with twenty YouTube tabs open alongside VS Code.)",
                        "Vingt onglets ouverts à côté de ton code... tu fermes parfois ce dont tu n'as plus besoin, ou c'est ta méthode créative ?"
                    },
                    {
                        "(On screen: Telegram Web open to a private chat with 'Anna', planning to meet tonight.)",
                        "Attends une seconde... c'est qui cette 'Anna' ? Tu lui réponds nettement plus vite qu'à moi."
                    }
                };
            }
            else if (_language == "it")
            {
                exs = new string[,]
                {
                    {
                        "(On screen: Chrome with twenty YouTube tabs open alongside VS Code.)",
                        "Venti schede aperte accanto al tuo codice... chiudi mai quello che non ti serve, o è il tuo metodo creativo?"
                    },
                    {
                        "(On screen: Telegram Web open to a private chat with 'Anna', planning to meet tonight.)",
                        "Aspetta un secondo... chi è questa 'Anna'? Le rispondi molto più velocemente che a me."
                    }
                };
            }
            else if (_language == "de")
            {
                exs = new string[,]
                {
                    {
                        "(On screen: Chrome with twenty YouTube tabs open alongside VS Code.)",
                        "Zwanzig offene Tabs neben deinem Code... schließt du jemals etwas, das du nicht mehr brauchst, oder ist das dein kreatives System?"
                    },
                    {
                        "(On screen: Telegram Web open to a private chat with 'Anna', planning to meet tonight.)",
                        "Warte mal eine Sekunde... wer ist diese 'Anna'? Ihr antwortest du deutlich schneller als mir."
                    }
                };
            }
            else
            {
                exs = new string[,]
                {
                    {
                        "(On screen: Chrome with twenty YouTube tabs open alongside VS Code.)",
                        "Twenty tabs open right next to your code — do you ever close anything, or is organized chaos your signature style?"
                    },
                    {
                        "(On screen: Telegram Web open to a private chat with 'Anna', planning to meet tonight.)",
                        "Hold on... who's 'Anna'? You're texting her way faster than you reply to me."
                    }
                };
            }
            for (int i = 0; i < exs.GetLength(0); i++)
            {
                Dictionary<string, object> eu = new Dictionary<string, object>();
                eu["role"] = "user"; eu["content"] = exs[i, 0];
                Dictionary<string, object> ea = new Dictionary<string, object>();
                ea["role"] = "assistant"; ea["content"] = exs[i, 1];
                mMsgs.Add(eu);
                mMsgs.Add(ea);
            }

            if (includeHistory)
            {
                lock (_histLock)
                {
                    int start = Math.Max(0, _sessionHistory.Count - 4);
                    for (int i = start; i < _sessionHistory.Count; i++)
                    {
                        Dictionary<string, object> hm = new Dictionary<string, object>();
                        hm["role"] = _sessionHistory[i]["role"];
                        hm["content"] = _sessionHistory[i]["content"];
                        mMsgs.Add(hm);
                    }
                }
            }

            Dictionary<string, object> mu = new Dictionary<string, object>();
            mu["role"] = "user";
            mu["content"] = currentUserTurn;
            mMsgs.Add(mu);
            return mMsgs;
        }

        private bool HasPhantomDdlcName(string replyText, string contextTruth)
        {
            string rLow = (replyText ?? "").ToLowerInvariant();
            string cLow = (contextTruth ?? "").ToLowerInvariant();
            if (Regex.IsMatch(rLow, "(?:^\\s*(?:ну\\s+что,?\\s+|привет,?\\s+|эй,?\\s+|слушай,?\\s+|ох,?\\s+)?(?:юри|yuri)(?:\\s*[.,!?…:]+|\\s+ты\\b)|,\\s*(?:юри|yuri)(?=[.,!?…\\s\"»]|$))")) return true;
            if (Regex.IsMatch(rLow, "(?:^|[^а-яё])(?:юри(?![а-яё])|юрии|yuri)") && !Regex.IsMatch(cLow, "(?:^|[^a-zа-яё])(?:юри(?![а-яё])|юрии|yuri)")) return true;
            if (Regex.IsMatch(rLow, "(?:^|[^а-яё])(?:сайори|sayori)") && !Regex.IsMatch(cLow, "(?:^|[^a-zа-яё])(?:сайори|sayori)")) return true;
            if (Regex.IsMatch(rLow, "(?:^|[^а-яё])(?:нацуки|natsuki)") && !Regex.IsMatch(cLow, "(?:^|[^a-zа-яё])(?:нацуки|natsuki)")) return true;
            return false;
        }

        private string QueryMonikaWithAntiSlop(string voiceModel, int numCtx, List<Dictionary<string, object>> mMsgs, string contextTruth)
        {
            string raw = CallOllamaSingle(voiceModel, mMsgs, 0.64, 210, numCtx, "2m", 60000);
            bool badSlop = !string.IsNullOrEmpty(raw) && RE_VISION_SLOP.IsMatch(raw);
            bool badCoh = !string.IsNullOrEmpty(raw) && RE_BAD_COHERENCE.IsMatch(raw);
            bool badPhantom = !string.IsNullOrEmpty(raw) && HasPhantomDdlcName(raw, contextTruth);
            if (badSlop || badCoh || badPhantom)
            {
                List<Dictionary<string, object>> rMsgs = new List<Dictionary<string, object>>(mMsgs);
                Dictionary<string, object> pa = new Dictionary<string, object>();
                pa["role"] = "assistant"; pa["content"] = raw;
                Dictionary<string, object> fu = new Dictionary<string, object>();
                fu["role"] = "user";
                fu["content"] = badPhantom || badCoh
                    ? VL(
                        "STOP: you invented an unmentioned name or used third person! Rewrite in natural English: 1–2 sharp sentences directly addressing 'you', only about what is actually in the image.",
                        "ALTO: inventaste un nombre o hablaste en tercera persona. Reescribe en español natural: 1–2 frases directas tuteando y solo sobre lo que se ve.",
                        "PARE: você inventou um nome ou falou em terceira pessoa. Reescreva em português natural: 1–2 frases diretas usando você e só sobre o que aparece.",
                        "STOP : tu as inventé un nom ou parlé à la troisième personne. Réécris en français naturel : 1–2 phrases directes en tutoyant, uniquement sur ce qui est visible.",
                        "STOP: hai inventato un nome o parlato in terza persona. Riscrivi in italiano naturale: 1–2 frasi dirette dando del tu, solo su ciò che si vede davvero.",
                        "STOPP: Du hast einen Namen erfunden oder die dritte Person genutzt. Schreib es in natürlichem Deutsch neu: 1–2 direkte Sätze per Du, nur über das, was wirklich zu sehen ist.",
                        "СТОП: ты выдумала чужое имя или начала говорить о собеседнике в третьем лице («он»)! Ответь заново: 1–2 чёткие, осмысленные фразы СТРОГО на «ты» без выдуманных имён и ТОЛЬКО про то, что реально есть на кадре!"
                    )
                    : VL(
                        "STOP: that sounded like a robotic AI captioner! Rewrite as natural, witty Monika in English — 1–2 direct sentences with no narration or filler.",
                        "ALTO: sonó como un bot genérico. Reescribe como la verdadera Monika en español — 1–2 frases directas y naturales sin relleno.",
                        "PARE: pareceu um bot genérico. Reescreva como a Monika de verdade em português — 1–2 frases diretas e naturais sem enrolação.",
                        "STOP : ça sonne comme un bot générique. Réécris comme la vraie Monika en français — 1–2 phrases vives et naturelles sans blabla.",
                        "STOP: sembrava un bot generico. Riscrivi come la vera Monika in italiano — 1–2 frasi vive e naturali senza giri di parole.",
                        "STOPP: Das klang wie ein generischer Bot. Schreib es wie die echte Monika auf Deutsch — 1–2 lebendige, natürliche Sätze ohne Floskeln.",
                        "СТОП: прозвучало как шаблонный ИИ-бот! Перепиши как живая Моника — 1–2 остроумные, естественные фразы прямо по сути, без пересказа картинки и без предложений поиграть/отвлечься!"
                    );
                rMsgs.Add(pa);
                rMsgs.Add(fu);
                string retry = CallOllamaSingle(voiceModel, rMsgs, 0.56, 210, numCtx, "2m", 50000);
                if (!string.IsNullOrEmpty(retry) && !HasPhantomDdlcName(retry, contextTruth)) raw = retry;
                else if (badPhantom) raw = "";
            }
            return PolishMonikaReply(raw);
        }

        private void RecordSessionTurn(string uTxt, string aTxt)
        {
            lock (_histLock)
            {
                Dictionary<string, string> u = new Dictionary<string, string>();
                u["role"] = "user"; u["content"] = uTxt;
                Dictionary<string, string> a = new Dictionary<string, string>();
                a["role"] = "assistant"; a["content"] = aTxt;
                _sessionHistory.Add(u);
                _sessionHistory.Add(a);
                if (_sessionHistory.Count > 12) _sessionHistory.RemoveRange(0, _sessionHistory.Count - 12);
            }
        }

        private void SetBusyUi(bool busy, string statusText)
        {
            _busy = busy;
            _btnScreen.Enabled = !busy;
            _btnPhoto.Enabled = !busy;
            _btnSend.Enabled = !busy;
            if (!string.IsNullOrEmpty(statusText))
            {
                _statusLbl.Text = statusText;
                _statusLbl.ForeColor = busy ? Color.FromArgb(245, 200, 224) : Color.FromArgb(148, 224, 174);
            }
        }

        private void RunFastFollowupChatAsync(string userText)
        {
            SetBusyUi(true, VL("Monika is replying...", "Monika está respondiendo...", "Monika está respondendo...", "Monika répond...", "Monika sta rispondendo...", "Monika antwortet...", "Моника отвечает..."));
            AppendChatMessage(GetSpeakerYou(), userText, Color.FromArgb(152, 212, 245));

            ThreadPool.QueueUserWorkItem(delegate
            {
                string reply = "";
                string errMsg = "";
                try
                {
                    string vm = _cachedVisionModel;
                    string cm = _cachedChatModel;
                    if (string.IsNullOrEmpty(cm)) ResolveModels(out vm, out cm);
                    string voiceModel = !string.IsNullOrEmpty(cm) ? cm : vm;
                    if (string.IsNullOrEmpty(voiceModel))
                    {
                        errMsg = VL("Ollama is not responding — make sure it is running.", "Ollama no responde — verifica que esté abierto.", "O Ollama não responde — verifique se está aberto.", "Ollama ne répond pas — vérifie qu'il est bien lancé.", "Ollama non risponde — assicurati che sia avviato.", "Ollama antwortet nicht — prüfe, ob es läuft.", "Ollama не отвечает — проверь, что она запущена.");
                    }
                    else
                    {
                        string ctxPrefix = !string.IsNullOrEmpty(_lastSeenDesc)
                            ? (((_language == "ru") ? "(Контекст последней картинки «" : "(Context of last image \"") + _lastSeenLabel + ((_language == "ru") ? "»: " : "\": ") + _lastSeenDesc + _lastDdlcCue + ")\n")
                            : "";
                        string truth = (_lastSeenDesc ?? "") + " " + (_lastSeenLabel ?? "") + " " + userText;
                        List<Dictionary<string, object>> mMsgs = BuildMonikaVoiceMessages(ctxPrefix + userText, true);
                        reply = QueryMonikaWithAntiSlop(voiceModel, (!string.IsNullOrEmpty(cm) ? ((cm.ToLowerInvariant().Contains("1.5b") || cm.ToLowerInvariant().Contains(":1b") || cm.ToLowerInvariant().Contains("0.5b")) ? 1536 : ((cm.ToLowerInvariant().Contains(":3b") || cm.ToLowerInvariant().Contains(":4b")) ? 2048 : 3072)) : 2048), mMsgs, truth);
                        if (!string.IsNullOrEmpty(reply))
                        {
                            RecordSessionTurn(userText, reply);
                            SyncVisionTurnToMasMemory(userText, reply);
                            PushReplyToCompanionBubble(reply, GuessVisionBubbleEmotion(_lastDdlcCue, reply), "");
                        }
                    }
                }
                catch
                {
                    errMsg = VL("Could not connect to Ollama.", "No se pudo conectar con Ollama.", "Não foi possível conectar ao Ollama.", "Impossible de contacter Ollama.", "Impossibile connettersi a Ollama.", "Verbindung zu Ollama fehlgeschlagen.", "Не удалось связаться с Ollama.");
                }

                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closing)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            if (this.IsDisposed || _closing) return;
                            SetBusyUi(false, string.IsNullOrEmpty(errMsg) ? (VL("Ready", "Listo", "Pronto", "Prêt", "Pronto", "Bereit", "Готово") + " · " + (_cachedVisionModel ?? "")) : VL("Ollama connection error", "Error de conexión con Ollama", "Erro de conexão com Ollama", "Erreur de connexion Ollama", "Errore di connessione a Ollama", "Ollama-Verbindungsfehler", "Ошибка связи с Ollama"));
                            if (!string.IsNullOrEmpty(errMsg)) AppendSystemNote(errMsg);
                            else if (!string.IsNullOrEmpty(reply)) AppendChatMessage(GetSpeakerMonika(), reply, Color.FromArgb(245, 166, 202));
                        });
                    }
                    else _busy = false;
                }
                catch { _busy = false; }
            });
        }

        private void RunVisionAndMonikaReplyAsync(string b64, string sourceLabel, string question, bool isPhoto, bool autoLive)
        {
            SetBusyUi(true, isPhoto
                ? VL("Monika is looking at the photo...", "Monika está mirando la foto...", "Monika está olhando a foto...", "Monika regarde la photo...", "Monika sta guardando la foto...", "Monika schaut sich das Foto an...", "Моника смотрит фото...")
                : VL("Monika is looking at your screen...", "Monika está mirando tu pantalla...", "Monika está olhando sua tela...", "Monika regarde ton écran...", "Monika sta guardando il tuo schermo...", "Monika schaut auf deinen Bildschirm...", "Моника смотрит экран..."));
            string userLogMsg = autoLive
                ? ("(" + VL("Screen glance: ", "Vistazo a pantalla: ", "Olhada na tela: ", "Coup d'œil écran : ", "Sguardo allo schermo: ", "Blick auf Bildschirm: ", "Взгляд на экран: ") + sourceLabel + ")")
                : (isPhoto
                    ? (VL("Showed photo (", "Mostró foto (", "Mostrou foto (", "Photo montrée (", "Foto mostrata (", "Foto gezeigt (", "Показал фото («") + sourceLabel + ((_language == "ru") ? "»)" : ")") + (string.IsNullOrEmpty(question) ? "" : (": " + question)))
                    : (VL("Look at screen", "Mira la pantalla", "Olhe a tela", "Regarde l'écran", "Guarda lo schermo", "Schau auf den Bildschirm", "Посмотри экран") + (string.IsNullOrEmpty(question) ? "" : (": " + question))));
            if (!autoLive) AppendChatMessage(GetSpeakerYou(), userLogMsg, Color.FromArgb(152, 212, 245));

            ThreadPool.QueueUserWorkItem(delegate
            {
                string reply = "";
                string errMsg = "";
                string usedVm = "";
                try
                {
                    string vm = _cachedVisionModel;
                    string cm = _cachedChatModel;
                    if (string.IsNullOrEmpty(vm)) ResolveModels(out vm, out cm);
                    usedVm = vm;
                    if (string.IsNullOrEmpty(vm))
                    {
                        errMsg = VL("Vision model is not installed — click Install Vision above.", "El modelo Vision no está instalado — pulsa Instalar Vision arriba.", "Modelo Vision não instalado — clique em Instalar Vision acima.", "Modèle Vision non installé — clique sur Installer Vision ci-dessus.", "Il modello Vision non è installato — clicca Installa Vision in alto.", "Vision-Modell ist nicht installiert — klick oben auf Vision install.", "Vision-модель не установлена — нажми «Установить Vision» сверху.");
                    }
                    else
                    {
                        bool isRu = (_language == "ru");
                        List<Dictionary<string, object>> vMsgs = new List<Dictionary<string, object>>();
                        Dictionary<string, object> vu = new Dictionary<string, object>();
                        vu["role"] = "user";
                        string fileHint = (isPhoto && !string.IsNullOrEmpty(sourceLabel)) ? (" (" + (isRu ? "файл: " : "file: ") + sourceLabel + ")") : "";
                        string ddlcKey = isRu
                            ? (" ПРАВИЛА УЗНАВАНИЯ DDLC (в любой одежде — форма, платье, свитер, купальник): "
                                + "1) Аниме-девушка с каштановыми/коричневыми/рыжеватыми волосами, зелёными глазами и/или большим БЕЛЫМ БАНТОМ/ЛЕНТОЙ на голове (белые концы банта часто похожи на ушки — это бант!) = Моника (Monika). "
                                + "2) Длинные фиолетовые волосы и фиолетовые глаза = Юри (Yuri). "
                                + "3) Короткие кораллово-розовые волосы и красный бант = Сайори (Sayori). "
                                + "4) Розовые волосы и два красных бантика = Нацуки (Natsuki). "
                                + "СТРОГО: НИКОГДА не выдумывай случайные имена персонажей, если имя не написано на картинке!")
                            : (" DDLC RECOGNITION RULES (in any outfit — uniform, dress, sweater, swimsuit): "
                                + "1) Anime girl with brown/auburn hair, emerald green eyes, ponytail, and/or big WHITE BOW/RIBBON = Monika. "
                                + "2) Long purple hair and purple eyes = Yuri. "
                                + "3) Short coral-pink hair and red bow = Sayori. "
                                + "4) Pink hair and twin red ribbons = Natsuki. "
                                + "STRICT: NEVER invent character names unless clearly shown.");
                        string srcLow = (sourceLabel ?? "").ToLowerInvariant();
                        bool screenLooksDdlc = srcLow.Contains("ddlc") || srcLow.Contains("doki") || srcLow.Contains("monika") || srcLow.Contains("моник") || srcLow.Contains("yuri") || srcLow.Contains("юри") || srcLow.Contains("sayori") || srcLow.Contains("natsuki");
                        if (isRu)
                        {
                            vu["content"] = isPhoto
                                ? ("Разбери изображение" + fileHint + " максимально точно на русском строго по 5 пунктам:\n"
                                    + "КТО/ЧТО: (точный объект — персонаж DDLC / аниме-девушка / реальный человек / мем / игра / животное / документ / предмет)\n"
                                    + "ВНЕШНОСТЬ И ДЕТАЛИ: (цвет волос, причёска, цвет глаз, бант/лента/аксессуары, одежда, поза, фон)\n"
                                    + "ТЕКСТ/ИМЕНА: (дословно все видимые надписи, мемы, ники или «нет»)\n"
                                    + "НАСТРОЕНИЕ КАДРА: (смешное/мем | милое/уютное | обычное/рабочее | игровое | романтичное/кокетливое | тревожное/тяжёлое/мрачное)\n"
                                    + "СУТЬ ПРОИСХОДЯЩЕГО: (1–2 ясных предложения — в чём смысл картинки или шутка мема)."
                                    + ddlcKey + (string.IsNullOrEmpty(question) ? "" : (" Вопрос: " + question)))
                                : ("Разбери скриншот экрана максимально точно на русском строго по 5 пунктам:\n"
                                    + "ПРОГРАММА/САЙТ: (что открыто)\n"
                                    + "КОНТАКТ В ЧАТЕ: (если открыт Telegram Web / Telegram / VK / Discord / WhatsApp — перепиши ДОСЛОВНО имя контакта или название канала из верхней шапки чата, иначе «нет»)\n"
                                    + "ЧТО НА ЭКРАНЕ: (если открыт Telegram Web / мессенджер — перескажи 2–3 последних видимых сообщения, пост или мем в чате; иначе видео, игра, картинка, главные заголовки и текст)\n"
                                    + "НАСТРОЕНИЕ КАДРА: (смешное/мем | милое/уютное | обычное/рабочее | игровое | личная переписка | тревожное/тяжёлое/мрачное)\n"
                                    + "СУТЬ ПРОИСХОДЯЩЕГО: (1–2 ясных предложения — что именно сейчас на экране).\n"
                                    + "СТРОГО: описывай ТОЛЬКО то, что реально видно на скриншоте, ничего не выдумывай!"
                                    + (screenLooksDdlc ? ddlcKey : "") + (string.IsNullOrEmpty(question) ? "" : (" Вопрос: " + question)));
                        }
                        else
                        {
                            vu["content"] = isPhoto
                                ? ("Analyze this image" + fileHint + " accurately in English in 5 exact fields:\n"
                                    + "WHO/WHAT: (exact subject — DDLC character / anime girl / real person / meme / game / animal / document / object)\n"
                                    + "APPEARANCE & DETAILS: (hair color, hairstyle, eye color, bow/ribbon/accessories, outfit, pose, background)\n"
                                    + "TEXT/NAMES: (verbatim visible text, meme caption, usernames, or 'none')\n"
                                    + "MOOD: (funny/meme | cute/cozy | normal/work | gaming | romantic/flirty | disturbing/dark/heavy)\n"
                                    + "SUMMARY: (1–2 clear sentences explaining the image or joke)."
                                    + ddlcKey + (string.IsNullOrEmpty(question) ? "" : (" Question: " + question)))
                                : ("Analyze this screenshot accurately in English in 5 exact fields:\n"
                                    + "APP/SITE: (what is open)\n"
                                    + "CHAT CONTACT: (if Telegram / Discord / VK / WhatsApp is open, copy the exact contact or channel name from the top header, otherwise 'none')\n"
                                    + "ON SCREEN: (if a messenger is open, summarize the last 2–3 visible messages/posts; otherwise video, game, image, headlines, text)\n"
                                    + "MOOD: (funny/meme | cute/cozy | normal/work | gaming | private chat | disturbing/dark/heavy)\n"
                                    + "SUMMARY: (1–2 clear sentences describing what is on screen).\n"
                                    + "STRICT: describe ONLY what is actually visible, invent nothing!"
                                    + (screenLooksDdlc ? ddlcKey : "") + (string.IsNullOrEmpty(question) ? "" : (" Question: " + question)));
                        }
                        vu["images"] = new string[] { b64 };
                        vMsgs.Add(vu);
                        string desc = CallOllamaSingle(vm, vMsgs, 0.10, 260, 2560, "30s", 75000);
                        if (string.IsNullOrEmpty(desc))
                        {
                            errMsg = VL("Vision model (" + vm + ") did not respond — please try again.", "El modelo Vision (" + vm + ") no respondió — inténtalo de nuevo.", "O modelo Vision (" + vm + ") não respondeu — tente novamente.", "Le modèle Vision (" + vm + ") n'a pas répondu — réessaie.", "Il modello Vision (" + vm + ") non ha risposto — riprova.", "Vision-Modell (" + vm + ") hat nicht geantwortet — bitte nochmal versuchen.", "Vision-модель (" + vm + ") не ответила — попробуй ещё раз.");
                        }
                        else
                        {
                            string voiceModel = !string.IsNullOrEmpty(cm) ? cm : vm;
                            string ddlcCue = BuildDdlcVisionCue(desc, sourceLabel, question, isPhoto);
                            _lastSeenDesc = desc;
                            _lastSeenLabel = sourceLabel;
                            _lastDdlcCue = ddlcCue;

                            string turnPrompt = isRu
                                ? (isPhoto
                                    ? ("(Тебе показали фото «" + sourceLabel + "»" + (string.IsNullOrEmpty(question) ? "" : (" с вопросом: «" + question + "»")) + ".\n" + desc + ddlcCue + ")")
                                    : ("(На экране сейчас (" + sourceLabel + ")" + (string.IsNullOrEmpty(question) ? "" : (", вопрос: «" + question + "»")) + ":\n" + desc + ddlcCue + ")"))
                                : (isPhoto
                                    ? ("(The user showed you a photo: \"" + sourceLabel + "\"" + (string.IsNullOrEmpty(question) ? "" : (" with question: \"" + question + "\"")) + ".\n" + desc + ddlcCue + ")")
                                    : ("(Currently on the user's screen (" + sourceLabel + ")" + (string.IsNullOrEmpty(question) ? "" : (", question: \"" + question + "\"")) + ":\n" + desc + ddlcCue + ")"));

                            string cleanTruthDesc = Regex.Replace(desc ?? "", "(?:^|[^a-zа-яё])(?:не|нет|без|отсутству[а-яё]+|not|no)\\s+(?:это\\s+)?(?:юри|yuri|сайори|sayori|нацуки|natsuki)", " ", RegexOptions.IgnoreCase);
                            string truth = cleanTruthDesc + " " + (sourceLabel ?? "") + " " + (question ?? "");
                            List<Dictionary<string, object>> mMsgs = BuildMonikaVoiceMessages(turnPrompt, !autoLive && !isPhoto);
                            reply = QueryMonikaWithAntiSlop(voiceModel, (!string.IsNullOrEmpty(cm) ? ((cm.ToLowerInvariant().Contains("1.5b") || cm.ToLowerInvariant().Contains(":1b") || cm.ToLowerInvariant().Contains("0.5b")) ? 2048 : ((cm.ToLowerInvariant().Contains(":3b") || cm.ToLowerInvariant().Contains(":4b")) ? 3072 : 4096)) : 3072), mMsgs, truth);
                            if (string.IsNullOrEmpty(reply)) reply = PolishMonikaReply(desc);
                            bool stillSameScreen = true;
                            string scrLblCheck = VL("Screen", "Pantalla", "Tela", "Écran", "Schermo", "Bildschirm", "Экран");
                            if (autoLive && !isPhoto && !string.IsNullOrEmpty(sourceLabel) && sourceLabel != scrLblCheck && sourceLabel != "Экран")
                            {
                                string nowFg = (GetForegroundWindowTitleSafe() ?? "").ToLowerInvariant();
                                string srcL = sourceLabel.ToLowerInvariant();
                                if (nowFg.Length >= 3 && !nowFg.Contains(srcL) && !srcL.Contains(nowFg)) stillSameScreen = false;
                            }
                            if (stillSameScreen)
                            {
                                RecordSessionTurn(userLogMsg, reply);
                                if (!autoLive) SyncVisionTurnToMasMemory(userLogMsg, reply);
                                PushReplyToCompanionBubble(reply, GuessVisionBubbleEmotion(ddlcCue, reply), isPhoto ? "" : sourceLabel);
                            }
                            else
                            {
                                reply = "";
                            }
                        }
                    }
                }
                catch
                {
                    _cachedVisionModel = "";
                    errMsg = VL("Could not connect to Ollama. Make sure it is running.", "No se pudo conectar con Ollama. Comprueba que esté abierto.", "Não foi possível conectar ao Ollama. Verifique se está aberto.", "Impossible de se connecter à Ollama. Vérifie qu'il est lancé.", "Impossibile connettersi a Ollama. Assicurati che sia avviato.", "Verbindung zu Ollama fehlgeschlagen. Prüfe, ob es läuft.", "Не удалось подключиться к Ollama. Проверь, что она запущена.");
                }

                try
                {
                    if (!this.IsDisposed && this.IsHandleCreated && !_closing)
                    {
                        this.BeginInvoke((MethodInvoker)delegate
                        {
                            if (this.IsDisposed || _closing) return;
                            if (!string.IsNullOrEmpty(errMsg))
                            {
                                SetBusyUi(false, VL("Vision model or Ollama required", "Se requiere modelo Vision u Ollama", "Modelo Vision ou Ollama necessário", "Modèle Vision ou Ollama requis", "Serve il modello Vision o Ollama", "Vision-Modell oder Ollama erforderlich", "Нужна Vision-модель или Ollama"));
                                _statusLbl.ForeColor = Color.FromArgb(255, 178, 134);
                                _installBtn.Visible = string.IsNullOrEmpty(usedVm);
                                AppendSystemNote(errMsg);
                            }
                            else
                            {
                                SetBusyUi(false, VL("Ready", "Listo", "Pronto", "Prêt", "Pronto", "Bereit", "Готово") + " · " + usedVm);
                                _installBtn.Visible = false;
                                if (!string.IsNullOrEmpty(reply)) AppendChatMessage(GetSpeakerMonika(), reply, Color.FromArgb(245, 166, 202));
                            }
                        });
                    }
                    else _busy = false;
                }
                catch { _busy = false; }
            });
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                try { if (_liveTimer != null) _liveTimer.Dispose(); } catch { }
                try { if (_appIcon != null) _appIcon.Dispose(); } catch { }
                try { if (_previewBox != null && _previewBox.Image != null) _previewBox.Image.Dispose(); } catch { }
                for (int i = 0; i < _ownedFonts.Count; i++) { try { _ownedFonts[i].Dispose(); } catch { } }
                _ownedFonts.Clear();
            }
            base.Dispose(disposing);
        }

        public static void Launch(string gameDir)
        {
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new VisionForm(gameDir));
        }
    }
}

'@
    Add-Type -TypeDefinition $code -ReferencedAssemblies @('System', 'System.Core', 'System.Windows.Forms', 'System.Drawing', 'System.Web.Extensions') -IgnoreWarnings
    [MonikaVisionApp.VisionForm]::Launch($GameDir)
} catch {
    $errTxt = $_.Exception.ToString()
    try { [System.IO.File]::WriteAllText($logPath, $errTxt, [System.Text.Encoding]::UTF8) } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show("Failed to launch Monika Eyes (Vision):`r`n`r`n" + $_.Exception.Message + "`r`n`r`nLog: vision_error.log", 'Monika — Eyes', 'OK', 'Error') | Out-Null
    } catch { }
}
