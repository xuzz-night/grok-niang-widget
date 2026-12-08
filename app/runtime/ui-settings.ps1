# Grok 娘 settings menu — styled after gpt-niang, blonde hair palette.
function Initialize-WidgetSettingsMenu {
  $script:settingsMenuResources=[Windows.Markup.XamlReader]::Parse(@'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
 <Style x:Key="SettingsItem" TargetType="MenuItem">
  <Setter Property="Foreground" Value="#5C4A32"/><Setter Property="FontSize" Value="14.5"/>
  <Setter Property="Padding" Value="10,7"/><Setter Property="Margin" Value="0,1"/><Setter Property="Cursor" Value="Hand"/>
  <Setter Property="MinHeight" Value="36"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
   <Grid><Border x:Name="ItemBody" Background="Transparent" CornerRadius="8" Padding="{TemplateBinding Padding}">
    <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="22"/></Grid.ColumnDefinitions>
     <ContentPresenter ContentSource="Header" RecognizesAccessKey="True" VerticalAlignment="Center"/>
     <TextBlock x:Name="CheckMark" Grid.Column="1" Text="✓" Foreground="#C9A227" FontSize="17" FontWeight="Bold" Visibility="Collapsed" VerticalAlignment="Center" HorizontalAlignment="Right"/>
     <TextBlock x:Name="SubmenuArrow" Grid.Column="1" Text="›" Foreground="#B8956A" FontSize="22" Visibility="Collapsed" VerticalAlignment="Center" HorizontalAlignment="Right"/>
    </Grid>
   </Border>
   <Popup x:Name="PART_Popup" Placement="Right" PlacementTarget="{Binding ElementName=ItemBody}" IsOpen="{Binding IsSubmenuOpen, RelativeSource={RelativeSource TemplatedParent}}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
    <Border Background="#FFFBF3" BorderBrush="#E8D5B0" BorderThickness="1" CornerRadius="12" Padding="9,8" MinWidth="280" MaxWidth="300" MaxHeight="560">
     <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" CanContentScroll="False"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Cycle"/></ScrollViewer>
    </Border>
   </Popup></Grid>
   <ControlTemplate.Triggers>
    <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemBody" Property="Background" Value="#F3E7CF"/></Trigger>
    <Trigger Property="IsChecked" Value="True"><Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/></Trigger>
    <Trigger Property="Uid" Value="radio"><Setter TargetName="CheckMark" Property="Text" Value="●"/><Setter TargetName="CheckMark" Property="FontSize" Value="14"/></Trigger>
    <Trigger Property="HasItems" Value="True"><Setter TargetName="SubmenuArrow" Property="Visibility" Value="Visible"/></Trigger>
    <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
 </Style>
 <Style x:Key="SettingsPreset" TargetType="Button">
  <Setter Property="FontSize" Value="13"/><Setter Property="Foreground" Value="#7A6240"/><Setter Property="Background" Value="#F5EBD8"/>
  <Setter Property="Padding" Value="8,6"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
   <Border x:Name="PresetBody" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PresetBody" Property="Background" Value="#EDE0C4"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="PresetBody" Property="Background" Value="#E2D2AE"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
 </Style>
 <Style x:Key="SettingsSlider" TargetType="Slider">
  <Setter Property="Height" Value="26"/><Setter Property="IsMoveToPointEnabled" Value="True"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider"><Grid Background="Transparent">
   <Track x:Name="PART_Track" VerticalAlignment="Center">
    <Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Height="4" Background="#C9A227" CornerRadius="2"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.DecreaseRepeatButton>
    <Track.Thumb><Thumb Width="16" Height="16"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="White" BorderBrush="#D4B483" BorderThickness="2.5" CornerRadius="8"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
    <Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Height="4" Background="#EDE0C4" CornerRadius="2"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.IncreaseRepeatButton>
   </Track>
  </Grid></ControlTemplate></Setter.Value></Setter>
  <Style.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger></Style.Triggers>
 </Style>
</ResourceDictionary>
'@)

  $script:settingsMenuSync=$false
  $script:settingsMenuUi=@{}
  $script:settingsMenuTarget=$null

  $script:context=New-Object Windows.Controls.ContextMenu
  $script:context.FontFamily=[Windows.Media.FontFamily]::new('Microsoft YaHei UI')
  $script:context.FontSize=14.5
  $script:context.Width=300
  $script:context.MaxHeight=[Math]::Max(360,[Math]::Min(680,[Windows.SystemParameters]::WorkArea.Height-28))
  $script:context.Resources.MergedDictionaries.Add($script:settingsMenuResources)
  $script:context.Template=[Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ContextMenu">
 <Border Background="#FFFBF3" BorderBrush="#E8D5B0" BorderThickness="1" CornerRadius="12" Padding="9,8">
  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" CanContentScroll="False"><ItemsPresenter/></ScrollViewer>
 </Border>
</ControlTemplate>
'@)
  $script:settingsMenuTarget=$script:context

  [void](Add-SettingsAction '刷新额度' {
    Request-Refresh
    if($script:collapsed){Show-Bubble 'quota'} else {Apply-QuotaUi}
  })
  [void](Add-SettingsAction '碎碎念' {
    Switch-RandomExpression
    Show-Bubble 'quote'
    Play-InteractionFx
  })
  [void](Add-SettingsAction '重连' {
    Show-Bubble 'quota'
    Invoke-Reconnect
    Play-InteractionFx
  })
  [void](Add-SettingsAction '换个表情' { Switch-RandomExpression })
  Add-SettingsDivider

  # Appearance: size presets + slider
  [void](Add-SettingsSubmenu '外观大小' {
    $presets=New-Object Windows.Controls.Primitives.UniformGrid
    $presets.Columns=3
    $presets.Margin=[Windows.Thickness]::new(0,1,0,2)
    $script:settingsMenuUi.SizeButtons=@()
    foreach($choice in @(
      @{label='小 · 80%';scale=0.8},
      @{label='标准 · 100%';scale=1.0},
      @{label='大 · 140%';scale=1.4}
    )){
      $button=New-Object Windows.Controls.Button
      $button.Content=$choice.label
      $button.Tag=$choice.scale
      $button.Margin=[Windows.Thickness]::new(0,0,5,0)
      $button.Style=$script:settingsMenuResources['SettingsPreset']
      $button.Add_Click({
        param($sender,$event)
        if($script:settingsMenuSync){return}
        $script:settingsMenuUi.SizeSlider.Value=[double]$sender.Tag
        $event.Handled=$true
      })
      [void]$presets.Children.Add($button)
      $script:settingsMenuUi.SizeButtons += ,$button
    }
    Add-SettingsPanel $presets
    $size=New-SettingsSlider '人物大小' 0.6 2.5 0.1
    $script:settingsMenuUi.SizeSlider=$size.Slider
    $script:settingsMenuUi.SizeText=$size.Value
    $size.Slider.Value=$script:scale
    $size.Value.Text=([Math]::Round($script:scale*100)).ToString()+'%'
    $size.Slider.Add_ValueChanged({
      param($sender,$event)
      if($script:settingsMenuSync){return}
      try{
        $script:scale=[Math]::Round([double]$sender.Value,1)
        $script:settingsMenuUi.SizeText.Text=([Math]::Round($script:scale*100)).ToString()+'%'
        Update-WidgetSizePresets
        Place-Window
        Save-Settings
      }catch{}
    })
    Add-SettingsPanel $size.Panel
  })

  # Auto expression interval — presets only
  $script:settingsMenuUi.IdleRoot=Add-SettingsSubmenu '自动换表情' {
    $script:settingsMenuUi.IdleChoices=@()
    foreach($sec in @(0,10,15,30,45,60,90,120)){
      $label=if($sec -le 0){'关闭自动轮换'}else{("{0} 秒" -f $sec)}
      $choice=Add-SettingsAction $label {
        param($sender,$event)
        try{
          Set-IdleAnimInterval ([int]$sender.Tag)
          Update-WidgetSettingsMenu
        }catch{}
      } -Checkable -ReturnItem
      $choice.Tag=$sec
      $choice.Uid='radio'
      $script:settingsMenuUi.IdleChoices += ,$choice
    }
  } -ReturnItem

  # Sound: toggle + volume slider (no rebuild on change)
  [void](Add-SettingsSubmenu '声音' {
    $script:settingsMenuUi.Sound=Add-SettingsAction '点击音效' {
      param($sender,$event)
      try{
        $script:soundOn=[bool]$sender.IsChecked
        if($script:settingsMenuUi.Volume){$script:settingsMenuUi.Volume.IsEnabled=$script:soundOn}
        Save-Settings
      }catch{}
    } -Checkable -StayOpen -ReturnItem

    $volume=New-SettingsSlider '音量' 0 1 0.01
    $script:settingsMenuUi.Volume=$volume.Slider
    $script:settingsMenuUi.VolumeText=$volume.Value
    $volume.Slider.IsSnapToTickEnabled=$false
    $volume.Slider.TickFrequency=0.01
    $volume.Slider.SmallChange=0.05
    $volume.Slider.LargeChange=0.1
    $volume.Slider.Value=$script:soundVolume
    $volume.Value.Text=([Math]::Round($script:soundVolume*100)).ToString()+'%'
    $volume.Slider.IsEnabled=$script:soundOn
    $volume.Slider.Add_ValueChanged({
      param($sender,$event)
      if($script:settingsMenuSync){return}
      try{
        $vol=[Math]::Min(1.0,[Math]::Max(0.0,[Math]::Round([double]$sender.Value,2)))
        $script:soundVolume=$vol
        if($vol -gt 0){$script:soundOn=$true}
        if($script:settingsMenuUi.VolumeText){$script:settingsMenuUi.VolumeText.Text=([Math]::Round($vol*100)).ToString()+'%'}
        if($script:settingsMenuUi.Sound){$script:settingsMenuUi.Sound.IsChecked=$script:soundOn}
        Apply-SoundVolume
        Save-Settings
      }catch{}
    })
    # Preview sound only when drag completes — avoids spam/crash mid-drag
    $volume.Slider.AddHandler(
      [Windows.Controls.Primitives.Thumb]::DragCompletedEvent,
      [Windows.Controls.Primitives.DragCompletedEventHandler]{
        param($sender,$event)
        try{ if($script:soundOn -and $script:soundVolume -gt 0){ Play-SlotSound 'release' } }catch{}
      }
    )
    $volume.Slider.Add_PreviewMouseLeftButtonUp({
      param($sender,$event)
      try{ if($script:soundOn -and $script:soundVolume -gt 0){ Play-SlotSound 'release' } }catch{}
    })
    Add-SettingsPanel $volume.Panel
  })

  Add-SettingsDivider
  $script:settingsMenuUi.Topmost=Add-SettingsAction '始终置顶' {
    param($sender,$event)
    try{
      $script:topmost=[bool]$sender.IsChecked
      $script:window.Topmost=$script:topmost
      Save-Settings
    }catch{}
  } -Checkable -StayOpen -ReturnItem

  Add-SettingsDivider
  $exit=Add-SettingsAction '退出 Grok 娘' { $script:window.Close() } -ReturnItem
  $exit.Foreground=[Windows.Media.BrushConverter]::new().ConvertFromString('#A1785D')

  $script:context.Add_Opened({ Update-WidgetSettingsMenu })
  Update-WidgetSettingsMenu
  $script:window.ContextMenu=$script:context
  if($script:ui.Girl){$script:ui.Girl.ContextMenu=$script:context}
  if($script:ui.Bubble){$script:ui.Bubble.ContextMenu=$script:context}
}

function New-SettingsText([string]$Text,[double]$Size,[string]$Color){
  $t=New-Object Windows.Controls.TextBlock
  $t.Text=$Text
  $t.FontSize=$Size
  $t.Foreground=[Windows.Media.BrushConverter]::new().ConvertFromString($Color)
  return $t
}
function Add-SettingsPanel($Panel,[switch]$Passive,[switch]$ReturnItem){
  $item=New-Object Windows.Controls.MenuItem
  $item.Header=$Panel
  $item.StaysOpenOnClick=$true
  $item.Padding=[Windows.Thickness]::new(10,0,10,0)
  $item.Style=$script:settingsMenuResources['SettingsItem']
  $item.MinHeight=0
  if($Passive){$item.IsHitTestVisible=$false;$item.Focusable=$false}
  [void]$script:settingsMenuTarget.Items.Add($item)
  if($ReturnItem){return $item}
}
function Add-SettingsDivider([switch]$ReturnItem){
  $line=New-Object Windows.Controls.Border
  $line.Height=1
  $line.Margin=[Windows.Thickness]::new(10,7,10,7)
  $line.Background=[Windows.Media.BrushConverter]::new().ConvertFromString('#EDE0C4')
  Add-SettingsPanel $line -Passive -ReturnItem:$ReturnItem
}
function Add-SettingsAction{
  param([string]$Label,[scriptblock]$Action,[string]$Description,[switch]$Checkable,[switch]$StayOpen,[switch]$ReturnItem)
  $item=New-Object Windows.Controls.MenuItem
  $item.Style=$script:settingsMenuResources['SettingsItem']
  $item.IsCheckable=[bool]$Checkable
  $item.StaysOpenOnClick=([bool]$StayOpen -or [bool]$Checkable)
  if($Description){
    $p=New-Object Windows.Controls.StackPanel
    $main=New-SettingsText $Label 14.5 '#5C4A32'
    $detail=New-SettingsText $Description 11.5 '#B8956A'
    $detail.Margin=[Windows.Thickness]::new(0,3,0,0)
    [void]$p.Children.Add($main)
    [void]$p.Children.Add($detail)
    $item.Header=$p
  }else{
    $item.Header=$Label
  }
  if($Action){$item.Add_Click($Action)}
  [void]$script:settingsMenuTarget.Items.Add($item)
  if($ReturnItem){return $item}
}
function Add-SettingsSubmenu{
  param([string]$Label,[scriptblock]$Content,[switch]$ReturnItem)
  $item=New-Object Windows.Controls.MenuItem
  $item.Header=$Label
  $item.Style=$script:settingsMenuResources['SettingsItem']
  [void]$script:settingsMenuTarget.Items.Add($item)
  $previous=$script:settingsMenuTarget
  $script:settingsMenuTarget=$item
  try{ & $Content } finally { $script:settingsMenuTarget=$previous }
  if($ReturnItem){return $item}
}
function New-SettingsSlider([string]$Label,[double]$Minimum,[double]$Maximum,[double]$Step){
  $panel=New-Object Windows.Controls.StackPanel
  $panel.Margin=[Windows.Thickness]::new(0,6,0,2)
  $row=New-Object Windows.Controls.Grid
  [void]$row.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
  $right=New-Object Windows.Controls.ColumnDefinition
  $right.Width=[Windows.GridLength]::Auto
  [void]$row.ColumnDefinitions.Add($right)
  $caption=New-SettingsText $Label 12 '#9A7A4A'
  $value=New-SettingsText '' 12 '#7A6240'
  $value.FontWeight=[Windows.FontWeights]::SemiBold
  [Windows.Controls.Grid]::SetColumn($value,1)
  [void]$row.Children.Add($caption)
  [void]$row.Children.Add($value)
  $slider=New-Object Windows.Controls.Slider
  $slider.Minimum=$Minimum
  $slider.Maximum=$Maximum
  $slider.TickFrequency=$Step
  $slider.SmallChange=$Step
  $slider.LargeChange=$Step
  $slider.IsSnapToTickEnabled=$true
  $slider.Style=$script:settingsMenuResources['SettingsSlider']
  $slider.Margin=[Windows.Thickness]::new(0,2,0,0)
  [void]$panel.Children.Add($row)
  [void]$panel.Children.Add($slider)
  return @{Panel=$panel;Slider=$slider;Value=$value}
}
function Update-WidgetSizePresets{
  if(-not $script:settingsMenuUi.SizeButtons){return}
  foreach($button in $script:settingsMenuUi.SizeButtons){
    $color=if([Math]::Abs([double]$button.Tag-$script:scale) -lt 0.05){'#E8D5B0'}else{'#F5EBD8'}
    $button.Background=[Windows.Media.BrushConverter]::new().ConvertFromString($color)
  }
}
function Update-WidgetSettingsMenu{
  if(-not $script:settingsMenuUi){return}
  $script:settingsMenuSync=$true
  try{
    if($script:settingsMenuUi.Sound){$script:settingsMenuUi.Sound.IsChecked=[bool]$script:soundOn}
    if($script:settingsMenuUi.Volume){
      $script:settingsMenuUi.Volume.Value=[double]$script:soundVolume
      $script:settingsMenuUi.Volume.IsEnabled=[bool]$script:soundOn
    }
    if($script:settingsMenuUi.VolumeText){
      $script:settingsMenuUi.VolumeText.Text=([Math]::Round($script:soundVolume*100)).ToString()+'%'
    }
    if($script:settingsMenuUi.SizeSlider){
      $script:settingsMenuUi.SizeSlider.Value=[double]$script:scale
    }
    if($script:settingsMenuUi.SizeText){
      $script:settingsMenuUi.SizeText.Text=([Math]::Round($script:scale*100)).ToString()+'%'
    }
    Update-WidgetSizePresets
    if($script:settingsMenuUi.IdleChoices){
      foreach($choice in $script:settingsMenuUi.IdleChoices){
        $choice.IsChecked=([int]$choice.Tag -eq [int]$script:idleAnimSeconds)
      }
    }
    if($script:settingsMenuUi.IdleRoot){
      $script:settingsMenuUi.IdleRoot.Header=if($script:idleAnimSeconds -le 0){'自动换表情：关闭'}else{("自动换表情：{0} 秒" -f $script:idleAnimSeconds)}
    }
    if($script:settingsMenuUi.Topmost){$script:settingsMenuUi.Topmost.IsChecked=[bool]$script:topmost}
  }catch{}
  finally{$script:settingsMenuSync=$false}
}
