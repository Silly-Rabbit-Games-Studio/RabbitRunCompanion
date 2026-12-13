using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using RabbitRunCompanion.Core;
using RabbitRunCompanion.Updates;

namespace RabbitRunCompanion;

public sealed class SetupWindow : Window
{
	private sealed record Addon(string Name, string FileName, string OfficialUrl, bool Optional = false);

	private static Addon[] LegacyCombatAddons => new[]
	{
		new Addon(Loc.T("Official arcDPS"), "d3d11.dll", CompanionPlugin.ArcDpsOfficialPage)
	};

	private static Addon[] OptionalAddons => new[]
	{
		new Addon(Loc.T("GW2-SCT scrolling combat text"), "addons\\gw2-sct.dll", "https://github.com/jake-greygoose/GW2-SCT/releases", Optional: true)
	};

	private readonly TextBox _gameFolder = new TextBox
	{
		Margin = new Thickness(0.0, 5.0, 0.0, 8.0)
	};

	private readonly TextBlock _status = new TextBlock
	{
		Foreground = Brushes.White,
		TextWrapping = TextWrapping.Wrap
	};

	private readonly Button _simplifyButton = new Button
	{
		Content = Loc.T("SIMPLIFY INSTALLATION"),
		Padding = new Thickness(11.0, 6.0, 11.0, 6.0),
		Margin = new Thickness(0.0, 0.0, 0.0, 10.0),
		IsEnabled = false
	};

	private readonly UpdateNotificationMonitor? _updateNotifications;

	private readonly Button _pluginButton = new Button
	{
		Content = Loc.T("INSTALL / UPDATE PLUGIN"),
		Padding = new Thickness(11.0, 6.0, 11.0, 6.0),
		Margin = new Thickness(0.0, 0.0, 0.0, 10.0),
		IsEnabled = false
	};

	private readonly Button _arcDpsUpdateButton = new Button
	{
		Content = UpdateNotification.OfficialArcDpsActionLabel,
		HorizontalAlignment = HorizontalAlignment.Left,
		Padding = new Thickness(11.0, 6.0, 11.0, 6.0),
		Margin = new Thickness(0.0, 0.0, 0.0, 10.0),
		Visibility = Visibility.Collapsed
	};

