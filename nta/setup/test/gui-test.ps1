# Drives the NTA Remote Host Setup window with UI Automation, as a technician would: sign in with a
# 2FA code, pick a group by searching, set the computer name, install, close. Called by run-test.ps1,
# which runs the mock manager and checks what it received. Screenshots (no ID) go to <Work>\shots.
param(
  [Parameter(Mandatory)] [string]$Exe,
  [Parameter(Mandatory)] [string]$User,
  [Parameter(Mandatory)] [string]$Password,
  [Parameter(Mandatory)] [string]$Code,
  [Parameter(Mandatory)] [string]$Work
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
$AE = [System.Windows.Automation.AutomationElement]
$Scope = [System.Windows.Automation.TreeScope]
$shots = Join-Path $Work 'shots'
New-Item -ItemType Directory -Force -Path $shots | Out-Null

function Mask([string]$t) { [regex]::Replace($t, '\d(?:\s?\d){5,11}', '#########') }

function Wait-For([scriptblock]$Test, [int]$Seconds, [string]$What) {
  $deadline = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $deadline) {
    $r = $null
    try { $r = & $Test } catch { }
    if ($r) { return $r }
    Start-Sleep -Milliseconds 300
  }
  if ($script:win) {
    Write-Host "UIA tree of the setup window:"
    $all = $script:win.FindAll($Scope::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    foreach ($x in $all) { Write-Host ("  {0} id='{1}' help='{2}' name='{3}'" -f $x.Current.ControlType.ProgrammaticName, $x.Current.AutomationId, $x.Current.HelpText, $x.Current.Name) }
  }
  throw "TEST FAILED: timed out waiting for $What"
}

$proc = Start-Process -FilePath $Exe -ArgumentList '--server', 'http://127.0.0.1:8765' -PassThru
$script:win = Wait-For {
  $AE::RootElement.FindFirst($Scope::Children, (New-Object System.Windows.Automation.PropertyCondition($AE::ProcessIdProperty, $proc.Id)))
} 60 'the setup window'
if ($win.Current.Name -ne 'NTA Remote Host Setup') { throw "TEST FAILED: unexpected window '$($win.Current.Name)'" }

function El([string]$Id) {
  $byId = New-Object System.Windows.Automation.PropertyCondition($AE::AutomationIdProperty, $Id)
  $byHelp = New-Object System.Windows.Automation.PropertyCondition($AE::HelpTextProperty, $Id)
  $either = New-Object System.Windows.Automation.OrCondition -ArgumentList (,[System.Windows.Automation.Condition[]]@($byId, $byHelp))
  $e = $script:win.FindFirst($Scope::Descendants, $either)
  if ($e) { return $e }  # hidden WinForms pages are not in the UIA tree; IsOffscreen is unreliable on a headless runner
}

function Set-Text([string]$Id, [string]$Text) {
  $e = Wait-For { El $Id } 30 "field $Id"
  try {
    $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($Text)
  }
  catch {
    $e.SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    [System.Windows.Forms.SendKeys]::SendWait(($Text -replace '[+^%~(){}\[\]]', '{$0}'))
  }
}

function Click([string]$Id, [int]$Seconds = 60) {
  $e = Wait-For { $x = El $Id; if ($x -and $x.Current.IsEnabled) { $x } } $Seconds "button $Id to be enabled"
  $e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}

function Shot([string]$Name) {
  try {
    $script:win.SetFocus()
    Start-Sleep -Milliseconds 400
    $r = $script:win.Current.BoundingRectangle
    $bmp = New-Object System.Drawing.Bitmap ([int]$r.Width), ([int]$r.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen([int]$r.X, [int]$r.Y, 0, 0, $bmp.Size)
    $bmp.Save((Join-Path $shots "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
  }
  catch { Write-Host "screenshot $Name failed: $_" }
}

# 1. Sign in; the mock asks for a 2FA code.
Set-Text 'email' $User
Set-Text 'password' 'not the password'
Click 'primaryButton'
$err = Wait-For { $x = El 'signInError'; if ($x -and $x.Current.Name -match 'Wrong') { $x } } 30 'the wrong-password message'
Write-Host "OK: wrong password shows the server's message: $($err.Current.Name)"
Set-Text 'password' $Password
Shot '1-sign-in'
Click 'primaryButton'
Wait-For { El 'code' } 30 'the 2FA code box' | Out-Null
Set-Text 'code' $Code
Shot '2-two-factor'
Click 'primaryButton'

# 2. Group (by search) and name.
Wait-For { El 'search' } 30 'the group page' | Out-Null
Shot '3-groups'
Set-Text 'search' 'Red Rock'
Set-Text 'computerName' 'CI GUI PC'
Shot '4-chosen'
Click 'primaryButton'

# 3. Install; wait for the done page or an error.
Wait-For { El 'step0' } 30 'the progress page' | Out-Null
Shot '5-progress'
$result = Wait-For {
  $d = El 'doneText'
  if ($d -and $d.Current.Name.Length -gt 0) { return @{ ok = $true; text = $d.Current.Name } }
  $e = El 'errorBox'
  if ($e) { return @{ ok = $false; text = $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } }
} 900 'setup to finish'
if (-not $result.ok) { throw "TEST FAILED: setup showed an error:`n$(Mask $result.text)" }
if ($result.text -notmatch '^CI GUI PC is in NTA Remote under Station Casinos / Red Rock \(ID \d{3} \d{3} \d{3,}\)\.$') {
  throw "TEST FAILED: unexpected done text: $(Mask $result.text)"
}
Write-Host "OK: done page says: $(Mask $result.text)"

# 4. Close.
Click 'primaryButton'
if (-not $proc.WaitForExit(30000)) { throw 'TEST FAILED: the app did not close' }
