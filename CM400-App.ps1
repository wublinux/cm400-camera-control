param(
    [switch]$CheckOnly,
    [string]$RenderPath,
    [ValidateSet('Picture','Experiment','Info')][string]$RenderTab='Picture',
    [switch]$UiSmokeTest,
    [ValidateSet(0,1,2)][int]$UiFeatureTest=0,
    [switch]$TraySmokeTest
)
$ErrorActionPreference='Stop'
$script:cameraAppMutex=$null
$script:cameraAppMutexHeld=$false
$script:cameraShowEvent=$null
$cameraInteractive= -not ($CheckOnly -or $RenderPath -or $UiSmokeTest -or $UiFeatureTest)
if ($cameraInteractive) {
    $cameraInstanceSuffix=if ($TraySmokeTest) { '.Test.'+$PID } else { '' }
    $script:cameraAppMutex=New-Object Threading.Mutex($false,('Local\Cm400ResearchTrayApp'+$cameraInstanceSuffix))
    try { $script:cameraAppMutexHeld=$script:cameraAppMutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $script:cameraAppMutexHeld=$true }
    $script:cameraShowEvent=New-Object Threading.EventWaitHandle($false,[Threading.EventResetMode]::AutoReset,('Local\Cm400ResearchShowWindow'+$cameraInstanceSuffix))
    if (-not $script:cameraAppMutexHeld) {
        [void]$script:cameraShowEvent.Set()
        $script:cameraShowEvent.Dispose()
        $script:cameraAppMutex.Dispose()
        'Existing CM400 app notified to show its window.'
        return
    }
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not ('Cm400Research.PictureSettings' -as [type])) {
    Add-Type -Path @(
        (Join-Path $PSScriptRoot 'CameraProbe.cs'),
        (Join-Path $PSScriptRoot 'CameraCapabilities.cs'),
        (Join-Path $PSScriptRoot 'CameraMotor.cs'),
        (Join-Path $PSScriptRoot 'CameraSettings.cs'),
        (Join-Path $PSScriptRoot 'CameraFeatureExperiment.cs'),
        (Join-Path $PSScriptRoot 'CameraTray.cs')
    )
}
foreach ($cameraMethod in @('MoveMotor','SetMotorTilt','ReadMotorState','ReadPictureSettings','SetPictureSetting','TrialFeature')) {
    if (-not [Cm400Research.Probe].GetMethod($cameraMethod)) { throw '请在新的 PowerShell 进程中启动控制窗口。' }
}
$script:cameraControlRoot=$PSScriptRoot
if ($CheckOnly) {
    [ordered]@{
        CapturedAt=[DateTimeOffset]::UtcNow.ToString('o')
        MotorState=[Cm400Research.Probe]::ReadMotorState()
        Picture=[Cm400Research.Probe]::ReadPictureSettings()
        Extension=[Cm400Research.Probe]::Capture()
        Capabilities=[Cm400Research.Probe]::CaptureCapabilities()
    } | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-control-preflight.json') -Encoding utf8
    'App dependencies and read-only device checks passed; no setting or motor command sent.'
    exit 0
}

