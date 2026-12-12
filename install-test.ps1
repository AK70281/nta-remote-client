$ErrorActionPreference = 'Stop'
# Keep this throwaway runner from registering with the real NTA server.
Add-Content -Path "$env:SystemRoot\System32\drivers\etc\hosts" -Value '127.0.0.1 remote.ntechassoc.com'
function Say($m) { Write-Host "==> $m" }
$rd = Join-Path $env:ProgramFiles 'NTA-Remote-Host\NTA-Remote-Host.exe'
$service = 'NTA-Remote-Host'
$setup = Join-Path $env:TEMP 'nta-remote-host-setup.exe'
Invoke-WebRequest -Uri 'https://github.com/AK70281/nta-remote-client/releases/download/nta-b9/NTARemoteHost-1.5.5-x64.exe' -OutFile $setup -UseBasicParsing
foreach ($round in 1, 2) {
  Say "ROUND $round"
  $t0 = Get-Date
  Say 'Installing NTA Remote Host as a service'
  # Do not wait for the setup program itself: after installing it starts the app, which keeps
  # running, so waiting for it can hang. Wait for the installed program and its service instead.
  $before = if (Test-Path $rd) { (Get-Item $rd).LastWriteTimeUtc } else { $null }
  $proc = Start-Process -FilePath $setup -ArgumentList '--silent-install' -PassThru
  $deadline = (Get-Date).AddMinutes(3)
  do {
    Start-Sleep -Seconds 3
    $fresh = (Test-Path $rd) -and ($null -eq $before -or (Get-Item $rd).LastWriteTimeUtc -ne $before)
  } until ($fresh -or $proc.HasExited -or (Get-Date) -gt $deadline)
  if (-not (Test-Path $rd)) { throw 'NTA Remote Host did not install. Check antivirus or Windows Defender logs.' }
  
  Say 'Waiting for the NTA-Remote-Host service'
  $running = $false
  for ($i = 0; $i -lt 40 -and -not $running; $i++) {
    Start-Sleep -Seconds 3
    $svc = Get-Service -Name $service -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -ne 'Running' -and $i -ge 5) { Start-Service -Name $service -ErrorAction SilentlyContinue }
    $running = [bool]($svc -and (Get-Service -Name $service).Status -eq 'Running')
  }
  if (-not $running) { throw "The NTA-Remote-Host service did not start. Open Services, start '$service', then run this again." }
  Say ("installed+running after {0:n0}s" -f ((Get-Date) - $t0).TotalSeconds)
  Get-Service $service | Format-List Name,Status,StartType
  & $rd --password 'Test-Pass-123456' | Out-String
  $id = (& $rd --get-id | Out-String).Trim(); Say ("ID reported: {0} digits" -f ([regex]::Match($id, '\d{6,12}').Value.Length))
  Get-Process | Where-Object { $_.Name -like 'NTA*' -or $_.Name -like 'nta*' } | Format-Table Name,Id -AutoSize
}
