# Backed tray (v2). Runs as the signed-in member, with no admin rights, hidden, under
# Windows PowerShell 5.1 with -STA. Delivered to C:\ProgramData\TechnicalMerritt\Backed\
# as a Syncro required file, and started at sign-in by a scheduled task (script 08).
#
# It reads status.ini (written by script 08, UTF-16 with BOM) and writes help requests as
# UTF-8 .txt files in requests\, which script 08 turns into Syncro tickets. The tray never
# holds a Syncro key.
#
# Font: Segoe UI throughout (ships with Windows 10 and 11). No font file is needed.
# ASCII ONLY: symbols are written as [char] codes, because Windows PowerShell 5.1 reads a
# UTF-8 file without a BOM as ANSI.
#
# Switches:  -Preview  show the window without the tray icon (testing)
#            -Help     open the help form straight away (used by the Start menu shortcut)

param([switch]$Preview, [switch]$Help)

$ErrorActionPreference = 'Stop'
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and -not $Preview) {
    $extra = if ($Help) { ' -Help' } else { '' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File $PSCommandPath $extra.Trim()
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

$DataDir    = 'C:\ProgramData\TechnicalMerritt\Backed'
$StatusFile = Join-Path $DataDir 'status.ini'
$PinFile    = Join-Path $DataDir 'pin.json'
$RequestDir = Join-Path $DataDir 'requests'
$Utf8NoBom  = New-Object System.Text.UTF8Encoding $false

$Sym = @{
    Tick    = [string][char]0x2713
    Cross   = [string][char]0x2715
    Bang    = '!'
    Info    = 'i'
    Chevron = [string][char]0x203A
    Dash    = [string][char]0x2013
    Dot     = [string][char]0x2022
}

# ---- Status file (the live format written by script 08) ----------------------------
# Sections in [brackets], key=value lines. Checks are item1..itemN = "state|title|detail".
function Read-Status {
    $s = [ordered]@{}
    if (-not (Test-Path -LiteralPath $StatusFile)) { return $s }
    try { $lines = [IO.File]::ReadAllLines($StatusFile) } catch { return $s }
    $sec = ''
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';')) { continue }
        if ($t -match '^\[(.+)\]$') {
            $sec = $matches[1]
            if (-not $s.Contains($sec)) { $s[$sec] = [ordered]@{} }
            continue
        }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        if (-not $s.Contains($sec)) { $s[$sec] = [ordered]@{} }
        $s[$sec][$t.Substring(0, $i)] = $t.Substring($i + 1)
    }
    return $s
}

function Get-Val {
    param($S, [string]$Section, [string]$Key, [string]$Default = '')
    if ($S -and $S.Contains($Section) -and $S[$Section].Contains($Key)) { return [string]$S[$Section][$Key] }
    return $Default
}

# All keys in a section that match a pattern, sorted by their number, as values
function Get-Numbered {
    param($S, [string]$Section, [string]$Prefix)
    if (-not $S -or -not $S.Contains($Section)) { return @() }
    $keys = @($S[$Section].Keys | Where-Object { $_ -match "^$Prefix\d+$" } | Sort-Object { [int]($_ -replace "^$Prefix", '') })
    return @($keys | ForEach-Object { [string]$S[$Section][$_] })
}

# Four levels, as in TM Toolset: alert = action needed, warn = needs a look, info, ok.
function Get-Style {
    param([string]$State)
    switch (($State + '').ToLowerInvariant()) {
        'alert' { return @{ Symbol = $Sym.Cross; Word = 'Action needed';    Fill = '#B42318'; Rank = 3 } }
        'warn'  { return @{ Symbol = $Sym.Bang;  Word = 'Needs a look';     Fill = '#B45309'; Rank = 2 } }
        'info'  { return @{ Symbol = $Sym.Info;  Word = 'For information';  Fill = '#2B6CB0'; Rank = 1 } }
        default { return @{ Symbol = $Sym.Tick;  Word = 'OK';               Fill = '#1E7B3A'; Rank = 0 } }
    }
}