$cameraXaml=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="CM400 摄像头控制"
        Width="916" Height="652"
        WindowStyle="None" ResizeMode="CanMinimize"
        WindowStartupLocation="CenterScreen"
        Background="#0C1017"
        Foreground="#F1F5F9"
        FontFamily="Microsoft YaHei UI, Segoe UI"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display"
        TextOptions.TextRenderingMode="ClearType">
    <WindowChrome.WindowChrome>
        <WindowChrome CaptionHeight="54" CornerRadius="0" GlassFrameThickness="0" ResizeBorderThickness="0" UseAeroCaptionButtons="False"/>
    </WindowChrome.WindowChrome>
    <Window.Resources>
        <SolidColorBrush x:Key="BgCanvas" Color="#0C1017"/>
        <SolidColorBrush x:Key="BgCard" Color="#131924"/>
        <SolidColorBrush x:Key="BgCardInset" Color="#0F141E"/>
        <SolidColorBrush x:Key="BorderHairline" Color="#202B3D"/>
        <SolidColorBrush x:Key="BorderHover" Color="#334663"/>
        <SolidColorBrush x:Key="TextPrimary" Color="#F1F5F9"/>
        <SolidColorBrush x:Key="TextSecondary" Color="#94A3B8"/>
        <SolidColorBrush x:Key="TextMuted" Color="#64748B"/>
        <SolidColorBrush x:Key="AccentBlue" Color="#3B82F6"/>
        <SolidColorBrush x:Key="AccentCyan" Color="#38BDF8"/>
        <SolidColorBrush x:Key="StateGreen" Color="#10B981"/>
        <SolidColorBrush x:Key="StateAmber" Color="#F59E0B"/>
        <SolidColorBrush x:Key="StateRose" Color="#F43F5E"/>

        <LinearGradientBrush x:Key="PrimaryBtnBrush" StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#4B8BFF" Offset="0"/>
            <GradientStop Color="#2563EB" Offset="1"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="PrimaryBtnHover" StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#609AFF" Offset="0"/>
            <GradientStop Color="#3B76F6" Offset="1"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="PrimaryBtnPressed" StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#2F6CE5" Offset="0"/>
            <GradientStop Color="#1D4ED8" Offset="1"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="SliderFillBrush" StartPoint="0,0" EndPoint="1,0">
            <GradientStop Color="#2563EB" Offset="0"/>
            <GradientStop Color="#38BDF8" Offset="1"/>
        </LinearGradientBrush>
        <LinearGradientBrush x:Key="TiltFillBrush" StartPoint="0,0" EndPoint="1,0">
            <GradientStop Color="#0EA5E9" Offset="0"/>
            <GradientStop Color="#60A5FA" Offset="1"/>
        </LinearGradientBrush>

        <Style x:Key="ChromeIconButton" TargetType="Button">
            <Setter Property="Width" Value="36"/>
            <Setter Property="Height" Value="30"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="7">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1E283A"/>
                                <Setter Property="Foreground" Value="#F8FAFC"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#27344A"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ChromeCloseButton" TargetType="Button" BasedOn="{StaticResource ChromeIconButton}">
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="7">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#3B1A24"/>
                                <Setter Property="Foreground" Value="#FDA4AF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#521F2E"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryActionButton" TargetType="Button">
            <Setter Property="Height" Value="44"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Background" Value="{StaticResource PrimaryBtnBrush}"/>
            <Setter Property="BorderBrush" Value="#60A5FA"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="10,0"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{StaticResource PrimaryBtnHover}"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#93C5FD"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{StaticResource PrimaryBtnPressed}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.42"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="SecondaryActionButton" TargetType="Button">
            <Setter Property="Height" Value="44"/>
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Background" Value="#1A2232"/>
            <Setter Property="BorderBrush" Value="#2C3A52"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="10,0"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#232E42"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#3E5375"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#161D2B"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="MiniChipButton" TargetType="Button">
            <Setter Property="Height" Value="30"/>
            <Setter Property="Padding" Value="10,0"/>
            <Setter Property="Foreground" Value="#CBD5E1"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Background" Value="#172030"/>
            <Setter Property="BorderBrush" Value="#26344B"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#212E45"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#3B82F6"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#152036"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.35"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="GhostButton" TargetType="Button">
            <Setter Property="Height" Value="32"/>
            <Setter Property="Padding" Value="12,0"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Background" Value="#141B28"/>
            <Setter Property="BorderBrush" Value="#243147"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1C2638"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#394E6E"/>
                                <Setter Property="Foreground" Value="#F1F5F9"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#111722"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="AmberDangerButton" TargetType="Button">
            <Setter Property="Height" Value="46"/>
            <Setter Property="Foreground" Value="#FDE68A"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Background" Value="#241C13"/>
            <Setter Property="BorderBrush" Value="#63451A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="12,0"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#312416"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#B45309"/>
                                <Setter Property="Foreground" Value="#FEF3C7"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1D160F"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="SegmentTabButton" TargetType="RadioButton">
            <Setter Property="Height" Value="32"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="Medium"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8" Padding="14,0">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Foreground" Value="#E2E8F0"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1E293D"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#334869"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="FreqSegmentButton" TargetType="RadioButton">
            <Setter Property="Height" Value="30"/>
            <Setter Property="MinWidth" Value="74"/>
            <Setter Property="Foreground" Value="#94A3B8"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="7" Padding="12,0">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter Property="Foreground" Value="#E2E8F0"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1D365C"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#3B82F6"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="StudioSlider" TargetType="Slider">
            <Setter Property="IsMoveToPointEnabled" Value="True"/>
            <Setter Property="IsSnapToTickEnabled" Value="True"/>
            <Setter Property="TickFrequency" Value="1"/>
            <Setter Property="Height" Value="26"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Foreground" Value="{StaticResource SliderFillBrush}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Slider">
                        <Grid VerticalAlignment="Center" Background="Transparent">
                            <Border Height="5" CornerRadius="2.5" Background="#1D273A" VerticalAlignment="Center"/>
                            <Track x:Name="PART_Track" VerticalAlignment="Center">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="{x:Static Slider.DecreaseLarge}" Focusable="False" IsTabStop="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="5" CornerRadius="2.5,0,0,2.5" Background="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Slider}}" VerticalAlignment="Center"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="{x:Static Slider.IncreaseLarge}" Focusable="False" IsTabStop="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="18" Background="Transparent"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Focusable="False">
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Grid Width="18" Height="18">
                                                    <Ellipse x:Name="halo" Width="18" Height="18" Fill="#3038BDF8" Opacity="0"/>
                                                    <Ellipse x:Name="knob" Width="14" Height="14" Fill="#F8FAFC" Stroke="#38BDF8" StrokeThickness="2"/>
                                                </Grid>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="halo" Property="Opacity" Value="1"/>
                                                        <Setter TargetName="knob" Property="Stroke" Value="#7DD3FC"/>
                                                    </Trigger>
                                                    <Trigger Property="IsDragging" Value="True">
                                                        <Setter TargetName="halo" Property="Opacity" Value="1"/>
                                                        <Setter TargetName="knob" Property="Fill" Value="#E0F2FE"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.34"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ValueInputBox" TargetType="TextBox">
            <Setter Property="Width" Value="48"/>
            <Setter Property="Height" Value="26"/>
            <Setter Property="Background" Value="#0E131D"/>
            <Setter Property="Foreground" Value="#F1F5F9"/>
            <Setter Property="BorderBrush" Value="#253249"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontFamily" Value="Consolas, Microsoft YaHei UI"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="HorizontalContentAlignment" Value="Center"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="CaretBrush" Value="#38BDF8"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
                            <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center" Margin="2,0"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsFocused" Value="True">
                                <Setter TargetName="bd" Property="BorderBrush" Value="#38BDF8"/>
                                <Setter TargetName="bd" Property="Background" Value="#131B2A"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Border x:Name="RootSurface" Background="#0C1017" BorderBrush="#1F2A3E" BorderThickness="1">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="54"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="36"/>
            </Grid.RowDefinitions>

            <!-- Custom Title Bar -->
            <Border Grid.Row="0" Background="#0F141F" BorderBrush="#1B2436" BorderThickness="0,0,0,1" Padding="18,0,14,0">
                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <!-- Brand Emblem -->
                    <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                        <Border Width="30" Height="30" CornerRadius="8" Background="#162440" BorderBrush="#29487A" BorderThickness="1" Margin="0,0,11,0">
                            <Canvas Width="30" Height="30">
                                <Ellipse Canvas.Left="6" Canvas.Top="6" Width="16" Height="16" Stroke="#38BDF8" StrokeThickness="1.8"/>
                                <Ellipse Canvas.Left="10.5" Canvas.Top="10.5" Width="7" Height="7" Fill="#3B82F6"/>
                                <Ellipse Canvas.Left="12.5" Canvas.Top="12" Width="2.5" Height="2.5" Fill="#E0F2FE"/>
                            </Canvas>
                        </Border>
                        <StackPanel VerticalAlignment="Center">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <TextBlock Text="CM400" FontSize="15.5" FontWeight="Bold" Foreground="#F8FAFC"/>
                                <TextBlock Text="摄像头控制" FontSize="14" FontWeight="SemiBold" Foreground="#CBD5E1" Margin="6,0,0,0" VerticalAlignment="Bottom"/>
                                <Border Background="#152338" BorderBrush="#264066" BorderThickness="1" CornerRadius="4" Padding="6,1" Margin="9,0,0,0" VerticalAlignment="Center">
                                    <TextBlock Text="STUDIO" FontSize="9.5" FontWeight="Bold" Foreground="#60A5FA" FontFamily="Consolas"/>
                                </Border>
                            </StackPanel>
                        </StackPanel>
                    </StackPanel>

                    <!-- Connection Pill -->
                    <Border x:Name="ConnPill" Grid.Column="2" Background="#12211D" BorderBrush="#1E4B3E" BorderThickness="1" CornerRadius="13" Padding="11,4" VerticalAlignment="Center" Margin="0,0,14,0">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Ellipse x:Name="ConnDot" Width="7" Height="7" Fill="#10B981" Margin="0,0,7,0"/>
                            <TextBlock x:Name="ConnLabel" Text="正在检测摄像头…" FontSize="11.5" FontWeight="SemiBold" Foreground="#A7F3D0"/>
                        </StackPanel>
                    </Border>

                    <!-- Window Controls -->
                    <StackPanel Grid.Column="3" Orientation="Horizontal" VerticalAlignment="Center">
                        <Button x:Name="MinBtn" Style="{StaticResource ChromeIconButton}" ToolTip="最小化至托盘" Margin="0,0,4,0">
                            <Path Data="M 0,4 L 10,4" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        </Button>
                        <Button x:Name="CloseBtn" Style="{StaticResource ChromeCloseButton}" ToolTip="隐藏至系统托盘">
                            <Path Data="M 0,0 L 9,9 M 9,0 L 0,9" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                        </Button>
                    </StackPanel>
                </Grid>
            </Border>

            <!-- Main Two-Column Hardware Console -->
            <Grid Grid.Row="1" Margin="18,16,18,12">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="328"/>
                    <ColumnDefinition Width="16"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- LEFT COLUMN: Mechanical Stage (Lift + Visualizer + Electric Tilt) -->
                <Grid Grid.Column="0">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="214"/>
                        <RowDefinition Height="12"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="12"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="12"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <!-- Live Mechanical Attitude Visualizer Card -->
                    <Border Grid.Row="0" Background="#111722" BorderBrush="#202C40" BorderThickness="1" CornerRadius="14" ClipToBounds="True">
                        <Grid>
                            <!-- Ambient Studio Backlight -->
                            <Ellipse Width="230" Height="160" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-28,-30,0" IsHitTestVisible="False">
                                <Ellipse.Fill>
                                    <RadialGradientBrush>
                                        <GradientStop Color="#2438BDF8" Offset="0"/>
                                        <GradientStop Color="#000C1017" Offset="1"/>
                                    </RadialGradientBrush>
                                </Ellipse.Fill>
                            </Ellipse>

                            <!-- Technical Blueprint Vector Stage -->
                            <Canvas Width="326" Height="212" ClipToBounds="True">
                                <!-- Subtle Horizon & Reference Grid -->
                                <Line X1="16" Y1="102" X2="310" Y2="102" Stroke="#1B2537" StrokeThickness="1" StrokeDashArray="3,4"/>
                                <Line X1="126" Y1="34" X2="126" Y2="176" Stroke="#182233" StrokeThickness="1" StrokeDashArray="2,4"/>
                                <!-- Angle Arc Gauge near front -->
                                <Path Data="M 222,78 A 94,94 0 0 1 222,130" Stroke="#23344D" StrokeThickness="1.2"/>
                                <Line X1="218" Y1="80" X2="224" Y2="78" Stroke="#38BDF8" StrokeThickness="1.3"/>
                                <Line X1="218" Y1="128" X2="224" Y2="130" Stroke="#3B82F6" StrokeThickness="1.3"/>

                                <!-- Rising Assembly (Clipped cleanly above housing slot) -->
                                <Canvas Canvas.Left="0" Canvas.Top="0" Width="326" Height="162" ClipToBounds="True">
                                    <Canvas x:Name="CamLiftAssembly" Canvas.Left="96" Canvas.Top="68">
                                        <Canvas.RenderTransform>
                                            <TranslateTransform x:Name="CamLiftTranslate" X="0" Y="0"/>
                                        </Canvas.RenderTransform>

                                        <!-- Strictly Vertical Telescoping Neck Stem (does NOT rotate) -->
                                        <Rectangle Canvas.Left="21" Canvas.Top="40" Width="18" Height="64" RadiusX="3" RadiusY="3" Stroke="#2D3C56" StrokeThickness="1">
                                            <Rectangle.Fill>
                                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                                    <GradientStop Color="#1A2333" Offset="0"/>
                                                    <GradientStop Color="#263349" Offset="0.5"/>
                                                    <GradientStop Color="#141C29" Offset="1"/>
                                                </LinearGradientBrush>
                                            </Rectangle.Fill>
                                        </Rectangle>

                                        <!-- Pivoting Camera Head + Optical Beam -->
                                        <Canvas x:Name="CamHeadGroup" Canvas.Left="0" Canvas.Top="0">
                                            <Canvas.RenderTransform>
                                                <RotateTransform x:Name="CamTiltRotate" Angle="14" CenterX="30" CenterY="30"/>
                                            </Canvas.RenderTransform>

                                            <!-- Optical FOV Beam Cone -->
                                            <Polygon x:Name="CamFovCone" Points="60,24 220,-18 220,76 60,36">
                                                <Polygon.Fill>
                                                    <LinearGradientBrush StartPoint="0,0.5" EndPoint="1,0.5">
                                                        <GradientStop Color="#4438BDF8" Offset="0"/>
                                                        <GradientStop Color="#1638BDF8" Offset="0.55"/>
                                                        <GradientStop Color="#0038BDF8" Offset="1"/>
                                                    </LinearGradientBrush>
                                                </Polygon.Fill>
                                            </Polygon>
                                            <Line x:Name="CamOpticalAxis" X1="62" Y1="30" X2="212" Y2="30" Stroke="#7038BDF8" StrokeThickness="1" StrokeDashArray="4,4"/>

                                            <!-- Camera Body Side Profile -->
                                            <Border Canvas.Left="6" Canvas.Top="6" Width="50" Height="48" CornerRadius="10" BorderBrush="#3E5270" BorderThickness="1.2">
                                                <Border.Background>
                                                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                                                        <GradientStop Color="#2D3A50" Offset="0"/>
                                                        <GradientStop Color="#171F2E" Offset="1"/>
                                                    </LinearGradientBrush>
                                                </Border.Background>
                                            </Border>
                                            <!-- Front Glass & Lens Barrel -->
                                            <Rectangle Canvas.Left="52" Canvas.Top="14" Width="9" Height="32" RadiusX="3" RadiusY="3" Fill="#0D1420" Stroke="#38BDF8" StrokeThickness="1.2"/>
                                            <Rectangle Canvas.Left="58" Canvas.Top="20" Width="5" Height="20" RadiusX="2" RadiusY="2" Fill="#1E3A5F"/>
                                            <!-- Active LED Dot -->
                                            <Ellipse x:Name="CamHeadLed" Canvas.Left="16" Canvas.Top="16" Width="5.5" Height="5.5" Fill="#10B981"/>
                                            <!-- Pivot Pin Accent -->
                                            <Ellipse Canvas.Left="26" Canvas.Top="26" Width="8" Height="8" Fill="#0F172A" Stroke="#546885" StrokeThickness="1.3"/>
                                        </Canvas>
                                    </Canvas>
                                </Canvas>

                                <!-- TV Top Magnetic Housing Base -->
                                <Border Canvas.Left="30" Canvas.Top="160" Width="266" Height="23" CornerRadius="6" BorderBrush="#2C3A52" BorderThickness="1">
                                    <Border.Background>
                                        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                                            <GradientStop Color="#1E283A" Offset="0"/>
                                            <GradientStop Color="#121823" Offset="1"/>
                                        </LinearGradientBrush>
                                    </Border.Background>
                                    <Grid>
                                        <Rectangle Width="66" Height="3" Fill="#0B0F17" VerticalAlignment="Top" HorizontalAlignment="Left" Margin="63,0,0,0"/>
                                        <TextBlock Text="SKYWORTH · CM400" FontSize="9" FontFamily="Consolas" Foreground="#475569" VerticalAlignment="Center" HorizontalAlignment="Right" Margin="0,0,12,0"/>
                                    </Grid>
                                </Border>
                            </Canvas>

                            <!-- HUD Overlay: Top-Left Mechanical State Pill -->
                            <Border x:Name="LiftStatePill" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="14,12,0,0" Background="#122320" BorderBrush="#1F5143" BorderThickness="1" CornerRadius="8" Padding="9,3">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <Ellipse x:Name="LiftStateDot" Width="6" Height="6" Fill="#10B981" Margin="0,0,6,0"/>
                                    <TextBlock x:Name="LiftStateText" Text="检测中" FontSize="11" FontWeight="SemiBold" Foreground="#A7F3D0"/>
                                </StackPanel>
                            </Border>

                            <!-- HUD Overlay: Top-Right Tilt Digital Readout -->
                            <StackPanel HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,10,14,0">
                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Bottom">
                                    <TextBlock x:Name="HudTiltNumber" Text="20" FontSize="22" FontWeight="Bold" FontFamily="Consolas" Foreground="#F8FAFC"/>
                                    <TextBlock Text="/20" FontSize="11" FontFamily="Consolas" Foreground="#64748B" VerticalAlignment="Bottom" Margin="2,0,0,4"/>
                                </StackPanel>
                                <TextBlock x:Name="HudTiltMeta" Text="0x14 · 最低头" FontSize="10.5" FontFamily="Consolas, Microsoft YaHei UI" Foreground="#38BDF8" HorizontalAlignment="Right" Margin="0,-2,0,0"/>
                            </StackPanel>

                            <!-- HUD Overlay: Bottom Micro Legend -->
                            <TextBlock x:Name="HudStageNote" Text="单轴滑槽联动 · 10 最抬头 → 20 最低头" FontSize="10.5" Foreground="#64748B" HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="14,0,0,7"/>
                        </Grid>
                    </Border>

                    <!-- Dual Tactile Lift Buttons -->
                    <Grid Grid.Row="2">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="10"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Button x:Name="UpBtn" Grid.Column="0" Style="{StaticResource PrimaryActionButton}">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <Path Data="M 5,11 L 5,1 M 1,5 L 5,1 L 9,5" Stroke="White" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                <TextBlock Text="升起摄像头" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="DownBtn" Grid.Column="2" Style="{StaticResource SecondaryActionButton}">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <Path Data="M 5,1 L 5,11 M 1,7 L 5,11 L 9,7" Stroke="#CBD5E1" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                <TextBlock Text="收回隐藏" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                    </Grid>

                    <!-- Precision Electric Tilt Card -->
                    <Border Grid.Row="4" Background="#131924" BorderBrush="#202B3D" BorderThickness="1" CornerRadius="14" Padding="15,13,15,13">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>

                            <Grid Grid.Row="0">
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="电动俯仰" FontSize="13.5" FontWeight="SemiBold" Foreground="#F1F5F9"/>
                                    <Border Background="#142336" BorderBrush="#213C5E" BorderThickness="1" CornerRadius="4" Padding="5,1" Margin="8,0,0,0" VerticalAlignment="Center">
                                        <TextBlock Text="11 档" FontSize="10" Foreground="#38BDF8"/>
                                    </Border>
                                </StackPanel>
                                <TextBlock x:Name="TiltReadout" Text="未读取" FontSize="11.5" Foreground="#94A3B8" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                            </Grid>

                            <Grid Grid.Row="1" Margin="0,12,0,4">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="抬头" FontSize="11" Foreground="#64748B" VerticalAlignment="Center" Margin="0,0,8,0"/>
                                <Slider x:Name="TiltSlider" Grid.Column="1" Minimum="10" Maximum="20" Value="20" Style="{StaticResource StudioSlider}" Foreground="{StaticResource TiltFillBrush}"/>
                                <TextBlock Grid.Column="2" Text="低头" FontSize="11" Foreground="#64748B" VerticalAlignment="Center" Margin="8,0,0,0"/>
                            </Grid>

                            <!-- Precision 11-step Clickable Scale Bar -->
                            <Grid Grid.Row="2" Margin="0,4,0,2">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <UniformGrid x:Name="TiltStepBar" Grid.Row="0" Columns="11" Height="16"/>
                                <Grid Grid.Row="1" Margin="2,3,2,0">
                                    <TextBlock Text="10 (0x0A)" FontSize="9.5" FontFamily="Consolas" Foreground="#475569" HorizontalAlignment="Left"/>
                                    <TextBlock Text="15" FontSize="9.5" FontFamily="Consolas" Foreground="#475569" HorizontalAlignment="Center"/>
                                    <TextBlock Text="20 (0x14)" FontSize="9.5" FontFamily="Consolas" Foreground="#475569" HorizontalAlignment="Right"/>
                                </Grid>
                            </Grid>

                            <!-- Tactile Step & Quick Preset Bar -->
                            <Grid Grid.Row="4">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="6"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="6"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="6"/>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="6"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <Button x:Name="TiltUpBtn" Grid.Column="0" Content="−" Width="32" FontSize="15" FontWeight="Bold" Padding="0" Style="{StaticResource MiniChipButton}" ToolTip="抬头 1 档"/>
                                <Button x:Name="TiltPreset10" Grid.Column="2" Content="最抬 10" Padding="4,0" Style="{StaticResource MiniChipButton}"/>
                                <Button x:Name="TiltPreset15" Grid.Column="4" Content="居中 15" Padding="4,0" Style="{StaticResource MiniChipButton}"/>
                                <Button x:Name="TiltPreset20" Grid.Column="6" Content="最俯 20" Padding="4,0" Style="{StaticResource MiniChipButton}"/>
                                <Button x:Name="TiltDownBtn" Grid.Column="8" Content="+" Width="32" FontSize="15" FontWeight="Bold" Padding="0" Style="{StaticResource MiniChipButton}" ToolTip="低头 1 档"/>
                            </Grid>
                        </Grid>
                    </Border>

                    <!-- Left Quick Utility Row -->
                    <Grid Grid.Row="6">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="10"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Button x:Name="ReconnectBtn" Grid.Column="0" Style="{StaticResource GhostButton}" Height="36">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <Path Data="M 10,5 A 5,5 0 1 1 8.5,1.5 M 9,0.5 L 9.5,3.5 L 6.5,3.2" Stroke="#94A3B8" StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round" VerticalAlignment="Center" Margin="0,0,7,0"/>
                                <TextBlock Text="读取当前值" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                        <Button x:Name="PreviewBtn" Grid.Column="2" Style="{StaticResource GhostButton}" Height="36">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <Path Data="M 1,6 C 3,2 9,2 11,6 C 9,10 3,10 1,6 Z M 6,4.2 A 1.8,1.8 0 1 0 6,7.8 A 1.8,1.8 0 1 0 6,4.2" Stroke="#38BDF8" StrokeThickness="1.3" VerticalAlignment="Center" Margin="0,0,7,0"/>
                                <TextBlock Text="打开画面预览" VerticalAlignment="Center"/>
                            </StackPanel>
                        </Button>
                    </Grid>
                </Grid>

                <!-- RIGHT COLUMN: Segmented Studio Panels -->
                <Border Grid.Column="2" Background="#131924" BorderBrush="#202B3D" BorderThickness="1" CornerRadius="14" Padding="18,14,18,14">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="14"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <!-- Top Header with Segmented Pill Tabs -->
                        <Grid Grid.Row="0">
                            <Border Background="#0D121B" BorderBrush="#1C2638" BorderThickness="1" CornerRadius="10" Padding="3" HorizontalAlignment="Left">
                                <StackPanel Orientation="Horizontal">
                                    <RadioButton x:Name="TabPictureBtn" Content="画面调节" GroupName="MainTabs" IsChecked="True" Style="{StaticResource SegmentTabButton}"/>
                                    <RadioButton x:Name="TabExperimentBtn" Content="扩展实验" GroupName="MainTabs" Style="{StaticResource SegmentTabButton}"/>
                                    <RadioButton x:Name="TabInfoBtn" Content="设备信息" GroupName="MainTabs" Style="{StaticResource SegmentTabButton}"/>
                                </StackPanel>
                            </Border>

                            <Button x:Name="DefaultsBtn" Content="恢复默认画面" Style="{StaticResource GhostButton}" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <!-- TAB 1: Picture Studio -->
                        <Grid x:Name="PanelPicture" Grid.Row="2" Visibility="Visible">
                            <Grid.RowDefinitions>
                                <RowDefinition Height="*"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>

                            <!-- 7 Picture Sliders Host -->
                            <StackPanel x:Name="PictureRowsHost" Grid.Row="0" VerticalAlignment="Top"/>

                            <!-- Anti-Flicker Segmented Row -->
                            <Border Grid.Row="1" Background="#0F141E" BorderBrush="#1C2638" BorderThickness="1" CornerRadius="10" Padding="14,10" Margin="0,8,0,10">
                                <Grid>
                                    <Grid.ColumnDefinitions>
                                        <ColumnDefinition Width="86"/>
                                        <ColumnDefinition Width="Auto"/>
                                        <ColumnDefinition Width="*"/>
                                    </Grid.ColumnDefinitions>
                                    <TextBlock Grid.Column="0" Text="抗闪烁频率" FontSize="12.5" Foreground="#CBD5E1" VerticalAlignment="Center"/>
                                    <Border Grid.Column="1" Background="#0B0F17" BorderBrush="#1E293B" BorderThickness="1" CornerRadius="8" Padding="2">
                                        <StackPanel Orientation="Horizontal">
                                            <RadioButton x:Name="Freq50Btn" Content="50 Hz" GroupName="PowerFreq" Style="{StaticResource FreqSegmentButton}"/>
                                            <RadioButton x:Name="Freq60Btn" Content="60 Hz" GroupName="PowerFreq" Style="{StaticResource FreqSegmentButton}"/>
                                        </StackPanel>
                                    </Border>
                                    <TextBlock x:Name="FreqReadout" Grid.Column="2" Text="未读取" FontSize="11.5" Foreground="#64748B" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                                </Grid>
                            </Border>

                            <TextBlock Grid.Row="2" Text="拖动滑块或输入数值后自动防抖下发并校验回读。启动与“读取当前值”仅作只读检测。" FontSize="11" Foreground="#64748B"/>
                        </Grid>

                        <!-- TAB 2: Extension Unit Lab -->
                        <StackPanel x:Name="PanelExperiment" Grid.Row="2" Visibility="Collapsed">
                            <Border Background="#1B1610" BorderBrush="#523A18" BorderThickness="1" CornerRadius="12" Padding="16,14" Margin="0,0,0,14">
                                <StackPanel>
                                    <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
                                        <Border Background="#3B270F" CornerRadius="5" Padding="6,2" Margin="0,0,8,0">
                                            <TextBlock Text="实验入口" FontSize="10.5" FontWeight="SemiBold" Foreground="#FBBF24"/>
                                        </Border>
                                        <TextBlock Text="UVC 扩展项 5（复位/未公开用途）" FontSize="13.5" FontWeight="SemiBold" Foreground="#FDE68A" VerticalAlignment="Center"/>
                                    </StackPanel>
                                    <TextBlock TextWrapping="Wrap" FontSize="12" LineHeight="20" Foreground="#D6C7B2"
                                               Text="已实测：向扩展项 5 写入值 1 或 2 均会触发设备短时断连复位，原预览画面中断；控制接口恢复后程序会自动尝试还原画面参数，视频需手动刷新预览。"/>
                                </StackPanel>
                            </Border>

                            <Grid Margin="0,0,0,14">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="12"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Button x:Name="FeatureOneBtn" Grid.Column="0" Content="发送测试值 1  (0x01)" Style="{StaticResource AmberDangerButton}"/>
                                <Button x:Name="FeatureTwoBtn" Grid.Column="2" Content="发送测试值 2  (0x02)" Style="{StaticResource AmberDangerButton}"/>
                            </Grid>

                            <Border Background="#0E131D" BorderBrush="#1D273A" BorderThickness="1" CornerRadius="10" Padding="14,12" Margin="0,0,0,14">
                                <StackPanel>
                                    <TextBlock Text="本次试验状态" FontSize="11" Foreground="#64748B" Margin="0,0,0,5"/>
                                    <TextBlock x:Name="ExperimentStatus" Text="尚未发送本次试验。" FontSize="12.5" Foreground="#E2E8F0" TextWrapping="Wrap"/>
                                </StackPanel>
                            </Border>

                            <Border Background="#101B28" BorderBrush="#1E3652" BorderThickness="1" CornerRadius="10" Padding="14,12">
                                <StackPanel>
                                    <TextBlock Text="电动俯仰说明" FontSize="11.5" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,4"/>
                                    <TextBlock TextWrapping="Wrap" FontSize="12" LineHeight="19" Foreground="#94A3B8"
                                               Text="电动俯仰控制已实测定位在扩展项 4（0x0A–0x14 / 10–20 共 11 档），与扩展项 5 无关。请直接使用左侧的电动俯仰滑块与快捷预设按钮进行调节。"/>
                                </StackPanel>
                            </Border>
                        </StackPanel>

                        <!-- TAB 3: Hardware Telemetry & Specs -->
                        <StackPanel x:Name="PanelInfo" Grid.Row="2" Visibility="Collapsed">
                            <!-- Identity Grid -->
                            <Grid Margin="0,0,0,12">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="10"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Border Grid.Column="0" Background="#0F141E" BorderBrush="#1E293B" BorderThickness="1" CornerRadius="10" Padding="13,10">
                                    <StackPanel>
                                        <TextBlock Text="设备型号 / USB 硬件 ID" FontSize="10.5" Foreground="#64748B"/>
                                        <TextBlock Text="SKYWORTH CM400" FontSize="13.5" FontWeight="SemiBold" Foreground="#F1F5F9" Margin="0,4,0,2"/>
                                        <TextBlock Text="VID 0603 · PID 8612 · UVC XU5" FontSize="11" FontFamily="Consolas" Foreground="#38BDF8"/>
                                    </StackPanel>
                                </Border>
                                <Border Grid.Column="2" Background="#0F141E" BorderBrush="#1E293B" BorderThickness="1" CornerRadius="10" Padding="13,10">
                                    <StackPanel>
                                        <TextBlock Text="光学模组与机械行程" FontSize="10.5" Foreground="#64748B"/>
                                        <TextBlock Text="2.95 mm · F2.0 · 73° 视角" FontSize="13.5" FontWeight="SemiBold" Foreground="#F1F5F9" Margin="0,4,0,2"/>
                                        <TextBlock Text="电动升降 + 11 档俯仰（5°–14°）" FontSize="11" Foreground="#10B981"/>
                                    </StackPanel>
                                </Border>
                            </Grid>

                            <!-- Verified Capabilities Chips -->
                            <Border Background="#0F141E" BorderBrush="#1E293B" BorderThickness="1" CornerRadius="10" Padding="13,10" Margin="0,0,0,12">
                                <StackPanel>
                                    <TextBlock Text="已验证控制协议（扩展项 4 + 标准 UVC）" FontSize="10.5" Foreground="#64748B" Margin="0,0,0,8"/>
                                    <WrapPanel>
                                        <Border Background="#132338" BorderBrush="#244269" BorderThickness="1" CornerRadius="6" Padding="8,3" Margin="0,0,6,6">
                                            <TextBlock Text="升降 0x01 / 0x02" FontSize="11" Foreground="#93C5FD"/>
                                        </Border>
                                        <Border Background="#11262D" BorderBrush="#1D4B5A" BorderThickness="1" CornerRadius="6" Padding="8,3" Margin="0,0,6,6">
                                            <TextBlock Text="电动俯仰 0x0A–0x14" FontSize="11" Foreground="#7DD3FC"/>
                                        </Border>
                                        <Border Background="#13231E" BorderBrush="#1F4D3E" BorderThickness="1" CornerRadius="6" Padding="8,3" Margin="0,0,6,6">
                                            <TextBlock Text="变焦 0–40" FontSize="11" Foreground="#6EE7B7"/>
                                        </Border>
                                        <Border Background="#181F2D" BorderBrush="#2C384F" BorderThickness="1" CornerRadius="6" Padding="8,3" Margin="0,0,6,6">
                                            <TextBlock Text="7 项画面参数 + 50/60Hz" FontSize="11" Foreground="#CBD5E1"/>
                                        </Border>
                                        <Border Background="#1D1924" BorderBrush="#352B47" BorderThickness="1" CornerRadius="6" Padding="8,3" Margin="0,0,6,6">
                                            <TextBlock Text="无 USB 音频接口" FontSize="11" Foreground="#C4B5FD"/>
                                        </Border>
                                    </WrapPanel>
                                </StackPanel>
                            </Border>

                            <!-- Declared Video Formats Table -->
                            <Border Background="#0F141E" BorderBrush="#1E293B" BorderThickness="1" CornerRadius="10" Padding="13,10">
                                <StackPanel>
                                    <TextBlock Text="视频流格式（设备描述符与 DirectShow 交叉声明）" FontSize="10.5" Foreground="#64748B" Margin="0,0,0,8"/>
                                    <UniformGrid x:Name="FormatGrid" Columns="2"/>
                                </StackPanel>
                            </Border>
                        </StackPanel>
                    </Grid>
                </Border>
            </Grid>

            <!-- Bottom Status Bar -->
            <Border Grid.Row="2" Background="#0A0E14" BorderBrush="#182030" BorderThickness="0,1,0,0" Padding="18,0">
                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                        <Ellipse x:Name="StatusDot" Width="6" Height="6" Fill="#38BDF8" Margin="0,0,8,0"/>
                        <TextBlock x:Name="StatusText" Text="准备就绪。" FontSize="11.5" Foreground="#CBD5E1" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                    <TextBlock Grid.Column="1" Text="关闭窗口将隐藏至系统托盘 · 右键可快速升降" FontSize="11" Foreground="#475569" VerticalAlignment="Center" Margin="12,0,0,0"/>
                </Grid>
            </Border>
        </Grid>
    </Border>
