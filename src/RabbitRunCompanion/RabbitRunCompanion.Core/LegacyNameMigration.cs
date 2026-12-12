using System;
using System.IO;

namespace RabbitRunCompanion.Core;

/// <summary>
/// The app used to be called GW2Citadel. On first start under the new name, the old
/// %LOCALAPPDATA%\GW2Citadel folder (settings, map cache, updater state) is copied to
/// %LOCALAPPDATA%\RabbitRunCompanion. The old folder is left in place as a backup.
/// </summary>
public static class LegacyNameMigration
{
    public const string LegacyFolderName = "GW2Citadel";
    public const string FolderName = "RabbitRunCompanion";

    public static bool MigrateDataFolder() =>
        MigrateDataFolder(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData));

    public static bool MigrateDataFolder(string localAppData)
    {
        string legacy = Path.Combine(localAppData, LegacyFolderName);
        string current = Path.Combine(localAppData, FolderName);
        if (!Directory.Exists(legacy) || File.Exists(Path.Combine(current, "settings.json")))
            return false;
        CopyMissing(legacy, current);
        return true;
    }

    private static void CopyMissing(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (string file in Directory.GetFiles(from))
        {
            string target = Path.Combine(to, Path.GetFileName(file));
            if (!File.Exists(target)) File.Copy(file, target);
        }
        foreach (string folder in Directory.GetDirectories(from))
            CopyMissing(folder, Path.Combine(to, Path.GetFileName(folder)));
    }
}