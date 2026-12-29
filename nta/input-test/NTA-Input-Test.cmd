@echo off
rem NTA input test: finds out how another remote tool stops the mouse. It only nudges the mouse
rem pointer by a few pixels and writes a short result file. It installs and changes nothing.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t = Get-Content -Raw -LiteralPath '%~f0'; Invoke-Expression $t.Substring($t.IndexOf('#' + 'BEGIN'))"
if not defined NTA_TEST_SECONDS pause
exit /b
#BEGIN
$ErrorActionPreference = 'Stop'
$seconds = 180; if ($env:NTA_TEST_SECONDS) { $seconds = [int]$env:NTA_TEST_SECONDS }
$out = Join-Path ([Environment]::GetFolderPath('Desktop')) 'NTA-Input-Test-result.txt'
if ($env:NTA_TEST_OUT) { $out = $env:NTA_TEST_OUT }
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class NtaInput {
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int x, y; }
  [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx, dy; public uint data, flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public MOUSEINPUT mi; }
  [StructLayout(LayoutKind.Sequential)] struct MSLL { public POINT pt; public uint data, flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public IntPtr w, l; public uint time; public POINT pt; }
  delegate IntPtr Proc(int code, IntPtr w, IntPtr l);
  [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] i, int size);
  [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
  [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int id, Proc p, IntPtr mod, uint thread);
  [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int code, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool PeekMessage(out MSG m, IntPtr h, uint a, uint b, uint remove);
  [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string n);
  static readonly IntPtr Tag = new IntPtr(100);          // the mark NTA Remote Host puts on its input
  static volatile bool stop; static Proc keep;

  static bool Try(out uint accepted) {
    POINT a, b; GetCursorPos(out a);
    int cx = GetSystemMetrics(76) + GetSystemMetrics(78) / 2, cy = GetSystemMetrics(77) + GetSystemMetrics(79) / 2;
    INPUT[] i = new INPUT[1];
    i[0].mi.dx = a.x < cx ? 6 : -6; i[0].mi.dy = a.y < cy ? 6 : -6; i[0].mi.flags = 1; i[0].mi.extra = Tag;
    accepted = SendInput(1, i, Marshal.SizeOf(typeof(INPUT)));
    Thread.Sleep(60); GetCursorPos(out b);
    bool moved = a.x != b.x || a.y != b.y;
    if (moved) SetCursorPos(a.x, a.y);
    return moved;
  }
  // Only input carrying our mark is let through; everything else is passed on untouched.
  static IntPtr Front(int code, IntPtr w, IntPtr l) {
    IntPtr r = CallNextHookEx(IntPtr.Zero, code, w, l);
    if (code >= 0 && ((MSLL)Marshal.PtrToStructure(l, typeof(MSLL))).extra == Tag) return IntPtr.Zero;
    return r;
  }
  static bool TryInFront() {
    stop = false; bool ok = false; ManualResetEvent ready = new ManualResetEvent(false);
    Thread t = new Thread(delegate() {
      keep = Front; IntPtr h = SetWindowsHookEx(14, keep, GetModuleHandle(null), 0); ok = h != IntPtr.Zero; ready.Set();
      MSG m; while (!stop) { while (PeekMessage(out m, IntPtr.Zero, 0, 0, 1)) { } Thread.Sleep(1); }
      if (ok) UnhookWindowsHookEx(h);
    });
    t.IsBackground = true; t.Start(); ready.WaitOne(); uint n;
    bool moved = ok && Try(out n); stop = true; t.Join(1000); return moved;
  }
  public static string Check() {
    // SendInput reports success even while Windows blocks input, so only the pointer's movement counts.
    uint n; if (Try(out n)) return "OK";
    Thread.Sleep(100); if (Try(out n)) return "OK";       // one miss can be someone moving the mouse back
    return TryInFront() ? "BLOCKED-FIXABLE" : "BLOCKED-NOT-FIXABLE";
  }
}
'@
$count = @{}; $last = ''; $lines = @("NTA input test  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
Write-Host "Testing for $seconds seconds. Now connect with RemotePC Classic, with Block Remote Input ON."
$end = (Get-Date).AddSeconds($seconds)
while ((Get-Date) -lt $end) {
  $r = [NtaInput]::Check(); $count[$r] = 1 + [int]$count[$r]
  if ($r -ne $last) { $line = "$(Get-Date -Format 'HH:mm:ss')  $r"; $lines += $line; Write-Host $line; $last = $r }
  Start-Sleep -Milliseconds 700
}
$lines += 'Totals: ' + (($count.Keys | Sort-Object | ForEach-Object { "$_=$($count[$_])" }) -join ', ')
Set-Content -LiteralPath $out -Value $lines
Write-Host ''; Write-Host $lines[-1]; Write-Host "Finished. The result is saved in: $out"