</Window>
'@

$script:cameraConnected=$false
$script:cameraBusy=$false
$script:cameraUiRefresh=$false
$script:cameraLiftState='Unknown'
$script:cameraDisplayTilt=20
$script:pendingTiltLevel=$null
$script:cameraRows=[ordered]@{}
$script:pendingPictureSettings=@{}
$script:cameraLatestSettings=$null
$script:cameraBeforeFeature=$null
$script:cameraRecoveryAttempts=0
$script:cameraExitRequested=$false
$script:cameraTrayHintShown=$false
$script:cameraTrayIcon=$null
$script:cameraTrayMenu=$null
$script:cameraOwnedIcon=$null
$script:cameraTrayUp=$null
$script:cameraTrayDown=$null
$script:cameraTrayRead=$null

$xmlReader=New-Object System.Xml.XmlNodeReader ([xml]$cameraXaml)
$cameraWindow=[Windows.Markup.XamlReader]::Load($xmlReader)
$xmlReader.Dispose()

function Get-UiElement([string]$Name) {
    $el=$cameraWindow.FindName($Name)
    if ($null -eq $el) { throw ('Missing XAML element: '+$Name) }
    return $el
}
function New-Brush([string]$Hex) {
    $b=[Windows.Media.BrushConverter]::new().ConvertFromString($Hex)
    $b.Freeze()
    return $b
}
function Write-CameraLog([string]$File,$Result) {
    try { $Result | ConvertTo-Json -Depth 12 -Compress | Add-Content -LiteralPath (Join-Path $script:cameraControlRoot $File) -Encoding utf8 }
    catch { }
}
function Write-CameraError($ErrorRecord) {
    try { ([DateTimeOffset]::UtcNow.ToString('o')+' '+$ErrorRecord.Exception.Message) | Add-Content -LiteralPath (Join-Path $script:cameraControlRoot 'cm400-control-errors.log') -Encoding utf8 }
    catch { }
}

