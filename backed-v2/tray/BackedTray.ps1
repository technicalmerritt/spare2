# Backed tray (v2). Source of truth for the member tray.
#
# Runs as the signed-in member, with no admin rights, hidden, under Windows
# PowerShell 5.1 with -STA (script 08 sets the scheduled task up that way).
#
# What it does:
#   - Reads status.ini (written by Syncro script 08 from the asset fields).
#   - Shows the pop-out: status rows, "Before you ring", help requests,
#     "My requests", and the technician panel behind a PIN.
#   - Writes help requests as small JSON files in requests\. Script 08 (System)
#     turns them into Syncro tickets. The tray never holds a Syncro token.
#
# ASCII ONLY. Windows PowerShell 5.1 reads a UTF-8 file without a BOM as
# ANSI, so symbols and the pound sign are written as [char] codes below.
#
# Run for a preview without the tray icon:  BackedTray.ps1 -Preview

param([switch]$Preview)

#region Start-up checks
$ErrorActionPreference = 'Stop'

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and -not $Preview) {
    # WPF and the tray icon both need STA. Relaunch ourselves in STA.
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File $PSCommandPath
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

$Root         = 'C:\ProgramData\TechnicalMerritt\Backed'
$StatusFile   = Join-Path $Root 'status.ini'
$HistoryFile  = Join-Path $Root 'history.json'
$PinFile      = Join-Path $Root 'pin.json'
$RequestDir   = Join-Path $Root 'requests'
$SyncroHost   = 'https://technicalmerritt.syncromsp.com/'
$Utf8NoBom    = New-Object System.Text.UTF8Encoding $false

# Symbols and punctuation as codes, so the file stays ASCII.
$Sym = @{
    Tick    = [string][char]0x2713   # check mark
    Cross   = [string][char]0x2715   # multiplication x
    Bang    = '!'
    Info    = 'i'
    Chevron = [string][char]0x203A   # single right angle quote
    Dash    = [string][char]0x2013   # en dash
    Pound   = [string][char]0x00A3   # pound sign
}

$RowOrder = @('scam', 'backup', 'updates', 'windows', 'drive', 'encryption', 'battery', 'restart')
#endregion

#region Status file
# Plain INI reader: [Section] headers, Key=Value lines, ; or # comments.
# Values are single lines. Script 08 writes them that way.
function Read-Ini {
    param([string]$Path)
    $d = [ordered]@{}
    if (-not (Test-Path -LiteralPath $Path)) { return $d }
    $section = ''
    foreach ($line in [IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8)) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';') -or $t.StartsWith('#')) { continue }
        if ($t -match '^\[(.+)\]$') {
            $section = $matches[1]
            if (-not $d.Contains($section)) { $d[$section] = [ordered]@{} }
            continue
        }
        if ($t -match '^([^=]+)=(.*)$') {
            if (-not $d.Contains($section)) { $d[$section] = [ordered]@{} }
            $d[$section][$matches[1].Trim()] = $matches[2].Trim()
        }
    }
    return $d
}

function Get-Val {
    param($Ini, [string]$Section, [string]$Key, [string]$Default = '')
    if ($Ini -and $Ini.Contains($Section) -and $Ini[$Section].Contains($Key)) { return [string]$Ini[$Section][$Key] }
    return $Default
}

# The four levels used everywhere in TM Toolset: critical, warning, info, OK.
function Get-LevelStyle {
    param([string]$Level)
    switch (($Level + '').ToLowerInvariant()) {
        'critical' { return @{ Symbol = $Sym.Cross; Word = 'Action needed';  Fill = '#B42318'; Rank = 3 } }
        'warning'  { return @{ Symbol = $Sym.Bang;  Word = 'Needs a look';   Fill = '#B45309'; Rank = 2 } }
        'info'     { return @{ Symbol = $Sym.Info;  Word = 'For information'; Fill = '#2B6CB0'; Rank = 1 } }
        default    { return @{ Symbol = $Sym.Tick;  Word = 'OK';              Fill = '#1E7B3A'; Rank = 0 } }
    }
}

function Get-Rows {
    param($Ini)
    $order = (Get-Val $Ini 'Rows' 'Order' ($RowOrder -join ',')) -split ','
    $rows = @()
    foreach ($key in $order) {
        $k = $key.Trim()
        if (-not $k) { continue }
        $sec = "Row.$k"
        if (-not $Ini -or -not $Ini.Contains($sec)) { continue }
        $level = Get-Val $Ini $sec 'Level' 'info'
        $rows += [pscustomobject]@{
            Key    = $k
            Title  = Get-Val $Ini $sec 'Title' $k
            Level  = $level
            Text   = Get-Val $Ini $sec 'Text' ''
            Detail = Get-Val $Ini $sec 'Detail' ''
        }
    }
    return ,$rows
}

function Get-Worst {
    param($Rows)
    $worst = 0
    foreach ($r in $Rows) { $rank = (Get-LevelStyle $r.Level).Rank; if ($rank -gt $worst) { $worst = $rank } }
    return $worst
}

