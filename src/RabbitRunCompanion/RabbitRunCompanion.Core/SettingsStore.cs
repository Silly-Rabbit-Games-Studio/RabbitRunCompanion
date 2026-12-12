using System;
using System.IO;
using System.Text.Json;
using RabbitRunCompanion.Statistics;

namespace RabbitRunCompanion.Core;

public static class SettingsStore
{
	private static readonly JsonSerializerOptions JsonOptions = new JsonSerializerOptions
	{
		WriteIndented = true
	};

	public static CompanionSettings LoadOrCreate()
	{
		try { LegacyNameMigration.MigrateDataFolder(); }
		catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
		return LoadOrCreate(GetSettingsPath());
	}

	public static CompanionSettings LoadOrCreate(string path)
	{
		EnsureSettingsDirectory(path);
		if (File.Exists(path))
		{
			CompanionSettings settings = JsonSerializer.Deserialize<CompanionSettings>(File.ReadAllText(path), JsonOptions) ?? new CompanionSettings();
			return Enum.IsDefined(settings.ColumnDetail)
				? settings
				: settings with { ColumnDetail = ColumnDetailLevel.Essential };
		}
		CompanionSettings companionSettings = new CompanionSettings();
		Save(companionSettings, path);
		return companionSettings;
	}

	public static void Save(CompanionSettings settings)
	{
		Save(settings, GetSettingsPath());
	}

	public static void Save(CompanionSettings settings, string path)
	{
		EnsureSettingsDirectory(path);
		File.WriteAllText(path, JsonSerializer.Serialize(settings, JsonOptions));
	}

	private static string GetSettingsPath()
	{
		return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RabbitRunCompanion", "settings.json");
	}

	private static void EnsureSettingsDirectory(string path)
	{
		string? directory = Path.GetDirectoryName(path);
		if (!string.IsNullOrEmpty(directory))
			Directory.CreateDirectory(directory);
	}
}
