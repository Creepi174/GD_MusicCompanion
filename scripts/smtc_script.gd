class_name SmtcScript
extends RefCounted
## PowerShell helper that owns the Windows "System Media Transport Controls" session.
## Godot writes JSON lines to its stdin; it writes plain-text commands to stdout:
##   play | pause | toggle | stop | next | previous | seek <seconds> | log: <text> | ready
## Keep this text pure ASCII (Windows PowerShell 5.1 reads BOM-less files as ANSI).

const SOURCE := """
param([string]$IconPath = '')
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$stdin = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), $utf8)
$stdout = New-Object System.IO.StreamWriter([Console]::OpenStandardOutput(), $utf8)
$stdout.AutoFlush = $true
$stdout.NewLine = "`n"
function Send([string]$text) { $stdout.WriteLine($text) }

# ---- app identity: name + icon shown by Windows instead of "Windows PowerShell" --------
$aumid = 'TrayMusicPlayer.App'
try {
  Add-Type -Namespace Native -Name Win -MemberDefinition '
[DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
[DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr h, int i, IntPtr v);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
'
  [void][Native.Win]::SetCurrentProcessExplicitAppUserModelID($aumid)
  $rk = 'HKCU:\\Software\\Classes\\AppUserModelId\\' + $aumid
  [void](New-Item -Path $rk -Force)
  Set-ItemProperty -LiteralPath $rk -Name DisplayName -Value 'Tray Music Player'
  if ($IconPath -and (Test-Path -LiteralPath $IconPath)) {
	Set-ItemProperty -LiteralPath $rk -Name IconUri -Value $IconPath
  }
} catch { Send ('log: app identity failed: ' + $_.Exception.Message) }

try {
  [void][Windows.Media.Playback.MediaPlayer, Windows.Media, ContentType = WindowsRuntime]
  [void][Windows.Media.MediaPlaybackStatus, Windows.Media, ContentType = WindowsRuntime]
  [void][Windows.Media.MediaPlaybackType, Windows.Media, ContentType = WindowsRuntime]
  [void][Windows.Media.SystemMediaTransportControlsTimelineProperties, Windows.Media, ContentType = WindowsRuntime]
  [void][Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
  [void][Windows.Storage.Streams.DataWriter, Windows.Storage.Streams, ContentType = WindowsRuntime]
  [void][Windows.Storage.Streams.RandomAccessStreamReference, Windows.Storage.Streams, ContentType = WindowsRuntime]

  # A MediaPlayer with its command manager off is the simplest way for a desktop
  # (unpackaged) app to get a System Media Transport Controls session.
  $player = New-Object Windows.Media.Playback.MediaPlayer
  $player.CommandManager.IsEnabled = $false
  $smtc = $player.SystemMediaTransportControls
  $smtc.IsEnabled = $true
  $smtc.IsPlayEnabled = $true
  $smtc.IsPauseEnabled = $true
  $smtc.IsStopEnabled = $true
  $smtc.IsNextEnabled = $true
  $smtc.IsPreviousEnabled = $true
} catch {
  Send ('log: init failed: ' + $_.Exception.Message)
  exit 1
}

# ---- receiving button presses -------------------------------------------------------
# PowerShell itself cannot subscribe to WinRT events, so small C# classes do it and
# queue the results; the main loop below polls those queues.
$haveWinRt = $false
$haveKeys = $false

$srcWinRt = @'
using System;
using System.Collections.Concurrent;
using System.Globalization;
using Windows.Foundation;
using Windows.Media;
public static class SmtcWinRt {
  static ConcurrentQueue<string> queue = new ConcurrentQueue<string>();
  public static string Poll() { string s; return queue.TryDequeue(out s) ? s : null; }

  // kept in static fields so the delegates are never garbage collected
  static TypedEventHandler<SystemMediaTransportControls, SystemMediaTransportControlsButtonPressedEventArgs> btnHandler = OnButton;
  static TypedEventHandler<SystemMediaTransportControls, PlaybackPositionChangeRequestedEventArgs> posHandler = OnPosition;

  static void OnButton(SystemMediaTransportControls s, SystemMediaTransportControlsButtonPressedEventArgs a) {
	queue.Enqueue("btn " + a.Button.ToString());
  }
  static void OnPosition(SystemMediaTransportControls s, PlaybackPositionChangeRequestedEventArgs a) {
	queue.Enqueue("seek " + a.RequestedPlaybackPosition.TotalSeconds.ToString(CultureInfo.InvariantCulture));
  }

  public static void Hook(object o) {
	SystemMediaTransportControls smtc = (SystemMediaTransportControls)o;
	smtc.ButtonPressed += btnHandler;
	try { smtc.PlaybackPositionChangeRequested += posHandler; } catch (Exception) { }
  }
}
'@

$srcKeys = @'
using System;
using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Threading;
public static class KeyHook {
  delegate IntPtr Proc(int code, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential)]
  struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; }
  [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, Proc fn, IntPtr mod, uint tid);
  [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int code, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr hwnd, uint min, uint max);
  [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
  static ConcurrentQueue<string> queue = new ConcurrentQueue<string>();
  static Proc proc = Callback;
  static IntPtr hook = IntPtr.Zero;
  public static string Poll() { string s; return queue.TryDequeue(out s) ? s : null; }
  static IntPtr Callback(int code, IntPtr w, IntPtr l) {
	if (code >= 0 && w.ToInt32() == 0x0100) {
	  int vk = Marshal.ReadInt32(l);
	  if (vk == 0xB3) queue.Enqueue("btn PlayPause");
	  else if (vk == 0xB0) queue.Enqueue("btn Next");
	  else if (vk == 0xB1) queue.Enqueue("btn Previous");
	  else if (vk == 0xB2) queue.Enqueue("btn Stop");
	}
	return CallNextHookEx(hook, code, w, l);
  }
  public static void Start() {
	Thread t = new Thread(() => {
	  hook = SetWindowsHookEx(13, proc, GetModuleHandle(null), 0);
	  MSG m;
	  while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { }
	});
	t.IsBackground = true;
	t.Start();
  }
}
'@

function Find-Facade([string]$name) {
  $p = Join-Path $env:windir ('Microsoft.NET\\Framework64\\v4.0.30319\\' + $name + '.dll')
  if (Test-Path -LiteralPath $p) { return $p }
  try { return [System.Reflection.Assembly]::Load($name + ', Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a').Location } catch { return $null }
}
$facades = @()
foreach ($f in @('System.Runtime', 'System.Runtime.InteropServices.WindowsRuntime', 'System.Runtime.WindowsRuntime')) {
  $fp = Find-Facade $f
  if ($fp) { $facades += $fp }
}
$winmdDir = Join-Path $env:windir 'System32\\WinMetadata'
# Referencing every .winmd fails (some cannot be loaded), so only reference what the
# media API needs; the second set is a wider retry in case a dependency is missing.
$refSets = @(
  @('Windows.Foundation', 'Windows.Media', 'Windows.Storage'),
  @('Windows.Foundation', 'Windows.Media', 'Windows.Storage', 'Windows.Graphics', 'Windows.Devices', 'Windows.UI', 'Windows.ApplicationModel', 'Windows.System', 'Windows.Data', 'Windows.Networking')
)
$winrtType = $null
foreach ($names in $refSets) {
  try {
	$refs = @()
	foreach ($n in $names) {
	  $p = Join-Path $winmdDir ($n + '.winmd')
	  if (Test-Path -LiteralPath $p) { $refs += $p }
	}
	$refs += $facades
	# Add-Type cannot take .winmd references (it tries to load them), so call the
	# C# compiler directly: it only passes the files on to csc.
	$prov = New-Object Microsoft.CSharp.CSharpCodeProvider
	$cp = New-Object System.CodeDom.Compiler.CompilerParameters
	$cp.GenerateInMemory = $true
	foreach ($r in $refs) { [void]$cp.ReferencedAssemblies.Add($r) }
	$res = $prov.CompileAssemblyFromSource($cp, $srcWinRt)
	if ($res.Errors.HasErrors) {
	  $msgs = @()
	  foreach ($er in $res.Errors) { $msgs += $er.ToString() }
	  throw ([string]::Join(' | ', $msgs).Replace([string][char]10, ' ').Replace([string][char]13, ' '))
	}
	$winrtType = $res.CompiledAssembly.GetType('SmtcWinRt')
	break
  } catch { Send ('log: compile attempt failed: ' + $_.Exception.Message) }
}
try {
  if ($winrtType -eq $null) { throw 'could not compile the WinRT event helper' }
  [void]$winrtType.GetMethod('Hook').Invoke($null, [object[]]@($smtc.psobject.BaseObject))
  $pollWinRt = $winrtType.GetMethod('Poll')
  $haveWinRt = $true
} catch {
  $why = $_.Exception.Message
  if ($_.Exception.InnerException) { $why = $why + ' / ' + $_.Exception.InnerException.Message }
  Send ('log: SMTC button events unavailable, using media-key hook instead: ' + $why)
  try {
	Add-Type -TypeDefinition $srcKeys -Language CSharp
	[KeyHook]::Start()
	$haveKeys = $true
  } catch { Send ('log: media-key hook failed: ' + $_.Exception.Message) }
}

# ---- commands from Godot ------------------------------------------------------------
function Set-Meta($m) {
  $u = $smtc.DisplayUpdater
  $u.Type = [Windows.Media.MediaPlaybackType]::Music
  $u.MusicProperties.Title = [string]$m.title
  $u.MusicProperties.Artist = [string]$m.artist
  $u.MusicProperties.AlbumTitle = [string]$m.album
  $u.Thumbnail = $null
  if ($m.cover -and (Test-Path -LiteralPath $m.cover)) {
	try {
	  $bytes = [System.IO.File]::ReadAllBytes($m.cover)
	  $ras = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
	  $dw = New-Object Windows.Storage.Streams.DataWriter($ras)
	  $dw.WriteBytes($bytes)
	  $op = $dw.StoreAsync()
	  while ($op.Status.ToString() -eq 'Started') { Start-Sleep -Milliseconds 5 }
	  [void]$dw.DetachStream()
	  $ras.Seek(0)
	  $u.Thumbnail = [Windows.Storage.Streams.RandomAccessStreamReference]::CreateFromStream($ras)
	} catch { Send ('log: cover failed: ' + $_.Exception.Message) }
  }
  $u.Update()
}

function Set-Status([string]$status) {
  switch ($status) {
	'playing' { $smtc.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Playing }
	'paused'  { $smtc.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Paused }
	'stopped' { $smtc.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Stopped }
	default   { $smtc.PlaybackStatus = [Windows.Media.MediaPlaybackStatus]::Closed }
  }
}

function Set-Timeline($m) {
  $dur = [double]$m.dur
  if ($dur -le 0) { return }
  $t = New-Object Windows.Media.SystemMediaTransportControlsTimelineProperties
  $t.StartTime = [TimeSpan]::Zero
  $t.MinSeekTime = [TimeSpan]::Zero
  $t.EndTime = [TimeSpan]::FromSeconds($dur)
  $t.MaxSeekTime = [TimeSpan]::FromSeconds($dur)
  $t.Position = [TimeSpan]::FromSeconds([Math]::Min([double]$m.pos, $dur))
  $smtc.UpdateTimelineProperties($t)
}


# Removes the taskbar button / Alt+Tab entry of Godot's main window (tool-window style).
function Set-ToolWindow([long]$hwnd) {
  $h = [IntPtr]$hwnd
  $ex = [Native.Win]::GetWindowLongPtr($h, -20).ToInt64()
  $ex = ($ex -bor 0x80) -band (-bnot 0x40000)
  [void][Native.Win]::SetWindowLongPtr($h, -20, [IntPtr]$ex)
  [void][Native.Win]::ShowWindow($h, 0)     # hide + show so the taskbar notices
  [void][Native.Win]::ShowWindow($h, 8)     # SW_SHOWNA: no activation
}

# Windows 11: HKCU\\Control Panel\\NotifyIconSettings\\<n> has one key per tray icon;
# IsPromoted = 1 means "always show" (not in the overflow flyout). Returns done|retry|unsupported
function Try-Promote([string]$leaf) {
  $base = 'HKCU:\\Control Panel\\NotifyIconSettings'
  if (-not (Test-Path -LiteralPath $base)) { return 'unsupported' }
  $result = 'retry'
  foreach ($k in Get-ChildItem -LiteralPath $base) {
	$exe = (Get-ItemProperty -LiteralPath $k.PSPath -Name ExecutablePath -ErrorAction SilentlyContinue).ExecutablePath
	if ($exe -and $exe.EndsWith($leaf, [StringComparison]::OrdinalIgnoreCase)) {
	  Set-ItemProperty -LiteralPath $k.PSPath -Name IsPromoted -Value 1 -Type DWord
	  $result = 'done'
	}
  }
  return $result
}

$promoteLeaf = $null
$promoteTries = 0
$nextPromote = Get-Date

$running = $true
$task = $stdin.ReadLineAsync()
Send 'ready'

while ($running) {
  while ($true) {
	$ev = $null
	if ($haveWinRt) { $ev = $pollWinRt.Invoke($null, $null) }
	elseif ($haveKeys) { $ev = [KeyHook]::Poll() }
	if ($ev -eq $null) { break }
	if ($ev.StartsWith('btn ')) {
	  switch ($ev.Substring(4)) {
		'Play'      { Send 'play' }
		'Pause'     { Send 'pause' }
		'PlayPause' { Send 'toggle' }
		'Stop'      { Send 'stop' }
		'Next'      { Send 'next' }
		'Previous'  { Send 'previous' }
	  }
	} elseif ($ev.StartsWith('seek ')) {
	  Send $ev
	}
  }

  if ($promoteLeaf -and (Get-Date) -ge $nextPromote) {
	$state = 'retry'
	try { $state = Try-Promote $promoteLeaf } catch { Send ('log: tray pin failed: ' + $_.Exception.Message); $state = 'unsupported' }
	$promoteTries++
	if ($state -eq 'unsupported') { Send 'log: automatic tray pinning not available on this Windows version (use the tray menu item Keep tray icon visible)'; $promoteLeaf = $null }
	elseif ($state -eq 'done') { Send 'log: tray icon set to always visible'; $promoteLeaf = $null }
	elseif ($promoteTries -ge 20) { Send 'log: tray icon entry not found in Windows settings'; $promoteLeaf = $null }
	else { $nextPromote = (Get-Date).AddSeconds(1.5) }
  }

  if ($task.IsCompleted) {
	$line = $task.Result
	if ($line -eq $null) { break }          # Godot closed the pipe / exited
	$task = $stdin.ReadLineAsync()
	try {
	  $m = $line | ConvertFrom-Json
	  switch ($m.cmd) {
		'meta'     { Set-Meta $m }
		'status'   { Set-Status ([string]$m.status) }
		'timeline' { Set-Timeline $m }
		'shell'    {
		  $promoteLeaf = [System.IO.Path]::GetFileName([string]$m.exe)
		  $promoteTries = 0
		  $nextPromote = Get-Date
		  try { Set-ToolWindow ([long]$m.hwnd) } catch { Send ('log: taskbar button removal failed: ' + $_.Exception.Message) }
		}
		'quit'     { $running = $false }
	  }
	} catch { Send ('log: command failed: ' + $_.Exception.Message) }
  } else {
	Start-Sleep -Milliseconds 30
  }
}
try { $smtc.IsEnabled = $false; $player.Dispose() } catch {}
"""