function Get-Headline {
    param($Ini, $Rows)
    if (-not $Ini -or $Ini.Count -eq 0) {
        return 'Backed is not set up on this PC yet. Ask John to check it.'
    }
    $h = Get-Val $Ini 'Summary' 'Headline' ''
    if ($h) { return $h }
    switch (Get-Worst $Rows) {
        0 { return 'All good' }
        1 { return 'All good, with a note or two' }
        2 { return 'Something needs a look' }
        default { return 'Action needed on this PC' }
    }
}

function Get-IconColour {
    param($Rows)
    switch (Get-Worst $Rows) {
        0 { return [Drawing.Color]::FromArgb(30, 123, 58) }
        1 { return [Drawing.Color]::FromArgb(43, 108, 176) }
        2 { return [Drawing.Color]::FromArgb(180, 83, 9) }
        default { return [Drawing.Color]::FromArgb(180, 35, 24) }
    }
}
#endregion

#region Requests and history
# A request is one JSON file in requests\. Writes go to a .tmp file and are
# moved into place, so script 08 never reads half a file.
function Send-Request {
    param([string]$Kind, [string]$Subject, [string]$Message, [string]$Urgency = '', [string]$Script = '')
    if (-not (Test-Path -LiteralPath $RequestDir)) { New-Item -ItemType Directory -Path $RequestDir -Force | Out-Null }
    $clean = {
        param($s, $max)
        $sb = New-Object System.Text.StringBuilder
        foreach ($ch in ([string]$s).ToCharArray()) { $c = [int]$ch; if (($c -ge 32 -and $c -le 126) -or $c -eq 10) { [void]$sb.Append($ch) } }
        $r = $sb.ToString().Trim(); if ($r.Length -gt $max) { $r = $r.Substring(0, $max) }; return $r
    }
    $id = [guid]::NewGuid().ToString()
    $obj = [ordered]@{
        id      = $id
        created = (Get-Date).ToString('s')
        kind    = $Kind
        urgency = $Urgency
        subject = (& $clean $Subject 120)
        message = (& $clean $Message 2000)
        script  = $Script
    }
    $final = Join-Path $RequestDir "$id.json"
    $tmp   = "$final.tmp"
    [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 3), $Utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $final -Force
    return $id
}

