# Stand-in for another remote tool, for the input test only. Runs for a fixed time, then lets go.
param([ValidateSet('filter', 'windows')][string]$Mode, [int]$Seconds = 9)
Add-Type -TypeDefinition @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
public static class Blocker {
  delegate IntPtr Proc(int c, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr h; public uint m; public IntPtr w, l; public uint t; public int x, y; }
  [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, Proc p, IntPtr mod, uint th);
  [DllImport("user32.dll")] static extern bool PeekMessage(out MSG m, IntPtr h, uint a, uint b, uint r);
  [DllImport("user32.dll", SetLastError = true)] static extern bool BlockInput(bool on);
  [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string n);
  static Proc keep;
  static IntPtr Swallow(int c, IntPtr w, IntPtr l) { return new IntPtr(1); }
  public static void Run(bool filter, int s) {
    Stopwatch sw = Stopwatch.StartNew(); MSG m;
    if (filter) { keep = Swallow; if (SetWindowsHookEx(14, keep, GetModuleHandle(null), 0) == IntPtr.Zero) throw new Exception("no hook"); }
    else if (!BlockInput(true)) throw new Exception("BlockInput refused " + Marshal.GetLastWin32Error());
    Console.WriteLine("blocking");
    while (sw.Elapsed.TotalSeconds < s) { while (PeekMessage(out m, IntPtr.Zero, 0, 0, 1)) { } Thread.Sleep(1); }
    if (!filter) BlockInput(false);
  }
}
'@
[Blocker]::Run($Mode -eq 'filter', $Seconds)
