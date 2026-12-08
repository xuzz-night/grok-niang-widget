param([switch]$CheckOnly,[string]$AppDir=$PSScriptRoot)
$ErrorActionPreference='Stop'
$script:appDir=$AppDir
$script:configPath=Join-Path $script:appDir 'installation.json'
if(!(Test-Path -LiteralPath $script:configPath)){throw '请先运行 install.cmd'}
$script:config=Get-Content -LiteralPath $script:configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$script:dataDir=$script:config.dataDir
$script:nodePath=if($script:config.nodePath){[string]$script:config.nodePath}else{'node'}
$null=New-Item -ItemType Directory -Path $script:dataDir -Force

Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms,System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class GrokNiangNative {
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr context);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
}
'@
Add-Type -TypeDefinition @'
using System;
using System.Windows;
using System.Windows.Media.Animation;
public sealed class GrokBezierEase:EasingFunctionBase {
  public double X1=0.25,Y1=0.1,X2=0.25,Y2=1;
  static double Curve(double t,double a,double b){double u=1-t;return 3*u*u*t*a+3*u*t*t*b+t*t*t;}
  protected override double EaseInCore(double time){
    double low=0,high=1,t=time;
    for(int i=0;i<20;i++){t=(low+high)/2;if(Curve(t,X1,X2)<time)low=t;else high=t;}
    return Curve(t,Y1,Y2);
  }
  protected override Freezable CreateInstanceCore(){return new GrokBezierEase{X1=X1,Y1=Y1,X2=X2,Y2=Y2};}
}
'@ -ReferencedAssemblies ([Windows.Media.Animation.EasingFunctionBase].Assembly.Location),([Windows.Freezable].Assembly.Location)

try{[GrokNiangNative]::SetProcessDpiAwarenessContext([IntPtr](-4))|Out-Null}catch{}

$script:window=[Windows.Markup.XamlReader]::Parse((Get-Content -LiteralPath (Join-Path $script:appDir 'widget.xaml') -Raw -Encoding UTF8))
$script:designWidth=[double]$script:window.FindName('AnimationStage').Width
$script:designHeight=[double]$script:window.FindName('AnimationStage').Height
$script:ui=@{}
foreach($name in @('Root','Bubble','BubbleShape','BubbleScale','Tail','TailNear','BubbleContent','QuotaText','QuotePanel','QuoteText','Girl','Pose','PoseMirror','PosePress','PressScale','Header','Refresh','RefreshBat','RefreshHint','RemainText','MeterTrack','RemainBar','ResetText','StatusText','ReconnectBtn','PageText','EffectsLayer','BubbleGrok','BubbleAxe')){
  $script:ui[$name]=$script:window.FindName($name)
}
$script:reconnecting=$false
$script:mirrored=$false
# Design-space layouts: right-side (default) vs left-side mirror.
$script:layoutRight=@{
  PoseLeft=204.0; PoseTop=168.0
  BubbleLeft=42.0; BubbleTop=48.0
  TailLeft=186.0; TailNearLeft=208.0
  RefreshLeft=23.0; ContentLeft=40.0
  AxeLeft=-18.0; GrokLeft=206.0
  BubbleOriginX=0.88
}
$script:layoutLeft=@{
  PoseLeft=46.0; PoseTop=168.0
  BubbleLeft=132.0; BubbleTop=48.0
  TailLeft=66.0; TailNearLeft=54.0
  RefreshLeft=23.0; ContentLeft=48.0
  AxeLeft=-18.0; GrokLeft=206.0
  BubbleOriginX=0.12
}
$script:random=New-Object System.Random
$script:expressions=@()
$script:expressionId=$null
$script:expressionBitmaps=@{}
$script:effectBitmaps=@{}
$script:quotes=@()
$script:lastQuote=$null
$script:status=$null
$script:collapsed=$true
$script:bubbleMode='quota'
$script:bubbleClickCount=0
$script:rapidClickCount=0
$script:impatientThreshold=$null
$script:scale=1.0
$script:topmost=$true
$script:soundOn=$true
$script:soundVolume=0.72
$script:idleAnimSeconds=30
$script:idleAnim=$null
$script:desktopLeft=$null
$script:desktopTop=$null
$script:closeTimer=$null
$script:worker=$null
$script:bubblePointerOver=$false
$script:bubbleIdleSeconds=2
$script:drag=$null
$script:dragMoved=$false
$script:bitmap=$null
$script:alphaPixels=$null
$script:alphaStride=0
$script:mediaPlayers=@{}
$script:soundCursor=@{}

