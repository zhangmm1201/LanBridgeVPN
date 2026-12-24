using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace LanBridge;

// Generic credentials are per Windows logon, local-machine persistence only.
internal static class Credentials
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Credential
    {
        public uint Flags, Type;
        public string TargetName;
        public IntPtr Comment;
        public long LastWritten;
        public uint Size;
        public IntPtr Blob;
        public uint Persist, AttributeCount;
        public IntPtr Attributes, Alias;
        public string UserName;
    }
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CredWriteW(ref Credential credential, uint flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CredReadW(string key, uint type, uint flags, out IntPtr value);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CredDeleteW(string key, uint type, uint flags);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr data);
    public static void Put(Entry item, string password)
    {
        if (password.Length is 0 or > 1280) throw new InvalidDataException("保存到 Windows 的密码长度应为 1 至 1280 个字符。");
        var bytes = Encoding.Unicode.GetBytes(password);
        var handle = GCHandle.Alloc(bytes, GCHandleType.Pinned);
        try
        {
            var c = new Credential { Type = 1, TargetName = item.Target, UserName = item.Profile.User,
                Size = (uint)bytes.Length, Blob = handle.AddrOfPinnedObject(), Persist = 2 };
            if (!CredWriteW(ref c, 0)) throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        finally { CryptographicOperations.ZeroMemory(bytes); handle.Free(); }
    }
    public static string? Get(Entry item)
    {
        if (!item.Remember) return null;
        if (!CredReadW(item.Target, 1, 0, out var ptr))
        {
            int code = Marshal.GetLastWin32Error(); if (code == 1168) return null;
            throw new Win32Exception(code);
        }
        try
        {
            var c = Marshal.PtrToStructure<Credential>(ptr);
            return c.Size > 0 && c.Size <= 2560 && c.Size % 2 == 0 ? Marshal.PtrToStringUni(c.Blob, (int)c.Size / 2) : null;
        }
        finally { CredFree(ptr); }
    }
    public static void Forget(Entry item)
    {
        if (item.Remember && !CredDeleteW(item.Target, 1, 0))
        {
            int code = Marshal.GetLastWin32Error(); if (code != 1168) throw new Win32Exception(code);
        }
    }
}