	public SetupWindow(UpdateNotificationMonitor? updateNotifications = null)
	{
		_updateNotifications = updateNotifications;
		base.Title = $"Rabbit Run Companion {typeof(App).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion}";
		base.Width = 650.0;
		base.Height = 680.0;
		base.Background = new SolidColorBrush(Color.FromRgb(22, 28, 37));
		_gameFolder.Text = DetectGameFolder();
		Button button = new Button
		{
			Content = Loc.T("CHECK INSTALLED FILES"),
			Padding = new Thickness(11.0, 6.0, 11.0, 6.0),
			Margin = new Thickness(0.0, 0.0, 0.0, 10.0)
		};
		button.Click += delegate
		{
			CheckFiles();
		};
		_simplifyButton.Click += delegate
		{
			SimplifyInstallation();
		};
		_pluginButton.Click += delegate
		{
			InstallPlugin();
		};
		_arcDpsUpdateButton.Click += delegate
		{
			ConfirmOfficialArcDpsUpdate();
		};
		StackPanel stackPanel = new StackPanel
		{
			Margin = new Thickness(18.0)
		};
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("Add-ons"),
			Foreground = new SolidColorBrush(Color.FromRgb(230, 185, 92)),
			FontWeight = FontWeights.Bold,
			FontSize = 18.0
		});
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("The Combat Meter (MORE > COMBAT METER) works with nothing installed. The damage, healing, boon, NPC and siege tabs come from the Rabbit Run Companion plugin, which is built into this app. It runs inside official arcDPS. Close Guild Wars 2 and press Install: Rabbit Run Companion fetches arcDPS from its official site if needed, adds the plugin, and keeps both updated after game patches."),
			Foreground = new SolidColorBrush(Color.FromRgb(190, 200, 212)),
			TextWrapping = TextWrapping.Wrap,
			Margin = new Thickness(0.0, 8.0, 0.0, 10.0)
		});
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("Guild Wars 2 folder"),
			Foreground = Brushes.White
		});
		stackPanel.Children.Add(_gameFolder);
		stackPanel.Children.Add(button);
		stackPanel.Children.Add(_pluginButton);
		stackPanel.Children.Add(_status);
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("OFFICIAL ARCDPS"),
			Foreground = new SolidColorBrush(Color.FromRgb(230, 185, 92)),
			FontWeight = FontWeights.Bold,
			Margin = new Thickness(0.0, 14.0, 0.0, 6.0)
		});
		foreach (Addon addon in LegacyCombatAddons)
		{
			Button button2 = new Button
			{
				Content = Loc.F("OPEN {0}", addon.Name.ToUpperInvariant()),
				HorizontalAlignment = HorizontalAlignment.Left,
				Padding = new Thickness(9.0, 5.0, 9.0, 5.0),
				Margin = new Thickness(0.0, 2.0, 0.0, 2.0),
				ToolTip = addon.OfficialUrl
			};
			button2.Click += delegate
			{
				OpenOfficialPage(addon);
			};
			stackPanel.Children.Add(button2);
		}
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("OPTIONAL INTEGRATIONS"),
			Foreground = new SolidColorBrush(Color.FromRgb(230, 185, 92)),
			FontWeight = FontWeights.Bold,
			Margin = new Thickness(0.0, 14.0, 0.0, 6.0)
		});
		foreach (Addon addon in OptionalAddons)
		{
			Button optionalButton = new Button
			{
				Content = Loc.F("OPEN {0}", addon.Name.ToUpperInvariant()),
				HorizontalAlignment = HorizontalAlignment.Left,
				Padding = new Thickness(9.0, 5.0, 9.0, 5.0),
				Margin = new Thickness(0.0, 2.0, 0.0, 2.0),
				ToolTip = addon.OfficialUrl
			};
			optionalButton.Click += delegate { OpenOfficialPage(addon); };
			stackPanel.Children.Add(optionalButton);
		}
		base.Content = new ScrollViewer
		{
			Content = stackPanel,
			VerticalScrollBarVisibility = ScrollBarVisibility.Auto
		};
		base.Loaded += delegate
		{
			CheckFiles();
			RefreshOfficialArcDpsAction();
		};
	}

	private void RefreshOfficialArcDpsAction()
	{
		UpdateNotification? notice = _updateNotifications?.CurrentPlanAction ?? _updateNotifications?.Current;
		_arcDpsUpdateButton.Visibility = notice?.RequiresConfirmation == true
			? Visibility.Visible
			: Visibility.Collapsed;
	}

	private void ConfirmOfficialArcDpsUpdate()
	{
		try
		{
			if (_updateNotifications is null)
				return;
			_updateNotifications.OfficialArcDpsConfirmation.Authorize();
			_status.Text = Loc.T("Verified official arcDPS update authorized. Waiting for Guild Wars 2 and Rabbit Run Companion to close.");
			_arcDpsUpdateButton.Visibility = Visibility.Collapsed;
			Application.Current.Shutdown();
		}
		catch (Exception ex)
		{
			_status.Text = Loc.F("Could not authorize the verified arcDPS update: {0}", ex.Message);
		}
	}

	private void CheckFiles()
	{
		string folder = _gameFolder.Text.Trim().Trim('"');
		byte[]? bundled = CompanionPlugin.ReadBundled();
		CompanionPluginStatus status = CompanionPlugin.Check(folder, bundled ?? Array.Empty<byte>());
		if (status.Plugin == CompanionPluginState.GameNotFound)
		{
			_pluginButton.IsEnabled = false;
			_status.Text = Loc.T("Guild Wars 2 was not found in that folder.");
			return;
		}
		var list = new List<string>
		{
			status.ArcDpsFound ? Loc.T("Found - official arcDPS (d3d11.dll)") : Loc.T("Not found - official arcDPS (d3d11.dll)"),
			status.Plugin switch
			{
				CompanionPluginState.UpToDate => Loc.T("Up to date - Rabbit Run Companion plugin"),
				CompanionPluginState.DifferentVersion => Loc.T("Update available - Rabbit Run Companion plugin (press Install to update)"),
				_ => Loc.T("Not installed - Rabbit Run Companion plugin (press Install)")
			}
		};
		list.AddRange(OptionalAddons.Select((Addon addon) => File.Exists(Path.Combine(folder, addon.FileName)) ? Loc.F("Installed - {0} (optional)", addon.Name) : Loc.F("Not installed - {0} (optional)", addon.Name)));
		string[] legacy = AddonMigrationPlan.SupersededProviders
			.Concat(new[] { "arcdps_healing_stats.dll" })
			.Where(fileName => File.Exists(Path.Combine(folder, fileName)))
			.ToArray();
		if (legacy.Length > 0)
		{
			list.Add("");
			list.Add(Loc.T("These add-ons are no longer needed for Rabbit Run Companion's tabs (the plugin covers them). You can remove them yourself if you don't use them for anything else:"));
			list.AddRange(legacy.Select(fileName => "  " + fileName));
		}
		if (!status.ArcDpsFound)
		{
			list.Add("");
			list.Add(Loc.F("Install will also download official arcDPS from {0}.", CompanionPlugin.ArcDpsOfficialPage));
		}
		list.Add("");
		list.Add(GameDetector.IsRunning() ? Loc.T("Guild Wars 2 is running. Close it before installing the plugin.") : Loc.T("File check complete. Nothing was changed."));
		_pluginButton.IsEnabled = bundled is not null && status.Plugin != CompanionPluginState.UpToDate;
		_status.Text = string.Join(Environment.NewLine, list);
	}

	private async void InstallPlugin()
	{
		string folder = _gameFolder.Text.Trim().Trim('"');
		_pluginButton.IsEnabled = false;
		string arcNote = "";
		try
		{
			bool gameRunning = GameDetector.IsRunning();
			if (!gameRunning && CompanionPlugin.IsGameFolder(folder) && !File.Exists(Path.Combine(folder, CompanionPlugin.ArcDpsFileName)))
			{
				_status.Text = Loc.T("Downloading official arcDPS from deltaconnected...");
				ArcDpsPatcher patcher = ArcDpsPatcher.CreateDefault();
				if (await patcher.StageIfNewerAsync(folder, installIfMissing: true, default))
				{
					patcher.ApplyStaged(folder, GameDetector.IsRunning, DateTimeOffset.Now);
					arcNote = " " + Loc.T("Official arcDPS was downloaded from its own site and installed.");
				}
			}
			byte[] bundled = CompanionPlugin.ReadBundled()
				?? throw new InvalidDataException(Loc.T("This copy of the app has no built-in plugin."));
			string? backup = CompanionPlugin.Install(folder, bundled, GameDetector.IsRunning, DateTimeOffset.Now);
			SettingsStore.Save(SettingsStore.LoadOrCreate() with { PluginGameFolder = folder });
			CheckFiles();
			_status.Text = Loc.T("Rabbit Run Companion plugin installed.") + arcNote +
				(backup is null ? "" : " " + Loc.F("The previous copy was saved as {0}.", Path.GetFileName(backup))) +
				(gameRunning ? " " + Loc.T("Guild Wars 2 is running, so it starts using the new plugin the next time you launch the game.") : "") +
				(gameRunning && !File.Exists(Path.Combine(folder, CompanionPlugin.ArcDpsFileName))
					? " " + Loc.T("arcDPS isn't installed yet; close the game and press Install again to add it.") : "") +
				" " + Loc.T("From now on Rabbit Run Companion keeps the plugin updated by itself, even while you play, and updates arcDPS whenever the game is closed.") +
				Environment.NewLine + Environment.NewLine + _status.Text;
		}
		catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException
			or InvalidDataException or System.Net.Http.HttpRequestException or System.Threading.Tasks.TaskCanceledException)
		{
			_status.Text = Loc.F("The plugin was not installed: {0}", ex.Message);
			_pluginButton.IsEnabled = true;
		}
	}

	private void SimplifyInstallation()
	{
		string folder = _gameFolder.Text.Trim().Trim('"');
		if (!File.Exists(Path.Combine(folder, "Gw2-64.exe")))
		{
			_status.Text = Loc.T("Guild Wars 2 was not found in that folder.");
			return;
		}
		AddonMigrationPlan plan = AddonMigrationPlan.Create(folder);
		string[] files = plan.Operations
			.Where(operation => operation.Kind == MigrationOperationKind.Backup)
			.Select(operation => Path.GetFileName(operation.Source))
			.ToArray();
		if (files.Length == 0)
		{
			CheckFiles();
			return;
		}

		string preview = plan.BuildConsentSummary();
		if (MessageBox.Show(this, preview, Loc.T("Simplify installation preview"), MessageBoxButton.YesNo, MessageBoxImage.Information) != MessageBoxResult.Yes)
			return;

		string script = Path.Combine(AppContext.BaseDirectory, "RabbitRunCompanion-Self-Repair.ps1");
		string publicKey = Path.Combine(AppContext.BaseDirectory, "trust", "patcher2-signing-public.cer");
		if (!File.Exists(script) || !File.Exists(publicKey))
		{
			_status.Text = Loc.T("The signed migration helper or pinned public key is missing.");
			return;
		}
		try
		{
			string consentPath = plan.WriteConsent();
			string consentSha256 = Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(consentPath)));
			var start = new ProcessStartInfo
			{
				FileName = "powershell.exe",
				UseShellExecute = false,
				CreateNoWindow = true,
				WindowStyle = ProcessWindowStyle.Hidden,
				WorkingDirectory = AppContext.BaseDirectory
			};
			RabbitRunCompanion.Updates.PowerShellUpdateCheckRunner.UseWindowsPowerShellModules(start);
			foreach (string argument in new[]
			{
				"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script,
				"-SimplifyInstallation", "-GamePath", folder, "-InstallRoot", AppContext.BaseDirectory,
				"-PublicKeyPath", publicKey, "-MigrationConsentPath", consentPath,
				"-MigrationConsentSha256", consentSha256,
				"-WaitForProcessId", Environment.ProcessId.ToString(System.Globalization.CultureInfo.InvariantCulture)
			})
				start.ArgumentList.Add(argument);
			Process.Start(start);
			Application.Current.Shutdown();
		}
		catch (Exception ex)
		{
			_status.Text = Loc.F("Could not start the migration: {0}", ex.Message);
		}
	}

	private void OpenOfficialPage(Addon addon)
	{
		try
		{
			Process.Start(new ProcessStartInfo(addon.OfficialUrl)
			{
				UseShellExecute = true
			});
		}
		catch (Exception ex)
		{
			_status.Text = Loc.F("Could not open {0}: {1}", addon.Name, ex.Message);
		}
	}

	private static string DetectGameFolder()
	{
		var folders = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
		foreach (Process game in Process.GetProcessesByName("Gw2-64"))
		{
			using (game)
			{
				try
				{
					string? folder = Path.GetDirectoryName(game.MainModule?.FileName);
					if (folder != null && File.Exists(Path.Combine(folder, "Gw2-64.exe"))) folders.Add(folder);
				}
				catch (Exception error) when (error is System.ComponentModel.Win32Exception or InvalidOperationException) { }
			}
		}
		if (folders.Count > 0) return folders.Count == 1 ? folders.First() : string.Empty;
		return new string[3] { "G:\\Guild wars 2", "C:\\Program Files\\Guild Wars 2", "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Guild Wars 2" }.FirstOrDefault((string path) => File.Exists(Path.Combine(path, "Gw2-64.exe"))) ?? string.Empty;
	}
}