function Get-History {
    if (-not (Test-Path -LiteralPath $HistoryFile)) { return @() }
    try {
        $items = [IO.File]::ReadAllText($HistoryFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
        return @($items | Select-Object -First 10)
    } catch { return @() }
}
#endregion

#region PIN (technician mode)
# pin.json: { "algorithm": "PBKDF2-SHA256", "iterations": N, "salt": "...", "hash": "..." }
# Only a salted hash is stored. Members can read the file but not change it;
# script 08 sets the ACL. Set-BackedPin.ps1 writes a new one.
function Test-PinPlaceholder {
    if (-not (Test-Path -LiteralPath $PinFile)) { return $false }
    try { $p = [IO.File]::ReadAllText($PinFile, [Text.Encoding]::UTF8) | ConvertFrom-Json; return ($p.placeholder -eq $true) } catch { return $false }
}

function Test-Pin {
    param([string]$Pin)
    if (-not (Test-Path -LiteralPath $PinFile)) { return $false }
    try { $p = [IO.File]::ReadAllText($PinFile, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { return $false }
    if ($p.algorithm -ne 'PBKDF2-SHA256') { return $false }
    $salt = [Convert]::FromBase64String($p.salt)
    $want = [Convert]::FromBase64String($p.hash)
    $kdf  = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Pin, $salt, [int]$p.iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $got  = $kdf.GetBytes($want.Length)
    $diff = 0
    for ($i = 0; $i -lt $want.Length; $i++) { $diff = $diff -bor ($want[$i] -bxor $got[$i]) }
    return ($diff -eq 0)
}
#endregion

#region Window layout
# Visual sample: backed-v2/mockups/index.html. Colours and sizes match it.
# Look-and-feel changes need John's approval before they go live.
$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Backed by Technical Merritt" Width="667" SizeToContent="Height"
        ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterScreen"
        FontFamily="DM Sans, Segoe UI" FontSize="13" Background="White" Foreground="#1A202C">
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#193661" BorderBrush="#F26419" BorderThickness="0,0,0,4" Padding="20,14">
      <StackPanel Orientation="Horizontal">
        <Border Width="44" Height="44" CornerRadius="22" Background="#F26419" Margin="0,0,14,0">
          <TextBlock Text="TM" Foreground="#193661" FontWeight="Bold" FontSize="15" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Backed by Technical Merritt" Foreground="White" FontSize="20" FontWeight="Bold"/>
          <TextBlock x:Name="TxtSubtitle" Text="" Foreground="#C9D6EA" FontSize="13"/>
        </StackPanel>
      </StackPanel>
    </Border>

    <Border DockPanel.Dock="Bottom" Background="#F7F9FC" BorderBrush="#E2E8F0" BorderThickness="0,1,0,0" Padding="20,12">
      <DockPanel>
        <StackPanel x:Name="FooterHome" Orientation="Horizontal" DockPanel.Dock="Right">
          <Button x:Name="BtnClose" Content="Close" Padding="18,7" Margin="8,0,0,0" MinWidth="90"/>
        </StackPanel>
        <StackPanel x:Name="FooterHomeLeft" Orientation="Horizontal">
          <Button x:Name="BtnHelp" Content="Get help from John" Padding="16,7" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" FontWeight="SemiBold"/>
          <Button x:Name="BtnMyRequests" Content="My requests" Padding="14,7" Margin="10,0,0,0" Background="White" BorderBrush="#CBD5E0"/>
        </StackPanel>
        <Button x:Name="BtnBack" Content="Back" Padding="18,7" MinWidth="90" HorizontalAlignment="Left" Visibility="Collapsed"/>
      </DockPanel>
    </Border>

    <Grid>
      <!-- Home -->
      <StackPanel x:Name="PanelHome" Margin="20,14">
        <DockPanel>
          <TextBlock x:Name="TxtChecked" DockPanel.Dock="Right" Foreground="#4A5568" FontSize="12" VerticalAlignment="Bottom"/>
          <StackPanel Orientation="Horizontal">
            <Border x:Name="DotHeadline" Width="18" Height="18" CornerRadius="9" Background="#1E7B3A" Margin="0,0,10,0">
              <TextBlock x:Name="SymHeadline" Text="" Foreground="White" FontSize="11" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <TextBlock x:Name="TxtHeadline" Text="" FontSize="18" FontWeight="SemiBold" Foreground="#193661"/>
          </StackPanel>
        </DockPanel>
        <TextBlock Text="Click any line for more" Foreground="#4A5568" FontSize="12" HorizontalAlignment="Right" Margin="0,4,0,8"/>
        <StackPanel x:Name="RowsHost"/>
        <Border x:Name="TipsBox" Background="#EEF4FB" BorderBrush="#2B6CB0" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <StackPanel>
            <TextBlock Text="Tips from John" FontWeight="SemiBold" Foreground="#193661"/>
            <StackPanel x:Name="TipsHost" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
        <Border x:Name="AllowanceBox" Background="#F7F9FC" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnAddDevice" DockPanel.Dock="Right" Content="Add a device" Padding="12,5" Background="White" BorderBrush="#CBD5E0" VerticalAlignment="Center"/>
            <TextBlock x:Name="TxtAllowance" VerticalAlignment="Center" Foreground="#193661" FontWeight="SemiBold"/>
          </DockPanel>
        </Border>
        <TextBlock x:Name="TxtNote" Text="" Foreground="#1E5E2E" Margin="0,12,0,0" TextWrapping="Wrap"/>
      </StackPanel>

      <!-- Before you ring -->
      <StackPanel x:Name="PanelBefore" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="Before you ring" FontSize="18" FontWeight="SemiBold" Foreground="#193661"/>
        <StackPanel x:Name="BeforeLines" Margin="0,8,0,0"/>
        <StackPanel Orientation="Horizontal" Margin="0,16,0,0">
          <Button x:Name="BtnScam" Content="Is this a scam?" Padding="16,7" Background="White" BorderBrush="#B42318" Foreground="#7A1A12" FontWeight="SemiBold"/>
          <Button x:Name="BtnAskHelp" Content="Get help from John" Padding="16,7" Margin="10,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" FontWeight="SemiBold"/>
        </StackPanel>
      </StackPanel>

      <!-- Help request (also used for "Is this a scam?") -->
      <StackPanel x:Name="PanelHelp" Margin="20,14" Visibility="Collapsed">
        <TextBlock x:Name="TxtHelpTitle" Text="Get help from John" FontSize="18" FontWeight="SemiBold" Foreground="#193661"/>
        <TextBlock x:Name="TxtHelpIntro" Text="" TextWrapping="Wrap" Foreground="#2D3748" Margin="0,6,0,0"/>
        <TextBlock Text="What is going on?" FontWeight="SemiBold" Margin="0,12,0,4"/>
        <TextBox x:Name="TxtMessage" MinHeight="90" AcceptsReturn="True" TextWrapping="Wrap" MaxLength="2000" VerticalScrollBarVisibility="Auto" Padding="6"/>
        <TextBlock Text="How urgent is it?" FontWeight="SemiBold" Margin="0,12,0,4"/>
        <RadioButton x:Name="RadWait" GroupName="Urgency" Content="It can wait" Margin="0,2"/>
        <RadioButton x:Name="RadToday" GroupName="Urgency" Content="Today please" Margin="0,2"/>
        <RadioButton x:Name="RadStop" GroupName="Urgency" Content="It's stopping me working" Margin="0,2"/>
        <Border x:Name="ShopBox" Background="#FFF7ED" BorderBrush="#B45309" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,10,0,0" Visibility="Collapsed">
          <TextBlock x:Name="TxtShopLine" TextWrapping="Wrap" Foreground="#7C2D12"/>
        </Border>
        <TextBlock x:Name="TxtHelpError" Text="" Foreground="#B42318" Margin="0,10,0,0" TextWrapping="Wrap"/>
        <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
          <Button x:Name="BtnSend" Content="Send to John" Padding="16,7" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" FontWeight="SemiBold"/>
        </StackPanel>
      </StackPanel>

      <!-- My requests -->
      <StackPanel x:Name="PanelRequests" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="My requests" FontSize="18" FontWeight="SemiBold" Foreground="#193661"/>
        <StackPanel x:Name="RequestsHost" Margin="0,8,0,0"/>
      </StackPanel>

      <!-- Technician PIN -->
      <StackPanel x:Name="PanelPin" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="Technician mode" FontSize="18" FontWeight="SemiBold" Foreground="#193661"/>
        <TextBlock Text="Enter the technician PIN to continue. Members do not need this." TextWrapping="Wrap" Margin="0,6,0,0"/>
        <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
          <PasswordBox x:Name="TxtPin" Width="160" MaxLength="12" Padding="6"/>
          <Button x:Name="BtnUnlock" Content="Unlock" Padding="16,6" Margin="10,0,0,0" Background="White" BorderBrush="#2B6CB0" FontWeight="SemiBold"/>
        </StackPanel>
        <TextBlock x:Name="TxtPinMsg" Text="" Foreground="#B42318" Margin="0,10,0,0" TextWrapping="Wrap"/>
      </StackPanel>

      <!-- Technician panel -->
      <StackPanel x:Name="PanelTech" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="Technician panel" FontSize="18" FontWeight="SemiBold" Foreground="#193661"/>
        <TextBlock Text="Detail behind each check. Members never see this panel." Foreground="#4A5568" Margin="0,4,0,8"/>
        <StackPanel x:Name="TechRows"/>
        <TextBlock Text="Run a Backed script now" FontWeight="SemiBold" Margin="0,14,0,4"/>
        <DockPanel>
          <Button x:Name="BtnRunScript" DockPanel.Dock="Right" Content="Run this script now" Padding="12,5" Background="White" BorderBrush="#2B6CB0"/>
          <ComboBox x:Name="CmbScript" SelectedIndex="0" Padding="6,4"/>
        </DockPanel>
        <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
          <Button x:Name="BtnOpenSyncro" Content="Open this PC in Syncro" Padding="12,6" Background="White" BorderBrush="#CBD5E0"/>
          <Button x:Name="BtnToolset" Content="Launch TM Toolset" Padding="12,6" Margin="10,0,0,0" Background="White" BorderBrush="#CBD5E0"/>
        </StackPanel>
        <TextBlock x:Name="TxtTechMsg" Text="" Foreground="#1E5E2E" Margin="0,10,0,0" TextWrapping="Wrap"/>
      </StackPanel>
    </Grid>
  </DockPanel>
</Window>
'@

$Win = [Windows.Markup.XamlReader]::Parse($Xaml)
function G { param([string]$Name) return $Win.FindName($Name) }

$Brush = { param([string]$hex) return (New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex))) }
#endregion

#region Panels and footer
$script:Panel = 'home'
$script:Ini   = [ordered]@{}
$script:Rows  = @()
$script:Failures = 0
$script:LockedUntil = [datetime]::MinValue
$script:LastTechAction = Get-Date

function Show-Panel {
    param([string]$Name)
    $script:Panel = $Name
    foreach ($p in 'Home', 'Before', 'Help', 'Requests', 'Pin', 'Tech') {
        (G "Panel$p").Visibility = if ($p.ToLower() -eq $Name) { 'Visible' } else { 'Collapsed' }
    }
    $isHome = ($Name -eq 'home')
    (G 'FooterHome').Visibility     = if ($isHome) { 'Visible' } else { 'Collapsed' }
    (G 'FooterHomeLeft').Visibility = if ($isHome) { 'Visible' } else { 'Collapsed' }
    (G 'BtnBack').Visibility        = if ($isHome) { 'Collapsed' } else { 'Visible' }
    if (-not $isHome) { (G 'TxtNote').Text = '' }
}

function Reset-Gates {
    $script:Failures = 0
    $script:LockedUntil = [datetime]::MinValue
    (G 'TxtPin').Password = ''
    (G 'TxtPinMsg').Text = ''
}

function New-Row {
    param($Row)
    $style = Get-LevelStyle $Row.Level
    $border = New-Object Windows.Controls.Border
    $border.BorderBrush = & $Brush '#E2E8F0'
    $border.BorderThickness = '0,0,0,1'
    $border.Padding = '4,10'
    $border.Cursor = [Windows.Input.Cursors]::Hand

    $grid = New-Object Windows.Controls.Grid
    foreach ($w in @('Auto', '*', 'Auto', 'Auto')) {
        $cd = New-Object Windows.Controls.ColumnDefinition
        $cd.Width = if ($w -eq '*') { New-Object Windows.GridLength 1, ([Windows.GridUnitType]::Star) } else { [Windows.GridLength]::Auto }
        [void]$grid.ColumnDefinitions.Add($cd)
    }

    $dot = New-Object Windows.Controls.Border
    $dot.Width = 22; $dot.Height = 22; $dot.CornerRadius = '11'; $dot.Background = & $Brush $style.Fill
    $dot.Margin = '0,0,12,0'; $dot.VerticalAlignment = 'Top'
    $sym = New-Object Windows.Controls.TextBlock
    $sym.Text = $style.Symbol; $sym.Foreground = [Windows.Media.Brushes]::White; $sym.FontWeight = 'Bold'
    $sym.HorizontalAlignment = 'Center'; $sym.VerticalAlignment = 'Center'; $sym.FontSize = 12
    $dot.Child = $sym
    [Windows.Controls.Grid]::SetColumn($dot, 0)
    [void]$grid.Children.Add($dot)

    $mid = New-Object Windows.Controls.StackPanel
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Row.Title; $t.FontWeight = 'Bold'; $t.FontSize = 14; $t.Foreground = & $Brush '#193661'
    $x = New-Object Windows.Controls.TextBlock
    $x.Text = $Row.Text; $x.TextWrapping = 'Wrap'; $x.Foreground = & $Brush '#4A5568'
    $detail = New-Object Windows.Controls.StackPanel
    $detail.Visibility = 'Collapsed'; $detail.Margin = '0,6,0,0'
    if ($Row.Detail) {
        $d = New-Object Windows.Controls.TextBlock
        $d.Text = $Row.Detail; $d.TextWrapping = 'Wrap'; $d.Foreground = & $Brush '#2D3748'
        [void]$detail.Children.Add($d)
    }
    if ($Row.Key -eq 'backup' -and $Row.Level -ne 'ok') {
        # Neutral button, never amber or red: it is an offer, not a warning.
        $add = New-Object Windows.Controls.Button
        $add.Content = 'Add Backed Up'; $add.Padding = '12,5'; $add.Margin = '0,8,0,0'
        $add.HorizontalAlignment = 'Left'; $add.Background = [Windows.Media.Brushes]::White
        $add.BorderBrush = & $Brush '#CBD5E0'
        $add.Add_Click({
            Send-Request -Kind 'backup-add' -Subject 'Add Backed Up' -Message 'Member asked to add Backed Up to this PC.' | Out-Null
            (G 'TxtNote').Text = 'Sent. John will see it in Syncro.'
        })
        [void]$detail.Children.Add($add)
    }
    [void]$mid.Children.Add($t)
    [void]$mid.Children.Add($x)
    [void]$mid.Children.Add($detail)
    [Windows.Controls.Grid]::SetColumn($mid, 1)
    [void]$grid.Children.Add($mid)

    $word = New-Object Windows.Controls.TextBlock
    $word.Text = $style.Word; $word.FontSize = 12; $word.FontWeight = 'SemiBold'
    $word.Foreground = & $Brush $style.Fill; $word.Margin = '10,2,10,0'; $word.VerticalAlignment = 'Top'
    [Windows.Controls.Grid]::SetColumn($word, 2)
    [void]$grid.Children.Add($word)

    $chev = New-Object Windows.Controls.TextBlock
    $chev.Text = $Sym.Chevron; $chev.FontSize = 20; $chev.Foreground = & $Brush '#4A5568'; $chev.VerticalAlignment = 'Top'
    [Windows.Controls.Grid]::SetColumn($chev, 3)
    [void]$grid.Children.Add($chev)

    $border.Child = $grid
    $border.Add_MouseLeftButtonUp({
        param($s, $e)
        $body = $s.Child.Children[1].Children[2]
        if ($body.Visibility -eq 'Collapsed') { $body.Visibility = 'Visible' } else { $body.Visibility = 'Collapsed' }
    }.GetNewClosure())
    return $border
}

function Update-Home {
    $headline = Get-Headline $script:Ini $script:Rows
    (G 'TxtHeadline').Text = $headline
    $worst = Get-Worst $script:Rows
    if (-not $script:Ini -or $script:Ini.Count -eq 0) { $worst = 3 }
    $levelName = @('ok', 'info', 'warning', 'critical')[[Math]::Min($worst, 3)]
    $hs = Get-LevelStyle $levelName
    (G 'DotHeadline').Background = & $Brush $hs.Fill
    (G 'SymHeadline').Text = $hs.Symbol

    $tier = Get-Val $script:Ini 'Summary' 'Tier' ''
    $who  = Get-Val $script:Ini 'Summary' 'Member' ''
    $sub  = @(); if ($tier) { $sub += $tier }; if ($who) { $sub += $who }
    (G 'TxtSubtitle').Text = ($sub -join (' ' + $Sym.Dash + ' '))
    $checked = Get-Val $script:Ini 'Summary' 'LastChecked' ''
    (G 'TxtChecked').Text = if ($checked) { "Last checked $checked" } else { '' }

    $box = G 'RowsHost'
    $box.Children.Clear()
    foreach ($r in $script:Rows) { [void]$box.Children.Add((New-Row $r)) }

    $tipsHost = G 'TipsHost'
    $tipsHost.Children.Clear()
    $tips = @($script:Ini['Tips'].Keys | Where-Object { $_ -match '^Tip\d+$' } | Sort-Object { [int]($_ -replace 'Tip', '') })
    foreach ($k in $tips) {
        $tt = New-Object Windows.Controls.TextBlock
        $tt.Text = ([string][char]0x2022) + ' ' + $script:Ini['Tips'][$k]; $tt.TextWrapping = 'Wrap'; $tt.Margin = '0,2,0,2'
        [void]$tipsHost.Children.Add($tt)
    }
    (G 'TipsBox').Visibility = if ($tips.Count -gt 0) { 'Visible' } else { 'Collapsed' }

    $covered = Get-Val $script:Ini 'Membership' 'Covered' ''
    $allow   = Get-Val $script:Ini 'Membership' 'Allowance' ''
    if ($covered -match '^\d+$' -and $allow -match '^\d+$') {
        (G 'TxtAllowance').Text = "$covered of $allow devices covered"
        (G 'AllowanceBox').Visibility = 'Visible'
    } else { (G 'AllowanceBox').Visibility = 'Collapsed' }
}

function Update-Before {
    $box = G 'BeforeLines'
    $box.Children.Clear()
    if ($script:Ini.Contains('BeforeRing')) {
        $keys = @($script:Ini['BeforeRing'].Keys | Where-Object { $_ -match '^Line\d+$' } | Sort-Object { [int]($_ -replace 'Line', '') })
        foreach ($k in $keys) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = $script:Ini['BeforeRing'][$k]; $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,0,0,8'
            [void]$box.Children.Add($tb)
        }
    }
}

