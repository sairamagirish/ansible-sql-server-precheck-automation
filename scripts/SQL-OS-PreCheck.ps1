# SQL Server OS Pre-check v4. Run on the SQL Server, Windows PowerShell 5.1+.
$TargetServer = $env:COMPUTERNAME
$ReportPath = 'H:\SQLPreCheck\Reports'
$OGGPath = 'F:\OGG\gghome\ggsci.exe'
$TrustSelfSignedCertificate = $True # Set true only if approved for your environment
Import-Module dbatools -ErrorAction Stop
if ($TrustSelfSignedCertificate) { Set-DbatoolsInsecureConnection -SessionOnly }
New-Item -ItemType Directory -Path $ReportPath -Force | Out-Null
$ReportFile = Join-Path $ReportPath ("SQL_OS_PreCheck_{0}_{1}.html" -f $TargetServer,(Get-Date -Format 'yyyyMMdd_HHmmss'))
function Enc($v) { [System.Net.WebUtility]::HtmlEncode([string]$v) }
function State($fail,$warn) { if($fail){'FAIL'}elseif($warn){'WARN'}else{'PASS'} }
function Failure($instance,$section,$message) { [pscustomobject]@{Instance=$instance;Check=$section;Error=[string]$message;Assessment='FAIL'} }
$hostRows=@();$disks=@();$services=@();$instances=@();$dbs=@();$backups=@();$jobs=@();$temp=@();$ogg=@();$errors=@();$oggRaw=''
try {
 $os=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
 $mem=[math]::Round(100*($os.TotalVisibleMemorySize-$os.FreePhysicalMemory)/$os.TotalVisibleMemorySize,1)
 $days=[math]::Round(((Get-Date)-$os.LastBootUpTime).TotalDays,1)
 $hostRows += [pscustomobject]@{Check='Memory utilization';Value="$mem %";Assessment=(State ($mem -ge 95) ($mem -ge 85))}
 $hostRows += [pscustomobject]@{Check='Uptime';Value="$days days";Assessment=(State $false ($days -gt 90))}
} catch {$errors+=Failure $TargetServer 'OS health' $_.Exception.Message}
try {
 $cpu=[math]::Round(((Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 3 -ErrorAction Stop).CounterSamples | Measure-Object CookedValue -Average).Average,1)
 $hostRows += [pscustomobject]@{Check='CPU utilization';Value="$cpu %";Assessment=(State ($cpu -ge 90) ($cpu -ge 80))}
} catch {$errors+=Failure $TargetServer 'CPU' $_.Exception.Message}
try {
 $pending=(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
 $rename=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
 if($rename -and $rename.PendingFileRenameOperations){$pending=$true}
 $hostRows += [pscustomobject]@{Check='Pending reboot';Value=$pending;Assessment=(State $pending $false)}
} catch {$errors+=Failure $TargetServer 'Pending reboot' $_.Exception.Message}
try {
 foreach($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop)){
  $pct=if($d.Size -gt 0){[math]::Round(100*$d.FreeSpace/$d.Size,1)}else{0}
  $disks += [pscustomobject]@{Drive=$d.DeviceID;Volume=$d.VolumeName;CapacityGB=[math]::Round($d.Size/1GB,2);FreeGB=[math]::Round($d.FreeSpace/1GB,2);FreePercent="$pct %";Assessment=(State ($pct -lt 10) ($pct -lt 20))}
 }
} catch {$errors+=Failure $TargetServer 'Disk inventory' $_.Exception.Message}
# Discover named instances primarily from Windows SQL engine services; registry is a fallback.
$instanceNames=@()
try {
 $services=@(Get-Service -ErrorAction Stop | Where-Object {$_.Name -match '^(MSSQL\$|SQLAgent\$)'} | ForEach-Object {
  [pscustomobject]@{Service=$_.Name;DisplayName=$_.DisplayName;State=[string]$_.Status;Assessment=(State ($_.Status -ne 'Running') $false)}
 })
 $instanceNames=@(Get-Service -Name 'MSSQL$*' -ErrorAction SilentlyContinue | ForEach-Object {$_.Name.Substring(6)} | Where-Object {$_} | Sort-Object -Unique)
} catch {$errors+=Failure $TargetServer 'SQL services' $_.Exception.Message}
if(!$instanceNames.Count){
 try {$instanceNames=@((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server' -ErrorAction Stop).InstalledInstances | Where-Object {$_ -and $_ -ne 'MSSQLSERVER'} | Sort-Object -Unique)}
 catch {$errors+=Failure $TargetServer 'Instance discovery' $_.Exception.Message}
}
$instanceNames=@($instanceNames | Where-Object {$_ -and $_ -ne 'MSSQLSERVER'} | Sort-Object -Unique)
if(!$instanceNames.Count){$errors+=Failure $TargetServer 'Instance discovery' 'No named SQL Server engine services or installed named instances found.'}
$instanceIds=@($instanceNames | ForEach-Object {"$TargetServer\$_"})
foreach($instance in $instanceIds){
 try {
  $sql=Connect-DbaInstance -SqlInstance $instance -TrustServerCertificate:$TrustSelfSignedCertificate -ErrorAction Stop
  $instances += [pscustomobject]@{Instance=$instance;Connection='Connected';SQLVersion=[string]$sql.Version;Edition=[string]$sql.Edition;Assessment='PASS'}
 } catch {
  $instances += [pscustomobject]@{Instance=$instance;Connection='FAILED';SQLVersion='';Edition='';Assessment='FAIL'}
  $errors+=Failure $instance 'SQL connection' $_.Exception.Message
  continue
 }
 try {
  $q=@'
SELECT d.name AS DatabaseName,d.state_desc AS DatabaseState,d.recovery_model_desc AS RecoveryModel,
 d.compatibility_level AS CompatibilityLevel,d.user_access_desc AS UserAccess,
 d.is_read_only AS IsReadOnly,d.page_verify_option_desc AS PageVerify,
 d.log_reuse_wait_desc AS LogReuseWait,
 CAST(COALESCE(f.DataMB,0) AS decimal(18,1)) AS DataMB,
 CAST(COALESCE(f.LogMB,0) AS decimal(18,1)) AS LogMB
FROM sys.databases AS d
OUTER APPLY (SELECT SUM(CASE WHEN type=0 THEN size ELSE 0 END)*8.0/1024 AS DataMB,
 SUM(CASE WHEN type=1 THEN size ELSE 0 END)*8.0/1024 AS LogMB
 FROM sys.master_files WHERE database_id=d.database_id) AS f
ORDER BY d.database_id
'@
  foreach($r in @(Invoke-DbaQuery -SqlInstance $sql -Query $q -EnableException -ErrorAction Stop)){
   $dbs += [pscustomobject]@{Instance=$instance;Database=$r.DatabaseName;State=$r.DatabaseState;Recovery=$r.RecoveryModel;Compatibility=$r.CompatibilityLevel;Access=$r.UserAccess;ReadOnly=$r.IsReadOnly;PageVerify=$r.PageVerify;LogReuseWait=$r.LogReuseWait;DataMB=$r.DataMB;LogMB=$r.LogMB;Assessment=(State ($r.DatabaseState -ne 'ONLINE') $false)}
  }
 } catch {$errors+=Failure $instance 'Database inventory' $_.Exception.Message}
 try {
  $q=@'
SELECT d.name AS DatabaseName,d.recovery_model_desc AS RecoveryModel,
 (SELECT MAX(b.backup_finish_date) FROM msdb.dbo.backupset b WHERE b.database_name=d.name AND b.type='D') AS LastFull
FROM sys.databases d WHERE d.state_desc='ONLINE' AND d.name<>'tempdb'
'@
  foreach($r in @(Invoke-DbaQuery -SqlInstance $sql -Query $q -EnableException -ErrorAction Stop)){
   $hours=if($null -ne $r.LastFull -and $r.LastFull -ne [DBNull]::Value){((Get-Date)-[datetime]$r.LastFull).TotalHours}else{[double]::PositiveInfinity}
   $backups += [pscustomobject]@{Instance=$instance;Database=$r.DatabaseName;Recovery=$r.RecoveryModel;LastFull=$r.LastFull;FullAgeHours=$(if([double]::IsInfinity($hours)){'Never'}else{[math]::Round($hours,1)});Assessment=(State ($hours -ge 48) ($hours -ge 24))}
  }
 } catch {$errors+=Failure $instance 'Backup history' $_.Exception.Message}
 try {
  $q=@'
SELECT j.name AS JobName,j.enabled AS Enabled,
 j.date_created AS Created,j.date_modified AS Modified,
 h.run_status AS LastRunCode,h.run_date AS LastRunDate
FROM msdb.dbo.sysjobs j
LEFT JOIN msdb.dbo.syscategories c ON c.category_id=j.category_id
OUTER APPLY (SELECT TOP(1) run_status,run_date,run_time,run_duration,message
 FROM msdb.dbo.sysjobhistory WHERE job_id=j.job_id AND step_id=0 ORDER BY instance_id DESC) h
ORDER BY j.name
'@
  foreach($r in @(Invoke-DbaQuery -SqlInstance $sql -Query $q -EnableException -ErrorAction Stop)){
   $outcome=if($null -eq $r.LastRunCode -or $r.LastRunCode -eq [DBNull]::Value){'Never run'}else{switch([int]$r.LastRunCode){0{'Failed'}1{'Succeeded'}2{'Retry'}3{'Canceled'}4{'In progress'}default{'Unknown'}}}
   $jobs += [pscustomobject]@{Instance=$instance;Job=$r.JobName;Enabled=$r.Enabled;LastOutcome=$outcome;LastRunDate=$r.LastRunDate;Created=$r.Created;Modified=$r.Modified;Assessment=$(if(!$r.Enabled){'Disabled'}elseif($outcome -eq 'Failed'){'Attention'}elseif($outcome -eq 'Never run'){'Not run'}else{'Normal'})}
  }
 } catch {$errors+=Failure $instance 'SQL Agent jobs' $_.Exception.Message}
 try {
  $q=@'
SELECT name AS FileName,type_desc AS FileType,physical_name AS PhysicalPath,
 CAST(size*8.0/1024 AS decimal(18,2)) AS SizeMB,
 CASE WHEN is_percent_growth=1 THEN CAST(growth AS varchar(20))+'%'
 ELSE CAST(CAST(growth*8.0/1024 AS decimal(18,2)) AS varchar(30))+' MB' END AS Growth,
 CAST(FILEPROPERTY(name,'SpaceUsed')*8.0/1024 AS decimal(18,2)) AS UsedMB
FROM tempdb.sys.database_files
'@
  foreach($r in @(Invoke-DbaQuery -SqlInstance $sql -Database tempdb -Query $q -EnableException -ErrorAction Stop)){
   $free=if($r.FileType -eq 'ROWS' -and $null -ne $r.UsedMB -and $r.UsedMB -ne [DBNull]::Value){[math]::Round([double]$r.SizeMB-[double]$r.UsedMB,2)}else{$null}
   $temp += [pscustomobject]@{Instance=$instance;File=$r.FileName;Type=$r.FileType;Path=$r.PhysicalPath;SizeMB=$r.SizeMB;UsedMB=$r.UsedMB;FreeMB=$free;Growth=$r.Growth}
  }
 } catch {$errors+=Failure $instance 'TempDB' $_.Exception.Message}
}
if(Test-Path $OGGPath){
 try {
  $psi=New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName=$OGGPath;$psi.WorkingDirectory=Split-Path $OGGPath
  $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true;$psi.RedirectStandardInput=$true;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
  $p=New-Object System.Diagnostics.Process;$p.StartInfo=$psi
  [void]$p.Start();$p.StandardInput.Write("INFO ALL`r`nLAG EXTRACT *`r`nLAG REPLICAT *`r`nEXIT`r`n");$p.StandardInput.Close()
  $oggRaw=$p.StandardOutput.ReadToEnd();$stderr=$p.StandardError.ReadToEnd();$p.WaitForExit()
  foreach($line in @($oggRaw -split '\r?\n' | Where-Object {$_ -match '^\s*(MANAGER|EXTRACT|REPLICAT)\s+'})){
   $parts=$line.Trim() -split '\s+'
   $ogg += [pscustomobject]@{ProcessType=$parts[0];Process=$(if($parts[0] -eq 'MANAGER'){'Manager'}elseif($parts.Count -gt 2){$parts[2]}else{'Unknown'});State=$parts[1];Details=$line.Trim();Assessment=$(if($line -match '\b(ABENDED|STOPPED)\b'){'FAIL'}elseif($line -match '\bRUNNING\b'){'PASS'}else{'WARN'})}
  }
  if(!$ogg.Count){$errors+=Failure $TargetServer 'GoldenGate' 'No GGSCI process rows parsed; inspect raw output.'}
  if($oggRaw -match '(?im)^.*(?:ERROR\s+OGG-|OGG-\d+|ERROR:).*'){$errors+=Failure $TargetServer 'GoldenGate error' $Matches[0]}
  if($p.ExitCode -ne 0 -or $stderr){$errors+=Failure $TargetServer 'GoldenGate execution' "Exit $($p.ExitCode): $stderr"}
 } catch {$errors+=Failure $TargetServer 'GoldenGate' $_.Exception.Message}
}else{$errors+=Failure $TargetServer 'GoldenGate' "Not found: $OGGPath"}
function RenderTable($rows,$omit=@()){
 $arr=@($rows | Where-Object {$null -ne $_})
 if(!$arr.Count){return '<p class="empty">No data returned. Review collection errors at the end of this report.</p>'}
 $cols=@($arr[0].PSObject.Properties.Name | Where-Object {$_ -notin $omit})
 $h='<div class="table-wrap"><table><thead><tr>'+(($cols | ForEach-Object {'<th>'+(Enc $_)+'</th>'}) -join '')+'</tr></thead><tbody>'
 foreach($row in $arr){$h+='<tr>'+(($cols | ForEach-Object {$k=$_;$v=Enc $row.$k;$cls=if($k -eq 'Assessment' -and $v -in @('FAIL','WARN','Attention')){' class="flag"'}else{''};'<td'+$cls+'>'+$v+'</td>'}) -join '')+'</tr>'}
 $h+'</tbody></table></div>'
}
function Section($heading,$rows,$omit=@()){'<section><h2>'+(Enc $heading)+'</h2>'+(RenderTable $rows $omit)+'</section>'}
function PerInstance($heading,$rows){
 $h='<section><h2>'+(Enc $heading)+'</h2>'
 foreach($id in $instanceIds){$subset=@($rows | Where-Object {$_.Instance -eq $id});$h+='<h3>'+(Enc $id)+'</h3>'+(RenderTable $subset @('Instance'))}
 $h+'</section>'
}
$css=@'
<style>
*{box-sizing:border-box}body{margin:0;background:#f5f6f8;color:#263341;font:14px/1.5 'Segoe UI',Arial,sans-serif}main{max-width:1600px;margin:24px auto;padding:32px 42px;background:white;box-shadow:0 1px 8px #dce1e6}header{padding-bottom:20px;border-bottom:3px solid #29445b;margin-bottom:25px}h1{font-size:26px;color:#1c3348;margin:0 0 8px}header p{color:#637282;margin:0}section{margin:26px 0 34px}h2{font-size:18px;color:#193c58;background:#edf2f6;border-left:4px solid #375d7b;padding:13px 17px;margin:0 0 16px}h3{font-size:15px;color:#304c64;padding:10px 0 7px;margin:20px 0 10px;border-bottom:1px solid #d6dfe6}.table-wrap{width:100%;overflow-x:auto;border:1px solid #dce3e9;border-radius:4px}table{border-collapse:collapse;width:100%;font-size:13px}th{background:#f1f4f6;color:#34485b;text-align:left;white-space:nowrap}td,th{padding:12px 15px;border-bottom:1px solid #e4e9ed;vertical-align:top}td{min-width:85px;max-width:370px;overflow-wrap:anywhere}tbody tr:nth-child(even){background:#fafbfc}.flag{color:#8a3c25;font-weight:700}.empty{color:#6c7986;padding:10px}details{margin-top:12px}summary{cursor:pointer;color:#304c64;font-weight:600}pre{background:#f7f8fa;border:1px solid #dce3e9;padding:16px;white-space:pre-wrap;overflow-wrap:anywhere;font-size:12px}footer{border-top:1px solid #dce3e9;color:#6a7783;font-size:12px;padding-top:16px;margin-top:30px}@media(max-width:700px){main{margin:0;padding:18px}td,th{padding:10px}}@media print{body{background:white}main{box-shadow:none;margin:0;padding:8px}.table-wrap{overflow:visible}table{font-size:10px}td,th{padding:5px}}
</style>
'@
$html='<html><head><meta charset="utf-8"><title>SQL OS Pre-Check</title>'+$css+'</head><body><main><header><h1>SQL Server | OS Patching Pre-Check</h1><p>Host: '+(Enc $TargetServer)+' | Generated: '+(Enc (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))+' | Named SQL instances only</p></header>'
$html+=Section '01 | Host health' $hostRows
$html+=Section '02 | Storage capacity' $disks
$html+=Section '03 | Named instances and service status' $instances
$html+=Section 'SQL engine and agent services' $services
$html+=PerInstance '04 | Database inventory' $dbs
$html+=PerInstance '05 | Full backup status' $backups
$html+=PerInstance '06 | SQL Agent jobs' $jobs
$html+=PerInstance '07 | TempDB capacity and configuration' $temp
$html+=Section '08 | Oracle GoldenGate status' $ogg
if($oggRaw){$html+='<details><summary>GGSCI raw output and lag diagnostics</summary><pre>'+(Enc $oggRaw)+'</pre></details>'}
$html+=Section 'Collection errors and diagnostics' $errors
$html+='<footer>Read-only. Full backup assessment: PASS under 24h, WARN 24-48h, FAIL 48h or more / missing. Review against approved backup policy. Job metadata and latest job outcome are instance-scoped.</footer></main></body></html>'
[System.IO.File]::WriteAllText($ReportFile,$html,[System.Text.Encoding]::UTF8)
Write-Host "Report: $ReportFile | Named instances: $($instanceIds.Count) | Collection errors: $($errors.Count)"
