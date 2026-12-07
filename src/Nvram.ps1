# cullewie's BIOS checker: reads UEFI NVRAM variables (the BIOS settings the firmware keeps). Only reads: nothing is
# ever written. Dot-sourced by Read-Bios.ps1 (the settings) and Send-Bios.ps1 (the BIOS bytes for the developer).
# Needs administrator rights (SeSystemEnvironmentPrivilege). The reader is from cullewie/cs2-bios-settings
# (scripts/bios/Save-NvramSnapshot.ps1).
#   Read-Nvram <name> <guid>   the variable's bytes; throws with the Windows error when it cannot be read
#   Get-NvramSetupVars         the setting variables (Setup, AmdSetup*, Aod*, VARSTORE_OCMR*, ...): name, guid, bytes or
#                              error. Variables whose names point to passwords, keys, licenses or the TPM are never read.
if (-not ('Cullewie.Nvram' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace Cullewie {
public static class Nvram {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  static extern uint GetFirmwareEnvironmentVariableExW(string lpName, string lpGuid, byte[] pBuffer, uint nSize, out uint pdwAttributes);
  [DllImport("ntdll.dll")]
  static extern int NtEnumerateSystemEnvironmentValuesEx(uint InformationClass, IntPtr Buffer, ref uint BufferLength);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr tok);
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool LookupPrivilegeValue(string sys, string name, out long luid);
  [StructLayout(LayoutKind.Sequential, Pack=1)] struct TP { public int Count; public long Luid; public int Attr; }
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool AdjustTokenPrivileges(IntPtr tok, bool dis, ref TP tp, int len, IntPtr prev, IntPtr ret);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  static bool priv;
  public static void EnablePriv() {
    if (priv) return;
    IntPtr tok; long luid;
    if (!OpenProcessToken(GetCurrentProcess(), 0x28, out tok)) return;
    if (!LookupPrivilegeValue(null, "SeSystemEnvironmentPrivilege", out luid)) return;
    TP tp = new TP(); tp.Count = 1; tp.Luid = luid; tp.Attr = 2;
    AdjustTokenPrivileges(tok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
    priv = true;
  }
  public static List<string[]> Names() {
    EnablePriv();
    List<string[]> res = new List<string[]>();
    uint len = 0x10000; IntPtr buf = IntPtr.Zero; int st = -1;
    for (int i = 0; i < 8; i++) {
      buf = Marshal.AllocHGlobal((int)len); uint l = len;
      st = NtEnumerateSystemEnvironmentValuesEx(1, buf, ref l);
      if (st == 0) break;
      Marshal.FreeHGlobal(buf); buf = IntPtr.Zero;
      if (st == unchecked((int)0xC0000023) || st == unchecked((int)0x80000005)) { len = Math.Max(l, len * 2); continue; }
      throw new Exception("NtEnumerateSystemEnvironmentValuesEx status 0x" + st.ToString("X8"));
    }
    if (buf == IntPtr.Zero) throw new Exception("no buffer for the variable list");
    try {
      int off = 0;
      while (true) {
        int next = Marshal.ReadInt32(buf, off);
        byte[] g = new byte[16]; Marshal.Copy(IntPtr.Add(buf, off + 4), g, 0, 16);
        string name = Marshal.PtrToStringUni(IntPtr.Add(buf, off + 20));
        res.Add(new string[] { name, new Guid(g).ToString("B").ToUpper() });
        if (next == 0) break; off += next;
      }
    } finally { Marshal.FreeHGlobal(buf); }
    return res;
  }
  public static byte[] Read(string name, string guid, out uint attr, out int err) {
    EnablePriv();
    byte[] b = new byte[0x80000];
    uint n = GetFirmwareEnvironmentVariableExW(name, guid, b, (uint)b.Length, out attr);
    err = 0; if (n == 0) { err = Marshal.GetLastWin32Error(); return null; }
    Array.Resize(ref b, (int)n); return b;
  }
}
}
'@
}

function Read-Nvram([string]$Name, [string]$Guid) {
    [uint32]$attr = 0; [int]$err = 0
    $b = [Cullewie.Nvram]::Read($Name, $Guid, [ref]$attr, [ref]$err)
    if ($null -eq $b) { throw "NVRAM $Name could not be read (Windows error $err)" }
    , $b
}

function Get-NvramSetupVars {
    $save = '^(Setup|AmdSetup.*|AMD_PBS_SETUP|Aod.*|VARSTORE_OCMR.*|AsusQFanSetupData|AsusAI|MyFav|BiosSettingMappingTableV2|StdDefaults|FastBootOption|SetupAIFeatures|AsusFanSetupFeatures|UsbSupport|PcieSataSetupVar|AutoDetectData|SIBoardItemControl|AsusHwm.*|AsusPerspective.*|IntelSetup|SaSetup|CpuSetup|PchSetup|MeSetup|SiSetup|AMITSESetup|CustomMode)$'
    $deny = '(?i)pass|pwd|admin|secret|license|lic|pubkey|^pk|kek|^db|dbx|offline|ek$|tpm'
    foreach ($n in [Cullewie.Nvram]::Names()) {
        if ($n[0] -notmatch $save -or $n[0] -match $deny) { continue }
        [uint32]$a = 0; [int]$e = 0
        $b = [Cullewie.Nvram]::Read($n[0], $n[1], [ref]$a, [ref]$e)
        [pscustomobject]@{ Name = $n[0]; Guid = $n[1]; Attr = $a; Bytes = $b; Error = $(if ($null -eq $b) { "Windows error $e" } else { '' }) }
    }
}