function Update-Requests {
    $box = G 'RequestsHost'
    $box.Children.Clear()
    $items = Get-History
    if ($items.Count -eq 0) {
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = 'No requests yet.'; [void]$box.Children.Add($tb); return
    }
    foreach ($i in $items) {
        $tb = New-Object Windows.Controls.TextBlock
        $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,0,0,10'
        $tb.Text = "$($i.created)  $($i.subject)`n$($i.stage)"
        [void]$box.Children.Add($tb)
    }
}

function Update-Tech {
    $box = G 'TechRows'
    $box.Children.Clear()
    foreach ($r in $script:Rows) {
        $style = Get-LevelStyle $r.Level
        $tb = New-Object Windows.Controls.TextBlock
        $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,0,0,6'
        $tb.Text = "$($r.Title) [$($style.Word)]: $($r.Text)" + $(if ($r.Detail) { "`n$($r.Detail)" } else { '' })
        [void]$box.Children.Add($tb)
    }
}
#endregion

#region Handlers
function Show-Home {
    Show-Panel 'home'
    Reset-Gates
    Load-Status
    $Win.Show()
    $Win.Activate()
}

function Load-Status {
    $script:Ini  = Read-Ini $StatusFile
    $script:Rows = Get-Rows $script:Ini
    Update-Home
}