# Each check line "state|title|detail" becomes an object
function Get-Checks {
    param($S)
    $items = @()
    foreach ($v in (Get-Numbered $S 'checks' 'item')) {
        $p = $v -split '\|', 3
        if ($p.Count -lt 3) { continue }
        $items += [pscustomobject]@{ State = $p[0]; Title = $p[1]; Text = $p[2] }
    }
    return ,$items
}

function Get-Overall {
    param($S)
    $o = (Get-Val $S 'status' 'overall' 'unknown').ToLowerInvariant()
    if (-not $S -or $S.Count -eq 0) { return 'unknown' }
    return $o
}

function Get-Headline {
    param($S, [string]$Overall)
    switch ($Overall) {
        'alert'   { return 'Action needed on this PC' }
        'warn'    { return 'Something needs a look' }
        'ok'      { return 'All good' }
        default   { return 'Backed is not set up on this PC yet. Ask John to check it.' }
    }
}

function Get-DotColour {
    param([string]$Overall)
    switch ($Overall) {
        'alert' { return [Drawing.Color]::FromArgb(180, 35, 24) }
        'warn'  { return [Drawing.Color]::FromArgb(180, 83, 9) }
        'ok'    { return [Drawing.Color]::FromArgb(30, 123, 58) }
        default { return [Drawing.Color]::FromArgb(43, 108, 176) }
    }
}

# ---- Requests (the live file format: Urgent line, ---, then the member's words) -----
# scam-*.txt is a scam request. help-*.txt is everything else. Script 08 reads both.
function Send-Request {
    param([string]$Kind, [string]$Urgency = '', [string]$Text)
    if (-not (Test-Path -LiteralPath $RequestDir)) { New-Item -ItemType Directory -Path $RequestDir -Force | Out-Null }
    $clean = New-Object System.Text.StringBuilder
    foreach ($ch in ([string]$Text).ToCharArray()) {
        $c = [int]$ch
        if (($c -ge 32 -and $c -le 126) -or $ch -eq "`n" -or $ch -eq "`r") { [void]$clean.Append($ch) } else { [void]$clean.Append(' ') }
    }
    $body = $clean.ToString().Trim()
    if ($body.Length -gt 2000) { $body = $body.Substring(0, 2000) }
    $urgentLine = if ($Urgency -eq 'stopping') { 'yes' } else { 'no' }
    $label = switch ($Urgency) {
        'stopping' { "It's stopping me working" }
        'today'    { 'Today please' }
        'later'    { 'It can wait' }
        default    { 'Not stated' }
    }
    $prefix = if ($Kind -eq 'scam') { 'scam' } else { 'help' }
    $ref = ([guid]::NewGuid().ToString('N')).Substring(0, 6)
    $name = '{0}-{1}-{2}.txt' -f $prefix, (Get-Date).ToString('yyyyMMdd-HHmmss'), $ref
    $final = Join-Path $RequestDir $name
    $tmp   = "$final.tmp"
    $content = "Urgent: $urgentLine`r`nUrgency: $label`r`nSent: " + (Get-Date).ToString('d MMM yyyy HH:mm') + "`r`n---`r`n$body`r`n"
    [IO.File]::WriteAllText($tmp, $content, $Utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $final -Force
    return $ref.ToUpper()
}

# ---- Technician PIN -----------------------------------------------------------------
# pin.json holds a salted PBKDF2 hash only. Script 08 writes it and sets its ACL.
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
function Test-PinPlaceholder {
    if (-not (Test-Path -LiteralPath $PinFile)) { return $false }
    try { $p = [IO.File]::ReadAllText($PinFile, [Text.Encoding]::UTF8) | ConvertFrom-Json; return ($p.placeholder -eq $true) } catch { return $false }
}

# ---- Window layout ------------------------------------------------------------------
# Segoe UI throughout. Look approved from backed-v2/mockups/panel-1 to panel-8.
$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Backed by Technical Merritt" Width="667" SizeToContent="Height"
        ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="13" Background="White" Foreground="#1A202C">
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
        <Border x:Name="AnnounceBox" Background="#EEF4FB" BorderBrush="#2B6CB0" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <StackPanel>
            <TextBlock x:Name="TxtAnnounceTitle" FontWeight="SemiBold" Foreground="#193661"/>
            <TextBlock x:Name="TxtAnnounceText" TextWrapping="Wrap" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
        <Border x:Name="NudgeBox" Background="#FFF7ED" BorderBrush="#B45309" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <StackPanel>
            <TextBlock Text="Restart reminder" FontWeight="SemiBold" Foreground="#7C2D12"/>
            <TextBlock x:Name="TxtNudgeText" TextWrapping="Wrap" Foreground="#7C2D12" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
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
        <TextBlock x:Name="TxtContact" TextWrapping="Wrap" Foreground="#193661" Margin="0,4,0,0"/>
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
          <Button x:Name="BtnPortal" Content="Open the member portal" Padding="12,6" Background="White" BorderBrush="#CBD5E0"/>
          <Button x:Name="BtnToolset" Content="Launch TM Toolset" Padding="12,6" Margin="10,0,0,0" Background="White" BorderBrush="#CBD5E0"/>
        </StackPanel>
        <TextBlock x:Name="TxtTechMsg" Text="" Foreground="#1E5E2E" Margin="0,10,0,0" TextWrapping="Wrap"/>
      </StackPanel>
    </Grid>
  </DockPanel>
</Window>
'@

$Win = [Windows.Markup.XamlReader]::Parse($Xaml)
$app = New-Object Windows.Application     # created early: the -Help path needs it before the tray starts
function G { param([string]$Name) return $Win.FindName($Name) }
$Brush = { param([string]$hex) return (New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex))) }

