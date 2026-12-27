# End-to-end test of NTA Remote Host Setup on a throwaway Windows runner (see
# .github/workflows/nta-setup-test.yml). Installs the real NTA Remote Host and enrols it against
# mock_manager.py instead of the real NTA Remote server:
#   * the setup app talks to the mock over http://127.0.0.1:8765 (--server);
#   * the host's own `--assign` call goes to its locked API server https://remote.ntechassoc.com,
#     which the hosts file points at 127.0.0.1, where the mock answers on 443 with a self-signed
#     certificate (RustDesk retries a failed TLS check with certificate checks off);
#   * the host never reaches the real server (rendezvous and API both resolve to 127.0.0.1).
# Logs of a public repository are public: no ID, password or token is printed.
#
#   pwsh nta/setup/test/run-test.ps1 -Mode silent|gui -Exe <setup exe> -HostUrl <NTA Remote Host exe URL>
param(
  [Parameter(Mandatory)] [ValidateSet('silent', 'gui')] [string]$Mode,
  [Parameter(Mandatory)] [string]$Exe,
  [Parameter(Mandatory)] [string]$HostUrl
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$here = $PSScriptRoot
$work = Join-Path $env:RUNNER_TEMP "nta-setup-test"
New-Item -ItemType Directory -Force -Path $work | Out-Null
$Exe = (Resolve-Path $Exe).Path
$state = Join-Path $work 'state.json'
$log = Join-Path $env:ProgramData 'NTA Remote\setup.log'

function Fail($m) { throw "TEST FAILED: $m" }
function Rand($n) { -join ((1..$n) | ForEach-Object { [char[]]'abcdefghijkmnpqrstuvwxyz23456789' | Get-Random }) }
function Mask([string]$t) { [regex]::Replace($t, '\d(?:\s?\d){5,11}', '#########') }
function State { Get-Content $state -Raw | ConvertFrom-Json }
function ShowLog {
  if (Test-Path $log) { Write-Host '--- setup.log (IDs masked) ---'; Write-Host (Mask (Get-Content $log -Raw)) }
  Write-Host '--- mock requests ---'; if (Test-Path $state) { (State).requests | ForEach-Object { Write-Host $_ } }
}

# ---------------------------------------------------------------- the host app, the mock, the hosts file
$hostExe = Join-Path $work 'NTARemoteHost.exe'
Invoke-WebRequest -Uri $HostUrl -OutFile $hostExe
$sha = (Get-FileHash $hostExe -Algorithm SHA256).Hash.ToLower()
Write-Host "Host app: $HostUrl ($((Get-Item $hostExe).Length) bytes)"

# Self-signed certificate for the mock's https side (PEM files for Python), made with .NET 8 (pwsh 7).
$rsa = [System.Security.Cryptography.RSA]::Create(2048)
$req = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=remote.ntechassoc.com', $rsa,
  [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
$san = [System.Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
$san.AddDnsName('remote.ntechassoc.com')
$req.CertificateExtensions.Add($san.Build())
$cert = $req.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddDays(2))
Set-Content -Path (Join-Path $work 'cert.pem') -Value $cert.ExportCertificatePem() -Encoding ascii
Set-Content -Path (Join-Path $work 'key.pem') -Value $rsa.ExportPkcs8PrivateKeyPem() -Encoding ascii
# Trust it on this throwaway runner only: the host's Windows TLS stack refuses an unknown root (no fallback).
$store = [System.Security.Cryptography.X509Certificates.X509Store]::new('Root', 'LocalMachine')
$store.Open('ReadWrite'); $store.Add([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($cert.Export('Cert'))); $store.Close()

$hostsFile = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'
Add-Content -Path $hostsFile -Value "`r`n127.0.0.1 remote.ntechassoc.com"
ipconfig /flushdns | Out-Null
if ([string]([System.Net.Dns]::GetHostAddresses('remote.ntechassoc.com') | Select-Object -First 1) -ne '127.0.0.1') { Fail 'hosts file entry not used' }

$token = 'nre_ci' + (Rand 24)
$user = 'tech@example.com'
$userPw = Rand 18
$code = '' + (Get-Random -Minimum 100000 -Maximum 999999)
if ($env:GITHUB_ACTIONS) { Write-Host "::add-mask::$token"; Write-Host "::add-mask::$userPw" }
$mock = Start-Process -FilePath python -PassThru -NoNewWindow `
  -RedirectStandardOutput (Join-Path $work 'mock.log') -RedirectStandardError (Join-Path $work 'mock.err') `
  -ArgumentList @('-I', (Join-Path $here 'mock_manager.py'), '--host-exe', $hostExe, '--sha', $sha, '--token', $token,
    '--state', $state, '--cert', (Join-Path $work 'cert.pem'), '--key', (Join-Path $work 'key.pem'),
    '--user', $user, '--password', $userPw, '--code', $code)
function Port-Open([int]$port) {
  $c = [System.Net.Sockets.TcpClient]::new()
  try { return $c.ConnectAsync('127.0.0.1', $port).Wait(1000) -and $c.Connected } catch { return $false } finally { $c.Dispose() }
}
$up = $false
for ($i = 0; $i -lt 40 -and -not $up; $i++) {
  Start-Sleep -Milliseconds 500
  $up = (Port-Open 8765) -and (Port-Open 443)
}
if (-not $up) { Get-Content (Join-Path $work 'mock.err') -ErrorAction SilentlyContinue; Fail 'the mock did not start on 8765 and 443' }
if (Test-Path $log) { Remove-Item $log -Force }

function Run-Silent([string[]]$more) {
  $out = Join-Path $work 'silent.out'
  # Start-Process does not quote array arguments, so quote each one here.
  $argLine = (@('--server', 'http://127.0.0.1:8765') + $more | ForEach-Object { '"' + $_ + '"' }) -join ' '
  # Wait for the setup app only, not for the host processes it starts (they keep running).
  $p = Start-Process -FilePath $Exe -PassThru -RedirectStandardOutput $out -ArgumentList $argLine
  $null = $p.Handle # so that ExitCode is available afterwards
  if (-not $p.WaitForExit(900000)) { $p.Kill(); Fail 'the setup app did not finish in 15 minutes' }
  return $p.ExitCode
}

function Check-Enrolment([int]$n, [string]$name, [string]$group) {
  $s = State
  if ($s.cli.Count -ne $n) { Fail "expected $n --assign calls, got $($s.cli.Count)" }
  if ($s.finish.Count -ne $n) { Fail "expected $n finish calls, got $($s.finish.Count)" }
  $c = $s.cli[$n - 1]; $f = $s.finish[$n - 1]
  if (-not $c.id_ok -or -not $c.uuid_present) { Fail '--assign did not send a numeric ID and a uuid' }
  if ($c.device_name -ne $name) { Fail "--assign sent the name '$($c.device_name)', expected '$name'" }
  if ($c.address_book_name -ne 'NTA Remote') { Fail '--assign did not use the NTA Remote address book' }
  if ($c.password_len -ne 0) { Fail '--assign sent a password: the host sets and reports its own' }
  if ($c.group -ne $group) { Fail "enrolled into '$($c.group)', expected '$group'" }
  if ($f.sent_password -or $f.name -ne $name) { Fail 'finish should get the name and no password' }
  if (-not $f.password_stored) { Fail 'the host did not report its unattended password (signed) within the wait' }
  $hp = @($s.host_passwords | Where-Object { $_.id -eq $c.id })
  if ($hp.Count -lt 1 -or -not $hp[-1].well_formed -or $hp[-1].password_len -ne 20) { Fail 'no well-formed signed password report from the host' }
  if (-not ($s.requests -contains 'POST /api/devices/cli https')) { Fail 'the host did not post --assign to https://remote.ntechassoc.com' }
  $svc = Get-Service -Name 'NTA-Remote-Host'
  if ($svc.Status -ne 'Running') { Fail "the NTA-Remote-Host service is $($svc.Status)" }
  if (Get-Content $log -Raw | Select-String -SimpleMatch $token) { Fail 'the log contains the enrolment token' }
  Write-Host "OK: enrolment $n as '$name' into '$group': ID and uuid sent, the host set its own 20-character password and reported it signed, service running."
}

try {
  if ($Mode -eq 'silent') {
    # 1. A wrong link fails at the first step, before anything is installed.
    $code1 = Run-Silent @('--silent', '--token', 'nre_wrong_link_000000000')
    if ($code1 -ne 10) { Fail "a wrong link gave exit code $code1, expected 10" }
    if (Test-Path 'C:\Program Files\NTA-Remote-Host\NTA-Remote-Host.exe') { Fail 'installed with a wrong link' }
    Write-Host 'OK: a wrong link is refused (exit code 10), nothing installed.'

    # No connection at sign-in: an explained ApiException, not the WebException that crashed the app.
    # Windows PowerShell 5.1 runs the setup app's own code on .NET Framework, as on a customer's PC.
    $probe = @'
param($Exe)
$a = [Reflection.Assembly]::LoadFrom($Exe)
$t = $a.GetTypes() | Where-Object { $_.Name -eq 'Api' }
$body = New-Object 'System.Collections.Generic.Dictionary[string,object]'
$body['username'] = 'x'
try { [Activator]::CreateInstance($t, 'http://127.0.0.1:9').Call('POST', '/api/login', $null, $body) | Out-Null; 'no error' }
catch { $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }; $e.GetType().Name + ': ' + $e.Message }
'@
    $probeFile = Join-Path $work 'probe.ps1'
    Set-Content -Path $probeFile -Value $probe -Encoding ascii
    $said = powershell.exe -NoProfile -ExecutionPolicy Bypass -File $probeFile -Exe $Exe | Out-String
    if ($said -notmatch 'ApiException: Could not connect to 127\.0\.0\.1') { Fail "no connection at sign-in gave: $said" }
    Write-Host 'OK: no connection at sign-in is explained, not a crash.'

    # 2. Install and enrol.
    $code2 = Run-Silent @('--silent', '--token', $token, '--name', 'CI Runner PC 1')
    if ($code2 -ne 0) { ShowLog; Write-Host (Mask (Get-Content (Join-Path $work 'silent.out') -Raw)); Fail "silent install exit code $code2" }
    Check-Enrolment 1 'CI Runner PC 1' 'NTA / CI runners'
    $firstId = (State).cli[0].id

    # 3. Run again on the same PC (update in place): same ID, password kept (already stored), new name.
    $code3 = Run-Silent @('--silent', '--token', $token, '--name', 'CI Runner PC 1 (again)')
    if ($code3 -ne 0) { ShowLog; Fail "second silent run exit code $code3" }
    Check-Enrolment 2 'CI Runner PC 1 (again)' 'NTA / CI runners'
    if ((State).cli[1].id -ne $firstId) { Fail 'the ID changed when running again' }
    if (@((State).host_passwords).Count -ne 1) { Fail 'running again made the host report a second password' }
    # The host shows the name from NTA Remote (heartbeat nta_name).
    Start-Sleep -Seconds 40
    if (-not ((State).names_sent -contains 'CI Runner PC 1 (again)')) { Fail 'the host was not sent its NTA Remote name' }
    Write-Host 'OK: running again keeps the ID and the stored password; the host gets its NTA Remote name.'
  }
  else {
    # Windows PowerShell 5.1 has UI Automation built in.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'gui-test.ps1') -Exe $Exe -User $user -Password $userPw -Code $code -Work $work
    if ($LASTEXITCODE -ne 0) { Fail "the UI test failed ($LASTEXITCODE)" }
    $s = State
    if ($s.logins -ne 1 -or $s.login_device_type -ne 'setup') { Fail 'sign-in with 2FA did not happen as expected' }
    if ($s.links.Count -ne 1 -or $s.links[0].name -ne 'CI GUI PC' -or $s.links[0].group -ne 'Station Casinos / Red Rock') { Fail 'no one-use link for the chosen group and name' }
    Check-Enrolment 1 'CI GUI PC' 'Station Casinos / Red Rock'
    if ($s.logouts -ne 1) { Fail "expected the app to sign out once, got $($s.logouts)" }
    Write-Host 'OK: sign-in with 2FA, group and name chosen, installed, enrolled, password stored, signed out.'
  }
  ShowLog
}
catch {
  ShowLog
  Get-Content (Join-Path $work 'mock.err') -ErrorAction SilentlyContinue | Select-Object -Last 30 | ForEach-Object { Write-Host (Mask $_) }
  throw
}
finally {
  Stop-Process -Id $mock.Id -Force -ErrorAction SilentlyContinue
}