# Help and scam forms share one panel. $script:HelpKind is 'help' or 'scam'.
$script:HelpKind = 'help'
function Open-Help {
    param([string]$Kind)
    $script:HelpKind = $Kind
    (G 'TxtMessage').Text = ''
    (G 'TxtHelpError').Text = ''
    (G 'RadWait').IsChecked = $false; (G 'RadToday').IsChecked = $false; (G 'RadStop').IsChecked = $false
    if ($Kind -eq 'scam') {
        (G 'TxtHelpTitle').Text = 'Is this a scam?'
        (G 'TxtHelpIntro').Text = 'Tell us what they said or what they asked you to do. Do not click any links, install anything or give any codes until John has looked at it.'
        (G 'RadToday').IsChecked = $true
    } else {
        (G 'TxtHelpTitle').Text = 'Get help from John'
        (G 'TxtHelpIntro').Text = 'Tell us what is going on. John sees it in Syncro and gets back to you.'
    }
    Update-ShopLine
    Show-Panel 'help'
}

function Update-ShopLine {
    $phone = Get-Val $script:Ini 'Shop' 'Phone' ''
    if ((G 'RadStop').IsChecked -eq $true) {
        $line = if ($phone) { "If it is stopping you working, ring the shop on $phone now. Do not wait for a reply." } else { 'If it is stopping you working, ring the shop now. Do not wait for a reply.' }
        (G 'TxtShopLine').Text = $line
        (G 'ShopBox').Visibility = 'Visible'
    } else {
        (G 'ShopBox').Visibility = 'Collapsed'
    }
}