$settingsFile=Join-Path $script:dataDir 'settings.json'
function Write-JsonFile([string]$File,$Value){
  $temp=$File+'.tmp'
  [IO.File]::WriteAllText($temp,($Value|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
  if([IO.File]::Exists($File)){[IO.File]::Replace($temp,$File,($File+'.bak'),$true)}else{[IO.File]::Move($temp,$File)}
}
function Save-Settings {
  Write-JsonFile $settingsFile @{
    scale=$script:scale; topmost=$script:topmost; soundOn=$script:soundOn
    soundVolume=$script:soundVolume; idleAnimSeconds=$script:idleAnimSeconds
    desktopLeft=$script:desktopLeft; desktopTop=$script:desktopTop
    expressionId=$script:expressionId; collapsed=$script:collapsed
  }
}
try{
  $settings=Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
  if($null-ne $settings.scale){try{$v=[double]$settings.scale;if($v-ge 0.6 -and $v-le 2.5){$script:scale=$v}}catch{}}
  if($null-ne $settings.topmost){$script:topmost=[bool]$settings.topmost}
  if($null-ne $settings.soundOn){$script:soundOn=[bool]$settings.soundOn}
  if($null-ne $settings.soundVolume){try{$v=[double]$settings.soundVolume;if($v-ge 0 -and $v-le 1){$script:soundVolume=$v}}catch{}}
  if($null-ne $settings.idleAnimSeconds){try{$v=[int]$settings.idleAnimSeconds;if($v -eq 0 -or ($v -ge 5 -and $v -le 600)){$script:idleAnimSeconds=$v}}catch{}}
  if($null-ne $settings.desktopLeft){try{$script:desktopLeft=[double]$settings.desktopLeft}catch{}}
  if($null-ne $settings.desktopTop){try{$script:desktopTop=[double]$settings.desktopTop}catch{}}
  if($settings.expressionId -is [string]){$script:expressionId=$settings.expressionId}
}catch{}

function Set-AnimatedValue($target,$property,[double]$value){
  $target.BeginAnimation($property,$null);$target.SetValue($property,$value)
}
function Animate-Value($target,$property,[double]$to,[int]$duration,[int]$delay=0,[bool]$rebound=$false){
  $from=[double]$target.GetValue($property)
  $target.BeginAnimation($property,$null);$target.SetValue($property,$from)
  $animation=New-Object Windows.Media.Animation.DoubleAnimation
  $animation.From=$from;$animation.To=$to
  $animation.Duration=[Windows.Duration]::new([TimeSpan]::FromMilliseconds($duration))
  $animation.BeginTime=[TimeSpan]::FromMilliseconds($delay)
  $ease=New-Object GrokBezierEase
  if($rebound){$ease.X1=0.34;$ease.Y1=1.56;$ease.X2=0.64;$ease.Y2=1}
  $ease.EasingMode=[Windows.Media.Animation.EasingMode]::EaseOut
  $animation.EasingFunction=$ease
  $target.BeginAnimation($property,$animation)
}
function Get-ClampedVolume([double]$Volume=[double]::NaN){
  $raw=if([double]::IsNaN($Volume)){[double]$script:soundVolume}else{$Volume}
  if([double]::IsNaN($raw) -or [double]::IsInfinity($raw)){$raw=0.72}
  return [Math]::Min(1.0,[Math]::Max(0.0,$raw))
}
function Apply-SoundVolume {
  try{
    $vol=Get-ClampedVolume
    $script:soundVolume=$vol
    foreach($slot in @($script:mediaPlayers.Keys)){
      foreach($player in @($script:mediaPlayers[$slot])){
        try{$player.Volume=$vol}catch{}
      }
    }
  }catch{}
}
function Ensure-SlotSound([string]$Slot){
  if($script:mediaPlayers.ContainsKey($Slot)){return $true}
  $file=Join-Path $script:appDir ("assets\{0}.wav" -f $Slot)
  if(!(Test-Path -LiteralPath $file)){return $false}
  $uri=[Uri]::new((Resolve-Path -LiteralPath $file).Path)
  # Pool several pre-opened players so rapid clicks never re-Open the same instance.
  $vol=Get-ClampedVolume
  $pool=New-Object 'System.Collections.Generic.List[object]'
  for($i=0;$i -lt 4;$i++){
    $player=New-Object Windows.Media.MediaPlayer
    $player.Volume=$vol
    $player.Open($uri)
    [void]$pool.Add($player)
  }
  $script:mediaPlayers[$Slot]=$pool
  $script:soundCursor[$Slot]=0
  return $true
}
function Play-SlotSound([string]$Slot){
  if(-not $script:soundOn){return}
  if((Get-ClampedVolume) -le 0){return}
  if(-not (Ensure-SlotSound $Slot)){return}
  try{
    $pool=$script:mediaPlayers[$Slot]
    $idx=[int]$script:soundCursor[$Slot] % $pool.Count
    $script:soundCursor[$Slot]=$idx+1
    $player=$pool[$idx]
    $player.Volume=Get-ClampedVolume
    $player.Stop()
    $player.Position=[TimeSpan]::Zero
    $player.Play()
  }catch{
    # Recover a dead player by recreating the whole pool once.
    try{
      foreach($p in @($script:mediaPlayers[$Slot])){try{$p.Stop();$p.Close()}catch{}}
      $script:mediaPlayers.Remove($Slot)
      if(Ensure-SlotSound $Slot){
        $player=$script:mediaPlayers[$Slot][0]
        $player.Volume=Get-ClampedVolume
        $player.Position=[TimeSpan]::Zero
        $player.Play()
      }
    }catch{}
  }
}
function Set-IdleAnimInterval([int]$Seconds){
  try{
    if($Seconds -lt 0){$Seconds=0}
    if($Seconds -gt 0 -and $Seconds -lt 5){$Seconds=5}
    if($Seconds -gt 600){$Seconds=600}
    $script:idleAnimSeconds=$Seconds
    if(-not $script:idleAnim){Save-Settings;return}
    if($Seconds -le 0){
      $script:idleAnim.Stop()
    }else{
      $script:idleAnim.Interval=[TimeSpan]::FromSeconds($Seconds)
      if(-not $script:idleAnim.IsEnabled){$script:idleAnim.Start()}
    }
    Save-Settings
  }catch{}
}
function Animate-Press([bool]$Down){
  if($Down){
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleXProperty) 1
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleYProperty) 1
    Animate-Value $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleXProperty) 1.038 60
    Animate-Value $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleYProperty) 0.90 60
  }else{
    Animate-Value $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 220 0 $true
    Animate-Value $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 220 0 $true
  }
}
function Read-Image([string]$Path){
  $bytes=[IO.File]::ReadAllBytes($Path)
  $ms=New-Object IO.MemoryStream(,$bytes)
  try{
    $decoder=[Windows.Media.Imaging.BitmapDecoder]::Create($ms,[Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,[Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    $converted=[Windows.Media.Imaging.FormatConvertedBitmap]::new($decoder.Frames[0],[Windows.Media.PixelFormats]::Bgra32,$null,0)
    $converted.Freeze(); return $converted
  }finally{$ms.Dispose()}
}
function Get-ExpressionDir { Join-Path $script:appDir 'assets\expressions' }
function Get-ExpressionStamp {
  $dir=Get-ExpressionDir
  if(!(Test-Path -LiteralPath $dir)){return ''}
  $parts=New-Object System.Collections.Generic.List[string]
  $catalog=Join-Path $dir 'expressions.json'
  if(Test-Path -LiteralPath $catalog){
    $item=Get-Item -LiteralPath $catalog
    [void]$parts.Add('json:'+$item.LastWriteTimeUtc.Ticks+':'+$item.Length)
  }
  foreach($file in @(Get-ChildItem -LiteralPath $dir -File -Filter *.png -ErrorAction SilentlyContinue | Sort-Object Name)){
    [void]$parts.Add($file.Name+':'+$file.LastWriteTimeUtc.Ticks+':'+$file.Length)
  }
  return ($parts -join '|')
}
function Load-Expressions {
  $dir=Get-ExpressionDir
  $catalogPath=Join-Path $dir 'expressions.json'
  $catalog=$null
  $defaultId=$null
  if(Test-Path -LiteralPath $catalogPath){
    $catalog=Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if($catalog.defaultId){$defaultId=[string]$catalog.defaultId}
  }
  $rows=@()
  $seen=@{}
  if($catalog){
    foreach($entry in @($catalog.expressions)){
      $file=[string]$entry.file
      $path=Join-Path $dir $file
      if(!(Test-Path -LiteralPath $path)){continue}
      $id=[string]$entry.id
      if(!$id){$id=[IO.Path]::GetFileNameWithoutExtension($file)}
      if($seen.ContainsKey($id)){continue}
      $seen[$id]=$true
      $name=if($entry.name){[string]$entry.name}else{$id}
      $rows += [pscustomobject]@{id=$id;name=$name;path=$path}
    }
  }
  foreach($file in @(Get-ChildItem -LiteralPath $dir -File -Filter *.png -ErrorAction SilentlyContinue | Sort-Object Name)){
    $id=[IO.Path]::GetFileNameWithoutExtension($file.Name)
    if($seen.ContainsKey($id)){continue}
    $seen[$id]=$true
    $rows += [pscustomobject]@{id=$id;name=$id;path=$file.FullName}
  }
  if($rows.Count -eq 0){throw '未找到表情图片'}
  $script:expressions=$rows
  $script:expressionStamp=Get-ExpressionStamp
  if(-not $script:expressionId -or -not ($rows|Where-Object id -eq $script:expressionId)){
    $script:expressionId=$defaultId
    if(-not ($rows|Where-Object id -eq $script:expressionId)){$script:expressionId=$rows[0].id}
  }
}
function Update-ExpressionsIfChanged {
  $stamp=Get-ExpressionStamp
  if($stamp -eq $script:expressionStamp){return}
  $script:expressionBitmaps=@{}
  Load-Expressions
  if($script:ui.Girl -and $script:expressionId){
    try{Set-Expression $script:expressionId -NoSave}catch{}
  }
}
function Get-QuoteFiles {
  @(
    (Join-Path $script:appDir '..\语录.txt'),
    (Join-Path $script:dataDir '语录.txt'),
    (Join-Path $script:dataDir 'quotes.txt')
  )
}
function Load-Quotes {
  $rows=New-Object 'System.Collections.Generic.List[string]'; $seen=@{}
  function Add-Quote([string]$Text){
    $t=$Text.Trim(); if(!$t -or $t.Length -gt 200 -or $seen.ContainsKey($t)){return}
    if($t.StartsWith('#')){return}
    $seen[$t]=$true; $rows.Add($t)
  }
  $json=Get-Content -LiteralPath (Join-Path $script:appDir 'assets\quotes.json') -Raw -Encoding UTF8 | ConvertFrom-Json
  foreach($q in @($json.quotes)){
    if($q -is [string]){Add-Quote $q}
    elseif($q.text){Add-Quote ([string]$q.text)}
  }
  if(-not $script:quoteFileStamps){$script:quoteFileStamps=@{}}
  foreach($txt in Get-QuoteFiles){
    if(!(Test-Path -LiteralPath $txt)){
      $script:quoteFileStamps[$txt]=0L
      continue
    }
    $script:quoteFileStamps[$txt]=(Get-Item -LiteralPath $txt).LastWriteTimeUtc.Ticks
    foreach($line in Get-Content -LiteralPath $txt -Encoding UTF8){ Add-Quote $line }
  }
  if($rows.Count -eq 0){$rows.Add('已找到篇')}
  $script:quotes=@($rows)
}
function Update-QuotesIfChanged {
  if(-not $script:quoteFileStamps){$script:quoteFileStamps=@{}}
  foreach($txt in Get-QuoteFiles){
    $ticks=0L
    if(Test-Path -LiteralPath $txt){
      try{$ticks=(Get-Item -LiteralPath $txt).LastWriteTimeUtc.Ticks}catch{$ticks=0L}
    }
    $prev=0L
    if($script:quoteFileStamps.ContainsKey($txt)){$prev=[int64]$script:quoteFileStamps[$txt]}
    if($ticks -ne $prev){Load-Quotes;return}
  }
}
function Load-BubbleBadges {
  $grokPath=Join-Path $script:appDir 'assets\ui\grok-hole.png'
  $axePath=Join-Path $script:appDir 'assets\effects\axe.png'
  $batPath=Join-Path $script:appDir 'assets\ui\refresh-bat.png'
  if($script:ui.BubbleGrok -and (Test-Path -LiteralPath $grokPath)){
    $script:ui.BubbleGrok.Source=Read-Image $grokPath
  }
  if($script:ui.BubbleAxe -and (Test-Path -LiteralPath $axePath)){
    $script:ui.BubbleAxe.Source=Read-Image $axePath
  }
  if($script:ui.RefreshBat -and (Test-Path -LiteralPath $batPath)){
    $script:ui.RefreshBat.Source=Read-Image $batPath
  }
}
function Set-Expression([string]$Id,[switch]$NoSave){
  $entry=$script:expressions | Where-Object id -eq $Id | Select-Object -First 1
  if(!$entry){throw "表情不存在: $Id"}
  if(-not $script:expressionBitmaps.ContainsKey($Id)){$script:expressionBitmaps[$Id]=Read-Image $entry.path}
  $image=$script:expressionBitmaps[$Id]
  $stride=$image.PixelWidth*4
  $pixels=New-Object byte[] ($stride*$image.PixelHeight)
  $image.CopyPixels($pixels,$stride,0)
  $script:bitmap=$image; $script:alphaStride=$stride; $script:alphaPixels=$pixels
  $script:expressionId=$Id; $script:ui.Girl.Source=$image
  if(!$NoSave){Save-Settings}
}
function Switch-RandomExpression {
  $candidates=@($script:expressions | Where-Object {$_.id -ne $script:expressionId})
  if($candidates.Count -eq 0){$candidates=@($script:expressions)}
  Set-Expression $candidates[$script:random.Next($candidates.Count)].id
}
function Get-RandomQuote {
  $candidates=@($script:quotes | Where-Object {$_ -ne $script:lastQuote})
  if($candidates.Count -eq 0){$candidates=@($script:quotes)}
  $pick=$candidates[$script:random.Next($candidates.Count)]
  $script:lastQuote=$pick; return $pick
}
function Test-OpaqueHit([double]$X,[double]$Y){
  if(!$script:bitmap -or !$script:alphaPixels){return $true}
  $aw=[double]$script:ui.Girl.ActualWidth; $ah=[double]$script:ui.Girl.ActualHeight
  if($aw -lt 1 -or $ah -lt 1){return $true}
  $ix=[int]([Math]::Floor($X*$script:bitmap.PixelWidth/$aw))
  $iy=[int]([Math]::Floor($Y*$script:bitmap.PixelHeight/$ah))
  if($ix -lt 0 -or $iy -lt 0 -or $ix -ge $script:bitmap.PixelWidth -or $iy -ge $script:bitmap.PixelHeight){return $true}
  return $script:alphaPixels[($iy*$script:alphaStride)+($ix*4)+3] -gt 8
}
function Format-Reset([long]$UnixSeconds){
  if($UnixSeconds -le 0){return '重置时间未知'}
  $reset=[DateTimeOffset]::FromUnixTimeSeconds($UnixSeconds).ToLocalTime()
  $span=$reset-[DateTimeOffset]::Now
  if($span.TotalSeconds -le 0){return '即将重置'}
  $days=[int][Math]::Floor($span.TotalDays)
  $hours=[int][Math]::Floor($span.TotalHours%24)
  if($days -gt 0){return "距重置还有 ${days}天${hours}时"}
  if($span.TotalHours -ge 1){return ("距重置还有 {0}时" -f [int][Math]::Floor($span.TotalHours))}
  return ("距重置还有 {0}分" -f [Math]::Max(1,[int][Math]::Floor($span.TotalMinutes)))
}
function Apply-QuotaUi {
  $grok=if($script:status){$script:status.grok}else{$null}
  $ok=[bool]($grok -and $grok.ok)
  $remaining=if($grok -and $null -ne $grok.remainingPercent){[double]$grok.remainingPercent}else{$null}
  $errorText=if($grok -and $grok.error){[string]$grok.error}
    elseif($script:status -and $script:status.error){[string]$script:status.error}
    else{$null}
  $hasError=(-not $ok) -and ($errorText -or ($null -eq $remaining -and $script:status))
  $script:ui.Header.Text='Grok 额度'
  $script:ui.PageText.Text='1 / 2'
  if($null -ne $remaining){
    $script:ui.RemainText.Text=('{0:0.#}' -f $remaining)+'%'
    $script:ui.RemainBar.Width=[Math]::Max(0.0,[Math]::Min(156.0,156.0*$remaining/100.0))
    $showMeter=$true
  }else{
    $script:ui.RemainText.Text='—'
    $script:ui.RemainBar.Width=0
    # Error-only bubble: hide big dash + meter, keep message + reconnect.
    $showMeter=(-not $hasError)
  }
  $meterVis=if($showMeter){[Windows.Visibility]::Visible}else{[Windows.Visibility]::Collapsed}
  $script:ui.RemainText.Visibility=$meterVis
  $script:ui.MeterTrack.Visibility=$meterVis
  if($ok -and $grok -and $null -ne $grok.resetsAt -and [double]$grok.resetsAt -gt 0){
    $script:ui.ResetText.Text=Format-Reset ([long]$grok.resetsAt)
  }elseif($errorText -and -not $ok){
    $script:ui.ResetText.Text=$errorText
  }else{
    $script:ui.ResetText.Text='等待额度数据'
  }
  if(!$script:status){$script:ui.StatusText.Text='正在读取…'}
  elseif($ok){
    $plan=if($grok.plan){[string]$grok.plan}else{'Grok Build'}
    $at=[DateTimeOffset]::FromUnixTimeMilliseconds([long]$script:status.checkedAt).ToLocalTime().ToString('HH:mm')
    $script:ui.StatusText.Text="$plan · $at 更新"
  }elseif($grok -and $grok.stale -and $null -ne $remaining){
    $script:ui.StatusText.Text='刷新失败，显示上次额度'
  }else{
    $script:ui.StatusText.Text='可点下方重连，或先 grok login'
  }
  if($script:ui.ReconnectBtn){
    $script:ui.ReconnectBtn.Visibility=if($hasError){[Windows.Visibility]::Visible}else{[Windows.Visibility]::Collapsed}
    if(-not $script:reconnecting){$script:ui.ReconnectBtn.IsEnabled=$true}
  }
}
function Test-LocalProxy([int]$Port=10808){
  try{
    $client=New-Object Net.Sockets.TcpClient
    $iar=$client.BeginConnect('127.0.0.1',$Port,$null,$null)
    $ok=$iar.AsyncWaitHandle.WaitOne(180)
    if($ok -and $client.Connected){$client.Close();return $true}
    try{$client.Close()}catch{}
    return $false
  }catch{return $false}
}
function Apply-Scene {
  $quota=($script:bubbleMode -eq 'quota')
  $script:ui.QuotaText.Visibility=if($quota){[Windows.Visibility]::Visible}else{[Windows.Visibility]::Collapsed}
  $script:ui.QuotePanel.Visibility=if($quota){[Windows.Visibility]::Collapsed}else{[Windows.Visibility]::Visible}
  if($quota){Apply-QuotaUi}
}
function Remove-FxNode($node){
  if(-not $node){return}
  try{[void]$script:ui.EffectsLayer.Children.Remove($node)}catch{}
}
function Sweep-FxNodes {
  $layer=$script:ui.EffectsLayer
  if(-not $layer){return}
  $now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $dead=New-Object System.Collections.Generic.List[object]
  foreach($child in @($layer.Children)){
    $meta=$null
    try{$meta=$child.Tag}catch{}
    if(-not $meta -or $null -eq $meta.Expire){continue}
    $expire=[int64]$meta.Expire
    if((-not $meta.Faded) -and $now -ge ($expire-220)){
      $meta.Faded=$true
      try{$child.Tag=$meta}catch{}
      try{
        $child.BeginAnimation([Windows.UIElement]::OpacityProperty,$null)
        $fade=New-Object Windows.Media.Animation.DoubleAnimation
        $fade.From=[double]$child.Opacity
        $fade.To=0.0
        $fade.Duration=[Windows.Duration]::new([TimeSpan]::FromMilliseconds(200))
        $child.BeginAnimation([Windows.UIElement]::OpacityProperty,$fade)
      }catch{
        try{$child.Opacity=0}catch{}
      }
    }
    if($now -ge $expire){[void]$dead.Add($child)}
  }
  foreach($node in $dead){Remove-FxNode $node}
}
function Schedule-FxRemove($node,[int]$DelayMs){
  $expire=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()+$DelayMs
  $node.Tag=[pscustomobject]@{Expire=$expire;Faded=$false}
}
function Get-PoseScale {
  $sx=1.0; $sy=1.0
  try{
    if($script:ui.PoseMirror){$sx *= [double]$script:ui.PoseMirror.ScaleX}
    if($script:ui.PosePress){
      $sx *= [double]$script:ui.PosePress.ScaleX
      $sy *= [double]$script:ui.PosePress.ScaleY
    }
    if([Math]::Abs($sx) -lt 0.01){$sx=1}
    if([Math]::Abs($sy) -lt 0.01){$sy=1}
  }catch{}
  @{X=$sx;Y=$sy}
}
function Get-PoseLocalPoint([double]$LocalXRatio,[double]$LocalYRatio){
  # Design-space point on Pose; EffectsLayer shares Root coords (Viewbox scales the window).
  # Pose scales from origin (0.5, 1) — map local ratios through that transform.
  $pose=$script:ui.Pose
  $px=[double][Windows.Controls.Canvas]::GetLeft($pose)
  $py=[double][Windows.Controls.Canvas]::GetTop($pose)
  $pw=[double]$pose.Width
  $ph=[double]$pose.Height
  if($pw -le 0){$pw=200}
  if($ph -le 0){$ph=200}
  $scale=Get-PoseScale
  $localX=$pw*$LocalXRatio
  $localY=$ph*$LocalYRatio
  $ox=$pw*0.5
  $oy=$ph*1.0
  @{
    X=($px + $ox + ($localX-$ox)*$scale.X)
    Y=($py + $oy + ($localY-$oy)*$scale.Y)
  }
}
function Get-HeadFxPoint {
  Get-PoseLocalPoint (0.30+$script:random.NextDouble()*0.40) (0.02+$script:random.NextDouble()*0.20)
}
function Get-HeadCenterPoint {
  Get-PoseLocalPoint 0.50 0.18
}
function Apply-MirrorLayout([bool]$Mirror){
  $L=if($Mirror){$script:layoutLeft}else{$script:layoutRight}
  [Windows.Controls.Canvas]::SetLeft($script:ui.Pose,[double]$L.PoseLeft)
  [Windows.Controls.Canvas]::SetTop($script:ui.Pose,[double]$L.PoseTop)
  [Windows.Controls.Canvas]::SetLeft($script:ui.Bubble,[double]$L.BubbleLeft)
  [Windows.Controls.Canvas]::SetTop($script:ui.Bubble,[double]$L.BubbleTop)
  [Windows.Controls.Canvas]::SetLeft($script:ui.Tail,[double]$L.TailLeft)
  [Windows.Controls.Canvas]::SetLeft($script:ui.TailNear,[double]$L.TailNearLeft)
  if($script:ui.Refresh){[Windows.Controls.Canvas]::SetLeft($script:ui.Refresh,[double]$L.RefreshLeft)}
  if($script:ui.BubbleContent){[Windows.Controls.Canvas]::SetLeft($script:ui.BubbleContent,[double]$L.ContentLeft)}
  if($script:ui.BubbleGrok){[Windows.Controls.Canvas]::SetLeft($script:ui.BubbleGrok,[double]$L.GrokLeft)}
  if($script:ui.BubbleAxe){[Windows.Controls.Canvas]::SetLeft($script:ui.BubbleAxe,[double]$L.AxeLeft)}
  if($script:ui.PoseMirror){$script:ui.PoseMirror.ScaleX=if($Mirror){-1.0}else{1.0}}
  $script:ui.Bubble.RenderTransformOrigin=[Windows.Point]::new([double]$L.BubbleOriginX,1.0)
  $script:mirrored=$Mirror
}
function Update-SideLayout {
  $w=[double]$script:window.Width
  $h=[double]$script:window.Height
  if($w -le 0){$w=$script:designWidth*$script:scale}
  if($h -le 0){$h=$script:designHeight*$script:scale}
  $cx=$script:window.Left + $w*0.5
  $cy=$script:window.Top + $h*0.5
  $area=Get-WorkAreaDip $cx $cy
  $mid=($area.Left+$area.Right)*0.5
  $mirror=($cx -lt $mid)
  if($script:mirrored -eq $mirror){return}
  Apply-MirrorLayout $mirror
}
function Get-HeartToneColor([double]$T){
  $t=[Math]::Min(1.0,[Math]::Max(0.0,$T))
  # Red -> hot pink continuum
  $r=[byte][Math]::Round(220+((255-220)*$t))
  $g=[byte][Math]::Round(38+((105-38)*$t))
  $b=[byte][Math]::Round(48+((180-48)*$t))
  return [Windows.Media.Color]::FromRgb($r,$g,$b)
}
function Get-RandomHeartBrush {
  $t=$script:random.NextDouble()
  $c1=Get-HeartToneColor $t
  $c2=Get-HeartToneColor ([Math]::Min(1.0,$t+0.16+$script:random.NextDouble()*0.22))
  $brush=New-Object Windows.Media.LinearGradientBrush
  $brush.StartPoint=[Windows.Point]::new(0.15,0.05)
  $brush.EndPoint=[Windows.Point]::new(0.9,0.95)
  [void]$brush.GradientStops.Add((New-Object Windows.Media.GradientStop ($c1,0.0)))
  [void]$brush.GradientStops.Add((New-Object Windows.Media.GradientStop ($c2,1.0)))
  return $brush
}
function Spawn-Heart {
  $pt=Get-HeadFxPoint
  $heart=New-Object Windows.Controls.TextBlock
  $heart.Text='♥'
  $heart.FontSize=(22+$script:random.Next(0,8))
  $heart.Foreground=(Get-RandomHeartBrush)
  $heart.IsHitTestVisible=$false
  $left=$pt.X - 13
  $top=$pt.Y - 13
  [Windows.Controls.Canvas]::SetLeft($heart,$left)
  [Windows.Controls.Canvas]::SetTop($heart,$top)
  $heart.Opacity=0.2
  $tt=New-Object Windows.Media.TranslateTransform; $heart.RenderTransform=$tt
  Schedule-FxRemove $heart 1100
  [void]$script:ui.EffectsLayer.Children.Add($heart)
  Animate-Value $heart ([Windows.UIElement]::OpacityProperty) 1 160
  Animate-Value $tt ([Windows.Media.TranslateTransform]::YProperty) (-35 - $script:random.Next(0,25)) 1000
  Animate-Value $tt ([Windows.Media.TranslateTransform]::XProperty) (($script:random.NextDouble()-0.5)*28) 1000
}
function Spawn-EffectImage([string]$Name){
  $path=Join-Path $script:appDir ("assets\effects\{0}.png" -f $Name)
  if(!(Test-Path -LiteralPath $path)){return}
  if(-not $script:effectBitmaps.ContainsKey($Name)){$script:effectBitmaps[$Name]=Read-Image $path}
  $pt=Get-HeadFxPoint
  $size=if($Name -eq 'bat'){48}elseif($Name -eq 'steam'){40}else{56}
  $img=New-Object Windows.Controls.Image
  $img.Source=$script:effectBitmaps[$Name]
  $img.Width=$size; $img.Height=$size
  $img.Stretch=[Windows.Media.Stretch]::Uniform
  $img.IsHitTestVisible=$false
  [Windows.Controls.Canvas]::SetLeft($img,($pt.X - $size*0.5))
  [Windows.Controls.Canvas]::SetTop($img,($pt.Y - $size*0.5))
  $tt=New-Object Windows.Media.TranslateTransform; $img.RenderTransform=$tt; $img.Opacity=0.2
  Schedule-FxRemove $img 1100
  [void]$script:ui.EffectsLayer.Children.Add($img)
  Animate-Value $img ([Windows.UIElement]::OpacityProperty) 1 150
  Animate-Value $tt ([Windows.Media.TranslateTransform]::YProperty) (-30-$script:random.Next(0,20)) 1000
  Animate-Value $tt ([Windows.Media.TranslateTransform]::XProperty) (($script:random.NextDouble()-0.5)*36) 1000
}
function Spawn-SteamPuff([double]$AngleRad,[double]$Distance,$Origin){
  $path=Join-Path $script:appDir 'assets\effects\steam.png'
  if(!(Test-Path -LiteralPath $path)){return}
  if(-not $script:effectBitmaps.ContainsKey('steam')){$script:effectBitmaps['steam']=Read-Image $path}
  $pt=if($Origin){$Origin}else{Get-HeadFxPoint}
  $size=30+$script:random.Next(0,10)
  $img=New-Object Windows.Controls.Image
  $img.Source=$script:effectBitmaps['steam']
  $img.Width=$size; $img.Height=$size
  $img.Stretch=[Windows.Media.Stretch]::Uniform
  $img.IsHitTestVisible=$false
  $left=$pt.X-$size*0.5
  $top=$pt.Y-$size*0.5
  [Windows.Controls.Canvas]::SetLeft($img,$left)
  [Windows.Controls.Canvas]::SetTop($img,$top)
  $img.Opacity=0.15
  $img.RenderTransformOrigin=[Windows.Point]::new(0.5,0.5)
  # INVARIANT: steam is directional — mushroom leads, motion-line tail trails.
  # Never fly without rotating the sprite onto the same travel vector.
  $dx=[Math]::Cos($AngleRad)*$Distance
  $dy=[Math]::Sin($AngleRad)*$Distance
  $group=New-Object Windows.Media.TransformGroup
  $rot=New-Object Windows.Media.RotateTransform
  # Art default: tail at bottom, mushroom on top (= local up). Map local-up -> (dx,dy).
  $rot.Angle=(([Math]::Atan2($dy,$dx)*180.0/[Math]::PI)+90.0)
  $tt=New-Object Windows.Media.TranslateTransform
  [void]$group.Children.Add($rot)
  [void]$group.Children.Add($tt)
  $img.RenderTransform=$group
  Schedule-FxRemove $img 560
  [void]$script:ui.EffectsLayer.Children.Add($img)
  Animate-Value $img ([Windows.UIElement]::OpacityProperty) 1 70
  Animate-Value $tt ([Windows.Media.TranslateTransform]::XProperty) $dx 420
  Animate-Value $tt ([Windows.Media.TranslateTransform]::YProperty) $dy 420
}
function Spawn-ImpatientSteamFx {
  # Radiating burst on a forehead circle: left/right forehead points on the arc,
  # each puff flies outward on that same radial (mushroom-forward, tail behind).
  $center=Get-HeadCenterPoint
  $count=1+$script:random.Next(0,2) # 1-2
  # Forehead arc: left-up -> mid-up -> right-up (screen Y grows downward).
  $fanLeft=(-5.0*[Math]::PI/6.0)  # ~-150deg
  $fanRight=(-1.0*[Math]::PI/6.0) # ~-30deg
  $ringR=16+$script:random.NextDouble()*6  # suitable circle around forehead
  for($i=0;$i -lt $count;$i++){
    if($count -eq 1){
      # Prefer left or right forehead when only one puff.
      if($script:random.NextDouble() -lt 0.5){
        $angle=$fanLeft+(0.10+$script:random.NextDouble()*0.18)*($fanRight-$fanLeft)
      }else{
        $angle=$fanLeft+(0.72+$script:random.NextDouble()*0.18)*($fanRight-$fanLeft)
      }
    }else{
      if($i -eq 0){
        $angle=$fanLeft+(0.08+$script:random.NextDouble()*0.18)*($fanRight-$fanLeft) # left
      }else{
        $angle=$fanLeft+(0.74+$script:random.NextDouble()*0.18)*($fanRight-$fanLeft) # right
      }
    }
    $origin=@{
      X=($center.X+[Math]::Cos($angle)*$ringR)
      Y=($center.Y+[Math]::Sin($angle)*$ringR)
    }
    $dist=24+$script:random.Next(0,18)
    # Same $angle for spawn radius AND flight/facing — keeps vector direction.
    Spawn-SteamPuff $angle $dist $origin
  }
}
function Play-InteractionFx {
  param([switch]$CountRapid)
  if($CountRapid){
    $script:rapidClickCount++
    if(-not $script:impatientThreshold){
      $script:impatientThreshold=9+$script:random.Next(0,3) # ~9-11
    }
    if($script:rapidClickCount -ge [int]$script:impatientThreshold){
      Spawn-ImpatientSteamFx
      return
    }
  }
  Spawn-Heart
  Spawn-Heart
  $delay=New-Object Windows.Threading.DispatcherTimer
  $delay.Interval=[TimeSpan]::FromMilliseconds(95)
  $delay.Add_Tick({
    param($sender,$e)
    if($sender){$sender.Stop()}
    Spawn-Heart
  }.GetNewClosure())
  $delay.Start()
  if($script:random.NextDouble() -lt 0.48){
    $pick=@('bat','sparkle','axe')[$script:random.Next(0,3)]
    Spawn-EffectImage $pick
  }
}
function Restart-BubbleIdleTimer([double]$Seconds=2){
  $script:bubbleIdleSeconds=$Seconds
  if($script:closeTimer){$script:closeTimer.Stop()}
  # Hold the bubble open while the pointer is on it; the countdown starts on leave.
  if($script:bubblePointerOver){$script:closeTimer=$null;return}
  $script:closeTimer=New-Object Windows.Threading.DispatcherTimer
  $script:closeTimer.Interval=[TimeSpan]::FromSeconds($Seconds)
  $script:closeTimer.Add_Tick({
    if($script:bubblePointerOver){return}
    if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer=$null}
    $script:bubbleClickCount=0
    $script:rapidClickCount=0
    $script:impatientThreshold=$null
    if(-not $script:collapsed){Hide-Bubble}
  })
  $script:closeTimer.Start()
}
function Show-Bubble([ValidateSet('quota','quote')][string]$Mode){
  if($script:hideTimer){$script:hideTimer.Stop();$script:hideTimer=$null}
  $script:collapsed=$false
  $script:bubbleMode=$Mode
  if($Mode -eq 'quota'){
    $script:bubbleClickCount=1
  }elseif($script:bubbleClickCount -lt 2){
    $script:bubbleClickCount=2
  }
  if($Mode -eq 'quote'){$script:ui.QuoteText.Text=Get-RandomQuote}
  Apply-Scene
  foreach($name in @('Bubble','Tail','TailNear')){
    if($script:ui[$name]){$script:ui[$name].Visibility=[Windows.Visibility]::Visible}
  }
  Set-AnimatedValue $script:ui.Bubble ([Windows.UIElement]::OpacityProperty) 0
  Set-AnimatedValue $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleXProperty) 0.96
  Set-AnimatedValue $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleYProperty) 0.96
  Animate-Value $script:ui.Bubble ([Windows.UIElement]::OpacityProperty) 1 180
  Animate-Value $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleXProperty) 1 180
  Animate-Value $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleYProperty) 1 180
  # Error + reconnect button needs a little more time to click.
  $needReconnect=$false
  if($Mode -eq 'quota'){
    $g=if($script:status){$script:status.grok}else{$null}
    $needReconnect=(-not ($g -and $g.ok))
  }
  $seconds=if($needReconnect){4}else{2}
  Restart-BubbleIdleTimer $seconds
  Save-Settings
}
function Hide-Bubble {
  if($script:collapsed){return}
  if($script:bubblePointerOver){return}
  # Keep closeTimer alive: expression-only clicks still refresh the 2s idle window.
  if($script:hideTimer){$script:hideTimer.Stop();$script:hideTimer=$null}
  Animate-Value $script:ui.Bubble ([Windows.UIElement]::OpacityProperty) 0 160
  Animate-Value $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleXProperty) 0.97 160
  Animate-Value $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleYProperty) 0.97 160
  $script:hideTimer=New-Object Windows.Threading.DispatcherTimer
  $script:hideTimer.Interval=[TimeSpan]::FromMilliseconds(170)
  $script:hideTimer.Add_Tick({
    $t=$args[0]
    $t.Stop()
    if($script:hideTimer -ne $t){return}
    $script:hideTimer=$null
    $script:collapsed=$true
    foreach($name in @('Bubble','Tail','TailNear')){
      if($script:ui[$name]){$script:ui[$name].Visibility=[Windows.Visibility]::Collapsed}
    }
    Save-Settings
  })
  $script:hideTimer.Start()
}
function Complete-ExpressionOnlyClick([switch]$ChangeExpression){
  # 5th+ click: expression only; each click refreshes the 2s idle timer.
  if($ChangeExpression){Switch-RandomExpression}
  if(-not $script:collapsed){Hide-Bubble}
  Restart-BubbleIdleTimer 2
}
function Activate-Character {
  Switch-RandomExpression
  Play-InteractionFx -CountRapid
  if($script:bubbleClickCount -lt 1){
    Request-Refresh
    Show-Bubble 'quota' # sets count=1
  }elseif($script:bubbleClickCount -lt 4){
    $script:bubbleClickCount++
    Show-Bubble 'quote'
  }else{
    $script:bubbleClickCount++
    Complete-ExpressionOnlyClick
  }
}
function Advance-Bubble {
  if($script:collapsed){return}
  Play-SlotSound 'release'
  Play-InteractionFx -CountRapid
  if($script:bubbleClickCount -lt 4){
    $script:bubbleClickCount++
    Show-Bubble 'quote'
  }else{
    $script:bubbleClickCount++
    Complete-ExpressionOnlyClick -ChangeExpression
  }
}
function Read-StatusFile {
  $path=Join-Path $script:dataDir 'status.json'
  if(!(Test-Path -LiteralPath $path)){return $null}
  try{return Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json}catch{return $null}
}
function Request-Refresh {
  $flag=Join-Path $script:dataDir 'refresh.flag'
  [IO.File]::WriteAllText($flag,[DateTimeOffset]::Now.ToUnixTimeMilliseconds().ToString(),[Text.UTF8Encoding]::new($false))
}
function Start-Worker {
  $watch=Join-Path $script:appDir 'runtime\watch.mjs'
  $psi=New-Object Diagnostics.ProcessStartInfo
  $psi.FileName=$script:nodePath
  $psi.Arguments='"'+$watch+'"'
  $psi.WorkingDirectory=$script:appDir
  $psi.UseShellExecute=$false
  $psi.CreateNoWindow=$true
  $psi.RedirectStandardOutput=$true
  $psi.RedirectStandardError=$true
  # Match grok CLI: native fetch often needs explicit proxy env.
  if(Test-LocalProxy 10808){
    try{
      $psi.EnvironmentVariables['HTTP_PROXY']='http://127.0.0.1:10808'
      $psi.EnvironmentVariables['HTTPS_PROXY']='http://127.0.0.1:10808'
    }catch{}
  }
  $script:worker=[Diagnostics.Process]::Start($psi)
}
function Stop-Worker {
  if($script:worker -and !$script:worker.HasExited){try{$script:worker.Kill()}catch{}}
  $script:worker=$null
}
function Reset-ReconnectButton {
  $script:reconnecting=$false
  if($script:ui.ReconnectBtn){
    $script:ui.ReconnectBtn.Content='重连'
    $script:ui.ReconnectBtn.IsEnabled=$true
  }
}
function Complete-ReconnectUi([bool]$Ok){
  Reset-ReconnectButton
  Apply-QuotaUi
  if($Ok){
    if($script:collapsed -or $script:bubbleMode -ne 'quota'){Show-Bubble 'quota'}
    elseif($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Interval=[TimeSpan]::FromSeconds(2);$script:closeTimer.Start()}
  }else{
    if($script:ui.StatusText){$script:ui.StatusText.Text='仍失败，请检查代理或 grok login'}
    if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Interval=[TimeSpan]::FromSeconds(4);$script:closeTimer.Start()}
  }
}
function Invoke-Reconnect {
  $script:reconnecting=$true
  if($script:ui.ReconnectBtn){$script:ui.ReconnectBtn.IsEnabled=$false;$script:ui.ReconnectBtn.Content='重连中'}
  if($script:ui.StatusText){$script:ui.StatusText.Text='正在重连…'}
  if($script:collapsed){Show-Bubble 'quota'}
  elseif($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Interval=[TimeSpan]::FromSeconds(6);$script:closeTimer.Start()}
  try{
    Stop-Worker
    Start-Sleep -Milliseconds 250
    Start-Worker
    Request-Refresh
    if($script:ui.StatusText){$script:ui.StatusText.Text='已重启连接，正在刷新…'}
    $wait=New-Object Windows.Threading.DispatcherTimer
    $wait.Interval=[TimeSpan]::FromMilliseconds(1200)
    $wait.Tag=0
    $wait.Add_Tick({
      param($sender,$e)
      $n=0
      try{$n=[int]$sender.Tag}catch{}
      $n++
      $sender.Tag=$n
      $script:status=Read-StatusFile
      $ok=[bool]($script:status -and $script:status.grok -and $script:status.grok.ok)
      if($ok){
        $sender.Stop()
        Complete-ReconnectUi $true
        return
      }
      if($n -ge 6){
        $sender.Stop()
        Complete-ReconnectUi $false
      }
    })
    $wait.Start()
  }catch{
    Reset-ReconnectButton
    if($script:ui.StatusText){$script:ui.StatusText.Text='重连失败：'+$_.Exception.Message}
  }
}
function Get-WidgetDpiScale {
  try{
    $src=[Windows.PresentationSource]::FromVisual($script:window)
    if($src -and $src.CompositionTarget){return [double]$src.CompositionTarget.TransformToDevice.M11}
  }catch{}
  try{
    $g=[Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $dpi=$g.DpiX; $g.Dispose()
    if($dpi -gt 0){return $dpi/96.0}
  }catch{}
  return 1.0
}
function Get-WorkAreaDip([double]$CenterX,[double]$CenterY){
  $dpi=[Math]::Max(0.5,(Get-WidgetDpiScale))
  $px=[int][Math]::Round($CenterX*$dpi)
  $py=[int][Math]::Round($CenterY*$dpi)
  $screen=[Windows.Forms.Screen]::FromPoint([Drawing.Point]::new($px,$py))
  if(-not $screen){$screen=[Windows.Forms.Screen]::PrimaryScreen}
  $wa=$screen.WorkingArea
  return @{
    Left=[double]($wa.Left/$dpi)
    Top=[double]($wa.Top/$dpi)
    Right=[double]($wa.Right/$dpi)
    Bottom=[double]($wa.Bottom/$dpi)
  }
}
function Fit-WindowPosition([double]$Left,[double]$Top,[bool]$Snap=$false,[double]$SnapPx=32){
  $w=[double]$script:window.Width
  $h=[double]$script:window.Height
  if($w -le 0){$w=$script:designWidth*$script:scale}
  if($h -le 0){$h=$script:designHeight*$script:scale}
  $area=Get-WorkAreaDip ($Left+$w*0.5) ($Top+$h*0.5)
  # Keep the whole window inside the working area (excludes taskbar).
  $maxLeft=[Math]::Max($area.Left,$area.Right-$w)
  $maxTop=[Math]::Max($area.Top,$area.Bottom-$h)
  $left=[Math]::Min([Math]::Max($Left,$area.Left),$maxLeft)
  $top=[Math]::Min([Math]::Max($Top,$area.Top),$maxTop)
  if($Snap){
    $threshold=[Math]::Max(12.0,$SnapPx)
    if(($left-$area.Left) -le $threshold){$left=$area.Left}
    elseif(($area.Right-($left+$w)) -le $threshold){$left=$area.Right-$w}
    if(($top-$area.Top) -le $threshold){$top=$area.Top}
    elseif(($area.Bottom-($top+$h)) -le $threshold){$top=$area.Bottom-$h}
  }
  return @{Left=$left;Top=$top}
}
function Apply-WindowPosition([double]$Left,[double]$Top,[bool]$Snap=$false){
  $fit=Fit-WindowPosition $Left $Top $Snap
  $script:window.Left=$fit.Left
  $script:window.Top=$fit.Top
  $script:desktopLeft=$fit.Left
  $script:desktopTop=$fit.Top
  Update-SideLayout
  return $fit
}
function Place-Window {
  $w=$script:designWidth*$script:scale
  $h=$script:designHeight*$script:scale
  $script:window.Width=$w
  $script:window.Height=$h
  $primary=Get-WorkAreaDip 0 0
  if($null -eq $script:desktopLeft -or $null -eq $script:desktopTop){
    $script:desktopLeft=$primary.Right-$w-18
    $script:desktopTop=$primary.Bottom-$h-18
  }
  [void](Apply-WindowPosition $script:desktopLeft $script:desktopTop $true)
  $script:window.Topmost=$script:topmost
  Update-SideLayout
}
. ([ScriptBlock]::Create([IO.File]::ReadAllText((Join-Path $script:appDir 'runtime\ui-settings.ps1'),[Text.Encoding]::UTF8)))

Load-Expressions
Load-Quotes
Load-BubbleBadges
Set-Expression $script:expressionId -NoSave
Initialize-WidgetSettingsMenu
Place-Window

if($CheckOnly){
  Write-Output (@{ok=$true;expressions=$script:expressions.Count;quotes=$script:quotes.Count;expressionId=$script:expressionId}|ConvertTo-Json -Compress)
  return
}

Start-Worker
$script:status=Read-StatusFile
Apply-QuotaUi

$poll=New-Object Windows.Threading.DispatcherTimer
$poll.Interval=[TimeSpan]::FromMilliseconds(900)
$poll.Add_Tick({
  $next=Read-StatusFile
  if($next){
    $script:status=$next
    if(!$script:collapsed -and $script:bubbleMode -eq 'quota'){Apply-QuotaUi}
  }
})
$poll.Start()
$quoteWatch=New-Object Windows.Threading.DispatcherTimer
$quoteWatch.Interval=[TimeSpan]::FromMilliseconds(1500)
$quoteWatch.Add_Tick({
  try{Update-QuotesIfChanged}catch{}
  try{Update-ExpressionsIfChanged}catch{}
})
$quoteWatch.Start()
$fxPoll=New-Object Windows.Threading.DispatcherTimer
$fxPoll.Interval=[TimeSpan]::FromMilliseconds(100)
$fxPoll.Add_Tick({ Sweep-FxNodes })
$fxPoll.Start()

# Idle life: auto switch expression + play hearts/FX (skip while dragging).
$script:idleAnim=New-Object Windows.Threading.DispatcherTimer
$script:idleAnim.Add_Tick({
  if($script:drag){return}
  if($script:idleAnimSeconds -le 0){return}
  try{
    Switch-RandomExpression
    Play-InteractionFx
  }catch{}
})
if($script:idleAnimSeconds -gt 0){
  $script:idleAnim.Interval=[TimeSpan]::FromSeconds($script:idleAnimSeconds)
  $script:idleAnim.Start()
}

$script:ui.Girl.IsHitTestVisible=$true
$script:ui.Refresh.Add_Click({
  Request-Refresh
  if($script:collapsed){Show-Bubble 'quota'} else {Apply-QuotaUi}
  Play-SlotSound 'release'
})
$script:ui.Refresh.Add_MouseEnter({
  if($script:ui.RefreshHint){$script:ui.RefreshHint.Visibility=[Windows.Visibility]::Visible}
})
$script:ui.Refresh.Add_MouseLeave({
  if($script:ui.RefreshHint){$script:ui.RefreshHint.Visibility=[Windows.Visibility]::Collapsed}
})
if($script:ui.ReconnectBtn){
  $script:ui.ReconnectBtn.Add_Click({
    Play-SlotSound 'release'
    Invoke-Reconnect
  })
}
$script:ui.Bubble.Add_MouseEnter({
  $script:bubblePointerOver=$true
  if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer=$null}
  if($script:hideTimer){
    $script:hideTimer.Stop();$script:hideTimer=$null
    $script:collapsed=$false
    foreach($name in @('Bubble','Tail','TailNear')){
      if($script:ui[$name]){$script:ui[$name].Visibility=[Windows.Visibility]::Visible}
    }
    Set-AnimatedValue $script:ui.Bubble ([Windows.UIElement]::OpacityProperty) 1
    Set-AnimatedValue $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleXProperty) 1
    Set-AnimatedValue $script:ui.BubbleScale ([Windows.Media.ScaleTransform]::ScaleYProperty) 1
  }
})
$script:ui.Bubble.Add_MouseLeave({
  $script:bubblePointerOver=$false
  if(-not $script:collapsed){Restart-BubbleIdleTimer $script:bubbleIdleSeconds}
})
$script:ui.Bubble.Add_MouseLeftButtonUp({
  param($sender,$e)
  if(-not $e){$e=$args[1]}
  if($e -and $e.OriginalSource -is [Windows.Controls.Button]){return}
  Advance-Bubble
  if($e){$e.Handled=$true}
})