$brushGreen=New-Brush '#10B981'
$brushGreenText=New-Brush '#6EE7B7'
$brushGreenBg=New-Brush '#11241E'
$brushGreenBorder=New-Brush '#1E5242'
$brushAmber=New-Brush '#F59E0B'
$brushAmberText=New-Brush '#FCD34D'
$brushAmberBg=New-Brush '#241B10'
$brushAmberBorder=New-Brush '#5C4018'
$brushRose=New-Brush '#F43F5E'
$brushRoseText=New-Brush '#FDA4AF'
$brushRoseBg=New-Brush '#28131A'
$brushRoseBorder=New-Brush '#632437'
$brushCyan=New-Brush '#38BDF8'
$brushCyanHi=New-Brush '#BAE6FD'
$brushBlueFill=New-Brush '#1D4ED8'
$brushBlueRim=New-Brush '#3B82F6'
$brushStepOffBg=New-Brush '#172030'
$brushStepOffRim=New-Brush '#25334A'
$brushStepDimRim=New-Brush '#222F44'
$brushMuted=New-Brush '#64748B'
$brushSecondary=New-Brush '#94A3B8'

$uiRoot=Get-UiElement 'RootSurface'
$uiConnPill=Get-UiElement 'ConnPill'
$uiConnDot=Get-UiElement 'ConnDot'
$uiConnLabel=Get-UiElement 'ConnLabel'
$uiMinBtn=Get-UiElement 'MinBtn'
$uiCloseBtn=Get-UiElement 'CloseBtn'
$uiCamTiltRotate=Get-UiElement 'CamTiltRotate'
$uiCamLiftTranslate=Get-UiElement 'CamLiftTranslate'
$uiCamFovCone=Get-UiElement 'CamFovCone'
$uiCamOpticalAxis=Get-UiElement 'CamOpticalAxis'
$uiCamHeadLed=Get-UiElement 'CamHeadLed'
$uiLiftStatePill=Get-UiElement 'LiftStatePill'
$uiLiftStateDot=Get-UiElement 'LiftStateDot'
$uiLiftStateText=Get-UiElement 'LiftStateText'
$uiHudTiltNumber=Get-UiElement 'HudTiltNumber'
$uiHudTiltMeta=Get-UiElement 'HudTiltMeta'
$uiUpBtn=Get-UiElement 'UpBtn'
$uiDownBtn=Get-UiElement 'DownBtn'
$uiTiltReadout=Get-UiElement 'TiltReadout'
$uiTiltSlider=Get-UiElement 'TiltSlider'
$uiTiltStepBar=Get-UiElement 'TiltStepBar'
$uiTiltUpBtn=Get-UiElement 'TiltUpBtn'
$uiTiltDownBtn=Get-UiElement 'TiltDownBtn'
$uiTiltPreset10=Get-UiElement 'TiltPreset10'
$uiTiltPreset15=Get-UiElement 'TiltPreset15'
$uiTiltPreset20=Get-UiElement 'TiltPreset20'
$uiReconnectBtn=Get-UiElement 'ReconnectBtn'
$uiPreviewBtn=Get-UiElement 'PreviewBtn'
$uiDefaultsBtn=Get-UiElement 'DefaultsBtn'
$uiTabPicture=Get-UiElement 'TabPictureBtn'
$uiTabExperiment=Get-UiElement 'TabExperimentBtn'
$uiTabInfo=Get-UiElement 'TabInfoBtn'
$uiPanelPicture=Get-UiElement 'PanelPicture'
$uiPanelExperiment=Get-UiElement 'PanelExperiment'
$uiPanelInfo=Get-UiElement 'PanelInfo'
$uiPictureRowsHost=Get-UiElement 'PictureRowsHost'
$uiFreq50Btn=Get-UiElement 'Freq50Btn'
$uiFreq60Btn=Get-UiElement 'Freq60Btn'
$uiFreqReadout=Get-UiElement 'FreqReadout'
$uiFeatureOneBtn=Get-UiElement 'FeatureOneBtn'
$uiFeatureTwoBtn=Get-UiElement 'FeatureTwoBtn'
$uiExperimentStatus=Get-UiElement 'ExperimentStatus'
$uiFormatGrid=Get-UiElement 'FormatGrid'
$uiStatusDot=Get-UiElement 'StatusDot'
$uiStatusText=Get-UiElement 'StatusText'

$cameraWindow.Add_SourceInitialized({
    $helper=New-Object Windows.Interop.WindowInteropHelper($cameraWindow)
    [Cm400Research.TrayNative]::ApplyModernWindowChrome($helper.Handle)
})

function Set-CameraTab([string]$TabName) {
    $uiPanelPicture.Visibility=if ($TabName -eq 'Picture') { 'Visible' } else { 'Collapsed' }
    $uiPanelExperiment.Visibility=if ($TabName -eq 'Experiment') { 'Visible' } else { 'Collapsed' }
    $uiPanelInfo.Visibility=if ($TabName -eq 'Info') { 'Visible' } else { 'Collapsed' }
    $uiDefaultsBtn.Visibility=if ($TabName -eq 'Picture') { 'Visible' } else { 'Hidden' }
    $uiTabPicture.IsChecked=($TabName -eq 'Picture')
    $uiTabExperiment.IsChecked=($TabName -eq 'Experiment')
    $uiTabInfo.IsChecked=($TabName -eq 'Info')
}
$uiTabPicture.Add_Click({ Set-CameraTab 'Picture' })
$uiTabExperiment.Add_Click({ Set-CameraTab 'Experiment' })
$uiTabInfo.Add_Click({ Set-CameraTab 'Info' })

function Set-StatusMessage([string]$Message,$DotBrush=$brushCyan) {
    $uiStatusText.Text=$Message
    $uiStatusDot.Fill=$DotBrush
}

function Update-CameraVisualizer([string]$LiftState,[int]$TiltLevel,[bool]$Animate) {
    $clamped=[Math]::Min(20,[Math]::Max(10,$TiltLevel))
    $script:cameraDisplayTilt=$clamped
    $angle=5.0 + (($clamped - 10) * 0.9)
    $liftY=if ($LiftState -eq 'Down') { 66.0 } else { 0.0 }
    $beamOpacity=if ($LiftState -eq 'Up') { 1.0 } else { 0.0 }

    $uiHudTiltNumber.Text=if ($LiftState -eq 'Down') { '--' } else { [string]$clamped }
    $tiltTag=if ($LiftState -eq 'Down') { '隐私隐藏中' } elseif ($clamped -le 10) { ('0x{0:X2} · 最抬头' -f $clamped) } elseif ($clamped -ge 20) { ('0x{0:X2} · 最低头' -f $clamped) } else { ('0x{0:X2} · 中间档' -f $clamped) }
    $uiHudTiltMeta.Text=$tiltTag
    $uiHudTiltMeta.Foreground=if ($LiftState -eq 'Down') { $brushAmberText } else { $brushCyan }

    if ($null -ne $script:cameraTiltStepButtons) {
        for ($lvl=10; $lvl -le 20; $lvl++) {
            $pill=$script:cameraTiltStepButtons[$lvl]
            if ($LiftState -ne 'Up') {
                $pill.Background=$brushStepOffBg
                $pill.BorderBrush=$brushStepDimRim
            } elseif ($lvl -eq $clamped) {
                $pill.Background=$brushCyan
                $pill.BorderBrush=$brushCyanHi
            } elseif ($lvl -lt $clamped) {
                $pill.Background=$brushBlueFill
                $pill.BorderBrush=$brushBlueRim
            } else {
                $pill.Background=$brushStepOffBg
                $pill.BorderBrush=$brushStepOffRim
            }
        }
    }

    if ($LiftState -eq 'Up') {
        $uiLiftStatePill.Background=$brushGreenBg; $uiLiftStatePill.BorderBrush=$brushGreenBorder
        $uiLiftStateDot.Fill=$brushGreen; $uiLiftStateText.Foreground=$brushGreenText; $uiLiftStateText.Text='已升起'
        $uiCamHeadLed.Fill=$brushGreen
    } elseif ($LiftState -eq 'Down') {
        $uiLiftStatePill.Background=$brushAmberBg; $uiLiftStatePill.BorderBrush=$brushAmberBorder
        $uiLiftStateDot.Fill=$brushAmber; $uiLiftStateText.Foreground=$brushAmberText; $uiLiftStateText.Text='已收回'
        $uiCamHeadLed.Fill=$brushAmber
    } else {
        $uiLiftStatePill.Background=$brushRoseBg; $uiLiftStatePill.BorderBrush=$brushRoseBorder
        $uiLiftStateDot.Fill=$brushRose; $uiLiftStateText.Foreground=$brushRoseText; $uiLiftStateText.Text=if ($script:cameraConnected) { '状态未知' } else { '未连接' }
        $uiCamHeadLed.Fill=$brushMuted
    }

    if ($Animate -and -not $RenderPath) {
        $ease=New-Object Windows.Media.Animation.CubicEase
        $ease.EasingMode='EaseOut'
        $dur=[Windows.Duration]::new([TimeSpan]::FromMilliseconds(260))
        $rotAnim=New-Object Windows.Media.Animation.DoubleAnimation($angle,$dur)
        $rotAnim.EasingFunction=$ease
        $uiCamTiltRotate.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty,$rotAnim)
        $liftAnim=New-Object Windows.Media.Animation.DoubleAnimation($liftY,$dur)
        $liftAnim.EasingFunction=$ease
        $uiCamLiftTranslate.BeginAnimation([Windows.Media.TranslateTransform]::YProperty,$liftAnim)
        $fadeAnim=New-Object Windows.Media.Animation.DoubleAnimation($beamOpacity,$dur)
        $uiCamFovCone.BeginAnimation([Windows.UIElement]::OpacityProperty,$fadeAnim)
        $uiCamOpticalAxis.BeginAnimation([Windows.UIElement]::OpacityProperty,$fadeAnim)
    } else {
        $uiCamTiltRotate.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty,$null)
        $uiCamLiftTranslate.BeginAnimation([Windows.Media.TranslateTransform]::YProperty,$null)
        $uiCamFovCone.BeginAnimation([Windows.UIElement]::OpacityProperty,$null)
        $uiCamOpticalAxis.BeginAnimation([Windows.UIElement]::OpacityProperty,$null)
        $uiCamTiltRotate.Angle=$angle
        $uiCamLiftTranslate.Y=$liftY
        $uiCamFovCone.Opacity=$beamOpacity
        $uiCamOpticalAxis.Opacity=$beamOpacity
    }
}