$urgencyKey = {
    if ((G 'RadWait').IsChecked -eq $true) { return 'later' }
    if ((G 'RadToday').IsChecked -eq $true) { return 'today' }
    if ((G 'RadStop').IsChecked -eq $true) { return 'stopping' }
    return ''
}

(G 'RadStop').Add_Checked({ Update-ShopLine })
(G 'RadStop').Add_Unchecked({ Update-ShopLine })
(G 'RadWait').Add_Checked({ Update-ShopLine })
(G 'RadToday').Add_Checked({ Update-ShopLine })

(G 'BtnSend').Add_Click({
    $msg = (G 'TxtMessage').Text.Trim()
    $urg = & $urgencyKey
    if (-not $msg) { (G 'TxtHelpError').Text = 'Tell us what is going on, in a sentence or two.'; return }
    if (-not $urg) { (G 'TxtHelpError').Text = 'Choose how urgent it is.'; return }
    $kind = if ($script:HelpKind -eq 'scam') { 'scam' } else { 'help' }
    $short = if ($msg.Length -gt 80) { $msg.Substring(0, 80) } else { $msg }
    $id = Send-Request -Kind $kind -Subject $short -Message $msg -Urgency $urg
    (G 'TxtNote').Text = 'Sent. John will see it in Syncro. Your reference is ' + $id.Substring(0, 8).ToUpper() + '.'
    Show-Panel 'home'
})