# ---- State -----------------------------------------------------------------------------
$script:Panel        = 'home'
$script:S            = [ordered]@{}
$script:Overall      = 'unknown'
$script:Failures     = 0
$script:LockedUntil  = [datetime]::MinValue
$script:LastTechAction = Get-Date
$script:Prefill      = ''
$script:HelpKind     = 'help'
$script:HelpOnly     = $false     # true when a -Help launch found the tray already running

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
}

function Reset-Gates {
    $script:Failures = 0
    $script:LockedUntil = [datetime]::MinValue
    (G 'TxtPin').Password = ''
    (G 'TxtPinMsg').Text = ''
}

function Set-Msg {
    param([string]$Name, [string]$Text, [string]$Colour = '#1E5E2E')
    $tb = G $Name
    $tb.Text = $Text
    $tb.Foreground = & $Brush $Colour
}

function New-Row {
    param($Item)
    $style = Get-Style $Item.State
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
    $t.Text = $Item.Title; $t.FontWeight = 'Bold'; $t.FontSize = 14; $t.Foreground = & $Brush '#193661'
    $x = New-Object Windows.Controls.TextBlock
    $x.Text = $Item.Text; $x.TextWrapping = 'Wrap'; $x.Foreground = & $Brush '#4A5568'
    $detail = New-Object Windows.Controls.StackPanel
    $detail.Visibility = 'Collapsed'; $detail.Margin = '0,6,0,0'
    $explain = New-Object Windows.Controls.TextBlock
    $explain.TextWrapping = 'Wrap'; $explain.Foreground = & $Brush '#2D3748'
    $explain.Text = "$($style.Word): $($Item.Text)"
    [void]$detail.Children.Add($explain)
    $btns = New-Object Windows.Controls.StackPanel
    $btns.Orientation = 'Horizontal'; $btns.Margin = '0,8,0,0'
    if ($Item.Title -eq 'Backups' -and $Item.State -ne 'ok') {
        # Neutral button, never amber or red: it is an offer, not a warning.
        $add = New-Object Windows.Controls.Button
        $add.Content = 'Add Backed Up'; $add.Padding = '12,5'
        $add.Background = [Windows.Media.Brushes]::White; $add.BorderBrush = & $Brush '#CBD5E0'
        $add.Add_Click({
            Send-Request -Kind 'help' -Text 'Please add Backed Up to this PC.' | Out-Null
            Set-Msg 'TxtNote' 'Sent. John will see it in Syncro.' '#1E5E2E'
        })
        [void]$btns.Children.Add($add)
    }
    if ($Item.State -ne 'ok') {
        $ask = New-Object Windows.Controls.Button
        $ask.Content = 'Ask John about this'; $ask.Padding = '12,5'; $ask.Margin = '8,0,0,0'
        $ask.Background = [Windows.Media.Brushes]::White; $ask.BorderBrush = & $Brush '#2B6CB0'
        $ask.Add_Click(({
            Open-Help 'help' ('About "' + $Item.Title + '": ' + $Item.Text)
        }).GetNewClosure())
        [void]$btns.Children.Add($ask)
    }
    [void]$detail.Children.Add($btns)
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
        $body.Visibility = if ($body.Visibility -eq 'Collapsed') { 'Visible' } else { 'Collapsed' }
    }.GetNewClosure())
    return $border
}

