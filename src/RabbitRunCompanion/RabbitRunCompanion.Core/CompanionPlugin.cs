using System;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;

namespace RabbitRunCompanion.Core;

public enum CompanionPluginState
{
    GameNotFound,
    NotInstalled,
    UpToDate,
    DifferentVersion
}

public sealed record CompanionPluginStatus(bool ArcDpsFound, CompanionPluginState Plugin);

/// <summary>
/// The Rabbit Run Companion arcDPS plugin is built into the app (an embedded resource), so players
/// never download it separately. Installing writes it next to arcDPS in the game folder,
/// keeping a dated backup of any previous copy.
/// </summary>
public static class CompanionPlugin
{
    public const string FileName = "arcdps_rabbitrun.dll";
    /// <summary>The plugin's file name from when the app was called GW2Citadel.</summary>
    public const string LegacyFileName = "arcdps_gw2citadel.dll";
    public const string ArcDpsFileName = "d3d11.dll";
    public const string ArcDpsOfficialPage = "https://www.deltaconnected.com/arcdps/";
    private const string ResourceName = "RabbitRunCompanion.Plugin.arcdps_rabbitrun.dll";

    public static byte[]? ReadBundled()
    {
        using Stream? stream = typeof(CompanionPlugin).Assembly.GetManifestResourceStream(ResourceName);
        if (stream is null) return null;
        using var copy = new MemoryStream();
        stream.CopyTo(copy);
        return copy.ToArray();
    }

    public static bool IsGameFolder(string folder) =>
        !string.IsNullOrWhiteSpace(folder) && File.Exists(Path.Combine(folder, "Gw2-64.exe"));

    public static CompanionPluginStatus Check(string folder, byte[] bundled)
    {
        ArgumentNullException.ThrowIfNull(bundled);
        if (!IsGameFolder(folder))
            return new CompanionPluginStatus(false, CompanionPluginState.GameNotFound);
        bool arcDps = File.Exists(Path.Combine(folder, ArcDpsFileName));
        string installed = Path.Combine(folder, FileName);
        if (!File.Exists(installed))
            return new CompanionPluginStatus(arcDps, File.Exists(Path.Combine(folder, LegacyFileName))
                ? CompanionPluginState.DifferentVersion   // the old GW2Citadel plugin: replace it
                : CompanionPluginState.NotInstalled);
        bool same = SHA256.HashData(File.ReadAllBytes(installed)).AsSpan()
            .SequenceEqual(SHA256.HashData(bundled));
        return new CompanionPluginStatus(arcDps, same ? CompanionPluginState.UpToDate : CompanionPluginState.DifferentVersion);
    }

    /// <summary>
    /// Installs or updates the plugin. Returns the backup path, if a previous copy was kept.
    /// This works while Guild Wars 2 is running: Windows won't let a loaded DLL be overwritten,
    /// but it can be renamed, so the in-use copy is renamed to its dated backup name and the new
    /// copy takes its place. The game keeps using the old one until it next starts.
    /// </summary>
    public static string? Install(string folder, byte[] bundled, Func<bool> isGameRunning, DateTimeOffset now)
    {
        ArgumentNullException.ThrowIfNull(bundled);
        ArgumentNullException.ThrowIfNull(isGameRunning);
        if (bundled.Length == 0) throw new InvalidDataException(Loc.T("This copy of the app has no built-in plugin."));
        if (!IsGameFolder(folder)) throw new DirectoryNotFoundException(Loc.T("Guild Wars 2 was not found in that folder."));

        // Stage the new copy first, so a failed write (for example a full disk) leaves everything as it was.
        string target = Path.Combine(folder, FileName);
        string temp = target + ".companion-new";
        File.WriteAllBytes(temp, bundled);
        string? backup = null;

        // The plugin used to be arcdps_gw2citadel.dll. Rename it out of arcDPS's way (this works even
        // while the game has it loaded), so arcDPS never loads the old and new plugin together.
        string? legacyBackup = null;
        string legacy = Path.Combine(folder, LegacyFileName);
        try
        {
            if (File.Exists(legacy))
            {
                legacyBackup = legacy + ".companion-backup-" + now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture);
                File.Move(legacy, legacyBackup);
            }

            if (File.Exists(target))
            {
                if (SHA256.HashData(File.ReadAllBytes(target)).AsSpan().SequenceEqual(SHA256.HashData(bundled)))
                {
                    File.Delete(temp);
                    return legacyBackup;
                }
                backup = target + ".companion-backup-" + now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture);
                if (isGameRunning())
                {
                    SwapInUse(temp, target, backup);
                }
                else
                {
                    try { File.Replace(temp, target, backup, ignoreMetadataErrors: true); }
                    catch (IOException) when (File.Exists(target) && File.Exists(temp)) { SwapInUse(temp, target, backup); }
                }
            }
            else
            {
                File.Move(temp, target);
            }
        }
        catch
        {
            // Never leave the game folder with no plugin: if the new copy didn't land, put the old one back
            // so the migration is tried again on the next start.
            if (legacyBackup is not null && !File.Exists(target) && !File.Exists(legacy) && File.Exists(legacyBackup))
                File.Move(legacyBackup, legacy);
            throw;
        }
        finally
        {
            if (File.Exists(temp)) File.Delete(temp);
        }
        return backup ?? legacyBackup;
    }

    // Renames the (possibly loaded) plugin to its backup name, then moves the new copy in.
    // If the move fails, the original is put back so the game folder is never left without a plugin.
    private static void SwapInUse(string temp, string target, string backup)
    {
        File.Move(target, backup);
        try
        {
            File.Move(temp, target);
        }
        catch
        {
            if (!File.Exists(target)) File.Move(backup, target);
            throw;
        }
    }

    /// <summary>
    /// Keeps an already-installed plugin in step with the one built into this app version,
    /// even while the game is running (the new copy is used from the next game start).
    /// Does nothing when the player never installed it or when it is current.
    /// Returns true when it replaced the plugin.
    /// </summary>
    public static bool TryAutoUpdate(string? folder, byte[]? bundled, Func<bool> isGameRunning, DateTimeOffset now)
    {
        if (folder is null || bundled is null || bundled.Length == 0) return false;
        if (Check(folder, bundled).Plugin != CompanionPluginState.DifferentVersion) return false;
        try
        {
            Install(folder, bundled, isGameRunning, now);
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return false; // tried again next time
        }
    }
}