(G 'BtnHelp').Add_Click({ Show-Panel 'before' ; Update-Before })
(G 'BtnAskHelp').Add_Click({ Open-Help 'help' })
(G 'BtnScam').Add_Click({ Open-Help 'scam' })
(G 'BtnAddDevice').Add_Click({
    Send-Request -Kind 'device' -Subject 'Add a device' -Message 'Member asked to add a device to their Backed membership.' | Out-Null
    (G 'TxtNote').Text = 'Sent. John will see it in Syncro.'
})
(G 'BtnMyRequests').Add_Click({ Update-Requests; Show-Panel 'requests' })
(G 'BtnBack').Add_Click({
    if ($script:Panel -eq 'tech' -or $script:Panel -eq 'pin') { Reset-Gates }
    Show-Panel 'home'
})
(G 'BtnClose').Add_Click({ $Win.Hide() })

# Technician PIN. The lockout counter is kept in memory, so restarting the tray
# clears it. That is acceptable for a bench gate: admin actions are checked
# again by the System script.
(G 'BtnUnlock').Add_Click({
    if ((Get-Date) -lt $script:LockedUntil) {
        (G 'TxtPinMsg').Text = 'Locked for a few minutes after too many wrong PINs. Try again later.'
        return
    }
    $pin = (G 'TxtPin').Password
    if (Test-Pin $pin) {
        $script:Failures = 0
        (G 'TxtPin').Password = ''
        (G 'TxtPinMsg').Text = ''
        Update-Tech
        (G 'TxtTechMsg').Text = ''
        if (Test-PinPlaceholder) { (G 'TxtTechMsg').Text = 'The PIN is still the placeholder 0000. Change it in script 08 before launch.' }
        $script:LastTechAction = Get-Date
        Show-Panel 'tech'
    } else {
        $script:Failures++
        if ($script:Failures -ge 5) {
            $script:LockedUntil = (Get-Date).AddMinutes(10)
            $script:Failures = 0
            (G 'TxtPinMsg').Text = 'Too many wrong PINs. Locked for 10 minutes.'
        } else {
            (G 'TxtPinMsg').Text = "That PIN is not right. $(5 - $script:Failures) tries left."
        }
        (G 'TxtPin').Password = ''
    }
})

(G 'BtnRunScript').Add_Click({
    $script:LastTechAction = Get-Date
    $num = ([string](G 'CmbScript').SelectedItem.Content -split ' ')[0]
    Send-Request -Kind 'run-script' -Subject "Run Backed script $num" -Message "Technician asked for script $num to run now." -Script $num | Out-Null
    (G 'TxtTechMsg').Text = "Sent. A ticket is raised so John can run script $num from Syncro."
})

(G 'BtnOpenSyncro').Add_Click({
    $script:LastTechAction = Get-Date
    $url = Get-Val $script:Ini 'Device' 'AssetUrl' ''
    if ($url -and $url.StartsWith($SyncroHost)) {
        Start-Process $url
        (G 'TxtTechMsg').Text = 'Opened this PC in Syncro.'
    } else {
        (G 'TxtTechMsg').Text = 'No Syncro link for this PC yet. Script 08 sets it on the next check.'
    }
})

(G 'BtnToolset').Add_Click({
    $script:LastTechAction = Get-Date
    $found = $null
    foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' -ErrorAction SilentlyContinue)) {
        foreach ($rel in @('TM Toolset.exe', 'TM Toolset\TM Toolset.exe')) {
            $p = Join-Path $d.DeviceID $rel
            if (Test-Path -LiteralPath $p) { $found = $p; break }
        }
        if ($found) { break }
    }
    if ($found) {
        Start-Process $found
        (G 'TxtTechMsg').Text = 'Started TM Toolset from the USB stick.'
    } else {
        (G 'TxtTechMsg').Text = 'TM Toolset is not on a USB stick plugged into this PC. Downloading it is not built yet.'
    }
})
#endregion

