using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using RabbitRunCompanion.Core;
using RabbitRunCompanion.Statistics;

namespace RabbitRunCompanion;

public sealed class PersonalCombatPanel : StackPanel
{
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private readonly TextBlock _fight = Label();
    private readonly TextBlock _totals = Label();
    private readonly TextBlock _reading = Label();
    private readonly TextBlock _areaInfo = Label();
    private readonly Button _toggle = new() { Content = Loc.T("Start reading"), IsEnabled = false };
    private readonly Button _choose = new() { Content = Loc.T("Choose chat area") };
    private readonly VisibleCombatChatParser _parser = new();
    private PersonalCombatTotals _session = new();
    private CombatChatRegion? _region;
    private CancellationTokenSource? _reader;
    private long _generation;
    private TimeSpan _nextDisplay;
    private bool _showNextEntry = true;
    private long _entryCount;
    private string? _lastSkill;
    private string? _frameStatus;
    private TimeSpan? _fightStarted;
    private MumbleLocationKey? _location;
    private TimeSpan? _lastFight;
    private bool _closed;
    public event Action<CombatChatRegion>? RegionSelected;

    public PersonalCombatPanel()
    {
        Margin = new Thickness(8);
        Children.Add(_fight);
        Children.Add(_totals);
        Children.Add(_reading);
        var buttons = new WrapPanel();
        var reset = new Button { Content = Loc.T("Reset totals") };
        foreach (var button in new[] { _choose, _toggle, reset })
        {
            button.Padding = new Thickness(6, 2, 6, 2);
            button.Margin = new Thickness(0, 4, 6, 0);
            buttons.Children.Add(button);
        }
        Children.Add(buttons);
        _areaInfo.Visibility = Visibility.Collapsed;
        Children.Add(_areaInfo);
        _choose.Click += async (_, _) => await ChooseAsync();
        _toggle.Click += (_, _) =>
        {
            if (_reader != null) StopReading();
            else StartReading();
        };
        reset.Click += (_, _) => ResetTotals();
        _reading.Text = StoppedStatus();
        SetConnection(default);
        ShowTotals();
    }