function Update-Home {
    $script:Overall = Get-Overall $script:S
    (G 'TxtHeadline').Text = Get-Headline $script:S $script:Overall
    $level = switch ($script:Overall) { 'alert' { 'alert' } 'warn' { 'warn' } 'ok' { 'ok' } default { 'info' } }
    $hs = Get-Style $level
    (G 'DotHeadline').Background = & $Brush $hs.Fill
    (G 'SymHeadline').Text = $hs.Symbol

    $tier   = Get-Val $script:S 'plan' 'tier' ''
    $member = Get-Val $script:S 'plan' 'member' ''
    $sub = @('Backed' + $(if ($tier) { " $tier" } else { '' }) + ' membership')
    if ($member) { $sub += $member }
    (G 'TxtSubtitle').Text = ($sub -join (' ' + $Sym.Dash + ' '))

    $checked = Get-Val $script:S 'status' 'updated' ''
    (G 'TxtChecked').Text = if ($checked) { "Last checked $checked" } else { '' }

    $box = G 'RowsHost'
    $box.Children.Clear()
    foreach ($item in (Get-Checks $script:S)) { [void]$box.Children.Add((New-Row $item)) }

    # Message from John (only when script 08 has one)
    $msgText = Get-Val $script:S 'message' 'text' ''
    $msgId   = Get-Val $script:S 'message' 'id' ''
    (G 'AnnounceBox').Visibility = if ($msgId -and $msgText) { 'Visible' } else { 'Collapsed' }
    (G 'TxtAnnounceTitle').Text = Get-Val $script:S 'message' 'title' 'A message from John'
    (G 'TxtAnnounceText').Text = $msgText

    # Restart reminder from script 11
    $nudgeText = Get-Val $script:S 'nudge' 'text' ''
    $nudgeId   = Get-Val $script:S 'nudge' 'id' ''
    (G 'NudgeBox').Visibility = if ($nudgeId -and $nudgeText) { 'Visible' } else { 'Collapsed' }
    (G 'TxtNudgeText').Text = $nudgeText

    $tipsHost = G 'TipsHost'
    $tipsHost.Children.Clear()
    $tips = Get-Numbered $script:S 'tips' 'tip'
    foreach ($tip in $tips) {
        $tt = New-Object Windows.Controls.TextBlock
        $tt.Text = $Sym.Dot + ' ' + $tip; $tt.TextWrapping = 'Wrap'; $tt.Margin = '0,2,0,2'
        [void]$tipsHost.Children.Add($tt)
    }
    (G 'TipsBox').Visibility = if ($tips.Count -gt 0) { 'Visible' } else { 'Collapsed' }

    $devices = Get-Val $script:S 'plan' 'devices' ''
    if ($devices -match '^\d+$') {
        (G 'TxtAllowance').Text = "Your membership covers $devices devices"
        (G 'AllowanceBox').Visibility = 'Visible'
    } else { (G 'AllowanceBox').Visibility = 'Collapsed' }
}

function Update-Before {
    $box = G 'BeforeLines'
    $box.Children.Clear()
    foreach ($line in (Get-Numbered $script:S 'beforering' 'line')) {
        $tb = New-Object Windows.Controls.TextBlock
        $tb.Text = $line; $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,0,0,8'
        [void]$box.Children.Add($tb)
    }
    $phone = Get-Val $script:S 'plan' 'phone' ''
    $email = Get-Val $script:S 'plan' 'email' ''
    $parts = @()
    if ($phone) { $parts += "Phone the shop on $phone" }
    if ($email) { $parts += "Email $email" }
    (G 'TxtContact').Text = ($parts -join '. ')
}