# Build 11 interactive precision step pills inside TiltStepBar
$script:cameraTiltStepButtons=@{}
for ($lvl=10; $lvl -le 20; $lvl++) {
    $stepPill=New-Object Windows.Controls.Border
    $stepPill.Height=7
    $stepPill.CornerRadius=New-Object Windows.CornerRadius(3)
    $stepPill.Margin=New-Object Windows.Thickness(2,4,2,4)
    $stepPill.Background=New-Brush '#172030'
    $stepPill.BorderBrush=New-Brush '#25334A'
    $stepPill.BorderThickness=New-Object Windows.Thickness(1)
    $stepPill.Cursor=[Windows.Input.Cursors]::Hand
    $stepPill.ToolTip=('跳转至档位 {0} (0x{0:X2})' -f $lvl)
    $stepPill.Tag=$lvl
    $stepPill.Add_MouseLeftButtonDown({
        param($sender,$e)
        Queue-CameraTilt ([int]$sender.Tag)
    })
    $script:cameraTiltStepButtons[$lvl]=$stepPill
    [void]$uiTiltStepBar.Children.Add($stepPill)
}

# Build the 7 Picture Studio rows dynamically
$sliderStyle=$cameraWindow.FindResource('StudioSlider')
$inputStyle=$cameraWindow.FindResource('ValueInputBox')
$cameraRowDefinitions=@(
    @{Name='Zoom';Label='画面变焦';Min=0;Max=40},
    @{Name='Brightness';Label='亮度';Min=0;Max=200},
    @{Name='Contrast';Label='对比度';Min=0;Max=200},
    @{Name='Hue';Label='色调';Min=0;Max=360},
    @{Name='Saturation';Label='饱和度';Min=0;Max=200},
    @{Name='Sharpness';Label='锐度';Min=0;Max=200},
    @{Name='BacklightCompensation';Label='背光补偿';Min=0;Max=32}
)
foreach ($def in $cameraRowDefinitions) {
    $rowBorder=New-Object Windows.Controls.Border
    $rowBorder.Background=New-Brush '#0F141E'
    $rowBorder.BorderBrush=New-Brush '#1A2435'
    $rowBorder.BorderThickness=New-Object Windows.Thickness(1)
    $rowBorder.CornerRadius=New-Object Windows.CornerRadius(9)
    $rowBorder.Padding=New-Object Windows.Thickness(14,8,12,8)
    $rowBorder.Margin=New-Object Windows.Thickness(0,0,0,7)

    $grid=New-Object Windows.Controls.Grid
    foreach ($w in @([Windows.GridLength]::new(76),[Windows.GridLength]::new(1,[Windows.GridUnitType]::Star),[Windows.GridLength]::new(58),[Windows.GridLength]::new(74))) {
        $col=New-Object Windows.Controls.ColumnDefinition
        $col.Width=$w
        $grid.ColumnDefinitions.Add($col)
    }

    $lbl=New-Object Windows.Controls.TextBlock
    $lbl.Text=$def.Label
    $lbl.FontSize=12.5
    $lbl.Foreground=New-Brush '#CBD5E1'
    $lbl.VerticalAlignment='Center'
    [Windows.Controls.Grid]::SetColumn($lbl,0)

    $slider=New-Object Windows.Controls.Slider
    $slider.Style=$sliderStyle
    $slider.Minimum=$def.Min
    $slider.Maximum=$def.Max
    $slider.Margin=New-Object Windows.Thickness(6,0,12,0)
    [Windows.Controls.Grid]::SetColumn($slider,1)

    $box=New-Object Windows.Controls.TextBox
    $box.Style=$inputStyle
    $box.Text=[string]$def.Min
    $box.VerticalAlignment='Center'
    [Windows.Controls.Grid]::SetColumn($box,2)

    $readout=New-Object Windows.Controls.TextBlock
    $readout.Text='未读取'
    $readout.FontSize=11
    $readout.Foreground=$brushMuted
    $readout.HorizontalAlignment='Right'
    $readout.VerticalAlignment='Center'
    [Windows.Controls.Grid]::SetColumn($readout,3)

    [void]$grid.Children.Add($lbl)
    [void]$grid.Children.Add($slider)
    [void]$grid.Children.Add($box)
    [void]$grid.Children.Add($readout)
    $rowBorder.Child=$grid
    [void]$uiPictureRowsHost.Children.Add($rowBorder)

    $row=@{
        Name=$def.Name; Label=$def.Label; Slider=$slider; Box=$box; Readout=$readout
        Supported=$false; Default=0; Minimum=$def.Min; Maximum=$def.Max; Step=1
    }
    $slider.Tag=$row
    $box.Tag=$row
    $script:cameraRows[$def.Name]=$row

    $slider.Add_ValueChanged({
        param($sender,$e)
        if ($script:cameraUiRefresh) { return }
        $r=$sender.Tag
        $v=[int][Math]::Round($sender.Value)
        $script:cameraUiRefresh=$true
        try { $r.Box.Text=[string]$v } finally { $script:cameraUiRefresh=$false }
        Queue-CameraSetting $r.Name $v
    })
    $commitBox={
        param($sender)
        if ($script:cameraUiRefresh) { return }
        $r=$sender.Tag
        $parsed=0
        if ([int]::TryParse($sender.Text.Trim(),[ref]$parsed)) {
            $clamped=[Math]::Min($r.Maximum,[Math]::Max($r.Minimum,$parsed))
            $script:cameraUiRefresh=$true
            try { $r.Slider.Value=$clamped; $r.Box.Text=[string]$clamped } finally { $script:cameraUiRefresh=$false }
            Queue-CameraSetting $r.Name $clamped
        } else {
            $script:cameraUiRefresh=$true
            try { $r.Box.Text=[string][int][Math]::Round($r.Slider.Value) } finally { $script:cameraUiRefresh=$false }
        }
    }
    $box.Add_LostFocus({ param($sender,$e) & $commitBox $sender })
    $box.Add_KeyDown({
        param($sender,$e)
        if ($e.Key -eq [Windows.Input.Key]::Enter) { & $commitBox $sender; $e.Handled=$true }
    })
}
$script:cameraRows['PowerlineFrequency']=@{
    Name='PowerlineFrequency'; Label='抗闪烁'; Freq50=$uiFreq50Btn; Freq60=$uiFreq60Btn; Readout=$uiFreqReadout; Supported=$false; Default=2
}
$uiFreq50Btn.Add_Click({ if (-not $script:cameraUiRefresh) { Queue-CameraSetting 'PowerlineFrequency' 1 } })
$uiFreq60Btn.Add_Click({ if (-not $script:cameraUiRefresh) { Queue-CameraSetting 'PowerlineFrequency' 2 } })

# Timers (WPF DispatcherTimer on STA UI thread)
function New-UiTimer([int]$Ms) {
    $t=New-Object Windows.Threading.DispatcherTimer
    $t.Interval=[TimeSpan]::FromMilliseconds($Ms)
    return $t
}
$cameraWriteTimer=New-UiTimer 320
$cameraTiltTimer=New-UiTimer 200
$cameraCooldown=New-UiTimer 2200
$cameraRecovery=New-UiTimer 1000

function Update-CameraLiftState([string]$LiftState,[bool]$ResetTiltToDefault,[bool]$Animate=$true) {
    $script:cameraLiftState=$LiftState
    if ($LiftState -eq 'Up') {
        if ($ResetTiltToDefault) {
            $script:cameraUiRefresh=$true
            try { $uiTiltSlider.Value=20 } finally { $script:cameraUiRefresh=$false }
            $uiTiltReadout.Text='默认 20 (0x14)'
            $uiTiltReadout.Foreground=$brushSecondary
        } else {
            $uiTiltReadout.Text='就绪 · 10–20 档'
            $uiTiltReadout.Foreground=$brushSecondary
        }
        Update-CameraVisualizer 'Up' ([int][Math]::Round($uiTiltSlider.Value)) $Animate
    } elseif ($LiftState -eq 'Down') {
        $uiTiltReadout.Text='升起后可调'
        $uiTiltReadout.Foreground=$brushAmberText
        Update-CameraVisualizer 'Down' ([int][Math]::Round($uiTiltSlider.Value)) $Animate
    } else {
        $uiTiltReadout.Text='请先升起'
        $uiTiltReadout.Foreground=$brushAmberText
        Update-CameraVisualizer 'Unknown' ([int][Math]::Round($uiTiltSlider.Value)) $Animate
    }
}

function Update-CameraControlButtons {
    $cameraReady=$script:cameraConnected -and -not $script:cameraBusy
    $tiltReady=$cameraReady -and ($script:cameraLiftState -eq 'Up')
    foreach ($btn in @($uiUpBtn,$uiDownBtn,$uiFeatureOneBtn,$uiFeatureTwoBtn,$uiDefaultsBtn)) { $btn.IsEnabled=$cameraReady }
    foreach ($ctrl in @($uiTiltSlider,$uiTiltUpBtn,$uiTiltDownBtn,$uiTiltPreset10,$uiTiltPreset15,$uiTiltPreset20)) { $ctrl.IsEnabled=$tiltReady }
    $uiReconnectBtn.IsEnabled= -not $script:cameraBusy
    if ($null -ne $script:cameraTrayUp) {
        $script:cameraTrayUp.Enabled=$cameraReady
        $script:cameraTrayDown.Enabled=$cameraReady
        $script:cameraTrayRead.Enabled= -not $script:cameraBusy
        $trayState=if ($script:cameraBusy) { '正在操作' } elseif ($script:cameraConnected) { '已连接' } else { '未连接' }
        $script:cameraTrayIcon.Text='CM400 摄像头控制 · '+$trayState
    }
    foreach ($row in $script:cameraRows.Values) {
        $enabled=$cameraReady -and $row.Supported
        if ($row.ContainsKey('Slider')) { $row.Slider.IsEnabled=$enabled; $row.Box.IsEnabled=$enabled }
        if ($row.ContainsKey('Freq50')) { $row.Freq50.IsEnabled=$enabled; $row.Freq60.IsEnabled=$enabled }
    }
}