    private static TextBlock Label() => new() { Foreground = Brushes.WhiteSmoke,
        TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 4) };

    public void RestoreRegion(CombatChatRegion? region)
    {
        if (region is not { IsValid: true } area) return;
        SetRegion(area);
        _reading.Text = StoppedStatus();
    }

    private void SetRegion(CombatChatRegion area)
    {
        _region = area;
        _toggle.IsEnabled = true;
        _areaInfo.Text = Loc.F("Chat area {0} × {1} pixels.", area.Width, area.Height);
        if (area.Width < 320 || area.Height < 64)
            _areaInfo.Text += " " + Loc.T("Small selection. For best results, include the full width of the chat text and several complete message lines.");
        _areaInfo.Visibility = Visibility.Visible;
    }

    private string StoppedStatus() => _region.HasValue
        ? Loc.T("Reading is off. Select Start reading to use your saved chat area.")
        : Loc.T("Select Choose chat area to start reading your English combat messages.");

    private async Task ChooseAsync()
    {
        if (Window.GetWindow(this) is not { } owner) return;
        StopReading();
        _choose.IsEnabled = _toggle.IsEnabled = false;
        try
        {
            var region = await CombatChatRegionPicker.PickAsync(owner);
            if (_closed || region is null) return;
            SetRegion(region.Value);
            try { RegionSelected?.Invoke(region.Value); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                MessageBox.Show(owner, Loc.T("This area will work for this session. Rabbit Run Companion could not save it for next time."),
                    Loc.T("Chat area"), MessageBoxButton.OK, MessageBoxImage.Information);
            }
            StartReading();
        }
        finally
        {
            _choose.IsEnabled = true;
            _toggle.IsEnabled = _region.HasValue;
        }
    }

    private void StartReading()
    {
        if (_closed || _reader != null || _region is not { } region) return;
        _reader = new CancellationTokenSource();
        _toggle.Content = Loc.T("Stop reading");
        _reading.Text = Loc.T("Reading is on. Focus Guild Wars 2 with the combat tab visible to establish the starting point.");
        _ = ReadLoopAsync(region, _reader, ++_generation);
    }

    private async Task ReadLoopAsync(CombatChatRegion region, CancellationTokenSource reader, long generation)
    {
        var token = reader.Token;
        try
        {
            using var capture = new CombatChatReader();
            while (!token.IsCancellationRequested)
            {
                try
                {
                    var lines = await capture.ReadFrameAsync(region, token);
                    if (generation != _generation) return;
                    ObserveFrame(lines);
                }
                catch (InvalidOperationException error)
                {
                    if (generation != _generation) return;
                    PauseForCapture(error.Message);
                }
                await Task.Delay(900, token);
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception error)
        {
            if (generation == _generation) StopReading(Loc.F("Reading stopped. {0}", error.Message));
        }
        finally { reader.Dispose(); }
    }

    private void ObserveFrame(string[] lines)
    {
        var hits = _parser.Observe(lines);
        var now = _clock.Elapsed;
        _session.Observe(hits, now);
        var frame = _parser.LastFrame;
        if (hits.Count > 0)
        {
            _entryCount += hits.Count;
            _lastSkill = hits[^1].Skill;
            _frameStatus = hits.Count == 1 ? Loc.T("Counted 1 new combat entry.") : Loc.F("Counted {0} new combat entries.", hits.Count);
        }
        else if (frame.ReadableLines == 0)
            _frameStatus = Loc.T("No readable text in the selected area. Keep combat chat visible and check the selection.");
        else if (frame.RecognizedLines == 0)
            _frameStatus = Loc.F("Text lines read: {0}. No supported combat messages. Check your English damage and healing filters.", frame.ReadableLines);
        else if (frame.IsBaseline)
            _frameStatus = Loc.T("Starting point recorded. Make a new hit or self-heal to count it.");
        else
            _frameStatus = Loc.T("Combat messages are readable. Waiting for a new hit or self-heal.");
        _reading.Text = _frameStatus;

        if (now >= _nextDisplay || (_showNextEntry && hits.Count > 0))
        {
            if (hits.Count > 0) _showNextEntry = false;
            ShowTotals();
            _nextDisplay = now + TimeSpan.FromSeconds(30);
        }
    }

    private void PauseForCapture(string reason)
    {
        string status = Loc.F("Reading paused. {0}", reason);
        if (_frameStatus != null) status += "\n" + Loc.F("Last check — {0}", _frameStatus);
        if (_reading.Text == status) return;
        _parser.Reset();
        _session.Pause();
        _showNextEntry = true;
        ShowTotals();
        _reading.Text = status;
    }

    public void SetConnection(MumbleState state)
    {
        if (_location != state.LocationKey || !state.IsConnected)
        {
            _fightStarted = _lastFight = null;
            _location = state.LocationKey;
        }
        bool active = state.IsConnected && (state.UiState & 64) != 0;
        if (active) _fightStarted ??= _clock.Elapsed;
        else if (_fightStarted is { } start)
        {
            _lastFight = _clock.Elapsed - start;
            _fightStarted = null;
        }
        var duration = _fightStarted is { } started ? _clock.Elapsed - started : _lastFight;
        _fight.Text = !state.IsConnected ? Loc.T("Fight timer waiting for Mumble Link")
            : (active ? Loc.T("In combat") : Loc.T("Out of combat")) +
              (duration is { } d ? $"  ·  {Math.Floor(d.TotalMinutes):0}:{d.Seconds:00}" : "");
    }

    private void ShowTotals()
    {
        string dps = _session.DamagePerSecond?.ToString("N1") ?? "—";
        _totals.Text = Loc.F("Dealt {0:N0}  ·  Taken {1:N0}  ·  Hits dealt {2:N0}", _session.DamageDealt, _session.DamageTaken, _session.OutgoingHitCount) + "\n" +
            Loc.F("Observed DPS {0}  ·  {1:N0}s of chat observed  ·  Crits {2:N0}", dps, _session.ReadingTime.TotalSeconds, _session.CriticalHitCount);
        _totals.Text += "  ·  " + Loc.F("Self-healing {0:N0}", _session.SelfHealing);
        if (_lastSkill != null)
            _totals.Text += "\n" + Loc.F("Counted entries {0:N0}  ·  Last skill {1}", _entryCount, _lastSkill);
        if (_session.LargestHit is { } largest)
            _totals.Text += "\n" + Loc.F("Biggest hit {0:N0}  ·  {1} on {2}", largest.Amount, largest.Skill, largest.Target);
    }

    public void ResetTotals()
    {
        _session = new PersonalCombatTotals();
        _parser.Reset();
        _entryCount = 0;
        _lastSkill = _frameStatus = null;
        _showNextEntry = true;
        _nextDisplay = TimeSpan.Zero;
        _reading.Text = _reader == null ? StoppedStatus() : Loc.T("Totals cleared. Return to the game and wait for the next chat reading.");
        ShowTotals();
    }

    private void StopReading(string? status = null)
    {
        _generation++;
        _reader?.Cancel();
        _reader = null;
        _parser.Reset();
        _session.Pause();
        _frameStatus = null;
        _showNextEntry = true;
        _toggle.Content = Loc.T("Start reading");
        _reading.Text = status ?? StoppedStatus();
        ShowTotals();
    }

    public void Shutdown()
    {
        _closed = true;
        StopReading(Loc.T("Reading stopped."));
    }
}
