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
foreach($name in @('Root','Bubble','BubbleShape','BubbleScale','Tail','TailNear','BubbleContent','QuotaText','QuotePanel','QuoteText','Girl','Pose','PoseMirror','PosePress','PressScale','Header','Refresh','RemainText','MeterTrack','RemainBar','ResetText','StatusText','ReconnectBtn','PageText','EffectsLayer')){
  $script:ui[$name]=$script:window.FindName($name)
}
$script:reconnecting=$false
$script:mirrored=$false
# Design-space layouts: right-side (default) vs left-side mirror.
$script:layoutRight=@{
  PoseLeft=168.0; PoseTop=168.0
  BubbleLeft=6.0; BubbleTop=48.0
  TailLeft=186.0; TailNearLeft=208.0
  RefreshLeft=214.0; ContentLeft=40.0
  BubbleOriginX=0.88
}
$script:layoutLeft=@{
  PoseLeft=10.0; PoseTop=168.0
  BubbleLeft=96.0; BubbleTop=48.0
  TailLeft=66.0; TailNearLeft=54.0
  RefreshLeft=40.0; ContentLeft=48.0
  BubbleOriginX=0.12
}
$script:fxNodes=$null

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
$script:scale=1.0
$script:topmost=$true
$script:soundOn=$true
$script:desktopLeft=$null
$script:desktopTop=$null
$script:closeTimer=$null
$script:worker=$null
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
    desktopLeft=$script:desktopLeft; desktopTop=$script:desktopTop
    expressionId=$script:expressionId; collapsed=$script:collapsed
  }
}
try{
  $settings=Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
  if($null-ne $settings.scale){try{$v=[double]$settings.scale;if($v-ge 0.6 -and $v-le 2.5){$script:scale=$v}}catch{}}
  if($null-ne $settings.topmost){$script:topmost=[bool]$settings.topmost}
  if($null-ne $settings.soundOn){$script:soundOn=[bool]$settings.soundOn}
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
function Ensure-SlotSound([string]$Slot){
  if($script:mediaPlayers.ContainsKey($Slot)){return $true}
  $file=Join-Path $script:appDir ("assets\{0}.wav" -f $Slot)
  if(!(Test-Path -LiteralPath $file)){return $false}
  $uri=[Uri]::new((Resolve-Path -LiteralPath $file).Path)
  # Pool several pre-opened players so rapid clicks never re-Open the same instance.
  $pool=New-Object 'System.Collections.Generic.List[object]'
  for($i=0;$i -lt 4;$i++){
    $player=New-Object Windows.Media.MediaPlayer
    $player.Volume=0.72
    $player.Open($uri)
    [void]$pool.Add($player)
  }
  $script:mediaPlayers[$Slot]=$pool
  $script:soundCursor[$Slot]=0
  return $true
}
function Play-SlotSound([string]$Slot){
  if(-not $script:soundOn){return}
  if(-not (Ensure-SlotSound $Slot)){return}
  try{
    $pool=$script:mediaPlayers[$Slot]
    $idx=[int]$script:soundCursor[$Slot] % $pool.Count
    $script:soundCursor[$Slot]=$idx+1
    $player=$pool[$idx]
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
        $player.Position=[TimeSpan]::Zero
        $player.Play()
      }
    }catch{}
  }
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
function Load-Expressions {
  $catalog=Get-Content -LiteralPath (Join-Path $script:appDir 'assets\expressions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
  $dir=Join-Path $script:appDir 'assets\expressions'
  $rows=@()
  foreach($entry in @($catalog.expressions)){
    $path=Join-Path $dir ([string]$entry.file)
    if(Test-Path -LiteralPath $path){$rows += [pscustomobject]@{id=[string]$entry.id;name=[string]$entry.name;path=$path}}
  }
  if($rows.Count -eq 0){throw '未找到表情图片'}
  $script:expressions=$rows
  if(-not $script:expressionId -or -not ($rows|Where-Object id -eq $script:expressionId)){
    $script:expressionId=[string]$catalog.defaultId
    if(-not ($rows|Where-Object id -eq $script:expressionId)){$script:expressionId=$rows[0].id}
  }
}
function Load-Quotes {
  $rows=New-Object 'System.Collections.Generic.List[string]'; $seen=@{}
  function Add-Quote([string]$Text){
    $t=$Text.Trim(); if(!$t -or $t.Length -gt 200 -or $seen.ContainsKey($t)){return}
    $seen[$t]=$true; $rows.Add($t)
  }
  $json=Get-Content -LiteralPath (Join-Path $script:appDir 'assets\quotes.json') -Raw -Encoding UTF8 | ConvertFrom-Json
  foreach($q in @($json.quotes)){
    if($q -is [string]){Add-Quote $q}
    elseif($q.text){Add-Quote ([string]$q.text)}
  }
  foreach($txt in @((Join-Path $script:appDir '..\语录.txt'),(Join-Path $script:dataDir 'quotes.txt'))){
    if(!(Test-Path -LiteralPath $txt)){continue}
    foreach($line in Get-Content -LiteralPath $txt -Encoding UTF8){ if($line.Trim()){Add-Quote $line} }
  }
  if($rows.Count -eq 0){$rows.Add('已找到篇')}
  $script:quotes=@($rows)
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
  $hasError=(-not $ok) -and (
    ($grok -and $grok.error) -or
    ($script:status -and $script:status.error) -or
    ($null -eq $remaining -and $script:status)
  )
  $script:ui.Header.Text='Grok 额度'
  $script:ui.PageText.Text='1 / 2'
  if($null -ne $remaining){
    $script:ui.RemainText.Text=('{0:0.#}' -f $remaining)+'%'
    $script:ui.RemainBar.Width=[Math]::Max(0.0,[Math]::Min(156.0,156.0*$remaining/100.0))
    $script:ui.RemainText.Visibility=[Windows.Visibility]::Visible
    $script:ui.MeterTrack.Visibility=[Windows.Visibility]::Visible
  }else{
    $script:ui.RemainText.Text='—'
    $script:ui.RemainBar.Width=0
    # Error-only bubble: hide big dash + meter, keep message + reconnect.
    if($hasError){
      $script:ui.RemainText.Visibility=[Windows.Visibility]::Collapsed
      $script:ui.MeterTrack.Visibility=[Windows.Visibility]::Collapsed
    }else{
      $script:ui.RemainText.Visibility=[Windows.Visibility]::Visible
      $script:ui.MeterTrack.Visibility=[Windows.Visibility]::Visible
    }
  }
  if($grok -and $null -ne $grok.resetsAt -and [double]$grok.resetsAt -gt 0 -and $ok){
    $script:ui.ResetText.Text=Format-Reset ([long]$grok.resetsAt)
  }elseif($grok -and $grok.error){
    $script:ui.ResetText.Text=[string]$grok.error
  }elseif($script:status -and $script:status.error -and -not $ok){
    $script:ui.ResetText.Text=[string]$script:status.error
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
  if($script:ui.Refresh){
    $script:ui.Refresh.Visibility=if($quota){[Windows.Visibility]::Visible}else{[Windows.Visibility]::Collapsed}
  }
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
function Get-HeadFxPoint {
  # Design-space point on the upper half of the character head.
  # EffectsLayer shares Root coords with Pose; Viewbox already applies window scale.
  $pose=$script:ui.Pose
  $px=[double][Windows.Controls.Canvas]::GetLeft($pose)
  $py=[double][Windows.Controls.Canvas]::GetTop($pose)
  $pw=[double]$pose.Width
  $ph=[double]$pose.Height
  if($pw -le 0){$pw=200}
  if($ph -le 0){$ph=200}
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
  # Pose scales from origin (0.5, 1) — map local head point through that transform.
  # When mirrored, sample the opposite horizontal band so FX stay on the visual head.
  if($sx -lt 0){
    $localX=$pw*(0.30+$script:random.NextDouble()*0.40)
  }else{
    $localX=$pw*(0.30+$script:random.NextDouble()*0.40)
  }
  $localY=$ph*(0.02+$script:random.NextDouble()*0.20)
  $ox=$pw*0.5
  $oy=$ph*1.0
  $x=$px + $ox + ($localX-$ox)*$sx
  $y=$py + $oy + ($localY-$oy)*$sy
  @{X=$x;Y=$y}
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
function Spawn-Heart {
  $pt=Get-HeadFxPoint
  $heart=New-Object Windows.Controls.TextBlock
  $heart.Text='♥'; $heart.FontSize=26; $heart.Foreground=[Windows.Media.Brushes]::DeepPink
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
  $size=if($Name -eq 'bat'){48}else{56}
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
function Play-InteractionFx {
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
function Show-Bubble([ValidateSet('quota','quote')][string]$Mode){
  if($script:hideTimer){$script:hideTimer.Stop();$script:hideTimer=$null}
  $script:collapsed=$false
  $script:bubbleMode=$Mode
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
  if($script:closeTimer){$script:closeTimer.Stop()}
  $script:closeTimer=New-Object Windows.Threading.DispatcherTimer
  # Error + reconnect button needs a little more time to click.
  $needReconnect=$false
  if($Mode -eq 'quota'){
    $g=if($script:status){$script:status.grok}else{$null}
    $needReconnect=(-not ($g -and $g.ok))
  }
  $seconds=if($needReconnect){4}else{2}
  $script:closeTimer.Interval=[TimeSpan]::FromSeconds($seconds)
  $script:closeTimer.Add_Tick({
    $script:closeTimer.Stop()
    if(!$script:collapsed){Hide-Bubble}
  })
  $script:closeTimer.Start()
  Save-Settings
}
function Hide-Bubble {
  if($script:collapsed){return}
  if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer=$null}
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
function Write-ClickLog([string]$Message){
  try{
    $line=('[{0}] {1}' -f [DateTime]::Now.ToString('HH:mm:ss.fff'),$Message)
    [IO.File]::AppendAllText((Join-Path $script:dataDir 'click-debug.log'),$line+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
  }catch{}
}
function Activate-Character {
  Write-ClickLog 'Activate-Character begin'
  Switch-RandomExpression
  Play-InteractionFx
  if($script:collapsed){
    Request-Refresh
    Show-Bubble 'quota'
  }elseif($script:bubbleMode -eq 'quota'){
    Show-Bubble 'quote'
  }else{
    $script:ui.QuoteText.Text=Get-RandomQuote
    if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Start()}
  }
  Write-ClickLog ("Activate-Character done mode={0} collapsed={1}" -f $script:bubbleMode,$script:collapsed)
}
function Advance-Bubble {
  if($script:collapsed){return}
  Play-SlotSound 'release'
  Play-InteractionFx
  if($script:bubbleMode -eq 'quota'){
    Show-Bubble 'quote'
  }else{
    $script:ui.QuoteText.Text=Get-RandomQuote
    if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Start()}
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
        $script:reconnecting=$false
        if($script:ui.ReconnectBtn){$script:ui.ReconnectBtn.Content='重连';$script:ui.ReconnectBtn.IsEnabled=$true}
        Apply-QuotaUi
        if($script:collapsed -or $script:bubbleMode -ne 'quota'){Show-Bubble 'quota'}
        elseif($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Interval=[TimeSpan]::FromSeconds(2);$script:closeTimer.Start()}
        return
      }
      if($n -ge 6){
        $sender.Stop()
        $script:reconnecting=$false
        if($script:ui.ReconnectBtn){$script:ui.ReconnectBtn.Content='重连';$script:ui.ReconnectBtn.IsEnabled=$true}
        Apply-QuotaUi
        if($script:ui.StatusText){$script:ui.StatusText.Text='仍失败，请检查代理或 grok login'}
        if($script:closeTimer){$script:closeTimer.Stop();$script:closeTimer.Interval=[TimeSpan]::FromSeconds(4);$script:closeTimer.Start()}
      }
    })
    $wait.Start()
  }catch{
    $script:reconnecting=$false
    if($script:ui.ReconnectBtn){$script:ui.ReconnectBtn.Content='重连';$script:ui.ReconnectBtn.IsEnabled=$true}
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
function Build-ContextMenu {
  $menu=New-Object Windows.Controls.ContextMenu
  $add={
    param([string]$Header,[scriptblock]$Action)
    $m=New-Object Windows.Controls.MenuItem
    $m.Header=$Header
    $m.Add_Click($Action)
    [void]$menu.Items.Add($m)
  }
  & $add '刷新额度' {Request-Refresh; if($script:collapsed){Show-Bubble 'quota'} else {Apply-QuotaUi}}
  & $add '碎碎念' {Switch-RandomExpression; Show-Bubble 'quote'; Play-InteractionFx}
  & $add '重连' {Show-Bubble 'quota'; Invoke-Reconnect; Play-InteractionFx}
  & $add '换个表情' {Switch-RandomExpression}
  & $add $(if($script:soundOn){'关闭声音'}else{'打开声音'}) {$script:soundOn=-not $script:soundOn;Save-Settings;Build-ContextMenu}
  & $add $(if($script:topmost){'取消置顶'}else{'窗口置顶'}) {$script:topmost=-not $script:topmost;$script:window.Topmost=$script:topmost;Save-Settings;Build-ContextMenu}
  & $add '放大' {$script:scale=[Math]::Min(2.5,$script:scale+0.1);Place-Window;Save-Settings}
  & $add '缩小' {$script:scale=[Math]::Max(0.6,$script:scale-0.1);Place-Window;Save-Settings}
  & $add '退出 Grok 娘' {$script:window.Close()}
  $script:window.ContextMenu=$menu
  $script:ui.Girl.ContextMenu=$menu
  $script:ui.Bubble.ContextMenu=$menu
}

Load-Expressions
Load-Quotes
Set-Expression $script:expressionId -NoSave
Build-ContextMenu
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
$fxPoll=New-Object Windows.Threading.DispatcherTimer
$fxPoll.Interval=[TimeSpan]::FromMilliseconds(100)
$fxPoll.Add_Tick({
  $layer=$script:ui.EffectsLayer
  if(-not $layer){return}
  $now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $dead=@()
  foreach($child in @($layer.Children)){
    $meta=$child.Tag
    if(-not $meta -or $null -eq $meta.Expire){continue}
    $expire=[int64]$meta.Expire
    if((-not $meta.Faded) -and $now -ge ($expire-220)){
      $meta.Faded=$true
      try{
        $child.BeginAnimation([Windows.UIElement]::OpacityProperty,$null)
        $fade=New-Object Windows.Media.Animation.DoubleAnimation
        $fade.To=0.0
        $fade.Duration=[Windows.Duration]::new([TimeSpan]::FromMilliseconds(200))
        $child.BeginAnimation([Windows.UIElement]::OpacityProperty,$fade)
      }catch{$child.Opacity=0}
    }
    if($now -ge $expire){$dead += $child}
  }
  foreach($node in $dead){try{[void]$layer.Children.Remove($node)}catch{}}
})
$fxPoll.Start()

# Idle life: every 30s switch expression + play hearts/FX (skip while dragging).
$idleAnim=New-Object Windows.Threading.DispatcherTimer
$idleAnim.Interval=[TimeSpan]::FromSeconds(30)
$idleAnim.Add_Tick({
  if($script:drag){return}
  try{
    Switch-RandomExpression
    Play-InteractionFx
  }catch{}
})
$idleAnim.Start()

$script:ui.Girl.IsHitTestVisible=$true
$script:ui.Refresh.Add_Click({
  Request-Refresh
  if($script:collapsed){Show-Bubble 'quota'} else {Apply-QuotaUi}
  Play-SlotSound 'release'
})
if($script:ui.ReconnectBtn){
  $script:ui.ReconnectBtn.Add_Click({
    Play-SlotSound 'release'
    Invoke-Reconnect
  })
}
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
  if(-not (Test-OpaqueHit $pos.X $pos.Y)){Write-ClickLog 'down miss alpha';return}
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
  Write-ClickLog ("down ok pos={0:n0},{1:n0}" -f $pos.X,$pos.Y)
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
  Write-ClickLog ("up hadDrag={0} moved={1}" -f $hadDrag,$moved)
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
        Write-ClickLog ('Activate ERROR '+$_.Exception.Message)
        [IO.File]::WriteAllText((Join-Path $script:dataDir 'click-error.txt'),$_.Exception.ToString(),[Text.UTF8Encoding]::new($false))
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
    Write-ClickLog 'lost-capture cleanup'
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