function Apply-CameraSettings($Settings) {
    $script:cameraLatestSettings=$Settings
    $script:cameraUiRefresh=$true
    try {
        foreach ($control in $Settings.Controls) {
            if (-not $script:cameraRows.Contains($control.Name)) { continue }
            $row=$script:cameraRows[$control.Name]
            $row.Supported=$control.Supported -and $null -ne $control.Current -and $null -ne $control.Step -and $control.Step -gt 0
            if (-not $row.Supported) { $row.Readout.Text='不可用'; $row.Readout.Foreground=$brushMuted; continue }
            $row.Default=[int]$control.Default
            $row.Minimum=[int]$control.Minimum
            $row.Maximum=[int]$control.Maximum
            $row.Step=[int]$control.Step
            $valid=$control.Current -ge $control.Minimum -and $control.Current -le $control.Maximum
            if ($control.Name -eq 'PowerlineFrequency' -and $control.Current -notin @(1,2)) { $valid=$false }
            $display=if ($valid) { [int]$control.Current } else { [int]$control.Default }
            $display=[Math]::Min($row.Maximum,[Math]::Max($row.Minimum,$display))
            if ($row.ContainsKey('Slider')) {
                $row.Slider.Minimum=$row.Minimum; $row.Slider.Maximum=$row.Maximum; $row.Slider.TickFrequency=$row.Step
                $row.Slider.Value=$display
                $row.Box.Text=[string]$display
                $row.Readout.Text=if ($valid) { '当前 '+$control.Current } else { '异常 '+$control.Current }
            } else {
                $row.Freq50.IsChecked=($display -eq 1)
                $row.Freq60.IsChecked=($display -eq 2)
                $row.Readout.Text=if ($valid) { if ($display -eq 1) { '当前 50 Hz' } else { '当前 60 Hz' } } else { '回读异常 '+$control.Current }
            }
            $row.Readout.Foreground=if ($valid) { $brushSecondary } else { $brushAmberText }
        }
    } finally { $script:cameraUiRefresh=$false }
    $script:cameraConnected=$true
    $uiConnPill.Background=$brushGreenBg; $uiConnPill.BorderBrush=$brushGreenBorder
    $uiConnDot.Fill=$brushGreen; $uiConnLabel.Foreground=$brushGreenText; $uiConnLabel.Text='已连接 · CM400'
    Update-CameraControlButtons
}

function Populate-FormatCards($Capabilities) {
    $uiFormatGrid.Children.Clear()
    $unique=@($Capabilities.Formats | Select-Object Encoding,Width,Height,DefaultFps -Unique)
    foreach ($fmt in $unique) {
        $card=New-Object Windows.Controls.Border
        $card.Background=New-Brush '#131A27'
        $card.BorderBrush=New-Brush '#1F2C40'
        $card.BorderThickness=New-Object Windows.Thickness(1)
        $card.CornerRadius=New-Object Windows.CornerRadius(7)
        $card.Padding=New-Object Windows.Thickness(10,6,10,6)
        $card.Margin=New-Object Windows.Thickness(0,0,6,6)
        $sp=New-Object Windows.Controls.DockPanel
        $encTag=New-Object Windows.Controls.Border
        $encTag.CornerRadius=New-Object Windows.CornerRadius(4)
        $encTag.Padding=New-Object Windows.Thickness(6,1,6,1)
        $encTag.Margin=New-Object Windows.Thickness(0,0,8,0)
        $encTag.Background=if ($fmt.Encoding -eq 'H264') { New-Brush '#162844' } else { New-Brush '#1B2924' }
        $encTxt=New-Object Windows.Controls.TextBlock
        $encTxt.Text=$fmt.Encoding
        $encTxt.FontSize=10
        $encTxt.FontWeight='Bold'
        $encTxt.FontFamily=New-Object Windows.Media.FontFamily('Consolas')
        $encTxt.Foreground=if ($fmt.Encoding -eq 'H264') { $brushCyan } else { $brushGreenText }
        $encTag.Child=$encTxt
        [Windows.Controls.DockPanel]::SetDock($encTag,'Left')

        $fpsTxt=New-Object Windows.Controls.TextBlock
        $fpsTxt.Text=('{0:0} fps' -f $fmt.DefaultFps)
        $fpsTxt.FontSize=10.5
        $fpsTxt.FontFamily=New-Object Windows.Media.FontFamily('Consolas')
        $fpsTxt.Foreground=$brushMuted
        $fpsTxt.VerticalAlignment='Center'
        [Windows.Controls.DockPanel]::SetDock($fpsTxt,'Right')

        $resTxt=New-Object Windows.Controls.TextBlock
        $resTxt.Text=('{0}×{1}' -f $fmt.Width,$fmt.Height)
        $resTxt.FontSize=11.5
        $resTxt.FontFamily=New-Object Windows.Media.FontFamily('Consolas')
        $resTxt.Foreground=New-Brush '#E2E8F0'
        $resTxt.VerticalAlignment='Center'

        [void]$sp.Children.Add($encTag)
        [void]$sp.Children.Add($fpsTxt)
        [void]$sp.Children.Add($resTxt)
        $card.Child=$sp
        [void]$uiFormatGrid.Children.Add($card)
    }
}

function Clear-CameraSettingQueue {
    $cameraWriteTimer.Stop()
    $cameraTiltTimer.Stop()
    $script:pendingPictureSettings=@{}
    $script:pendingTiltLevel=$null
}

function Find-CameraConnection([bool]$Animate=$true) {
    Clear-CameraSettingQueue
    try {
        Apply-CameraSettings ([Cm400Research.Probe]::ReadPictureSettings())
        $motorState=[Cm400Research.Probe]::ReadMotorState()
        Update-CameraLiftState $motorState.LiftState $false $Animate
        $capabilities=[Cm400Research.Probe]::CaptureCapabilities()
        Populate-FormatCards $capabilities
        Set-StatusMessage '已读取当前参数。拖动滑块或点按档位即可实时调节俯仰与画面。' $brushGreen
    } catch {
        $script:cameraConnected=$false
        $script:cameraLiftState='Unknown'
        $uiConnPill.Background=$brushRoseBg; $uiConnPill.BorderBrush=$brushRoseBorder
        $uiConnDot.Fill=$brushRose; $uiConnLabel.Foreground=$brushRoseText; $uiConnLabel.Text='未连接摄像头'
        $uiTiltReadout.Text='未连接'; $uiTiltReadout.Foreground=$brushMuted
        Update-CameraVisualizer 'Unknown' $script:cameraDisplayTilt $false
        Set-StatusMessage '请连接 CM400 摄像头，再点击“读取当前值”。' $brushRose
        Write-CameraError $_
    }
    Update-CameraControlButtons
}

function Queue-CameraSetting([string]$Name,[int]$Value) {
    if ($script:cameraUiRefresh -or $script:cameraBusy -or -not $script:cameraConnected) { return }
    $script:pendingPictureSettings[$Name]=$Value
    $script:cameraRows[$Name].Readout.Text='待应用 '+$Value
    $script:cameraRows[$Name].Readout.Foreground=$brushCyan
    $cameraWriteTimer.Stop(); $cameraWriteTimer.Start()
}

function Flush-CameraSettings {
    if ($script:cameraBusy) { return }
    $cameraWriteTimer.Stop()
    if (-not $script:pendingPictureSettings.Count) { return }
    $pending=$script:pendingPictureSettings
    $script:pendingPictureSettings=@{}
    $script:cameraBusy=$true
    Update-CameraControlButtons
    try {
        foreach ($name in @($pending.Keys)) {
            $result=[Cm400Research.Probe]::SetPictureSetting($name,[int]$pending[$name])
            Write-CameraLog 'cm400-picture-commands.jsonl' $result
            if (-not $result.CommandAccepted -or -not $result.ReadBackMatches) { throw ('参数写入或回读未确认：'+$name) }
            $row=$script:cameraRows[$name]
            $row.Readout.Text=if ($name -eq 'PowerlineFrequency') { if ($result.After -eq 1) { '当前 50 Hz' } else { '当前 60 Hz' } } else { '当前 '+$result.After }
            $row.Readout.Foreground=$brushGreenText
            Set-StatusMessage ('已应用 '+$row.Label+'：'+$result.After) $brushGreen
        }
    } catch {
        Set-StatusMessage '本次画面参数未能确认，请点击“读取当前值”复核。' $brushAmber
        Write-CameraError $_
    } finally { $script:cameraBusy=$false; Update-CameraControlButtons }
}

function Queue-CameraTilt([int]$Level) {
    if ($script:cameraUiRefresh -or $script:cameraBusy -or -not $script:cameraConnected -or $script:cameraLiftState -ne 'Up') { return }
    $clamped=[Math]::Min(20,[Math]::Max(10,$Level))
    $script:cameraUiRefresh=$true
    try { $uiTiltSlider.Value=$clamped } finally { $script:cameraUiRefresh=$false }
    $script:pendingTiltLevel=$clamped
    $uiTiltReadout.Text='待应用 '+$clamped
    $uiTiltReadout.Foreground=$brushCyan
    Update-CameraVisualizer 'Up' $clamped $true
    $cameraTiltTimer.Stop(); $cameraTiltTimer.Start()
}

function Flush-CameraTilt {
    if ($script:cameraBusy) { return }
    $cameraTiltTimer.Stop()
    if ($null -eq $script:pendingTiltLevel) { return }
    $level=[byte]$script:pendingTiltLevel
    $script:pendingTiltLevel=$null
    $script:cameraBusy=$true
    Update-CameraControlButtons
    try {
        $result=[Cm400Research.Probe]::SetMotorTilt($level)
        Write-CameraLog 'cm400-motor-commands.jsonl' $result
        if (-not $result.CommandAccepted) { throw $result.Error }
        $uiTiltReadout.Text=('已设 {0} (0x{0:X2})' -f $level)
        $uiTiltReadout.Foreground=$brushGreenText
        Update-CameraVisualizer 'Up' ([int]$level) $true
        Set-StatusMessage ('已应用电动俯仰档位 {0}（0x{0:X2}，10 最抬头 – 20 最低头）。' -f $level) $brushGreen
    } catch {
        try {
            $state=[Cm400Research.Probe]::ReadMotorState()
            Update-CameraLiftState $state.LiftState $false $true
        } catch { }
        Set-StatusMessage '俯仰指令未能确认，请确认摄像头已处于升起状态。' $brushAmber
        Write-CameraError $_
    } finally { $script:cameraBusy=$false; Update-CameraControlButtons }
}

function Send-CameraDirection([string]$Direction) {
    if ($script:cameraBusy -or -not $script:cameraConnected) { return }
    $cameraTiltTimer.Stop()
    $script:pendingTiltLevel=$null
    Flush-CameraSettings
    $script:cameraBusy=$true
    Update-CameraControlButtons
    try {
        $result=[Cm400Research.Probe]::MoveMotor($Direction)
        Write-CameraLog 'cm400-motor-commands.jsonl' $result
        if (-not $result.CommandAccepted) { throw $result.Error }
        if ($result.ReadBackMatches) {
            Update-CameraLiftState $Direction ($Direction -eq 'Up') $true
            if ($Direction -eq 'Up') { Set-StatusMessage '已发送升起指令（默认俯仰 20），等待摄像头就位。' $brushGreen }
            else { Set-StatusMessage '已发送收回指令，摄像头正在隐藏归位。' $brushAmber }
        } else {
            Set-StatusMessage '指令已发送但回读未确认，请观察实际动作。' $brushAmber
        }
    } catch {
        Set-StatusMessage '升降指令未能确认，请检查连接后读取当前值。' $brushRose
        Write-CameraError $_
    } finally { $cameraCooldown.Start() }
}

