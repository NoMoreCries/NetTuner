[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Path,[switch]$SyntaxOnly)
$ErrorActionPreference='Stop'
$text=[IO.File]::ReadAllText((Resolve-Path -LiteralPath $Path).ProviderPath,[Text.Encoding]::UTF8)
$t=$null;$e=$null
$ast=[System.Management.Automation.Language.Parser]::ParseInput($text,[ref]$t,[ref]$e)
if($e.Count){ throw ($e | Out-String) }
$launcher=[regex]::Match($text,'(?m)^"%NT_PS%" -NoProfile -STA -WindowStyle Hidden -Command "try \{ (?<loader>[.&] \(\[scriptblock\]::Create\(\[IO.File\]::ReadAllText\(\$env:NETTUNER_SELF,\[Text.Encoding\]::UTF8\)\)\)) \} catch')
if(-not $launcher.Success){ throw 'Expected RC4 launcher expression.' }
$loop='foreach($a in Get-Adapters){'
$last='[void]$form.ShowDialog()'
if(([regex]::Matches($text,[regex]::Escape($loop))).Count -ne 1 -or -not $text.TrimEnd().EndsWith($last)){ throw 'Unexpected app startup shape.' }
$source=$text.TrimEnd()
$source=$source.Substring(0,$source.Length-$last.Length)
$source=$source.Replace($loop,"foreach(`$a in @([pscustomobject]@{Name='Loopback fixture';Status='Up';InterfaceDescription='CI fixture';ifIndex=42;InterfaceGuid='11111111-2222-3333-4444-555555555555'})){")
$source=[regex]::Replace($source,'(?s)(function Do-FullAudit \{\r?\n  \$ad=Need-Adapter; if\(-not \$ad\)\{return\}\r?\n)  \$ask=\[System\.Windows\.Forms\.MessageBox\]::Show\(.*?\r?\n  if\(\$ask -ne',('$1  $ask=$global:FunctionalAuditAnswer'+"`r`n"+'  if($ask -ne'))
if(-not $source.Contains('$ask=$global:FunctionalAuditAnswer')){ throw 'Audit dialog was not replaced in fixture.' }
$probe=@'

$global:FunctionalDefects=New-Object 'System.Collections.Generic.List[string]'
function Assert-Functional($condition,[string]$name){
  if(-not $condition){ [void]$global:FunctionalDefects.Add($name); Write-Output "FAIL: $name"; return }
  Write-Output "PASS: $name"
}
$ciRoot=$env:ProgramData
$global:FunctionalHits=New-Object 'System.Collections.Generic.List[string]'
$global:FunctionalAuditAnswer='Yes'
$global:FunctionalAdapter=[pscustomobject]@{Name='Loopback fixture';Status='Up';InterfaceDescription='CI fixture';ifIndex=42;InterfaceGuid=[guid]'11111111-2222-3333-4444-555555555555';NdisPhysicalMedium=9;LinkSpeed='1 Gbps'}
function Get-NetAdapter($InterfaceIndex,$Name,[switch]$Physical,$ErrorAction){ $global:FunctionalAdapter }
$onClick=[System.Windows.Forms.Button].GetMethod('OnClick',[Reflection.BindingFlags]'Instance,NonPublic')
$selected=(Col '#4338ca').ToArgb()
function Invoke-Click($b){
  $method=$b.GetType().GetMethod('OnClick',[Reflection.BindingFlags]'Instance,NonPublic')
  if(-not $method){ throw 'No applicable WinForms click method for the fixture control.' }
  $null=$method.Invoke($b,@([EventArgs]::Empty))
}

