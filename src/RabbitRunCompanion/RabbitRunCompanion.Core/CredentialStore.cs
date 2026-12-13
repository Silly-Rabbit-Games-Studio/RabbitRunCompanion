using System;
using System.Runtime.InteropServices;
using System.Text;

namespace RabbitRunCompanion.Core;

public static class CredentialStore
{
	[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
	private struct Credential
	{
		public uint Flags;

		public uint Type;

		public string TargetName;

		public string? Comment;

		public long LastWritten;

		public uint CredentialBlobSize;

		public nint CredentialBlob;

		public uint Persist;

		public uint AttributeCount;

		public nint Attributes;

		public string? TargetAlias;

		public string UserName;
	}

	private const string Target = "RabbitRunCompanion/ArenaNetApiKey";

	private const uint Generic = 1u;

	private const uint PersistLocalMachine = 2u;

	public static void Save(string value)
	{
		byte[] bytes = Encoding.Unicode.GetBytes(value);
		nint num = Marshal.AllocCoTaskMem(bytes.Length);
		try
		{
			Marshal.Copy(bytes, 0, num, bytes.Length);
			Credential credential = new Credential
			{
				Type = 1u,
				TargetName = "RabbitRunCompanion/ArenaNetApiKey",
				CredentialBlobSize = (uint)bytes.Length,
				CredentialBlob = num,
				Persist = 2u,
				UserName = Environment.UserName
			};
			if (!CredWrite(ref credential, 0u))
			{
				throw new InvalidOperationException(Loc.T("Windows could not save the API key."));
			}
		}
		finally
		{
			Marshal.FreeCoTaskMem(num);
		}
	}

	private const string LegacyTarget = "GW2Citadel/ArenaNetApiKey";

	public static string? Load()
	{
		string? value = Read(Target);
		if (value is null && Read(LegacyTarget) is { } legacy)
		{
			// Saved by the app under its old name: keep it under the new name too.
			try { Save(legacy); } catch (InvalidOperationException) { }
			value = legacy;
		}
		return value;
	}

	private static string? Read(string target)
	{
		if (!CredRead(target, 1u, 0u, out var credential))
		{
			return null;
		}
		try
		{
			Credential credential2 = Marshal.PtrToStructure<Credential>(credential);
			return (credential2.CredentialBlob == IntPtr.Zero) ? null : Marshal.PtrToStringUni(credential2.CredentialBlob, (int)credential2.CredentialBlobSize / 2);
		}
		finally
		{
			CredFree(credential);
		}
	}

	public static void Clear()
	{
		CredDelete(Target, 1u, 0u);
		// Also remove the copy saved under the app's old name, or Load() would bring the key back.
		CredDelete(LegacyTarget, 1u, 0u);
	}

	[DllImport("advapi32.dll", CharSet = CharSet.Unicode, EntryPoint = "CredWriteW", SetLastError = true)]
	private static extern bool CredWrite(ref Credential credential, uint flags);

	[DllImport("advapi32.dll", CharSet = CharSet.Unicode, EntryPoint = "CredReadW", SetLastError = true)]
	private static extern bool CredRead(string target, uint type, uint flags, out nint credential);

	[DllImport("advapi32.dll", CharSet = CharSet.Unicode, EntryPoint = "CredDeleteW", SetLastError = true)]
	private static extern bool CredDelete(string target, uint type, uint flags);

	[DllImport("advapi32.dll")]
	private static extern void CredFree(nint credential);
}