function Send-CameraFeature([byte]$Value) {
    if ($script:cameraBusy -or -not $script:cameraConnected) { return }
    Clear-CameraSettingQueue
    $script:cameraBusy=$true
    Update-CameraControlButtons
    $uiExperimentStatus.Text='正在发送扩展项 5 值 '+$Value+'…'
    try {
        $script:cameraBeforeFeature=[Cm400Research.Probe]::ReadPictureSettings()
        $result=[Cm400Research.Probe]::TrialFeature($Value,$true)
        Write-CameraLog 'cm400-feature-trials.jsonl' $result
        if (-not $result.CommandAccepted) { throw '试验指令未被接受' }
        $script:cameraConnected=$false
        $script:cameraRecoveryAttempts=0
        $uiConnPill.Background=$brushAmberBg; $uiConnPill.BorderBrush=$brushAmberBorder
        $uiConnDot.Fill=$brushAmber; $uiConnLabel.Foreground=$brushAmberText; $uiConnLabel.Text='等待设备重连…'
        $uiExperimentStatus.Text='已发送值 '+$Value+'，正在轮询等待控制接口恢复…'
        Set-StatusMessage '设备正在重新枚举，恢复后请手动刷新视频预览。' $brushAmber
        $cameraRecovery.Start()
    } catch {
        $script:cameraBusy=$false
        $uiExperimentStatus.Text='试验未能确认，请检查设备连接。'
        Write-CameraError $_
    }
    Update-CameraControlButtons
}

function Restore-CameraSettingsAfterFeature($DetectedSettings) {
    $changes=@()
    $issues=@()
    if ($null -ne $script:cameraBeforeFeature) {
        foreach ($before in $script:cameraBeforeFeature.Controls) {
            if (-not $before.Supported -or $null -eq $before.Current) { continue }
            $target=[int]$before.Current
            if ($target -lt $before.Minimum -or $target -gt $before.Maximum) { $target=[int]$before.Default }
            if ($before.Name -eq 'PowerlineFrequency' -and $target -notin @(1,2)) { $target=2 }
            $after=@($DetectedSettings.Controls | Where-Object Name -eq $before.Name)
            if ($after.Count -eq 1 -and $after[0].Current -eq $target) { continue }
            try {
                $result=[Cm400Research.Probe]::SetPictureSetting($before.Name,$target)
                Write-CameraLog 'cm400-picture-commands.jsonl' $result
                $changes+=$result
                if (-not $result.CommandAccepted -or -not $result.ReadBackMatches) { $issues+=$before.Name }
            } catch { $issues+=$before.Name; Write-CameraError $_ }
        }
    }
    Write-CameraLog 'cm400-app-reconnections.jsonl' ([ordered]@{
        CapturedAt=[DateTimeOffset]::UtcNow.ToString('o'); Before=$script:cameraBeforeFeature
        Detected=$DetectedSettings; Restored=$changes; Issues=$issues
        Note='Control connection only; refresh the preview to verify video.'
    })
    $script:cameraBeforeFeature=$null
    return ($issues.Count -eq 0)
}

function Restore-CameraDefaults {
    if ($script:cameraBusy -or -not $script:cameraConnected) { return }
    Clear-CameraSettingQueue
    $script:cameraBusy=$true
    Update-CameraControlButtons
    try {
        foreach ($row in $script:cameraRows.Values) {
            if (-not $row.Supported) { continue }
            $result=[Cm400Research.Probe]::SetPictureSetting($row.Name,[int]$row.Default)
            Write-CameraLog 'cm400-picture-commands.jsonl' $result
            if (-not $result.CommandAccepted -or -not $result.ReadBackMatches) { throw ('默认值未能确认：'+$row.Name) }
        }
        Apply-CameraSettings ([Cm400Research.Probe]::ReadPictureSettings())
        Set-StatusMessage '已恢复全部画面参数的设备默认值。' $brushGreen
    } catch {
        Set-StatusMessage '部分默认值未能确认，请点击“读取当前值”检查。' $brushAmber
        Write-CameraError $_
    } finally { $script:cameraBusy=$false; Update-CameraControlButtons }
}

# Wire Timers & Events
$cameraWriteTimer.Add_Tick({ Flush-CameraSettings })
$cameraTiltTimer.Add_Tick({ Flush-CameraTilt })
$cameraCooldown.Add_Tick({ $cameraCooldown.Stop(); $script:cameraBusy=$false; Update-CameraControlButtons })
$cameraRecovery.Add_Tick({
    $script:cameraRecoveryAttempts++
    try {
        $settings=[Cm400Research.Probe]::ReadPictureSettings()
        if (-not @($settings.Controls | Where-Object { $_.Name -eq 'Zoom' -and $null -ne $_.Current }).Count) { throw '设备控制尚未恢复' }
        $cameraRecovery.Stop()
        $restored=Restore-CameraSettingsAfterFeature $settings
        $settings=[Cm400Research.Probe]::ReadPictureSettings()
        $script:cameraBusy=$false
        Apply-CameraSettings $settings
        try { Update-CameraLiftState ([Cm400Research.Probe]::ReadMotorState()).LiftState $false $true } catch { }
        Update-CameraControlButtons
        $uiExperimentStatus.Text='控制接口已重新连接，请手动刷新视频预览确认画面。'
        if ($restored) { Set-StatusMessage '控制连接与原有画面参数已自动恢复。' $brushGreen }
        else { Set-StatusMessage '控制连接已恢复，部分画面参数未确认，请复核。' $brushAmber }
    } catch {
        $uiExperimentStatus.Text=('正在等待设备重新连接（{0} 秒）…' -f $script:cameraRecoveryAttempts)
        if ($script:cameraRecoveryAttempts -ge 60) {
            $cameraRecovery.Stop(); $script:cameraBusy=$false; $script:cameraConnected=$false
            $uiConnPill.Background=$brushRoseBg; $uiConnPill.BorderBrush=$brushRoseBorder
            $uiConnDot.Fill=$brushRose; $uiConnLabel.Foreground=$brushRoseText; $uiConnLabel.Text='暂未恢复连接'
            $uiExperimentStatus.Text='超过 60 秒未恢复，请重新插拔 USB 后点击“读取当前值”。'
            Update-CameraControlButtons
        }
    }
})

$uiTiltSlider.Add_ValueChanged({
    if ($script:cameraUiRefresh) { return }
    Queue-CameraTilt ([int][Math]::Round($uiTiltSlider.Value))
})
$uiTiltUpBtn.Add_Click({ Queue-CameraTilt ([Math]::Max(10,[int][Math]::Round($uiTiltSlider.Value)-1)) })
$uiTiltDownBtn.Add_Click({ Queue-CameraTilt ([Math]::Min(20,[int][Math]::Round($uiTiltSlider.Value)+1)) })
$uiTiltPreset10.Add_Click({ Queue-CameraTilt 10 })
$uiTiltPreset15.Add_Click({ Queue-CameraTilt 15 })
$uiTiltPreset20.Add_Click({ Queue-CameraTilt 20 })
$uiUpBtn.Add_Click({ Send-CameraDirection 'Up' })
$uiDownBtn.Add_Click({ Send-CameraDirection 'Down' })
$uiFeatureOneBtn.Add_Click({ Send-CameraFeature 1 })
$uiFeatureTwoBtn.Add_Click({ Send-CameraFeature 2 })
$uiReconnectBtn.Add_Click({ Find-CameraConnection $true })
$uiDefaultsBtn.Add_Click({ Restore-CameraDefaults })
$uiPreviewBtn.Add_Click({ Start-Process 'https://www.onlinemictest.com/zh/webcam-test/' })
$uiMinBtn.Add_Click({ $cameraWindow.WindowState='Minimized' })
$uiCloseBtn.Add_Click({ $cameraWindow.Close() })

$cameraWindow.Add_Closed({
    Clear-CameraSettingQueue
    foreach ($timer in @($cameraWriteTimer,$cameraTiltTimer,$cameraCooldown,$cameraRecovery)) { $timer.Stop() }
})

Find-CameraConnection (-not [bool]$RenderPath)

function Invoke-WpfDoEvents {
    $frame=New-Object Windows.Threading.DispatcherFrame
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
        [Windows.Threading.DispatcherPriority]::Background,
        [Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue=$false; return $null },
        $frame
    )
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}

if ($UiSmokeTest) {
    if (-not $script:cameraConnected) { throw 'Camera unavailable for UI test' }
    $initial=[Cm400Research.Probe]::ReadPictureSettings()
    $original=[int]($initial.Controls | Where-Object Name -eq 'Zoom').Current
    $target=if ($original -lt 40) { $original+1 } else { $original-1 }
    $first=$null
    $originalPower=[int]($initial.Controls | Where-Object Name -eq 'PowerlineFrequency').Current
    $targetPower=if ($originalPower -eq 1) { 2 } else { 1 }
    $originalBacklight=[int]($initial.Controls | Where-Object Name -eq 'BacklightCompensation').Current
    $targetBacklight=if ($originalBacklight -gt 0 -and $originalBacklight -le 32) { $originalBacklight-1 } else { 16 }
    try {
        $script:cameraRows['Zoom'].Slider.Value=$target
        Flush-CameraSettings
        $first=[int](([Cm400Research.Probe]::ReadPictureSettings()).Controls | Where-Object Name -eq 'Zoom').Current
        if ($first -ne $target) { throw 'UI change did not reach the device' }
        $script:cameraRows['Zoom'].Slider.Value=$original
        Flush-CameraSettings
        Queue-CameraSetting 'PowerlineFrequency' $targetPower
        Flush-CameraSettings
        $powerRead=[int](([Cm400Research.Probe]::ReadPictureSettings()).Controls | Where-Object Name -eq 'PowerlineFrequency').Current
        if ($powerRead -ne $targetPower) { throw 'UI frequency selection did not reach the device' }
        Queue-CameraSetting 'PowerlineFrequency' $originalPower
        Flush-CameraSettings
        $script:cameraRows['BacklightCompensation'].Slider.Value=$targetBacklight
        Flush-CameraSettings
        $script:cameraBeforeFeature=$initial
        if (-not (Restore-CameraSettingsAfterFeature ([Cm400Research.Probe]::ReadPictureSettings()))) { throw 'App setting restoration failed' }
    } finally {
        Queue-CameraSetting 'PowerlineFrequency' $originalPower
        $script:cameraRows['Zoom'].Slider.Value=$original
        Flush-CameraSettings
        $final=[Cm400Research.Probe]::ReadPictureSettings()
        $last=[int]($final.Controls | Where-Object Name -eq 'Zoom').Current
        $powerRestored=[int]($final.Controls | Where-Object Name -eq 'PowerlineFrequency').Current
        $backlightRestored=[int]($final.Controls | Where-Object Name -eq 'BacklightCompensation').Current
    }
    if ($last -ne $original -or $powerRestored -ne $originalPower -or $backlightRestored -ne $originalBacklight) { throw 'UI test failed to restore picture settings' }
    [ordered]@{Original=$original;Target=$target;ReadAfterUiChange=$first;ReadAfterUiRestore=$last;FrequencyTarget=$targetPower;FrequencyRead=$powerRead;FrequencyRestored=$powerRestored;BacklightRestored=$backlightRestored;Passed=$true} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-app-ui-test.json') -Encoding utf8
    'Actual UI events and the app restoration path passed; original picture settings restored.'
    exit 0
}

if ($UiFeatureTest) {
    if (-not $script:cameraConnected) { throw 'Camera unavailable for extension UI test' }
    Set-CameraTab 'Experiment'
    $cameraWindow.ShowInTaskbar=$false
    $cameraWindow.Opacity=0
    $cameraWindow.Show()
    Invoke-WpfDoEvents
    Send-CameraFeature ([byte]$UiFeatureTest)
    $deadline=[DateTimeOffset]::UtcNow.AddSeconds(65)
    try {
        while ($script:cameraBusy -and [DateTimeOffset]::UtcNow -lt $deadline) {
            Invoke-WpfDoEvents
            Start-Sleep -Milliseconds 100
        }
        $res=[ordered]@{
            CapturedAt=[DateTimeOffset]::UtcNow.ToString('o'); Value=$UiFeatureTest
            DeviceReconnected=$script:cameraConnected; PollAttempts=$script:cameraRecoveryAttempts
            Status=$uiExperimentStatus.Text; Settings=if ($script:cameraConnected) { [Cm400Research.Probe]::ReadPictureSettings() } else { $null }
        }
        $res | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-app-feature-ui-test.json') -Encoding utf8
        if (-not $script:cameraConnected -or $script:cameraBusy -or $script:cameraRecoveryAttempts -lt 1) { throw 'Extension command or app reconnect test failed' }
        'Actual extension button sent one command; the app reconnected automatically.'
    } finally { $script:cameraExitRequested=$true; $cameraWindow.Close() }
    exit 0
}

