using Benson.Core.Models;
using Benson.Core.State;
using Drawing = System.Drawing;
using Drawing2D = System.Drawing.Drawing2D;
using Forms = System.Windows.Forms;
using Wpf = System.Windows;
using WpfThreading = System.Windows.Threading;

namespace Benson.Windows.UI;

/// <summary>
/// Windows system tray (notification area) icon and dynamic context menu manager.
/// Renders crisp 32×32 status-badged icons and destroys prior HICON handles to prevent GDI leaks.
/// </summary>
public sealed class TrayIconManager : IDisposable
{
    private readonly AppState _appState;
    private readonly WpfThreading.Dispatcher _dispatcher;
    private readonly Forms.NotifyIcon _notifyIcon;
    private readonly Forms.ContextMenuStrip _menu;
    private readonly Forms.ToolStripMenuItem _commandBarItem;
    private readonly Forms.ToolStripMenuItem _stopItem;
    private readonly Drawing.Icon? _baseIcon;

    private Drawing.Icon? _currentIcon;
    private IntPtr _currentHIcon;
    private string _lastIconKey = string.Empty;
    private bool _disposed;

    public TrayIconManager(
        AppState appState,
        Action onToggleSettings,
        Action onShowCommandBar,
        Action onEmergencyStop,
        Action onNewSession,
        Action onQuit,
        WpfThreading.Dispatcher? dispatcher = null)
    {
        _appState = appState;
        _dispatcher = dispatcher ?? Wpf.Application.Current?.Dispatcher ?? WpfThreading.Dispatcher.CurrentDispatcher;

        _baseIcon = TryLoadBaseIcon();

        _menu = new Forms.ContextMenuStrip
        {
            ShowImageMargin = false,
            Renderer = new Forms.ToolStripProfessionalRenderer(new DarkMenuColorTable()),
            BackColor = Drawing.Color.FromArgb(26, 28, 34),
            ForeColor = Drawing.Color.FromArgb(242, 244, 248)
        };

        _commandBarItem = new Forms.ToolStripMenuItem(string.Empty, null, (_, _) => onShowCommandBar());
        _stopItem = new Forms.ToolStripMenuItem(string.Empty, null, (_, _) => onEmergencyStop());
        var newSessionItem = new Forms.ToolStripMenuItem("New Session", null, (_, _) => onNewSession());
        var settingsItem = new Forms.ToolStripMenuItem("Settings", null, (_, _) => onToggleSettings());
        var quitItem = new Forms.ToolStripMenuItem("Quit Benson", null, (_, _) => onQuit());

        _menu.Items.Add(_commandBarItem);
        _menu.Items.Add(_stopItem);
        _menu.Items.Add(newSessionItem);
        _menu.Items.Add(new Forms.ToolStripSeparator());
        _menu.Items.Add(settingsItem);
        _menu.Items.Add(quitItem);

        _notifyIcon = new Forms.NotifyIcon
        {
            Text = "Benson",
            ContextMenuStrip = _menu,
            Visible = false
        };
        _notifyIcon.MouseClick += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Left)
                onToggleSettings();
        };
        _menu.Opening += (_, _) => RefreshMenuLabelsCore();
        Microsoft.Win32.SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;

        RefreshMenuLabelsCore();
        UpdatePhaseCore(_appState.Phase, _appState.IsWakeListeningEnabled, _appState.IsSessionAwake);
        _notifyIcon.Visible = true;
    }

    public void UpdatePhase(JarvisPhase phase, bool wakeEnabled, bool awake)
    {
        RunOnUi(() => UpdatePhaseCore(phase, wakeEnabled, awake));
    }

    public void RefreshMenuLabels()
    {
        RunOnUi(RefreshMenuLabelsCore);
    }

    private void OnUserPreferenceChanged(object sender, Microsoft.Win32.UserPreferenceChangedEventArgs e)
    {
        RunOnUi(() => { _lastIconKey = string.Empty; UpdatePhaseCore(_appState.Phase, _appState.IsWakeListeningEnabled, _appState.IsSessionAwake); });
    }

    private static bool IsLightTaskbar()
    {
        try
        {
            return (int?)Microsoft.Win32.Registry.GetValue(
                @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                "SystemUsesLightTheme", 0) == 1;
        }
        catch { return false; }
    }

    private void RefreshMenuLabelsCore()
    {
        if (_disposed) return;
        _commandBarItem.Text = $"Command Bar ({_appState.CommandBarHotkey.DisplayName()} twice)";
        _stopItem.Text = $"Stop ({_appState.AbortHotkey.DisplayName()})";
    }

    private void UpdatePhaseCore(JarvisPhase phase, bool wakeEnabled, bool awake)
    {
        if (_disposed) return;
        string key = $"{phase}|{(wakeEnabled ? 1 : 0)}|{(awake ? 1 : 0)}";
        if (_lastIconKey == key) return;
        _lastIconKey = key;

        Drawing.Color dotColor;
        string tip;
        if (!wakeEnabled)
        {
            dotColor = Drawing.Color.FromArgb(142, 142, 147); // Muted gray
            tip = "Benson: Listening paused";
        }
        else
        {
            switch (phase)
            {
                case JarvisPhase.Listening:
                    dotColor = Drawing.Color.FromArgb(58, 199, 255); // Cyan
                    tip = "Benson: Listening";
                    break;
                case JarvisPhase.Thinking:
                    dotColor = Drawing.Color.FromArgb(130, 142, 255); // Indigo
                    tip = "Benson: Thinking";
                    break;
                case JarvisPhase.Acting:
                    dotColor = Drawing.Color.FromArgb(46, 148, 255); // Azure
                    tip = "Benson: Working";
                    break;
                case JarvisPhase.Confirming:
                    dotColor = Drawing.Color.FromArgb(255, 179, 64); // Amber
                    tip = "Benson: Waiting for you";
                    break;
                case JarvisPhase.Error:
                    dotColor = Drawing.Color.FromArgb(255, 82, 82); // Red
                    tip = "Benson: Error";
                    break;
                default:
                    dotColor = awake
                        ? Drawing.Color.FromArgb(56, 208, 118)  // Bright green (awake session)
                        : Drawing.Color.FromArgb(48, 180, 96);  // Green (standby)
                    tip = awake ? "Benson: Active session" : "Benson: Standby";
                    break;
            }
        }

        _notifyIcon.Text = tip.Length <= 63 ? tip : tip[..63];
        SwapIcon(RenderStatusIcon(phase, phase == JarvisPhase.Paused || (phase == JarvisPhase.Sleeping && !wakeEnabled), awake));
    }

    private void SwapIcon((Drawing.Icon Icon, IntPtr HIcon) next)
    {
        var oldIcon = _currentIcon;
        var oldHIcon = _currentHIcon;

        _currentIcon = next.Icon;
        _currentHIcon = next.HIcon;
        _notifyIcon.Icon = _currentIcon;

        oldIcon?.Dispose();
        WpfHelpers.DestroyIconSafe(oldHIcon);
    }

    // Static poses respect reduced-motion preferences and remain distinct at tray size.
    private (Drawing.Icon Icon, IntPtr HIcon) RenderStatusIcon(JarvisPhase phase, bool paused, bool awake)
    {
        using var bmp = new Drawing.Bitmap(32, 32, Drawing.Imaging.PixelFormat.Format32bppArgb);
        using (var g = Drawing.Graphics.FromImage(bmp))
        {
            g.SmoothingMode = Drawing2D.SmoothingMode.AntiAlias;
            g.Clear(Drawing.Color.Transparent);
            // Match the taskbar theme and redraw when system preferences change.
            var color = IsLightTaskbar() ? Drawing.Color.Black : Drawing.Color.White;
            using var ink = new Drawing.Pen(color, 2.3f) { StartCap = Drawing2D.LineCap.Round, EndCap = Drawing2D.LineCap.Round, LineJoin = Drawing2D.LineJoin.Round };
            using var fill = new Drawing.SolidBrush(color);
            using var card = new Drawing2D.GraphicsPath();
            card.AddArc(5, 3, 6, 6, 180, 90); card.AddArc(21, 3, 6, 6, 270, 90);
            card.AddArc(21, 23, 6, 6, 0, 90); card.AddArc(5, 23, 6, 6, 90, 90); card.CloseFigure();
            g.DrawPath(ink, card); g.DrawLine(ink, 6, 9, 26, 9);
            if (paused)
            {
                g.DrawLine(ink, 10, 18, 13, 18); g.DrawLine(ink, 18, 18, 21, 18);
            }
            else
            {
                g.FillEllipse(fill, 10, 14, 3.5f, 6); g.FillEllipse(fill, 18, 14, 3.5f, 6);
            }
            switch (phase)
            {
                case JarvisPhase.Listening:
                    g.DrawArc(ink, 25, 12, 5, 10, -70, 140); break;
                case JarvisPhase.Thinking:
                    g.FillEllipse(fill, 26, 4, 2, 2); g.FillEllipse(fill, 29, 1, 3, 3); break;
                case JarvisPhase.Acting:
                    g.DrawEllipse(ink, 26, 23, 4, 4); break;
                case JarvisPhase.Confirming:
                    g.DrawLine(ink, 29, 4, 29, 9); g.FillEllipse(fill, 28, 11, 2, 2); break;
                case JarvisPhase.Error:
                    g.DrawLine(ink, 28, 4, 30, 6); g.DrawLine(ink, 30, 6, 28, 8); g.FillEllipse(fill, 27, 10, 2, 2); break;
                default:
                    if (!paused && awake) g.DrawArc(ink, 25, 13, 4, 8, -70, 140);
                    break;
            }
        }
        IntPtr hIcon = bmp.GetHicon();
        return (Drawing.Icon.FromHandle(hIcon), hIcon);
    }

    private static Drawing.Icon? TryLoadBaseIcon()
    {
        try
        {
            var path = System.IO.Path.Combine(AppContext.BaseDirectory, "Resources", "AppIcon.ico");
            if (File.Exists(path))
                return new Drawing.Icon(path, new Drawing.Size(32, 32));
        }
        catch { }
        return null;
    }

    private void RunOnUi(Action action)
    {
        if (_disposed || _dispatcher.HasShutdownStarted || _dispatcher.HasShutdownFinished) return;
        if (_dispatcher.CheckAccess()) action();
        else _dispatcher.BeginInvoke(action);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Microsoft.Win32.SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
        void Cleanup()
        {
            try
            {
                _notifyIcon.Visible = false;
                _notifyIcon.Icon = null;
                _notifyIcon.Dispose();
                _menu.Dispose();
            }
            catch { }
            _currentIcon?.Dispose();
            _currentIcon = null;
            WpfHelpers.DestroyIconSafe(_currentHIcon);
            _currentHIcon = IntPtr.Zero;
            _baseIcon?.Dispose();
        }
        if (!_dispatcher.HasShutdownStarted && !_dispatcher.HasShutdownFinished && !_dispatcher.CheckAccess())
            _dispatcher.Invoke(Cleanup);
        else
            Cleanup();
    }

    private sealed class DarkMenuColorTable : Forms.ProfessionalColorTable
    {
        private static readonly Drawing.Color Bg = Drawing.Color.FromArgb(26, 28, 34);
        private static readonly Drawing.Color Border = Drawing.Color.FromArgb(58, 62, 72);
        private static readonly Drawing.Color Hover = Drawing.Color.FromArgb(52, 130, 240);

        public override Drawing.Color MenuBorder => Border;
        public override Drawing.Color MenuItemBorder => Hover;
        public override Drawing.Color MenuItemSelected => Hover;
        public override Drawing.Color MenuItemSelectedGradientBegin => Hover;
        public override Drawing.Color MenuItemSelectedGradientEnd => Hover;
        public override Drawing.Color ToolStripDropDownBackground => Bg;
        public override Drawing.Color SeparatorDark => Border;
        public override Drawing.Color SeparatorLight => Bg;
        public override Drawing.Color ImageMarginGradientBegin => Bg;
        public override Drawing.Color ImageMarginGradientMiddle => Bg;
        public override Drawing.Color ImageMarginGradientEnd => Bg;
    }
}
