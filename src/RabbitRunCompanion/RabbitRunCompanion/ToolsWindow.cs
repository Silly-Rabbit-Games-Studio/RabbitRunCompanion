using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using RabbitRunCompanion.Core;

namespace RabbitRunCompanion;

public sealed class ToolsWindow : Window
{
	public ToolsWindow()
	{
		base.Title = Loc.T("Rabbit Run Companion Tools");
		base.Width = 330.0;
		base.Height = 600.0;
		base.Background = new SolidColorBrush(Color.FromRgb(22, 28, 37));
		StackPanel stackPanel = new StackPanel
		{
			Margin = new Thickness(18.0)
		};
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("RABBIT RUN COMPANION TOOLS"),
			TextWrapping = TextWrapping.Wrap,
			Foreground = new SolidColorBrush(Color.FromRgb(230, 185, 92)),
			FontWeight = FontWeights.Bold,
			FontSize = 17.0,
			Margin = new Thickness(0.0, 0.0, 0.0, 10.0)
		});
		stackPanel.Children.Add(MakeButton(Loc.T("GUILD WARS 2 API"), delegate
		{
			ApiWindow apiWindow = new ApiWindow();
			apiWindow.Owner = this;
			apiWindow.Topmost = base.Topmost;
			apiWindow.Show();
		}));
		stackPanel.Children.Add(MakeButton(Loc.T("GW2EFFICIENCY"), delegate
		{
			EfficiencyWindow efficiencyWindow = new EfficiencyWindow();
			efficiencyWindow.Owner = this;
			efficiencyWindow.Topmost = base.Topmost;
			efficiencyWindow.Show();
		}));
		stackPanel.Children.Add(MakeButton(Loc.T("ELITE INSIGHTS REPORTS"), delegate
		{
			EliteInsightsWindow eliteInsightsWindow = new EliteInsightsWindow();
			eliteInsightsWindow.Owner = this;
			eliteInsightsWindow.Topmost = base.Topmost;
			eliteInsightsWindow.Show();
		}));
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("HELP & GUIDES"),
			Foreground = new SolidColorBrush(Color.FromRgb(230, 185, 92)),
			FontWeight = FontWeights.Bold,
			Margin = new Thickness(0.0, 14.0, 0.0, 5.0)
		});
		stackPanel.Children.Add(MakeButton("HARDSTUCK", delegate
		{
			OpenResource("Hardstuck", "https://hardstuck.gg/");
		}));
		stackPanel.Children.Add(MakeButton("GW2 MISTS", delegate
		{
			OpenResource("GW2 Mists", "https://gw2mists.com/en");
		}));
		stackPanel.Children.Add(MakeButton("GUILDJEN BUILDS", delegate
		{
			OpenResource("GuildJen Builds", "https://guildjen.com/gw2-builds/");
		}));
		stackPanel.Children.Add(MakeButton("SNOW CROWS", delegate
		{
			OpenResource("Snow Crows", "https://snowcrows.com/");
		}));
		stackPanel.Children.Add(MakeButton("GUILD WARS 2 WIKI", delegate
		{
			OpenResource("Guild Wars 2 Wiki", "https://wiki.guildwars2.com/wiki/Main_Page");
		}));
		stackPanel.Children.Add(new TextBlock
		{
			Text = Loc.T("LANGUAGE"),
			Foreground = new SolidColorBrush(Color.FromRgb(230, 185, 92)),
			FontWeight = FontWeights.Bold,
			Margin = new Thickness(0.0, 14.0, 0.0, 5.0)
		});
		stackPanel.Children.Add(MakeLanguagePicker());
		base.Content = stackPanel;
	}

	private ComboBox MakeLanguagePicker()
	{
		string saved = SettingsStore.LoadOrCreate().Language;
		string pc = Loc.Languages.First(l => l.Code == Loc.Resolve(null, System.Globalization.CultureInfo.CurrentUICulture)).NativeName;
		var picker = new ComboBox { Margin = new Thickness(0.0, 4.0, 0.0, 4.0), Padding = new Thickness(8.0, 6.0, 8.0, 6.0) };
		picker.Items.Add(new ComboBoxItem { Content = Loc.F("Same as Windows ({0})", pc), Tag = "" });
		foreach (Loc.Language language in Loc.Languages)
			picker.Items.Add(new ComboBoxItem { Content = language.NativeName, Tag = language.Code });
		picker.SelectedItem = picker.Items.Cast<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == saved) ?? picker.Items[0];
		picker.SelectionChanged += delegate
		{
			string choice = (string)((ComboBoxItem)picker.SelectedItem).Tag;
			if (choice == SettingsStore.LoadOrCreate().Language) return;
			SettingsStore.Save(SettingsStore.LoadOrCreate() with { Language = choice });
			string next = Loc.Resolve(choice, System.Globalization.CultureInfo.CurrentUICulture);
			if (next == Loc.Current) return;
			// Ask in the language being switched to, so the player can read it.
			var chosen = Loc.Load(next);
			string Say(string english) => next != "en" && chosen.TryGetValue(english, out string? text) && text.Length > 0 ? text : english;
			if (MessageBox.Show(this, Say("Restart Rabbit Run Companion now to change the language?"), "Rabbit Run Companion",
					MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes)
				((App)Application.Current).RestartForLanguage();
		};
		return picker;
	}

	private void OpenResource(string title, string url)
	{
		WebResourceWindow.ShowResource(this, title, url, base.Topmost);
	}

	private static Button MakeButton(string label, Action action)
	{
		Button button = new Button();
		button.Content = label;
		button.Padding = new Thickness(12.0, 9.0, 12.0, 9.0);
		button.Margin = new Thickness(0.0, 4.0, 0.0, 4.0);
		button.HorizontalContentAlignment = HorizontalAlignment.Left;
		button.Click += delegate
		{
			action();
		};
		return button;
	}
}