if ($RenderPath) {
    Set-CameraTab $RenderTab
    $cameraWindow.ShowInTaskbar=$false
    $cameraWindow.WindowStartupLocation='Manual'
    $cameraWindow.Left=-20000
    $cameraWindow.Top=-20000
    $cameraWindow.Show()
    $cameraWindow.UpdateLayout()
    Invoke-WpfDoEvents
    try {
        $dpi=144.0
        $scale=$dpi / 96.0
        $pw=[int][Math]::Round($uiRoot.ActualWidth * $scale)
        $ph=[int][Math]::Round($uiRoot.ActualHeight * $scale)
        $rtb=New-Object Windows.Media.Imaging.RenderTargetBitmap($pw,$ph,$dpi,$dpi,[Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($uiRoot)
        $encoder=New-Object Windows.Media.Imaging.PngBitmapEncoder
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $fullOut=[IO.Path]::GetFullPath($RenderPath)
        $outDir=[IO.Path]::GetDirectoryName($fullOut)
        if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { [void][IO.Directory]::CreateDirectory($outDir) }
        $fs=[IO.File]::Open($fullOut,[IO.FileMode]::Create)
        try { $encoder.Save($fs) } finally { $fs.Dispose() }
    } finally { $script:cameraExitRequested=$true; $cameraWindow.Close() }
    'App rendered with read-only device access; no command sent.'
    exit 0
}

# Tray Icon & Single-Instance Lifecycle
function New-CameraTrayIcon {
    $bitmap=New-Object Drawing.Bitmap(32,32)
    $graphics=[Drawing.Graphics]::FromImage($bitmap)
    $bgBrush=New-Object Drawing.Drawing2D.LinearGradientBrush((New-Object Drawing.Point(0,0)),(New-Object Drawing.Point(32,32)),[Drawing.Color]::FromArgb(56,189,248),[Drawing.Color]::FromArgb(37,99,235))
    $iconHandle=[IntPtr]::Zero
    $borrowedIcon=$null
    try {
        $graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.Clear([Drawing.Color]::Transparent)
        $graphics.FillEllipse($bgBrush,1,1,30,30)
        $graphics.FillRectangle([Drawing.Brushes]::White,7,11,18,12)
        $graphics.FillRectangle([Drawing.Brushes]::White,11,7,8,5)
        $lensBrush=New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(15,23,42))
        $graphics.FillEllipse($lensBrush,12,13,8,8)
        $graphics.FillEllipse([Drawing.Brushes]::White,14,15,4,4)
        $lensBrush.Dispose()
        $iconHandle=$bitmap.GetHicon()
        $borrowedIcon=[Drawing.Icon]::FromHandle($iconHandle)
        return $borrowedIcon.Clone()
    } finally {
        if ($null -ne $borrowedIcon) { $borrowedIcon.Dispose() }
        if ($iconHandle -ne [IntPtr]::Zero) { [void][Cm400Research.TrayNative]::DestroyIcon($iconHandle) }
        $bgBrush.Dispose(); $graphics.Dispose(); $bitmap.Dispose()
    }
}

function Set-WpfWindowIcon($DrawingIcon) {
    try {
        $ms=New-Object IO.MemoryStream
        try {
            $DrawingIcon.Save($ms)
            $ms.Position=0
            $cameraWindow.Icon=[Windows.Media.Imaging.BitmapFrame]::Create($ms,[Windows.Media.Imaging.BitmapCreateOptions]::None,[Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        } finally { $ms.Dispose() }
    } catch { }
}

function Show-CameraWindow {
    if ($script:cameraExitRequested) { return }
    $cameraWindow.ShowInTaskbar=$true
    $cameraWindow.Show()
    $cameraWindow.WindowState='Normal'
    $cameraWindow.Topmost=$true
    $cameraWindow.Topmost=$false
    [void]$cameraWindow.Activate()
}
function Hide-CameraWindow {
    $cameraWindow.Hide()
    $cameraWindow.ShowInTaskbar=$false
    if (-not $script:cameraTrayHintShown -and -not $TraySmokeTest) {
        $script:cameraTrayHintShown=$true
        $script:cameraTrayIcon.ShowBalloonTip(2500,'CM400 已在托盘运行','双击图标打开控制台，右键菜单可升降或退出。',[Windows.Forms.ToolTipIcon]::Info)
    }
}
function Exit-CameraApplication {
    $script:cameraExitRequested=$true
    $cameraWindow.Close()
}
function Dispose-CameraTray {
    if ($null -ne $script:cameraTrayIcon) { $script:cameraTrayIcon.Visible=$false; $script:cameraTrayIcon.Dispose(); $script:cameraTrayIcon=$null }
    if ($null -ne $script:cameraTrayMenu) { $script:cameraTrayMenu.Dispose(); $script:cameraTrayMenu=$null }
    if ($null -ne $script:cameraOwnedIcon) { $script:cameraOwnedIcon.Dispose(); $script:cameraOwnedIcon=$null }
    if ($null -ne $cameraInstanceTimer) { $cameraInstanceTimer.Stop() }
    if ($null -ne $script:cameraShowEvent) { $script:cameraShowEvent.Dispose(); $script:cameraShowEvent=$null }
    if ($null -ne $script:cameraAppMutex) {
        if ($script:cameraAppMutexHeld) { $script:cameraAppMutex.ReleaseMutex(); $script:cameraAppMutexHeld=$false }
        $script:cameraAppMutex.Dispose(); $script:cameraAppMutex=$null
    }
}

$script:cameraOwnedIcon=New-CameraTrayIcon
Set-WpfWindowIcon $script:cameraOwnedIcon
$script:cameraTrayMenu=New-Object Windows.Forms.ContextMenuStrip
$script:cameraTrayMenu.Font=New-Object Drawing.Font('Microsoft YaHei UI',10)
$cameraTrayOpen=New-Object Windows.Forms.ToolStripMenuItem('打开控制窗口')
$cameraTrayOpen.Font=New-Object Drawing.Font('Microsoft YaHei UI',10,[Drawing.FontStyle]::Bold)
$script:cameraTrayUp=New-Object Windows.Forms.ToolStripMenuItem('升起摄像头')
$script:cameraTrayDown=New-Object Windows.Forms.ToolStripMenuItem('收回摄像头')
$script:cameraTrayRead=New-Object Windows.Forms.ToolStripMenuItem('读取当前值')
$cameraTrayExit=New-Object Windows.Forms.ToolStripMenuItem('退出')
[void]$script:cameraTrayMenu.Items.Add($cameraTrayOpen)
[void]$script:cameraTrayMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
foreach ($item in @($script:cameraTrayUp,$script:cameraTrayDown,$script:cameraTrayRead)) { [void]$script:cameraTrayMenu.Items.Add($item) }
[void]$script:cameraTrayMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
[void]$script:cameraTrayMenu.Items.Add($cameraTrayExit)
$script:cameraTrayIcon=New-Object Windows.Forms.NotifyIcon
$script:cameraTrayIcon.Icon=$script:cameraOwnedIcon
$script:cameraTrayIcon.ContextMenuStrip=$script:cameraTrayMenu
$script:cameraTrayIcon.Text='CM400 摄像头控制'
$script:cameraTrayIcon.Visible=$true
$script:cameraTrayIcon.Add_DoubleClick({ Show-CameraWindow })
$cameraTrayOpen.Add_Click({ Show-CameraWindow })
$script:cameraTrayUp.Add_Click({
    Send-CameraDirection 'Up'
    if (-not $cameraWindow.IsVisible) { $script:cameraTrayIcon.ShowBalloonTip(2000,'CM400 摄像头控制',$uiStatusText.Text,[Windows.Forms.ToolTipIcon]::Info) }
})
$script:cameraTrayDown.Add_Click({
    Send-CameraDirection 'Down'
    if (-not $cameraWindow.IsVisible) { $script:cameraTrayIcon.ShowBalloonTip(2000,'CM400 摄像头控制',$uiStatusText.Text,[Windows.Forms.ToolTipIcon]::Info) }
})
$script:cameraTrayRead.Add_Click({ Find-CameraConnection $true })
$cameraTrayExit.Add_Click({ Exit-CameraApplication })

$cameraWindow.Add_Closing({
    param($sender,$e)
    if (-not $script:cameraExitRequested) {
        $e.Cancel=$true
        Hide-CameraWindow
    }
})
$cameraWindow.Add_StateChanged({
    if (-not $script:cameraExitRequested -and $cameraWindow.IsVisible -and $cameraWindow.WindowState -eq 'Minimized') {
        Hide-CameraWindow
    }
})
$cameraWindow.Add_Closed({
    $script:cameraExitRequested=$true
    if ($null -ne $script:cameraTrayIcon) { $script:cameraTrayIcon.Visible=$false }
})

$cameraInstanceTimer=New-UiTimer 350
$cameraInstanceTimer.Add_Tick({ if ($null -ne $script:cameraShowEvent -and $script:cameraShowEvent.WaitOne(0)) { Show-CameraWindow } })
$cameraInstanceTimer.Start()
Update-CameraControlButtons

$wpfApp=if ($null -ne [Windows.Application]::Current) { [Windows.Application]::Current } else { New-Object Windows.Application }
$wpfApp.ShutdownMode='OnExplicitShutdown'
$cameraWindow.Add_Closed({ if ($script:cameraExitRequested) { $wpfApp.Shutdown() } })

if ($TraySmokeTest) {
    $cameraWindow.Opacity=0
    $cameraTrayTestResult=[ordered]@{Passed=$false;NoCameraCommands=$true}
    $script:cameraTrayTestStep=0
    $script:cameraTrayTestError=$null
    $cameraTrayTestTimer=New-UiTimer 150
    $cameraTrayTestTimer.Add_Tick({
        try {
            switch ($script:cameraTrayTestStep) {
                0 {
                    $cameraWindow.Close()
                    if ($cameraWindow.IsVisible -or $cameraWindow.ShowInTaskbar -or -not $script:cameraTrayIcon.Visible) { throw 'Close did not retain a hidden window and tray icon' }
                    $cameraTrayTestResult['CloseHidesWindow']=$true
                }
                1 {
                    $cameraTrayOpen.PerformClick()
                    if (-not $cameraWindow.IsVisible -or -not $cameraWindow.ShowInTaskbar) { throw 'Tray open action did not restore the window' }
                    $cameraTrayTestResult['TrayOpenRestoresWindow']=$true
                }
                2 {
                    $cameraWindow.WindowState='Minimized'
                    if ($cameraWindow.IsVisible) { throw 'Minimize did not hide the window' }
                    [void]$script:cameraShowEvent.Set()
                }
                3 {
                    if (-not $cameraWindow.IsVisible) { return }
                    $cameraTrayTestResult['RepeatLaunchEventRestoresWindow']=$true
                    $script:cameraBusy=$true
                    Update-CameraControlButtons
                    if ($script:cameraTrayUp.Enabled -or $script:cameraTrayDown.Enabled -or $uiTiltSlider.IsEnabled) { throw 'Tray or tilt motor actions ignored the busy state' }
                    $script:cameraBusy=$false
                    Update-CameraControlButtons
                    $cameraTrayTestResult['MotorActionsRespectBusyState']=$true
                    $cameraTrayTestResult['Passed']=$true
                    $cameraTrayTestTimer.Stop()
                    $cameraTrayExit.PerformClick()
                }
            }
            $script:cameraTrayTestStep++
        } catch {
            $script:cameraTrayTestError=$_.Exception.Message
            $cameraTrayTestTimer.Stop()
            Exit-CameraApplication
        }
    })
    $cameraWindow.Add_Loaded({ $cameraTrayTestTimer.Start() })
    try { [void]$wpfApp.Run($cameraWindow) }
    finally { $cameraTrayTestTimer.Stop(); Dispose-CameraTray }
    if ($script:cameraTrayTestError) { throw $script:cameraTrayTestError }
    $cameraTrayTestResult['ExitRemovesTrayIcon']=$true
    $cameraTrayTestResult | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-app-tray-test.json') -Encoding utf8
    'Tray close, reopen, minimize, wakeup, busy state and exit passed; no camera command sent.'
    exit 0
}

try { [void]$wpfApp.Run($cameraWindow) }
finally { Dispose-CameraTray }