try{
  foreach($page in 'diag','tune','tools','home'){
    Invoke-Click $navButtons[$page]
    Assert-Functional ($navButtons[$page].BackColor.ToArgb() -eq $selected) "native navigation: $page"
  }
  $adapter=Need-Adapter
  Assert-Functional ($adapter -and $adapter.ifIndex -eq 42 -and $combo.SelectedItem.Label -match 'Loopback fixture') 'selection resolves exact fixture GUID through the UI'
  $savedGuid=$global:FunctionalAdapter.InterfaceGuid
  $global:FunctionalAdapter.InterfaceGuid=[guid]::NewGuid()
  $target=Need-Adapter
  Assert-Functional ($null -eq $target) 'selection rejects a replaced adapter at the same interface index'
  $global:FunctionalAdapter.InterfaceGuid=$savedGuid
  $global:stop=$false
  $global:noChart=$false
  $local=Measure-Net @('127.0.0.1','127.0.0.1') 1 50 'functional-loopback'
  $pt=Get-Stats $local['127.0.0.1']
  Assert-Functional ($local.Count -eq 1 -and $pt.N -gt 0 -and $pt.Loss -eq 0) 'real loopback ICMP: samples, duplicates removed, and statistics'
  Assert-Functional ($global:ch.Series.Contains('127.0.0.1') -and $global:ch.Series['127.0.0.1'].N -eq $pt.N -and $global:ch.Series['127.0.0.1'].Bk.Count -gt 0) 'live application chart received real loopback samples'
  $csv=@(Get-ChildItem -LiteralPath $measurementDir -Filter '*functional-loopback.csv')
  $rows=@(Import-Csv -LiteralPath $csv[0].FullName)
  Assert-Functional ($rows.Count -eq $pt.N -and @($rows | Where-Object { $_.Target -ne '127.0.0.1' -or $_.Reply -ne 'True' -or $_.Adapter -notmatch 'Loopback fixture' }).Count -eq 0) 'real CSV export records correct target, adapter and reply status'
  $global:stop=$true
  $empty=Measure-Net @('127.0.0.1') 1 50 'functional-cancel'
  Assert-Functional ($empty['127.0.0.1'].Count -eq 0 -and (Get-Verdict $null (Get-Stats $empty['127.0.0.1']) $false) -match 'Недостаточно данных') 'cancelled measurement does not produce false healthy verdict'
  $global:stop=$false

  $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
  $listener.Start()
  try{
    $tcp=Test-TcpEndpoint '127.0.0.1' $listener.LocalEndpoint.Port 1500
    Assert-Functional ($tcp.Ok -and $tcp.Ms -ge 0) 'real TCP connection through the application helper to local listener'
  }finally{ $listener.Stop() }
  Assert-Functional ((Resolve-Target 'localhost') -eq '127.0.0.1') 'system resolver and IPv4 hostname selection on localhost'
  $global:FakeDnsCount=0; $global:FakeDnsMode='one'
  function Get-DnsClientServerAddress($InterfaceIndex,$AddressFamily,$ErrorAction){ [pscustomobject]@{ServerAddresses=@('192.0.2.1')} }
  function Resolve-DnsName($Name,$Server,$Type,[switch]$DnsOnly,[switch]$QuickTimeout,$ErrorAction){
    $global:FakeDnsCount++
    if($global:FakeDnsMode -eq 'stop'){ $global:stop=$true; return }
    if($global:FakeDnsMode -eq 'none' -or $Server -ne '1.1.1.1'){ throw 'simulated timeout' }
  }
  $dns=Test-Dns $adapter
  Assert-Functional ($dns.Apply -and $dns.Best.N -eq 'Cloudflare' -and $global:FakeDnsCount -eq 40) 'DNS benchmark selects the only responding resolver (fixture)'
  $global:FakeDnsMode='none'
  Assert-Functional (-not (Test-Dns $adapter).Apply) 'DNS benchmark never recommends a resolver when all time out (fixture)'
  $global:FakeDnsMode='stop'; $global:FakeDnsCount=0
  $dns=Test-Dns $adapter
  Assert-Functional ($dns.Cancelled -and -not $dns.Apply -and $global:FakeDnsCount -eq 1) 'DNS cancellation prevents a recommendation and subsequent probes (fixture)'
  $global:stop=$false

  $hop=New-Hop 1 '192.0.2.1'; $hop.Sent=8; $hop.Lost=4
  $dest=New-Hop 2 '203.0.113.1'; $dest.Dest=$true; $dest.Sent=8; $dest.Lost=8
  Assert-Functional (-not (Analyze-Hops @($hop,$dest)).DestinationResponded) 'route diagnosis does not attribute loss to ISP without destination response'
  $dest.Lost=2
  Assert-Functional ((Analyze-Hops @($hop,$dest)).Rows[-1].Loss -eq 25) 'trace reports terminal loss separately'
  $row=ConvertFrom-MonitorRow '2026-12-12 12:00:00,Router,14.25,28,12.5'
  Assert-Functional ($row -and $row.Loss -eq 12.5 -and $null -eq (ConvertFrom-MonitorRow 'broken,row')) 'monitor CSV handles decimals and ignores corrupt input'

  $regPath='HKCU:\Software\NetTunerFunctional_'+[guid]::NewGuid().ToString('N')
  try{
    RegSet $regPath 'Probe' 37
    Assert-Functional ((Read-RegistryValue $regPath 'Probe') -eq 37) 'native Windows registry helper writes and reads an isolated test key'
    RegSet $regPath 'Probe' $null
    Assert-Functional ($null -eq (Read-RegistryValue $regPath 'Probe')) 'native registry helper removes only the isolated test value and verifies absence'
  }finally{ Remove-Item -LiteralPath $regPath -Recurse -Force -ErrorAction SilentlyContinue }
  $plain='NetTuner fixture – no VPN keys'
  try{
    $encrypted=Protect-VpsConfig $plain
    Assert-Functional ($encrypted.Length -gt 0 -and [Text.Encoding]::UTF8.GetString($encrypted) -ne $plain -and (Unprotect-VpsConfig $encrypted) -ceq $plain) 'real Windows DPAPI encrypts/decrypts dummy configuration'
  }catch{
    $defect='RC4 DPAPI import fails in fresh Windows PowerShell: '+$_.Exception.Message
    [void]$global:FunctionalDefects.Add($defect); Write-Output "FAIL: $defect"
    try{
      Add-Type -AssemblyName System.Security -ErrorAction Stop
      $verified=Protect-VpsConfig $plain
      if((Unprotect-VpsConfig $verified) -ceq $plain){ 'DIAG: explicitly loading System.Security restores dummy DPAPI round trip; RC4 binary unchanged' }
    }catch{ 'LIMIT: DPAPI still not available with the assembly loaded.' }
  }
  $sampleTask='NetTunerCI-'+[guid]::NewGuid().ToString('N')
  $bgTask=$sampleTask; $bgScriptText='exit 0'
  $priorTask=$null
  try{
    Do-BgOn
    $task=@(Get-ScheduledTask -TaskName $sampleTask -ErrorAction SilentlyContinue)
    if($task.Count -eq 1){
      $priorTask=Get-ScheduledTaskInfo -TaskName $sampleTask -ErrorAction Stop
      Do-BgOn
      $currentTask=@(Get-ScheduledTask -TaskName $sampleTask -ErrorAction SilentlyContinue)
      Assert-Functional ($currentTask.Count -eq 1) 'native scheduler registers the uniquely named no-op task without duplicating it'
      Do-BgOff
      Assert-Functional (@(Get-ScheduledTask -TaskName $sampleTask -ErrorAction SilentlyContinue).Count -eq 0) 'native scheduler removes the same no-op task'
      if($priorTask.LastRunTime.Year -gt 2000 -and $priorTask.LastRunTime -gt (Get-Date).AddMinutes(-4) -and $priorTask.LastTaskResult -eq 0){
        'PASS: native scheduler ran no-op task to successful completion'
      }else{ 'LIMIT: native task registration/removal verified; execution not confirmed' }
    }else{ 'LIMIT: runner did not permit native task registration; UI wiring tested separately' }
  }finally{
    if(Get-ScheduledTask -TaskName $sampleTask -ErrorAction SilentlyContinue){
      Stop-ScheduledTask -TaskName $sampleTask -ErrorAction SilentlyContinue
      Unregister-ScheduledTask -TaskName $sampleTask -Confirm:$false -ErrorAction SilentlyContinue
    }
  }

  foreach($name in 'Do-Diag','Do-Auto','Do-PacketQualityTest','Do-Bloat','Do-WifiInfo','Do-DnsTest','Do-Trace','Do-Apply','Do-Restore','Do-Monitor','Do-V6','Do-Valorant','Do-DpiDiagnostics','Show-VpsManager','Do-Driver','Do-BgOn','Do-BgOff','Do-BgChart','Do-Router','Do-DnsCompare','Do-ProcessNetworkSnapshot','Do-RouteHealth','Show-DriverEditor','Choose-BackgroundImage','New-RP'){
    Set-Item -Path ('Function:\'+$name) -Value ([scriptblock]::Create("[void]`$global:FunctionalHits.Add('$name')"))
  }
  $actions=@(
    @('home','1. ПРОВЕРИТЬ ИНТЕРНЕТ','Do-Diag'),@('home','2. НАЙТИ И ПОПРОБОВАТЬ ИСПРАВИТЬ','Do-Auto'),
    @('diag','Проверить связь','Do-Diag'),@('diag','Проверить потери','Do-PacketQualityTest'),@('diag','Тест под нагрузкой','Do-Bloat'),
    @('diag','Проверить Wi-Fi','Do-WifiInfo'),@('diag','Проверить DNS','Do-DnsTest'),@('diag','Проверить маршрут','Do-Trace'),
    @('tune',$btnApply.Text,'Do-Apply'),@('tune',$btnRest.Text,'Do-Restore'),
    @('tools','Мониторинг на 3 минуты','Do-Monitor'),@('tools','Сравнить IPv4 и IPv6','Do-V6'),@('tools','Valorant / AWS тест','Do-Valorant'),
    @('tools','Диагностика ограничений (DPI)','Do-DpiDiagnostics'),@('tools','WireGuard VPN','Show-VpsManager'),
    @('tools','Информация об адаптере','Do-Driver'),@('tools','Фоновый мониторинг: включить','Do-BgOn'),@('tools','Фоновый мониторинг: выключить','Do-BgOff'),
    @('tools','График фонового мониторинга','Do-BgChart'),@('tools','Открыть админку роутера','Do-Router'),
    @('tools','Восстановить исходные настройки','Do-Restore'),@('tools','Сравнить DNS-серверы','Do-DnsCompare'),
    @('tools','Сетевая активность приложений','Do-ProcessNetworkSnapshot'),@('tools','Стабильность маршрута','Do-RouteHealth')
  )
  foreach($a in $actions){
    $global:FunctionalHits.Clear()
    $button=@($pages[$a[0]].Controls | Where-Object { $_.Text -ceq $a[1] -and $_ -is [Windows.Forms.Button] })
    if($button.Count -ne 1 -and $a[2] -eq 'Do-Apply'){ $button=@($btnApply) }
    if($button.Count -ne 1 -and $a[2] -eq 'Do-Restore' -and $a[0] -eq 'tune'){ $button=@($btnRest) }
    Assert-Functional ($button.Count -eq 1) "control present: $($a[0]) / $($a[2])"
    if($button.Count -eq 1){
      try{ Invoke-Click $button[0] }
      catch{ $errorLabel="WinForms action threw: $($a[2]): $($_.Exception.Message)"; [void]$global:FunctionalDefects.Add($errorLabel); Write-Output "FAIL: $errorLabel" }
      Assert-Functional ($global:FunctionalHits.Count -eq 1 -and $global:FunctionalHits[0] -eq $a[2]) "actual WinForms action dispatch, command mocked: $($a[0]) / $($a[2])"
    }
  }
  $global:FunctionalHits.Clear()
  $audit=@($pages['tools'].Controls | Where-Object Text -eq 'ЗАПУСТИТЬ ПОЛНЫЙ АУДИТ СЕТИ')
  Invoke-Click $audit[0]
  Assert-Functional ($global:FunctionalHits.Count -eq 9 -and -not $global:FunctionalHits.Contains('Do-Bloat') -and -not $global:FunctionalHits.Contains('Do-Apply')) 'full audit runs 9 diagnostic phases and does not apply or launch load test (mocked diagnostic steps)'
  $auditFiles=@(Get-ChildItem -LiteralPath $measurementDir -Filter 'FullAudit_*.txt')
  Assert-Functional ($auditFiles.Count -eq 1 -and (Get-Content -LiteralPath $auditFiles[0].FullName -Raw -Encoding UTF8).Contains('этапов 9/9')) 'full audit writes a real UTF-8 report to isolated storage'
  $global:FunctionalHits.Clear()
  $global:FunctionalAuditAnswer='No'
  Invoke-Click $audit[0]
  Assert-Functional ($global:FunctionalHits.Count -eq 0) 'declining full audit runs no diagnostic phases'
  $global:FunctionalHits.Clear()
  function Test-AllowNetworkMutation($label){ $false }
  function Invoke-CheckedNative($name,$argv){ [void]$global:FunctionalHits.Add($name); throw 'Unexpected native command' }
  Assert-Functional (-not (Invoke-NetworkReset) -and $global:FunctionalHits.Count -eq 0) 'network reset path respects a denied mutation guard'
  Invoke-Click $btnStop
  Assert-Functional $global:stop 'stop button sets the cooperative cancellation flag'
  if($global:FunctionalDefects.Count){ throw ('Functional probe complete with ' + $global:FunctionalDefects.Count + ' failed checks.') }
  'PASS: functional probe complete'
}finally{ $form.Dispose() }
'@
# Ensure the appended fixture is separated from the preceding source.
$source += "`r`n" + $probe
$null=[System.Management.Automation.Language.Parser]::ParseInput($source,[ref]$t,[ref]$e)
if($e.Count){ throw ($e | Out-String) }
'PASS: published BAT and generated functional fixture parse'
if($SyntaxOnly){ return }
if($env:OS -ne 'Windows_NT'){ throw 'Full functional fixture requires Windows PowerShell.' }
$root=Join-Path ([IO.Path]::GetTempPath()) ('NetTunerFunctional-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
$previous=@{ProgramData=$env:ProgramData;NETTUNER_HOME=$env:NETTUNER_HOME;NETTUNER_SELF=$env:NETTUNER_SELF}
try{
  $env:ProgramData=$root
  $env:NETTUNER_HOME=$root
  $env:NETTUNER_SELF=Join-Path $root 'functional fixture.ps1'
  [IO.File]::WriteAllText($env:NETTUNER_SELF,$source,(New-Object Text.UTF8Encoding($false)))
  $entry='$ErrorActionPreference = "Stop"; '+$launcher.Groups['loader'].Value
  $enc=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($entry))
  $ps=(Get-Process -Id $PID).Path
  $out=& $ps -NoLogo -NoProfile -NonInteractive -STA -EncodedCommand $enc
  $code=$LASTEXITCODE
  $out
  if($code -ne 0 -or -not (@($out) -contains 'PASS: functional probe complete')){ throw "Functional probe failed: $code" }
}finally{
  $env:ProgramData=$previous.ProgramData
  $env:NETTUNER_HOME=$previous.NETTUNER_HOME
  $env:NETTUNER_SELF=$previous.NETTUNER_SELF
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
