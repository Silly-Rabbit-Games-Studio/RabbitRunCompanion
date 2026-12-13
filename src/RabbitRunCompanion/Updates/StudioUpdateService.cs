using System;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion.Updates;

public sealed class StudioUpdateService : IDisposable
{
    public static readonly TimeSpan CheckInterval = TimeSpan.FromMinutes(10);
    private readonly object _lifetime = new();
    private readonly SemaphoreSlim _operation = new(1);
    private readonly CancellationTokenSource _shutdown = new();
    private readonly Version _installed;
    private readonly Func<CancellationToken, Task<StudioRelease?>> _latest;
    private readonly Func<StudioRelease, CancellationToken, Task<string>> _stage;
    private readonly IDisposable? _client;
    private Task _check = Task.CompletedTask;
    private Timer? _timer;
    private bool _disposed;
    private volatile StudioRelease? _ready;
    private volatile string _status = Loc.T("Waiting to check for Rabbit Run Companion updates.");

    public event Action? Changed;
    public string Status => _status;
    public string? ReadyVersion => _ready?.Version.ToString();

    public StudioUpdateService()
    {
        _installed = Version.Parse(typeof(StudioUpdateService).Assembly
            .GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion);
        var client = new StudioReleaseClient();
        var stager = new StudioUpdateStage(Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RabbitRunCompanion", "AppUpdates"));
        _client = client;
        _latest = client.GetLatestAsync;
        _stage = (release, token) => stager.StageAsync(release,
            (zip, ct) => client.DownloadAsync(release, zip, ct), token);
    }

    internal StudioUpdateService(Version installed, Func<CancellationToken, Task<StudioRelease?>> latest,
        Func<StudioRelease, CancellationToken, Task<string>> stage)
    {
        _installed = installed;
        _latest = latest;
        _stage = stage;
    }

    public void Start()
    {
        lock (_lifetime)
        {
            if (_disposed || _timer != null) return;
            _timer = new Timer(state => { _ = CheckNowAsync(); }, null, TimeSpan.Zero, CheckInterval);
        }
    }

    public Task CheckNowAsync()
    {
        lock (_lifetime)
        {
            if (_disposed) return Task.CompletedTask;
            if (_check.IsCompleted) _check = Task.Run(CheckAsync);
            return _check;
        }
    }

    private async Task CheckAsync()
    {
        var token = _shutdown.Token;
        try
        {
            await _operation.WaitAsync(token).ConfigureAwait(false);
            try
            {
                SetStatus(Loc.T("Checking for Rabbit Run Companion updates…"));
                StudioRelease? release = await _latest(token).ConfigureAwait(false);
                token.ThrowIfCancellationRequested();
                if (release == null || release.Version <= _installed)
                {
                    _ready = null;
                    SetStatus(release == null ? Loc.T("No Rabbit Run Companion release is available.") : Loc.F("Rabbit Run Companion {0} is up to date.", _installed));
                    return;
                }

                if (release != _ready)
                {
                    _ready = null;
                    SetStatus(Loc.F("Downloading Rabbit Run Companion {0}…", release.Version));
                    await _stage(release, token).ConfigureAwait(false);
                    token.ThrowIfCancellationRequested();
                    _ready = release;
                }
                SetStatus(Loc.F("Rabbit Run Companion {0} is ready. Restart the app to update.", release.Version));
            }
            finally { _operation.Release(); }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception error) { SetStatus(Loc.F("Update check failed. {0}", error.Message)); }
    }

    public async Task<string?> PrepareRestartAsync()
    {
        var token = _shutdown.Token;
        try
        {
            await _operation.WaitAsync(token).ConfigureAwait(false);
            try
            {
                var release = _ready;
                if (release == null) return null;
                SetStatus(Loc.F("Verifying Rabbit Run Companion {0} before restart…", release.Version));
                try
                {
                    string executable = await _stage(release, token).ConfigureAwait(false);
                    token.ThrowIfCancellationRequested();
                    SetStatus(Loc.F("Rabbit Run Companion {0} is ready to open.", release.Version));
                    return executable;
                }
                catch (Exception error) when (!token.IsCancellationRequested)
                {
                    _ready = null;
                    SetStatus(Loc.F("Could not verify the update. {0}", error.Message));
                    return null;
                }
            }
            finally { _operation.Release(); }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { return null; }
    }

    private void SetStatus(string status)
    {
        if (_shutdown.IsCancellationRequested) return;
        _status = status;
        Changed?.Invoke();
    }

    public void Dispose()
    {
        lock (_lifetime)
        {
            if (_disposed) return;
            _disposed = true;
            _timer?.Dispose();
        }
        _shutdown.Cancel();
        _client?.Dispose();
    }
}