#region Tray icon
Add-Type -Namespace TMNative -Name Icons -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool DestroyIcon(System.IntPtr hIcon);'

function New-TrayIcon {
    param([System.Drawing.Color]$Dot)
    $bmp = New-Object Drawing.Bitmap 32, 32
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([Drawing.Color]::Transparent)
    $g.FillEllipse((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(242, 100, 25))), 1, 1, 30, 30)
    $font = New-Object Drawing.Font 'Segoe UI', 9, ([Drawing.FontStyle]::Bold), ([Drawing.GraphicsUnit]::Point)
    $fmt = New-Object Drawing.StringFormat
    $fmt.Alignment = [Drawing.StringAlignment]::Center; $fmt.LineAlignment = [Drawing.StringAlignment]::Center
    $g.DrawString('TM', $font, (New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(25, 54, 97))), (New-Object Drawing.RectangleF 0, 0, 32, 32), $fmt)
    $g.FillEllipse((New-Object Drawing.SolidBrush ([Drawing.Color]::White)), 18, 18, 14, 14)
    $g.FillEllipse((New-Object Drawing.SolidBrush $Dot), 20, 20, 10, 10)
    $h = $bmp.GetHicon()
    $icon = [Drawing.Icon]::FromHandle($h).Clone()
    [TMNative.Icons]::DestroyIcon($h) | Out-Null
    $g.Dispose(); $bmp.Dispose()
    return $icon
}

function Get-DotColour {
    $worst = Get-Worst $script:Rows
    if (-not $script:Ini -or $script:Ini.Count -eq 0) { $worst = 3 }
    switch ($worst) {
        0 { return [Drawing.Color]::FromArgb(30, 123, 58) }
        1 { return [Drawing.Color]::FromArgb(43, 108, 176) }
        2 { return [Drawing.Color]::FromArgb(180, 83, 9) }
        default { return [Drawing.Color]::FromArgb(180, 35, 24) }
    }
}
#endregion

#region Main
$Win.Add_Closing({
    param($s, $e)
    if (-not $Preview) { $e.Cancel = $true; $Win.Hide() }
})

$app = New-Object Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'

# Script picker for the technician panel: the twelve Backed scripts by number and name.
$scriptNames = @('01 Scam tripwire', '02 Battery health', '03 Backup check', '04 Monthly tidy-up',
    '05 Health snapshot', '06 BitLocker key backup', '07 Account record', '08 Tray status and help requests',
    '09 Monthly report', '10 App updates (winget)', '11 Restart reminder', '12 Weekly checks')
foreach ($name in $scriptNames) {
    $item = New-Object Windows.Controls.ComboBoxItem
    $item.Content = $name
    [void](G 'CmbScript').Items.Add($item)
}
(G 'CmbScript').SelectedIndex = 0

Load-Status
Show-Panel 'home'

if ($Preview) {
    $Win.Show()
    [void]$app.Run($Win)
    exit
}

$created = $false
$mutex = New-Object Threading.Mutex($true, 'Local\TM-Backed-Tray-v2', [ref]$created)
if (-not $created) { exit }

$ni = New-Object Windows.Forms.NotifyIcon
$ni.Icon = New-TrayIcon (Get-DotColour)
$ni.Text = 'Backed by Technical Merritt'
$ni.Visible = $true

$menu = New-Object Windows.Forms.ContextMenuStrip
$miOpen = New-Object Windows.Forms.ToolStripMenuItem 'Open Backed'
$miQuit = New-Object Windows.Forms.ToolStripMenuItem 'Quit Backed until next sign-in'
$miOpen.Add_Click({ Show-Home })
$miQuit.Add_Click({ $ni.Visible = $false; $app.Shutdown() })
[void]$menu.Items.Add($miOpen)
[void]$menu.Items.Add($miQuit)

$ni.Add_MouseClick({
    param($s, $e)
    if ($e.Button -eq [Windows.Forms.MouseButtons]::Left) { Show-Home; return }
    if ($e.Button -eq [Windows.Forms.MouseButtons]::Right) {
        if ([Windows.Forms.Control]::ModifierKeys -band [Windows.Forms.Keys]::Shift) {
            # Hidden entry: Shift + right-click opens the technician PIN.
            Show-Panel 'pin'
            $Win.Show(); $Win.Activate()
        } else {
            $menu.Show([Windows.Forms.Cursor]::Position)
        }
    }
})

# Refresh every minute: re-read status.ini and the icon colour. Also lock the
# technician panel after 10 minutes without use.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(60)
$timer.Add_Tick({
    $old = $ni.Icon
    Load-Status
    $ni.Icon = New-TrayIcon (Get-DotColour)
    if ($old) { $old.Dispose() }
    if (($script:Panel -eq 'tech' -or $script:Panel -eq 'pin') -and ((Get-Date) - $script:LastTechAction).TotalMinutes -ge 10) {
        Reset-Gates
        Show-Panel 'home'
    }
})
$timer.Start()

[void]$app.Run()
$ni.Visible = $false
$ni.Dispose()
#endregion
