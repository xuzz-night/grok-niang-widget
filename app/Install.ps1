param([switch]$CheckOnly)
$ErrorActionPreference='Stop'
$appDir=$PSScriptRoot
$node=Get-Command node -ErrorAction SilentlyContinue
if(!$node){throw '未找到 Node.js（需要 >= 20）。请先安装 node 后再试。'}
$nodePath=$node.Source
$versionOutput=& $nodePath -v
if($versionOutput -notmatch '^v(\d+)\.'){throw "无法识别 Node 版本: $versionOutput"}
$major=[int]$Matches[1]
if($major -lt 20){throw "Node.js 版本过低（当前 $versionOutput），请升级到 20+"}

$dataDir=Join-Path $env:LOCALAPPDATA 'GrokNiangUsage\state'
$startupDir=[Environment]::GetFolderPath('Startup')
$startupShortcut=Join-Path $startupDir 'Grok娘额度.lnk'
$launchVbs=Join-Path $appDir 'launch.vbs'

if($CheckOnly){
  @{ok=$true;appDir=$appDir;dataDir=$dataDir;node=$nodePath;startupShortcut=$startupShortcut;nodeVersion=$versionOutput}|ConvertTo-Json
  return
}

$null=New-Item -ItemType Directory -Path $dataDir -Force
$config=[ordered]@{
  version='1.1.0'
  appDir=$appDir
  dataDir=$dataDir
  nodePath=$nodePath
  startupShortcut=$startupShortcut
  installedAt=[DateTimeOffset]::Now.ToString('o')
}
$configPath=Join-Path $appDir 'installation.json'
[IO.File]::WriteAllText($configPath,($config|ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))

# Seed custom quotes from desktop 语录.txt if present.
$sourceQuotes=Join-Path (Split-Path $appDir -Parent) '语录.txt'
$targetQuotes=Join-Path $dataDir 'quotes.txt'
if((Test-Path -LiteralPath $sourceQuotes) -and !(Test-Path -LiteralPath $targetQuotes)){
  Copy-Item -LiteralPath $sourceQuotes -Destination $targetQuotes -Force
}

# launch.vbs must stay ASCII: VBScript breaks on UTF-8 Chinese source.
$vbs=@'
Option Explicit
Dim fso, sh, appDir, ps1, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
appDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = appDir & "\widget.ps1"
If Not fso.FileExists(ps1) Then
  MsgBox "widget.ps1 not found:" & vbCrLf & ps1, vbCritical, "Grok Niang"
  WScript.Quit 1
End If
sh.CurrentDirectory = appDir
cmd = "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """"
sh.Run cmd, 0, False
'@
[IO.File]::WriteAllText($launchVbs,$vbs,[Text.ASCIIEncoding]::new())

$shell=New-Object -ComObject WScript.Shell
$link=$shell.CreateShortcut($startupShortcut)
$link.TargetPath=Join-Path $env:WINDIR 'System32\wscript.exe'
$link.Arguments='"'+$launchVbs+'"'
$link.WorkingDirectory=$appDir
$link.Description='Grok 娘 · Grok Build 周额度挂件'
$link.Save()

# Stop previous instance if any.
Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='node.exe'" -ErrorAction SilentlyContinue |
  Where-Object {
    $_.CommandLine -and (
      ($_.CommandLine -like '*widget.ps1*' -and $_.CommandLine -like '*cursor余额插件*') -or
      ($_.CommandLine -like '*watch.mjs*' -and $_.CommandLine -like '*cursor余额插件*')
    )
  } |
  ForEach-Object { try{Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue}catch{} }

Start-Process -FilePath (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList @('//nologo', $launchVbs) -WorkingDirectory $appDir
Write-Output "Grok 娘 1.1.0 已安装。数据目录: $dataDir"
Write-Output '请优先双击英文名 install.cmd / open.cmd（中文文件名在部分系统上会报找不到路径）。'
Write-Output '用法: 第1次点角色看额度，第2-4次看碎碎念；再点只换表情。停点满2秒后重新从额度开始。'
