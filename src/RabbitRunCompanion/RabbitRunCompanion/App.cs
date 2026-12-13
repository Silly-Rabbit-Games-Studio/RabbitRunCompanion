using System;
using System.CodeDom.Compiler;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using RabbitRunCompanion.Core;
using RabbitRunCompanion.Updates;

namespace RabbitRunCompanion;

public partial class App : Application
{
	private UpdateApplicationLifetime? _updates;
	private OwnedProviderSession? _combatSession;
	private string? _restartExecutable;
	private bool _restartCompletesUpdate = true;
	private readonly System.Threading.CancellationTokenSource _patcherStop = new();
	private ArcDpsPatcher? _arcDpsPatcher;
	internal StudioUpdateService? StudioUpdates { get; private set; }

	protected override void OnStartup(StartupEventArgs e)
	{
		base.OnStartup(e);
		try { Loc.Use(SettingsStore.LoadOrCreate().Language); }
		catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Text.Json.JsonException) { Loc.Use(null); }
		LocTree.Register();
		bool packageSmoke = Array.Exists(e.Args, argument =>
			string.Equals(argument, "--package-smoke-test", StringComparison.Ordinal));
		_updates = packageSmoke
			? UpdateApplicationLifetime.CreatePackageSmoke()
			: UpdateApplicationLifetime.CreateBuiltInPlugin();
		if (!_updates.Start())
		{
			_updates = null;
			Shutdown();
			return;
		}

		if (!packageSmoke)
			StudioUpdates = new StudioUpdateService();
		_combatSession = new OwnedProviderSession(_updates.CompatibilitySource);
		var updateNotifications = UpdateNotificationMonitor.CreateDefault(
			_updates.CompatibilitySource,
			GameDetector.IsRunning,
			_updates.OfficialArcDpsConfirmation);
		var overlay = new OverlayWindow(_combatSession.Statistics, updateNotifications);
		MainWindow = overlay;
		overlay.Show();
		StudioUpdates?.Start();
		if (!packageSmoke && Array.IndexOf(e.Args, "--complete-app-update") >= 0)
			RefreshStartMenuShortcut();
		_combatSession.TryStart();
		if (!packageSmoke)
		{
			KeepPluginUpdated();
			_arcDpsPatcher = ArcDpsPatcher.CreateDefault();
			_ = PatchArcDpsLoopAsync(_arcDpsPatcher, _patcherStop.Token);
		}
	}

	/// <summary>
	/// Rabbit Run Companion's own auto-patcher for official arcDPS: checks deltaconnected's published
	/// checksum at startup and every 15 minutes, stages a verified new build, and swaps it
	/// in whenever Guild Wars 2 is closed (otherwise when Rabbit Run Companion exits).
	/// </summary>
	private static async System.Threading.Tasks.Task PatchArcDpsLoopAsync(ArcDpsPatcher patcher, System.Threading.CancellationToken token)
	{
		while (!token.IsCancellationRequested)
		{
			try
			{
				string? folder = SettingsStore.LoadOrCreate().PluginGameFolder;
				if (folder != null && await patcher.StageIfNewerAsync(folder, installIfMissing: false, token).ConfigureAwait(false))
					patcher.ApplyStaged(folder, GameDetector.IsRunning, DateTimeOffset.Now);
			}
			catch (OperationCanceledException) when (token.IsCancellationRequested) { return; }
			catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException
				or System.Net.Http.HttpRequestException or OperationCanceledException or System.Text.Json.JsonException)
			{
				// Try again on the next check; the setup window shows the current state.
			}
			try { await System.Threading.Tasks.Task.Delay(TimeSpan.FromMinutes(15), token).ConfigureAwait(false); }
			catch (OperationCanceledException) { return; }
		}
	}

	/// <summary>App updates carry the newest plugin; swap it in right away, even mid-game (used from the next game start).</summary>
	private static void KeepPluginUpdated()
	{
		try
		{
			string? folder = SettingsStore.LoadOrCreate().PluginGameFolder;
			CompanionPlugin.TryAutoUpdate(folder, CompanionPlugin.ReadBundled(), GameDetector.IsRunning, DateTimeOffset.Now);
		}
		catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidOperationException or System.Text.Json.JsonException)
		{
			// Best effort: the setup window shows the plugin state and offers a manual update.
		}
	}

	internal void RestartIntoStudioUpdate(string verifiedExecutable)
	{
		if (_restartExecutable != null) return;
		_restartExecutable = verifiedExecutable;
		Shutdown();
	}

	/// <summary>Restarts the app so a newly chosen language is used everywhere.</summary>
	internal void RestartForLanguage()
	{
		if (_restartExecutable != null || Environment.ProcessPath is not { } self) return;
		_restartExecutable = self;
		_restartCompletesUpdate = false;
		Shutdown();
	}

	private static void RefreshStartMenuShortcut()
	{
		string? executable = Environment.ProcessPath;
		if (executable == null) return;
		try
		{
			var programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
			var shellType = Type.GetTypeFromProgID("WScript.Shell");
			if (programs.Length == 0 || shellType == null) return;
			Directory.CreateDirectory(programs);
			dynamic shell = Activator.CreateInstance(shellType)!;
			try
			{
				dynamic shortcut = shell.CreateShortcut(Path.Combine(programs, "RabbitRunCompanion.lnk"));
				try
				{
					shortcut.TargetPath = executable;
					shortcut.WorkingDirectory = Path.GetDirectoryName(executable);
					shortcut.Arguments = "";
					shortcut.Save();
				}
				finally { Marshal.ReleaseComObject(shortcut); }
			}
			finally { Marshal.ReleaseComObject(shell); }
		}
		catch (Exception error)
		{
			MessageBox.Show(Loc.F("Rabbit Run Companion has updated. Windows could not save its Start menu shortcut. You can open the updated app here:\n{0}\n\n{1}", executable, error.Message), "Rabbit Run Companion");
		}
	}

	protected override void OnExit(ExitEventArgs e)
	{
		try
		{
			StudioUpdates?.Dispose();
			_patcherStop.Cancel();
			if (_restartExecutable == null)
			{
				KeepPluginUpdated();
				try
				{
					string? folder = SettingsStore.LoadOrCreate().PluginGameFolder;
					if (folder != null && _arcDpsPatcher != null)
						_arcDpsPatcher.ApplyStaged(folder, GameDetector.IsRunning, DateTimeOffset.Now);
				}
				catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Text.Json.JsonException) { }
			}
			_combatSession?.DisposeAsync().AsTask().GetAwaiter().GetResult();
			_updates?.StopAndLaunchInstallerAsync().GetAwaiter().GetResult();
			if (_restartExecutable != null)
			{
				try
				{
					var start = new ProcessStartInfo(_restartExecutable) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(_restartExecutable)! };
					if (_restartCompletesUpdate) start.ArgumentList.Add("--complete-app-update");
					using var next = Process.Start(start);
				}
				catch (Exception error)
				{
					MessageBox.Show(Loc.F("Windows could not open the updated Rabbit Run Companion. Open the verified app here:\n{0}\n\n{1}", _restartExecutable, error.Message), "Rabbit Run Companion");
				}
			}
		}
		finally
		{
			base.OnExit(e);
		}
	}
}
