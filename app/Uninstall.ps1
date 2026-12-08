$ErrorActionPreference='Stop'
$appDir=$PSScriptRoot
$configPath=Join-Path $appDir 'installation.json'
$dataDir=$null
$startupShortcut=$null
if(Test-Path -LiteralPath $configPath){
  $config=Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
  $dataDir=$config.dataDir
  $startupShortcut=$config.startupShortcut
}

Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='node.exe'" -ErrorAction SilentlyContinue |
  Where-Object {
    $_.CommandLine -and (
      $_.CommandLine -like '*cursor余额插件*widget.ps1*' -or
      $_.CommandLine -like '*GrokNiangUsage*' -or
      ($_.CommandLine -like '*watch.mjs*' -and $_.CommandLine -like '*cursor余额插件*')
    )
  } | ForEach-Object { try{Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue}catch{} }

if($startupShortcut -and (Test-Path -LiteralPath $startupShortcut)){
  Remove-Item -LiteralPath $startupShortcut -Force
}
$fallbackShortcut=Join-Path ([Environment]::GetFolderPath('Startup')) 'Grok娘额度.lnk'
if(Test-Path -LiteralPath $fallbackShortcut){Remove-Item -LiteralPath $fallbackShortcut -Force}

Write-Output 'Grok 娘挂件已停用。'
if($dataDir){Write-Output "个人数据仍保留在: $dataDir"}