function Get-ScreenCursor {
  $p=New-Object GrokNiangNative+POINT
  [void][GrokNiangNative]::GetCursorPos([ref]$p)
  return $p
}
$script:releasingCapture=$false
$onGirlDown={
  param($sender,$e)
  if(-not $e){$e=$args[1]}
  if(-not $e){return}
  $pos=$e.GetPosition($script:ui.Girl)
  if(-not (Test-OpaqueHit $pos.X $pos.Y)){return}
  $cursor=Get-ScreenCursor
  $script:drag=@{
    screenX=[int]$cursor.X
    screenY=[int]$cursor.Y
    left=[double]$script:window.Left
    top=[double]$script:window.Top
    dpi=(Get-WidgetDpiScale)
  }
  $script:dragMoved=$false
  [void]$script:ui.Girl.CaptureMouse()
  Animate-Press $true
  Play-SlotSound 'press'
  $e.Handled=$true
}
$onGirlMove={
  param($sender,$e)
  if(-not $e){$e=$args[1]}
  if(-not $script:drag){return}
  $cursor=Get-ScreenCursor
  $dpi=[Math]::Max(0.5,[double]$script:drag.dpi)
  $dx=($cursor.X-$script:drag.screenX)/$dpi
  $dy=($cursor.Y-$script:drag.screenY)/$dpi
  # Slightly looser threshold so tiny hand shake doesn't become a drag.
  if((-not $script:dragMoved) -and (([Math]::Abs($dx)+[Math]::Abs($dy)) -lt 8)){
    if($e){$e.Handled=$true}
    return
  }
  if(-not $script:dragMoved){
    $script:dragMoved=$true
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleXProperty) 1
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleYProperty) 1
  }
  # Clamp + magnetic snap while dragging so it never leaves the working area.
  [void](Apply-WindowPosition ($script:drag.left+$dx) ($script:drag.top+$dy) $true)
  if($e){$e.Handled=$true}
}
$onGirlUp={
  param($sender,$e)
  if(-not $e){$e=$args[1]}
  $hadDrag=[bool]$script:drag
  $moved=[bool]$script:dragMoved
  $script:releasingCapture=$true
  try{
    if($script:ui.Girl.IsMouseCaptured){$script:ui.Girl.ReleaseMouseCapture()}
  }finally{
    $script:releasingCapture=$false
  }
  if(-not $moved){Animate-Press $false} else {
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleXProperty) 1
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleYProperty) 1
  }
  Play-SlotSound 'release'
  if($hadDrag){
    if($moved){
      [void](Apply-WindowPosition $script:window.Left $script:window.Top $true)
      Save-Settings
    }else{
      try{Activate-Character}catch{
        try{[IO.File]::WriteAllText((Join-Path $script:dataDir 'click-error.txt'),$_.Exception.ToString(),[Text.UTF8Encoding]::new($false))}catch{}
      }
    }
  }
  $script:drag=$null
  $script:dragMoved=$false
  if($e){$e.Handled=$true}
}
$script:ui.Girl.Add_PreviewMouseLeftButtonDown($onGirlDown)
$script:ui.Girl.Add_PreviewMouseMove($onGirlMove)
$script:ui.Girl.Add_PreviewMouseLeftButtonUp($onGirlUp)
$script:ui.Girl.Add_LostMouseCapture({
  # ReleaseMouseCapture during MouseUp must NOT wipe the pending click.
  if($script:releasingCapture){return}
  if($script:drag){
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleXProperty) 1
    Set-AnimatedValue $script:ui.PosePress ([Windows.Media.ScaleTransform]::ScaleYProperty) 1
    if($script:dragMoved){
      [void](Apply-WindowPosition $script:window.Left $script:window.Top $true)
      Save-Settings
    }
    $script:drag=$null
    $script:dragMoved=$false
  }
})

$script:window.Add_SourceInitialized({
  # Re-fit after HWND/DPI is known so a bad saved position cannot leave the screen.
  try{Place-Window}catch{}
})

$script:window.Add_Closed({
  $poll.Stop()
  if($quoteWatch){$quoteWatch.Stop()}
  $fxPoll.Stop()
  if($idleAnim){$idleAnim.Stop()}
  if($script:closeTimer){$script:closeTimer.Stop()}
  foreach($pool in @($script:mediaPlayers.Values)){
    foreach($p in @($pool)){try{$p.Stop();$p.Close()}catch{}}
  }
  Stop-Worker
  Save-Settings
})

# ShowDialog keeps a single STA message loop; Dispatcher.Run() was throwing on this host.
[void]$script:window.ShowDialog()