function Update-Requests {
    $box = G 'RequestsHost'
    $box.Children.Clear()
    $hist = Get-Numbered $script:S 'history' 'h'
    if ($hist.Count -eq 0) {
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = 'No requests yet.'; [void]$box.Children.Add($tb); return
    }
    foreach ($h in $hist) {
        $p = $h -split '\|', 4
        if ($p.Count -lt 4) { continue }
        $kind = if ($p[1] -eq 'scam') { 'Is this a scam?' } else { 'Help request' }
        $ticket = if ($p[2]) { " (ticket $($p[2]))" } else { '' }
        $tb = New-Object Windows.Controls.TextBlock
        $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,0,0,10'
        $tb.Text = "$($p[0])  $kind$ticket`n$($p[3])"
        [void]$box.Children.Add($tb)
    }
}

function Update-Tech {
    $box = G 'TechRows'
    $box.Children.Clear()
    $items = Get-Numbered $script:S 'technician' 'item'
    if ($items.Count -eq 0) {
        $tb = New-Object Windows.Controls.TextBlock
        $tb.Text = 'Technician detail is not available yet. Script 08 adds it at its next run.'
        $tb.TextWrapping = 'Wrap'; [void]$box.Children.Add($tb); return
    }
    foreach ($v in $items) {
        $p = $v -split '\|', 3
        if ($p.Count -lt 3) { continue }
        [void]$box.Children.Add((New-Row ([pscustomobject]@{ State = $p[0]; Title = $p[1]; Text = $p[2] })))
    }
}

function Load-Status {
    $script:S = Read-Status
    Update-Home
    Update-Before
    Update-Tech
}

function Show-Home {
    Reset-Gates
    Load-Status
    Show-Panel 'home'
    $Win.Show()
    $Win.Activate()
}

# ---- Help and scam forms ------------------------------------------------------------
function Update-ShopLine {
    $phone = Get-Val $script:S 'plan' 'phone' ''
    if ((G 'RadStop').IsChecked -eq $true) {
        $line = if ($phone) { "If it is stopping you working, ring the shop on $phone now. Do not wait for a reply." } else { 'If it is stopping you working, ring the shop now. Do not wait for a reply.' }
        (G 'TxtShopLine').Text = $line
        (G 'ShopBox').Visibility = 'Visible'
    } else {
        (G 'ShopBox').Visibility = 'Collapsed'
    }
}

function Open-Help {
    param([string]$Kind = 'help', [string]$Prefill = '')
    $script:HelpKind = $Kind
    (G 'TxtMessage').Text = $Prefill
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

function Get-Urgency {
    if ((G 'RadWait').IsChecked -eq $true)  { return 'later' }
    if ((G 'RadToday').IsChecked -eq $true) { return 'today' }
    if ((G 'RadStop').IsChecked -eq $true)  { return 'stopping' }
    return ''
}

(G 'RadStop').Add_Checked({ Update-ShopLine })
(G 'RadStop').Add_Unchecked({ Update-ShopLine })
(G 'RadWait').Add_Checked({ Update-ShopLine })
(G 'RadToday').Add_Checked({ Update-ShopLine })

(G 'BtnSend').Add_Click({
    $msg = (G 'TxtMessage').Text.Trim()
    $urg = Get-Urgency
    if (-not $msg) { (G 'TxtHelpError').Text = 'Tell us what is going on, in a sentence or two.'; return }
    if (-not $urg) { (G 'TxtHelpError').Text = 'Choose how urgent it is.'; return }
    $kind = if ($script:HelpKind -eq 'scam') { 'scam' } else { 'help' }
    $ref = Send-Request -Kind $kind -Urgency $urg -Text $msg
    Set-Msg 'TxtNote' ("Sent. John will see it in Syncro. Your reference is $ref.") '#1E5E2E'
    Show-Panel 'home'
})

(G 'BtnHelp').Add_Click({ Show-Panel 'before'; Update-Before })
(G 'BtnAskHelp').Add_Click({ Open-Help 'help' })
(G 'BtnScam').Add_Click({ Open-Help 'scam' })
(G 'BtnAddDevice').Add_Click({
    Send-Request -Kind 'help' -Text 'Please add a device to my Backed membership.' | Out-Null
    Set-Msg 'TxtNote' 'Sent. John will see it in Syncro.' '#1E5E2E'
})
(G 'BtnMyRequests').Add_Click({ Update-Requests; Show-Panel 'requests' })
(G 'BtnBack').Add_Click({
    if ($script:Panel -eq 'tech' -or $script:Panel -eq 'pin') { Reset-Gates }
    Show-Panel 'home'
})
(G 'BtnClose').Add_Click({ if ($script:HelpOnly) { $Win.Close() } else { $Win.Hide() } })

# ---- Technician mode ----------------------------------------------------------------
# The lockout counter is held in memory, so restarting the tray clears it. That is fine for
# a bench gate: admin actions are checked again by script 08 on System.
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
        $script:LastTechAction = Get-Date
        Update-Tech
        if (Test-PinPlaceholder) {
            # Amber, not green: this must not be missed before launch
            Set-Msg 'TxtTechMsg' 'The PIN is still the placeholder 0000. Change it in script 08 before launch.' '#B45309'
        } else {
            (G 'TxtTechMsg').Text = ''
        }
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
    Send-Request -Kind 'help' -Text "Please run Backed script $num on this PC now (asked from the technician panel)." | Out-Null
    Set-Msg 'TxtTechMsg' "Sent. A ticket is raised so John can run script $num from Syncro." '#1E5E2E'
})

(G 'BtnPortal').Add_Click({
    $script:LastTechAction = Get-Date
    $url = Get-Val $script:S 'plan' 'portal' ''
    if ($url -match '^https://') {
        Start-Process $url
        Set-Msg 'TxtTechMsg' 'Opened the member portal.' '#1E5E2E'
    } else {
        Set-Msg 'TxtTechMsg' 'No portal link for this customer yet.' '#B45309'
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
        Set-Msg 'TxtTechMsg' 'Started TM Toolset from the USB stick.' '#1E5E2E'
    } else {
        Set-Msg 'TxtTechMsg' 'TM Toolset is not on a USB stick plugged into this PC. Downloading it is not built yet.' '#B45309'
    }
})

# ---- Tray icon ----------------------------------------------------------------------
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

# ---- Start-up -----------------------------------------------------------------------
$Win.Add_Closing({
    param($s, $e)
    if (-not $Preview -and -not $script:HelpOnly) { $e.Cancel = $true; $Win.Hide() }
})

$app.ShutdownMode = 'OnExplicitShutdown'

# Script picker: the twelve Backed scripts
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
    if ($Help) { Open-Help 'help' }
    $Win.Show()
    [void]$app.Run($Win)
    exit
}

$created = $false
$mutex = New-Object Threading.Mutex($true, 'Local\TM-Backed-Tray-v2', [ref]$created)
if (-not $created) {
    # The tray is already running. The Start-menu "Get help" shortcut (-Help) still gets
    # its own help window, which closes when it is done. Any other launch just exits.
    if (-not $Help) { exit }
    $script:HelpOnly = $true
    $app.ShutdownMode = 'OnMainWindowClose'
    Open-Help 'help'
    [void]$app.Run($Win)
    exit
}

$ni = New-Object Windows.Forms.NotifyIcon
$ni.Icon = New-TrayIcon (Get-DotColour $script:Overall)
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
            # Hidden entry: Shift + right-click opens the technician PIN
            Show-Panel 'pin'
            $Win.Show(); $Win.Activate()
        } else {
            $menu.Show([Windows.Forms.Cursor]::Position)
        }
    }
})

# Every minute: re-read status.ini and the icon colour. Lock the technician panel after 10 minutes unused.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(60)
$timer.Add_Tick({
    $old = $ni.Icon
    Load-Status
    $ni.Icon = New-TrayIcon (Get-DotColour $script:Overall)
    if ($old) { $old.Dispose() }
    if (($script:Panel -eq 'tech' -or $script:Panel -eq 'pin') -and ((Get-Date) - $script:LastTechAction).TotalMinutes -ge 10) {
        Reset-Gates
        Show-Panel 'home'
    }
})
$timer.Start()

if ($Help) { Open-Help 'help' ; $Win.Show(); $Win.Activate() }

[void]$app.Run()
$ni.Visible = $false
$ni.Dispose()
