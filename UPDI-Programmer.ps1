#requires -Version 5.1
<#
.SYNOPSIS
    AVRDUDE SerialUPDI production programmer with a Windows Forms interface.
.DESCRIPTION
    Detects targets, validates Intel HEX, programs and verifies flash,
    benchmarks communication, and records two-stage production evidence.
.NOTES
    Development v1.3; single-script architecture. See docs/ARCHITECTURE.md and docs/TESTING.md.
    No forced device signatures, fuse writes or automatic write retries.
#>

#region 01 - Runtime dependencies and local data paths
# Resolve machine-specific paths at runtime; never commit local settings or firmware.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$root = Join-Path $env:LOCALAPPDATA 'UPDI-Production'
$logs = Join-Path $root 'Logs'
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$settings = Join-Path $root 'settings.json'
$csv = Join-Path $logs 'Production.csv'
$session = Join-Path $logs ("Session_{0}_{1}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'),$PID)

#endregion

#region 02 - Shared operation state
# The UI timer owns process completion. Busy prevents concurrent operations; pendingArgs holds delayed work.
$script:busy = $false
$script:proc = $null
$script:last = $null
$script:context = $null
$script:ioPassed = $false
$script:finalPassed = $false
$script:stopRequested = $false
$script:outputFile = $null
$script:errorFile = $null
$script:offsets = @{}
$script:runLog = $null
$script:retryRates = @()
$script:attempt = 0
$script:started = $null
$script:operationText = ''
$script:exitTimedOut = $false
$script:benchRows=@()
$script:benchCsv=$null
$script:pendingProgram=$null
$script:detectCfg=$null
$script:pendingArgs=$null
$script:nextAt=$null
$script:rates=@('57600','28800','14400','9600','4800')

#endregion

#region 03 - Form construction
# Preserve the v1.2 layout for operator familiarity. Control factories return controls already added to the form.
$form = New-Object Windows.Forms.Form
$form.Text = 'AVR Production Programmer v1.3-dev | SerialUPDI'
$form.Size = New-Object Drawing.Size(940,925)
$form.MinimumSize = New-Object Drawing.Size(940,600)
$form.AutoScroll=$true
$form.AutoScrollMinSize=New-Object Drawing.Size(920,865)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI',10)
function Label($text,$x,$y,$w=150) {
    $c=New-Object Windows.Forms.Label
    $c.Text=$text
    $c.SetBounds($x,$y,$w,24)
    $form.Controls.Add($c)
    $c
}
function TextBox($x,$y,$w) {
    $c=New-Object Windows.Forms.TextBox
    $c.SetBounds($x,$y,$w,26)
    $form.Controls.Add($c)
    $c
}
function Button($text,$x,$y,$w,$h=34) {
    $c=New-Object Windows.Forms.Button
    $c.Text=$text
    $c.SetBounds($x,$y,$w,$h)
    $form.Controls.Add($c)
    $c
}
function Combo($x, $y, $w) {
    $control = New-Object Windows.Forms.ComboBox
    $control.DropDownStyle = 'DropDownList'
    $control.SetBounds($x, $y, $w, 28)
    $form.Controls.Add($control)
    $control
}
$null=Label 'AVRDUDE executable' 16 18
$exe=TextBox 172 16 640
$browseExe=Button 'Browse' 820 13 86
$null=Label 'COM port' 16 60 90
$port=Combo 106 57 270
$port.DropDownWidth=440
$refresh=Button 'Refresh' 385 54 85
$null=Label 'Baud' 485 60 60
$baud=Combo 545 57 110
$baud.Items.AddRange(@('57600','28800','14400','9600','4800')); $baud.SelectedIndex=0
$null=Label 'MCU' 670 60 45
$chip=Combo 715 57 191
# UPDI-only devices; capacity in bytes. AVRDUDE verifies the selected device signature.
$script:devices=[ordered]@{
 'AVR128DB48'=@{Id='128db48';Flash=131072}
 'AVR128DA48'=@{Id='128da48';Flash=131072}
 'AVR64DB32'=@{Id='64db32';Flash=65536}
 'AVR32DA32'=@{Id='32da32';Flash=32768}
 'ATmega4809'=@{Id='m4809';Flash=49152}
 'ATtiny1616'=@{Id='t1616';Flash=16384}
 'ATtiny3216'=@{Id='t3216';Flash=32768}
 'ATtiny1604'=@{Id='t1604';Flash=16384}
 'ATtiny817'=@{Id='t817';Flash=8192}
}
$chip.Items.AddRange([object[]]@($script:devices.Keys))
$chip.SelectedIndex=0
$null=Label 'Board / serial / lot ID' 16 100 150
$board=TextBox 172 97 300
$null=Label 'Operator' 490 100 80
$operator=TextBox 575 97 331
$operator.Text=$env:USERNAME
$null=Label 'I/O test firmware' 16 141
$io=TextBox 172 138 640
$browseIO=Button 'Browse' 820 135 86
$null=Label 'Final firmware' 16 181
$final=TextBox 172 178 640
$browseFinal=Button 'Browse' 820 175 86
$null=Label 'Active firmware' 16 220
$mode=Combo 172 217 300
$mode.Items.AddRange(@('I/O test firmware','Final production firmware')); $mode.SelectedIndex=0
$save=Button 'Save settings' 490 214 145
$openLogs=Button 'Open logs' 650 214 125
$detect=Button '1. Detect MCU' 16 263 170 45
$program=Button '2. Program + verify' 195 263 205 45
$verify=Button 'Verify only' 410 263 135 45
$backup=Button 'Backup flash / EEPROM' 555 263 220 45
$cancel=Button 'Cancel' 785 263 121 45
$cancel.Enabled=$false
$status=Label 'READY - connect UPDI and ground, apply rated target power, then Detect MCU.' 16 320 890
$status.Font=New-Object Drawing.Font('Segoe UI',12,[Drawing.FontStyle]::Bold)
$progress=New-Object Windows.Forms.ProgressBar; $progress.SetBounds(16,350,890,14); $form.Controls.Add($progress)
$ioCheck=New-Object Windows.Forms.CheckBox; $ioCheck.Text='I/O functional test passed'; $ioCheck.SetBounds(16,377,245,28); $form.Controls.Add($ioCheck)
$finalCheck=New-Object Windows.Forms.CheckBox; $finalCheck.Text='Final functional test passed'; $finalCheck.SetBounds(275,377,250,28); $form.Controls.Add($finalCheck)
$record=Button 'Record board PASS' 545 373 180
$fail=Button 'Record FAIL' 735 373 171
$null=Label 'Notes / failure reason' 16 420 150
$notes=TextBox 172 417 734
$newBoard=Button 'New board' 16 452 145
$clear=Button 'Clear display' 172 452 145
$null=Label 'Live AVRDUDE output (saved automatically)' 340 458 550
$benchmark=Button 'Reliability test' 16 493 170
$null=Label 'Attempts/rate' 200 499 115
$reps=New-Object Windows.Forms.NumericUpDown; $reps.SetBounds(318,495,65,28); $reps.Minimum=1; $reps.Maximum=100; $reps.Value=10; $form.Controls.Add($reps)
$null=Label 'Delay (ms)' 400 499 90
$delay=New-Object Windows.Forms.NumericUpDown; $delay.SetBounds(495,495,85,28); $delay.Minimum=0; $delay.Maximum=5000; $delay.Increment=100; $delay.Value=500; $form.Controls.Add($delay)
$null=Label 'Retries' 600 499 70
$retries=New-Object Windows.Forms.NumericUpDown; $retries.SetBounds(680,495,65,28); $retries.Minimum=0; $retries.Maximum=10; $retries.Value=5; $form.Controls.Add($retries)
$verbose=New-Object Windows.Forms.CheckBox; $verbose.Text='Debug'; $verbose.SetBounds(770,495,130,28); $form.Controls.Add($verbose)
$summaryBox=New-Object Windows.Forms.TextBox; $summaryBox.ReadOnly=$true; $summaryBox.Multiline=$true; $summaryBox.ScrollBars='Vertical'; $summaryBox.SetBounds(16,533,890,115); $summaryBox.Text='Reliability results will appear here.'; $form.Controls.Add($summaryBox)
$console=New-Object Windows.Forms.TextBox; $console.Multiline=$true; $console.ReadOnly=$true; $console.ScrollBars='Both'; $console.WordWrap=$false; $console.Font=New-Object Drawing.Font('Consolas',9); $console.SetBounds(16,658,890,200); $console.Anchor='Top,Left,Right'; $form.Controls.Add($console)
$controls=@($chip,$benchmark,$reps,$delay,$retries,$verbose,$exe,$browseExe,$port,$refresh,$baud,$board,$operator,$io,$final,$browseIO,$browseFinal,$mode,$save,$detect,$program,$verify,$backup,$record,$fail,$newBoard,$clear,$ioCheck,$finalCheck,$notes)

#endregion

#region 04 - Logging and feedback
# Session log spans the application lifetime; runLog is scoped to one operation.
function Log([string]$s) {
    $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $s"
    $console.AppendText($line + "`r`n")
    Add-Content -LiteralPath $session -Value $line -Encoding UTF8
    if ($script:runLog) {
        Add-Content -LiteralPath $script:runLog -Value $line -Encoding UTF8
    }
}
function SetStatus($s,$kind='normal') { $status.Text=$s; $status.ForeColor= switch($kind){ 'pass' {[Drawing.Color]::DarkGreen} 'fail' {[Drawing.Color]::Firebrick} default {[Drawing.Color]::Black} } }
function ErrorBox($s) { [void][Windows.Forms.MessageBox]::Show($form,$s,'UPDI Programmer','OK','Warning') }

#endregion

#region 05 - Backend discovery
# Prefer portable files, then DxCore, then PATH. Saved preferences can override discovery.
function FindExe { 
 foreach($candidate in @((Join-Path $PSScriptRoot 'avrdude\bin\avrdude.exe'),(Join-Path $PSScriptRoot 'avrdude\avrdude.exe'))){if(Test-Path -LiteralPath $candidate -PathType Leaf){return $candidate}}
 $p=Join-Path $env:LOCALAPPDATA 'Arduino15\packages\DxCore\tools\avrdude\avrdude_v8.1-released\bin\avrdude.exe'; if(Test-Path -LiteralPath $p){return $p}; $p=Join-Path $env:LOCALAPPDATA 'Arduino15\packages\DxCore\tools\avrdude'; if(Test-Path $p){$hit=Get-ChildItem $p -Filter avrdude.exe -Recurse -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if($hit){return $hit.FullName}}; $cmd=Get-Command avrdude.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1; if($cmd){return $cmd.Source}; return '' }
# Show Windows friendly names, but keep the actual COM identifier for AVRDUDE.
function SelectedComPort {
 if($port.SelectedIndex -ge 0 -and $port.Text -match '(?i)(?:^|\()(COM\d+)\)?$'){return $Matches[1].ToUpperInvariant()}
 return ''
}

#endregion

#region 06 - Serial device discovery
# Use PnP names rather than Win32_SerialPort alone. Select only a unique CH340; pass raw COM identifiers to AVRDUDE.
function RefreshPorts([switch]$RawOnly) {
 if($script:busy){return}
 $old=SelectedComPort
 $names=@([IO.Ports.SerialPort]::GetPortNames() | Sort-Object)
 $friendly=@{}; $preferred=@()
 if(!$RawOnly){
  try{
   # Win32_SerialPort can omit CH340; query the Device Manager PnP names instead.
   foreach($device in (Get-CimInstance -ClassName Win32_PnPEntity -Filter "Name LIKE '%(COM%'" -OperationTimeoutSec 5 -ErrorAction Stop)){
    $name=[string]$device.Name
    if($name -match '(?i)\((COM\d+)\)$'){
     $id=$Matches[1].ToUpperInvariant()
     if($id -in $names){$friendly[$id]=$name}
    }
   }
  }catch{Log "Friendly COM names unavailable: $($_.Exception.Message). Select the programmer manually."}
 }
 $port.BeginUpdate()
 try{
  $port.Items.Clear()
  foreach($id in $names){
   $display=$id
   if($friendly.ContainsKey($id)){$display=$friendly[$id]}
   $index=$port.Items.Add($display)
   if($friendly.ContainsKey($id) -and $display -match '(?i)\bCH340\b'){$preferred+=@($index)}
  }
  $port.SelectedIndex=-1
  if(!$RawOnly){
   if($preferred.Count -eq 1){$port.SelectedIndex=$preferred[0]}
   elseif($preferred.Count -gt 1){Log 'Multiple CH340 devices found. Select the intended programmer manually.'}
   else{Log 'CH340 not identified. Select the intended programmer manually or click Refresh.'}
   if($preferred.Count -eq 0 -and $old -and $old -in $names){
    # Do not silently reuse an unrelated saved COM number or an unknown device.
    Log "Previous selection was $old; confirm the correct port manually."
   }
  }
 }finally{$port.EndUpdate()}
 if(!$RawOnly -and $port.SelectedIndex -ge 0){Log "Selected programmer: $($port.Text) | Port=$(SelectedComPort)"}
}

#endregion

#region 07 - Settings and production evidence
# Local preferences are not programming evidence. Changing board, target, firmware, operator, port or backend invalidates evidence.
function PickFile($target,$filter) { $d=New-Object Windows.Forms.OpenFileDialog; $d.Filter=$filter; if($d.ShowDialog($form) -eq 'OK'){$target.Text=$d.FileName}; $d.Dispose() }
function SaveSettings { @{Exe=$exe.Text;Port=(SelectedComPort);Baud=$baud.Text;IO=$io.Text;Final=$final.Text;Operator=$operator.Text;Schema=12;Device=$chip.Text;Reps=[int]$reps.Value;Delay=[int]$delay.Value;Retries=[int]$retries.Value;Debug=$verbose.Checked}|ConvertTo-Json|Set-Content -LiteralPath $settings -Encoding UTF8 }
function ResetEvidence {
    $script:ioPassed=$false
    $script:finalPassed=$false
    $ioCheck.Checked=$false
    $finalCheck.Checked=$false
    $ioCheck.Enabled=$false
    $finalCheck.Enabled=$false
}
function CurrentFirmware {
    if ($mode.SelectedIndex -eq 0) {
        return $io.Text.Trim()
    }
    return $final.Text.Trim()
}
function AddRecord($operation,$result,$exitCode,$ctx,$detail='') { [pscustomobject][ordered]@{Timestamp=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz');BoardID=$ctx.Board;Operator=$ctx.Operator;Operation=$operation;Result=$result;ExitCode=$exitCode;Port=$ctx.Port;Baud=$ctx.Baud;MCU=$ctx.Device;Firmware=$ctx.Firmware;SHA256=$ctx.Hash;Log=$ctx.Log;Notes=$detail} | Export-Csv -LiteralPath $csv -Append -NoTypeInformation -Encoding UTF8 -ErrorAction Stop }

#endregion

#region 08 - Operation snapshot
# Capture selected device, part ID, flash capacity and firmware hash for logging and command construction.
function Context($firmware='') { $hash=''; if($firmware){$hash=(Get-FileHash -LiteralPath $firmware -Algorithm SHA256).Hash}; @{Board=$board.Text.Trim();Operator=$operator.Text.Trim();Port=(SelectedComPort);Baud=$baud.Text;Firmware=$firmware;Hash=$hash;Log=$session;Mode=$mode.SelectedIndex;Device=$chip.Text;Part=$script:devices[$chip.Text].Id;FlashSize=$script:devices[$chip.Text].Flash} }

#endregion

#region 09 - Intel HEX validation
# Validate syntax, checksums, EOF and device-specific flash address bounds. This does not validate firmware behavior.
<#
.SYNOPSIS
    Validates a flash-only Intel HEX image without accessing hardware.
.PARAMETER Path
    Local firmware file to validate.
.PARAMETER FlashSize
    Maximum flash address space in bytes for the selected MCU.
.NOTES
    Throws on malformed records or out-of-range data. Successful validation
    does not prove firmware compatibility or functional correctness.
#>
function Test-IntelHexImage {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidateRange(1, 2147483647)][long]$FlashSize
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw 'Select an existing HEX file.'
    }

    $upperAddress = 0L
    $foundEof = $false
    $dataCount = 0L
    foreach ($raw in [IO.File]::ReadLines($Path)) {
        $line = $raw.Trim()
        if (!$line) { continue }
        if ($foundEof) { throw 'Unexpected data after HEX EOF.' }
        if ($line -notmatch '^:[0-9a-fA-F]+

#endregion

#region 10 - Native process execution
# Disable inputs during operations. Keep a process handle and drain stdout/stderr by offset; cross-stream order is not guaranteed.
function SetBusy($value) { $script:busy=$value; foreach($c in $controls){$c.Enabled=!$value}; $cancel.Enabled=$value; $progress.Style=if($value){'Marquee'}else{'Blocks'}; if(!$value){$ioCheck.Enabled=$script:ioPassed; $finalCheck.Enabled=$script:finalPassed} }
function QuoteArg([string]$arg) { if($arg.Contains('"') -or $arg.EndsWith('\')){throw 'Unsupported quote or trailing slash in argument.'}; '"'+$arg+'"' }
function Drain {
 foreach($p in @($script:outputFile,$script:errorFile)){
  if(!$p -or !(Test-Path -LiteralPath $p)){continue}
  $fs=$null; $reader=$null
  try{$fs=[IO.File]::Open($p,'Open','Read','ReadWrite'); [void]$fs.Seek([long]$script:offsets[$p],'Begin'); $reader=New-Object IO.StreamReader($fs); $s=$reader.ReadToEnd(); $script:offsets[$p]=$fs.Position; if($s){$script:operationText += $s; $console.AppendText($s); Add-Content -LiteralPath $session -Value $s -Encoding UTF8; Add-Content -LiteralPath $script:runLog -Value $s -Encoding UTF8}}catch{}finally{if($reader){$reader.Dispose()}elseif($fs){$fs.Dispose()}}
 }
}
function LaunchAttempt($argsList) {
 $script:attempt++
 $script:operationText=''; $script:exitTimedOut=$false
 Remove-Item -LiteralPath $script:outputFile,$script:errorFile -ErrorAction SilentlyContinue
 $script:offsets[$script:outputFile]=0L; $script:offsets[$script:errorFile]=0L
 $cmd=($argsList|ForEach-Object{QuoteArg $_}) -join ' '
 Log "Attempt $script:attempt | Baud=$($script:context.Baud) | $($exe.Text) $cmd"
 $script:started=Get-Date
 # Keep a native process handle so ExitCode remains available after exit.
 $script:proc=Start-Process -FilePath $exe.Text -ArgumentList $cmd -RedirectStandardOutput $script:outputFile -RedirectStandardError $script:errorFile -WorkingDirectory (Split-Path $exe.Text -Parent) -WindowStyle Hidden -PassThru -ErrorAction Stop
 $null=$script:proc.Handle
 $timer.Start()
}

#endregion

#region 11 - Read-only detection and scheduling
# Use -n for detection. Queue attempts via the timer rather than sleeping on the UI thread.
function DetectArgs($rate) {
 $v=if($verbose.Checked){'-vvvv'}else{'-v'}
 @('-C',$script:detectCfg,'-c','serialupdi','-p',$script:context.Part,'-P',$script:context.Port,'-b',[string]$rate,'-n',$v)
}
function QueueAttempt($argsList) {
    $script:pendingArgs = @($argsList)
    $script:nextAt = (Get-Date).AddMilliseconds([int]$delay.Value)
    $timer.Start()
}
function ShowBenchmark {
 $lines=@(foreach($g in ($script:benchRows | Group-Object Baud | Sort-Object {[int]$_.Name} -Descending)){
  $pass=@($g.Group | Where-Object Result -eq 'PASS').Count
  '{0} baud: {1}/{2} PASS ({3:P0}), avg {4:N0} ms' -f $g.Name,$pass,$g.Count,($pass/$g.Count),($g.Group|Measure-Object DurationMS -Average).Average
 })
 $summaryBox.Text=$lines -join "`r`n"
}

#endregion

#region 12 - Operation entry point
# Validate prerequisites, capture context and confirm writes. Program requires read-only preflight; never retry a write automatically.
function StartOperation($operation) {
 if($script:busy){return}
 try{
  if(!(Test-Path -LiteralPath $exe.Text -PathType Leaf)){throw 'AVRDUDE executable not found. Browse to avrdude.exe.'}
  $exe.Text=(Resolve-Path -LiteralPath $exe.Text).Path
  $exeDir=Split-Path $exe.Text -Parent
  $cfg=@((Join-Path $exeDir 'avrdude.conf'),(Join-Path (Split-Path $exeDir -Parent) 'etc\avrdude.conf'),(Join-Path $exeDir 'etc\avrdude.conf')) | Where-Object {Test-Path -LiteralPath $_ -PathType Leaf} | Select-Object -First 1
  if(!$cfg){throw 'AVRDUDE configuration file not found beside executable or in etc directory.'}
  if(!$script:devices.Contains($chip.Text)){throw 'Select a supported UPDI target.'}
  if(!(SelectedComPort) -or (SelectedComPort) -notin [IO.Ports.SerialPort]::GetPortNames()){throw 'Select an available COM port and refresh if necessary.'}; if(!$operator.Text.Trim()){throw 'Enter operator name.'}
  if($operation -notin @('Detect','Benchmark') -and !$board.Text.Trim()){throw 'Enter a board serial or lot ID.'}
  $fw=''; if($operation -in @('Program','Verify')){$fw=CurrentFirmware; ValidateHex $fw; $fw=(Resolve-Path -LiteralPath $fw).Path}
  if($operation -eq 'Program'){
   if($mode.SelectedIndex -eq 1 -and (!$script:ioPassed -or !$ioCheck.Checked)){throw 'Complete I/O programming and functional test before final programming.'}
   if([Windows.Forms.MessageBox]::Show($form,"Program $($board.Text) ($($chip.Text)) with $($mode.Text)?`r`nConfirm target power and matching logic voltage.`r`n$fw`r`nExisting flash may be erased. EEPROM may also be affected by chip erase depending on fuses. No fuse writes will be requested.",'Confirm programming','YesNo','Warning') -ne 'Yes'){return}
   if($mode.SelectedIndex -eq 0){ResetEvidence}else{if(!$script:ioPassed -or !$ioCheck.Checked){Log 'WARNING: Final firmware selected without a recorded I/O test pass. Board PASS will require both stages.'}; $script:finalPassed=$false; $finalCheck.Checked=$false}
  }
  $ctx=Context $fw; $script:attempt=0; $script:retryRates=@(); $script:context=$ctx
  $script:pendingProgram=$null; $script:pendingArgs=$null; $script:detectCfg=$cfg
  if($operation -in @('Detect','Program')){
   $script:retryRates=@($baud.Text)
   $fallback=@($script:rates | Where-Object {[int]$_ -lt [int]$baud.Text})
   for($j=0;$j -lt [int]$retries.Value;$j++){if($j -eq 0 -or !$fallback.Count){$script:retryRates+=@($baud.Text)}else{$script:retryRates+=@($fallback[[math]::Min($j-1,$fallback.Count-1)])}}
  }
  if($operation -eq 'Benchmark'){
   $script:benchRows=@(); $summaryBox.Text='Benchmark running - keep fixture stationary.'
   $script:retryRates=@(foreach($r in $script:rates){for($j=0;$j -lt [int]$reps.Value;$j++){$r}})
   $ctx.Baud=$script:retryRates[0]
  }
   $script:last=$operation; $script:stopRequested=$false
  $tag="$(Get-Date -Format 'yyyyMMdd_HHmmss_fff')_${PID}_$operation"; $script:runLog=Join-Path $logs "$tag.log"; $ctx.Log=$script:runLog
  if($operation -eq 'Benchmark'){$script:benchCsv=Join-Path $logs "$tag.csv"}
  $script:outputFile=Join-Path $logs "$tag.stdout.tmp"; $script:errorFile=Join-Path $logs "$tag.stderr.tmp"; $script:offsets=@{}; $script:offsets[$script:outputFile]=0L; $script:offsets[$script:errorFile]=0L
  $argsList=@('-C',$cfg,'-c','serialupdi','-p',$ctx.Part,'-P',$ctx.Port,'-b',$baud.Text)
  switch($operation){
   'Detect' {$argsList=DetectArgs $ctx.Baud}
   'Benchmark' {$argsList=DetectArgs $ctx.Baud}
   'Program' {$argsList+=@('-U',"flash:w:${fw}:i")}
   'Verify' {$argsList+=@('-n','-U',"flash:v:${fw}:i")}
   'Backup' {$dir=Join-Path $logs "Backup_$tag"; New-Item -ItemType Directory -Path $dir -Force|Out-Null; $argsList+=@('-n','-A','-U',"flash:r:${dir}\flash.bin:r",'-U',"eeprom:r:${dir}\eeprom.hex:i"); Log "Backup directory: $dir"}
  }
  Log "START $operation | Board=$($ctx.Board) | Operator=$($ctx.Operator) | Mode=$($mode.Text) | MCU=$($ctx.Device) | SHA256=$($ctx.Hash)"
  SetBusy $true; SetStatus "$operation in progress..."
  if($operation -eq 'Program'){
   $script:pendingProgram=@($argsList); $script:last='Preflight'; Log 'Read-only communication check before single programming attempt.'
   LaunchAttempt (DetectArgs $ctx.Baud)
  }else{LaunchAttempt $argsList}
 }catch{Log "ERROR: $($_.Exception.Message)"; SetStatus 'ERROR - operation not completed' fail; SetBusy $false; $script:runLog=$null; ErrorBox $_.Exception.Message}
}

#endregion

#region 13 - Operation state machine
# Launch queued work, drain output, enforce detection timeout, classify completion and transition or persist results.
$timer=New-Object Windows.Forms.Timer; $timer.Interval=250
$timer.Add_Tick({
 if($script:pendingArgs -and !$script:proc -and (Get-Date) -ge $script:nextAt){
  $a=$script:pendingArgs; $script:pendingArgs=$null
  try{if($script:last -eq 'Program' -and (Get-FileHash -LiteralPath $script:context.Firmware -Algorithm SHA256 -ErrorAction Stop).Hash -ne $script:context.Hash){throw 'Firmware changed before programming.'}; LaunchAttempt $a}catch{Log "Launch failed: $_"; $timer.Stop(); SetBusy $false; SetStatus 'Launch failed' fail; $script:runLog=$null}
  return
 }
 Drain
 if($script:proc -and !$script:proc.HasExited -and $script:last -in @('Detect','Benchmark','Preflight') -and ((Get-Date)-$script:started).TotalSeconds -gt 20){
  $script:exitTimedOut=$true; Log 'Detection timed out after 20 seconds.'; try{$script:proc.Kill()}catch{Log "Timeout stop error: $_"}
 }
 if($script:proc -and $script:proc.HasExited){
  $timer.Stop(); $script:proc.WaitForExit(); Drain
  $code=$null; try{$code=$script:proc.ExitCode}catch{Log "Exit code unavailable: $_"}
  $duration=[int]((Get-Date)-$script:started).TotalMilliseconds
  $signatureOK=$script:operationText -match '(?i)device signature\s*=\s*(?:0x)?[0-9a-f]{2}\s*[0-9a-f]{2}\s*[0-9a-f]{2}'
  $result=if($script:stopRequested){'CANCELLED'}elseif(!$script:exitTimedOut -and $null -ne $code -and $code -eq 0 -and ($script:last -notin @('Detect','Benchmark','Preflight') -or $signatureOK)){'PASS'}else{'FAIL'}
  $classification=if($result -eq 'PASS'){'OK'}elseif($script:stopRequested){'Cancelled'}elseif($script:exitTimedOut){'Timeout'}elseif($script:operationText -match '(?i)UPDI link initialization failed|initialization failed'){'UPDI communication'}elseif($script:operationText -match '(?i)signature.*(?:invalid|expected|mismatch)'){'Device signature'}elseif($script:operationText -match '(?i)dummy write operation failed|wait NVM ready|updi_nvm_wait_ready|unable to write flash'){'NVM programming'}elseif($script:operationText -match '(?i)verification error|verify failed'){'Verification'}elseif($script:operationText -match '(?i)cannot open|access is denied|ser_open'){'Serial port'}else{'Unknown failure'}
  if($null -eq $code){$code='UNAVAILABLE'}
  Log "ATTEMPT END | $result | Exit code=$code | Duration=${duration}ms | Classification=$classification"
  if($script:last -eq 'Benchmark'){
   $row=[pscustomobject][ordered]@{Timestamp=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss');Port=$script:context.Port;Baud=[int]$script:context.Baud;Attempt=$script:attempt;Result=$result;ExitCode=$code;DurationMS=$duration;Classification=$classification}
   $script:benchRows+=@($row); try{$row | Export-Csv -LiteralPath $script:benchCsv -Append -NoTypeInformation -Encoding UTF8 -ErrorAction Stop}catch{Log "Benchmark CSV error: $_"; $script:stopRequested=$true}; ShowBenchmark
   if(!$script:stopRequested -and $script:attempt -lt $script:retryRates.Count){
    $script:proc.Dispose(); $script:proc=$null; $script:context.Baud=$script:retryRates[$script:attempt]; SetStatus "Benchmark $($script:attempt+1)/$($script:retryRates.Count) at $($script:context.Baud) baud"; QueueAttempt (DetectArgs $script:context.Baud); return
   }
   $best=@($script:benchRows | Group-Object Baud | Where-Object {$_.Count -eq [int]$reps.Value -and @($_.Group | Where-Object Result -ne 'PASS').Count -eq 0} | Sort-Object {[int]$_.Name} -Descending)
   if(!$script:stopRequested -and $best.Count){$baud.SelectedItem=[string]$best[0].Name; Log "Fastest fully passing baud: $($baud.Text)"; $summaryBox.AppendText("`r`nSelected $($baud.Text) baud.")}
   elseif(!$script:stopRequested){Log 'No baud rate passed every attempt; baud unchanged.'}
   $result=if($script:stopRequested){'CANCELLED'}elseif($best.Count){'PASS'}else{'FAIL'}
   Log "Benchmark CSV: $script:benchCsv"; $code=if($result -eq 'PASS'){0}else{1}; $classification='Benchmark summary'
  }
  if($script:last -in @('Detect','Preflight') -and $result -eq 'FAIL'  -and $classification -in @('UPDI communication','Timeout') -and $script:attempt -lt $script:retryRates.Count){
   try{AddRecord "$($script:last) attempt" $result $code $script:context "Attempt $script:attempt; $classification; ${duration}ms"}catch{Log "CSV ERROR: $_"}
   $script:proc.Dispose(); $script:proc=$null
   $next=$script:retryRates[$script:attempt]; $script:context.Baud=$next
   Log "Retrying detection at $next baud. No firmware writes."
   SetStatus "Detect attempt $($script:attempt+1) at $next baud..."
   try{QueueAttempt (DetectArgs $next); return}catch{Log "Retry launch failed: $_"; $code='UNAVAILABLE'; $classification='Launch failure'; $result='FAIL'}
  }
  if($script:last -eq 'Preflight' -and $result -eq 'PASS'){
   try{
    if((Get-FileHash -LiteralPath $script:context.Firmware -Algorithm SHA256 -ErrorAction Stop).Hash -ne $script:context.Hash){throw 'Firmware changed after confirmation.'}
    AddRecord 'Preflight' 'PASS' $code $script:context 'Read-only MCU detection before programming'
    $baud.SelectedItem=[string]$script:context.Baud
    $a=@($script:pendingProgram); for($k=0;$k -lt $a.Count-1;$k++){if($a[$k] -eq '-b'){$a[$k+1]=[string]$script:context.Baud;break}}
    $script:proc.Dispose(); $script:proc=$null; $script:last='Program'; $script:attempt=0; $script:pendingProgram=$null
    SetStatus 'Programming and verifying (single attempt)...'; QueueAttempt $a; return
   }catch{Log "Preflight aborted: $_"; $result='FAIL'; $classification='Preflight failure'}
  }
  if($script:last -eq 'Preflight' -and $result -ne 'PASS'){Log 'Programming not started.'; $script:pendingProgram=$null}
  if($script:last -eq 'Detect' -and $result -eq 'PASS'){$baud.SelectedItem=[string]$script:context.Baud; Log "Confirmed $($script:context.Device) at $($script:context.Baud) baud."}
  if($script:last -eq 'Detect' -and $result -eq 'FAIL'){Log 'Check target power, common ground, UPDI contact, voltage selector and COM port. Power-cycle target and reconnect USB before retrying. Do not force signature or apply high voltage.'}
  if($script:last -eq 'Program' -and $result -eq 'PASS'){if($script:context.Mode -eq 0){$script:ioPassed=$true; $script:ioHash=$script:context.Hash}else{$script:finalPassed=$true; $script:finalHash=$script:context.Hash}}
  if($script:last -eq 'Verify' -and $result -ne 'PASS'){if($script:context.Mode -eq 0){$script:ioPassed=$false;$ioCheck.Checked=$false}else{$script:finalPassed=$false;$finalCheck.Checked=$false}}
  Log "END $($script:last) | $result | Exit code $code"; try{AddRecord $script:last $result $code $script:context "$classification; attempts=$script:attempt; last duration=${duration}ms; $($notes.Text)"}catch{ErrorBox "Could not write production CSV: $_"; Log "CSV ERROR: $_"}
  SetStatus "$($script:last.ToUpper()) $result (exit $code)" $(if($result -eq 'PASS'){'pass'}else{'fail'}); if($script:proc){$script:proc.Dispose()}; $script:proc=$null; SetBusy $false
  Remove-Item -LiteralPath $script:outputFile,$script:errorFile -ErrorAction SilentlyContinue; $script:runLog=$null
 }
})

#endregion

#region 14 - Event wiring
# Route operations through StartOperation. Keep functional test evidence distinct from programming evidence.
$browseExe.Add_Click({PickFile $exe 'AVRDUDE executable|avrdude.exe'}); $browseIO.Add_Click({PickFile $io 'Intel HEX|*.hex'}); $browseFinal.Add_Click({PickFile $final 'Intel HEX|*.hex'})
$refresh.Add_Click({RefreshPorts}); $save.Add_Click({try{SaveSettings; Log 'Settings saved.'}catch{ErrorBox $_.Exception.Message}}); $openLogs.Add_Click({Start-Process explorer.exe -ArgumentList (QuoteArg $logs)})
$benchmark.Add_Click({StartOperation 'Benchmark'}); $detect.Add_Click({StartOperation 'Detect'}); $program.Add_Click({StartOperation 'Program'}); $verify.Add_Click({StartOperation 'Verify'}); $backup.Add_Click({StartOperation 'Backup'})
$cancel.Add_Click({
 if($script:pendingArgs -and !$script:proc){
  $script:pendingArgs=$null; $script:pendingProgram=$null; $timer.Stop(); Log 'Cancelled before next attempt.'
  try{AddRecord $script:last 'CANCELLED' '' $script:context 'Cancelled between attempts'}catch{Log "CSV ERROR: $_"}
  SetBusy $false; SetStatus 'CANCELLED' fail; $script:runLog=$null; return
 }
 if($script:proc -and !$script:proc.HasExited){
  $timer.Stop()
  $ok=$true
  if($script:last -eq 'Program'){$ok=([Windows.Forms.MessageBox]::Show($form,'Stopping may leave firmware incomplete. Reprogram before use. Continue?','Cancel programming','YesNo','Warning') -eq 'Yes')}
  if($ok -and !$script:proc.HasExited){$script:stopRequested=$true; try{$script:proc.Kill()}catch{Log "Cancel error: $_"}}
  $timer.Start()
 }
})
$newBoard.Add_Click({$board.Clear(); $notes.Clear(); ResetEvidence; $mode.SelectedIndex=0; SetStatus 'READY - enter next board ID'; $board.Focus()})
$clear.Add_Click({$console.Clear()})
$chip.Add_SelectedIndexChanged({ResetEvidence}); $operator.Add_TextChanged({ResetEvidence}); $board.Add_TextChanged({ResetEvidence}); $io.Add_TextChanged({ResetEvidence}); $final.Add_TextChanged({ResetEvidence}); $port.Add_SelectedIndexChanged({ResetEvidence}); $exe.Add_TextChanged({ResetEvidence})
$record.Add_Click({try{if(!$board.Text.Trim() -or !$operator.Text.Trim()){throw 'Enter board ID and operator.'}; if(!$script:ioPassed -or !$script:finalPassed -or !$ioCheck.Checked -or !$finalCheck.Checked){throw 'Both firmware programming operations and both functional tests must pass before recording board PASS.'}; if((Get-FileHash -LiteralPath $io.Text -Algorithm SHA256).Hash -ne $script:ioHash -or (Get-FileHash -LiteralPath $final.Text -Algorithm SHA256).Hash -ne $script:finalHash){throw 'Firmware files changed since programming. Repeat the workflow.'}; $ctx=Context; AddRecord 'Board disposition' 'PASS' '' $ctx $notes.Text; Log "BOARD PASS | $($ctx.Board) | $($notes.Text)"; SetStatus 'BOARD PASS RECORDED' pass; ResetEvidence}catch{ErrorBox $_.Exception.Message}})
$fail.Add_Click({try{if(!$board.Text.Trim() -or !$operator.Text.Trim() -or !$notes.Text.Trim()){throw 'Enter board ID, operator and failure reason.'}; $ctx=Context; AddRecord 'Board disposition' 'FAIL' '' $ctx $notes.Text; Log "BOARD FAIL | $($ctx.Board) | $($notes.Text)"; SetStatus 'BOARD FAIL RECORDED' fail; ResetEvidence}catch{ErrorBox $_.Exception.Message}})
$form.Add_FormClosing({param($sender,$e) if($script:busy){$e.Cancel=$true; ErrorBox 'Wait for the operation to finish or cancel it before closing.'}else{try{SaveSettings}catch{}}})

#endregion

#region 15 - Startup and shutdown
# Restore preferences, not board-pass evidence. Render raw ports before friendly-name discovery.
$exe.Text=FindExe; RefreshPorts -RawOnly
if(Test-Path -LiteralPath $settings){try{$s=Get-Content -LiteralPath $settings -Raw|ConvertFrom-Json; if($s.Exe -and (Test-Path -LiteralPath $s.Exe)){$exe.Text=$s.Exe}; if($s.Schema -eq 12){if($s.Device -and $chip.Items.Contains($s.Device)){$chip.SelectedItem=$s.Device};if($baud.Items.Contains($s.Baud)){$baud.SelectedItem=$s.Baud}; if($null -ne $s.Reps){$reps.Value=$s.Reps}; if($null -ne $s.Delay){$delay.Value=$s.Delay}; if($null -ne $s.Retries){$retries.Value=$s.Retries}; $verbose.Checked=[bool]$s.Debug}; $io.Text=[string]$s.IO; $final.Text=[string]$s.Final; if($s.Operator){$operator.Text=$s.Operator}}catch{Log 'Saved settings could not be loaded.'}}
ResetEvidence; Log "Session started. Logs: $logs"
# Render the raw port list first, then resolve friendly names shortly after display.
$portDiscoveryTimer=New-Object Windows.Forms.Timer
$portDiscoveryTimer.Interval=100
$portDiscoveryTimer.Add_Tick({
 $portDiscoveryTimer.Stop()
 RefreshPorts
})
$form.Add_Shown({$portDiscoveryTimer.Start()})
[void]$form.ShowDialog(); $portDiscoveryTimer.Stop(); $portDiscoveryTimer.Dispose(); $timer.Dispose(); $form.Dispose()
#endregion
 -or (($line.Length - 1) % 2)) {
            throw 'Invalid Intel HEX record.'
        }

        $bytes = @(for ($i = 1; $i -lt $line.Length; $i += 2) {
            [Convert]::ToInt32($line.Substring($i, 2), 16)
        })
        if ($bytes.Count -lt 5 -or $bytes.Count -ne ($bytes[0] + 5) -or
            ((($bytes | Measure-Object -Sum).Sum) % 256)) {
            throw 'Invalid HEX length or checksum.'
        }

        $address = $bytes[1] * 256 + $bytes[2]
        $length = $bytes[0]
        # Extended address records select the base for subsequent data.
        # Start-address records do not contribute bytes to flash.
        switch ($bytes[3]) {
            0 {
                if (($upperAddress + $address + $length) -gt $FlashSize) {
                    throw 'HEX data exceeds selected device flash. Use a flash-only HEX file.'
                }
                $dataCount += $length
            }
            1 {
                if ($length -ne 0 -or $address -ne 0) { throw 'Invalid EOF.' }
                $foundEof = $true
            }
            2 {
                if ($length -ne 2 -or $address -ne 0) { throw 'Invalid segment address.' }
                $upperAddress = 16L * ($bytes[4] * 256 + $bytes[5])
            }
            4 {
                if ($length -ne 2 -or $address -ne 0) { throw 'Invalid linear address.' }
                $upperAddress = 65536L * ($bytes[4] * 256 + $bytes[5])
            }
            3 { if ($length -ne 4) { throw 'Invalid start address.' } }
            5 { if ($length -ne 4) { throw 'Invalid start address.' } }
            default { throw 'Unsupported HEX record type.' }
        }
    }

    if (!$foundEof -or !$dataCount) { throw 'HEX is empty or missing EOF.' }
}

# Thin UI adapter: keep validation independently testable without launching Forms.
function ValidateHex($path) {
    Test-IntelHexImage -Path $path -FlashSize $script:devices[$chip.Text].Flash
}

#endregion

#region 10 - Native process execution
# Disable inputs during operations. Keep a process handle and drain stdout/stderr by offset; cross-stream order is not guaranteed.
function SetBusy($value) { $script:busy=$value; foreach($c in $controls){$c.Enabled=!$value}; $cancel.Enabled=$value; $progress.Style=if($value){'Marquee'}else{'Blocks'}; if(!$value){$ioCheck.Enabled=$script:ioPassed; $finalCheck.Enabled=$script:finalPassed} }
function QuoteArg([string]$arg) { if($arg.Contains('"') -or $arg.EndsWith('\')){throw 'Unsupported quote or trailing slash in argument.'}; '"'+$arg+'"' }
function Drain {
 foreach($p in @($script:outputFile,$script:errorFile)){
  if(!$p -or !(Test-Path -LiteralPath $p)){continue}
  $fs=$null; $reader=$null
  try{$fs=[IO.File]::Open($p,'Open','Read','ReadWrite'); [void]$fs.Seek([long]$script:offsets[$p],'Begin'); $reader=New-Object IO.StreamReader($fs); $s=$reader.ReadToEnd(); $script:offsets[$p]=$fs.Position; if($s){$script:operationText += $s; $console.AppendText($s); Add-Content -LiteralPath $session -Value $s -Encoding UTF8; Add-Content -LiteralPath $script:runLog -Value $s -Encoding UTF8}}catch{}finally{if($reader){$reader.Dispose()}elseif($fs){$fs.Dispose()}}
 }
}
function LaunchAttempt($argsList) {
 $script:attempt++
 $script:operationText=''; $script:exitTimedOut=$false
 Remove-Item -LiteralPath $script:outputFile,$script:errorFile -ErrorAction SilentlyContinue
 $script:offsets[$script:outputFile]=0L; $script:offsets[$script:errorFile]=0L
 $cmd=($argsList|ForEach-Object{QuoteArg $_}) -join ' '
 Log "Attempt $script:attempt | Baud=$($script:context.Baud) | $($exe.Text) $cmd"
 $script:started=Get-Date
 # Keep a native process handle so ExitCode remains available after exit.
 $script:proc=Start-Process -FilePath $exe.Text -ArgumentList $cmd -RedirectStandardOutput $script:outputFile -RedirectStandardError $script:errorFile -WorkingDirectory (Split-Path $exe.Text -Parent) -WindowStyle Hidden -PassThru -ErrorAction Stop
 $null=$script:proc.Handle
 $timer.Start()
}

#endregion

#region 11 - Read-only detection and scheduling
# Use -n for detection. Queue attempts via the timer rather than sleeping on the UI thread.
function DetectArgs($rate) {
 $v=if($verbose.Checked){'-vvvv'}else{'-v'}
 @('-C',$script:detectCfg,'-c','serialupdi','-p',$script:context.Part,'-P',$script:context.Port,'-b',[string]$rate,'-n',$v)
}
function QueueAttempt($argsList) {
    $script:pendingArgs = @($argsList)
    $script:nextAt = (Get-Date).AddMilliseconds([int]$delay.Value)
    $timer.Start()
}
function ShowBenchmark {
 $lines=@(foreach($g in ($script:benchRows | Group-Object Baud | Sort-Object {[int]$_.Name} -Descending)){
  $pass=@($g.Group | Where-Object Result -eq 'PASS').Count
  '{0} baud: {1}/{2} PASS ({3:P0}), avg {4:N0} ms' -f $g.Name,$pass,$g.Count,($pass/$g.Count),($g.Group|Measure-Object DurationMS -Average).Average
 })
 $summaryBox.Text=$lines -join "`r`n"
}

#endregion

#region 12 - Operation entry point
# Validate prerequisites, capture context and confirm writes. Program requires read-only preflight; never retry a write automatically.
function StartOperation($operation) {
 if($script:busy){return}
 try{
  if(!(Test-Path -LiteralPath $exe.Text -PathType Leaf)){throw 'AVRDUDE executable not found. Browse to avrdude.exe.'}
  $exe.Text=(Resolve-Path -LiteralPath $exe.Text).Path
  $exeDir=Split-Path $exe.Text -Parent
  $cfg=@((Join-Path $exeDir 'avrdude.conf'),(Join-Path (Split-Path $exeDir -Parent) 'etc\avrdude.conf'),(Join-Path $exeDir 'etc\avrdude.conf')) | Where-Object {Test-Path -LiteralPath $_ -PathType Leaf} | Select-Object -First 1
  if(!$cfg){throw 'AVRDUDE configuration file not found beside executable or in etc directory.'}
  if(!$script:devices.Contains($chip.Text)){throw 'Select a supported UPDI target.'}
  if(!(SelectedComPort) -or (SelectedComPort) -notin [IO.Ports.SerialPort]::GetPortNames()){throw 'Select an available COM port and refresh if necessary.'}; if(!$operator.Text.Trim()){throw 'Enter operator name.'}
  if($operation -notin @('Detect','Benchmark') -and !$board.Text.Trim()){throw 'Enter a board serial or lot ID.'}
  $fw=''; if($operation -in @('Program','Verify')){$fw=CurrentFirmware; ValidateHex $fw; $fw=(Resolve-Path -LiteralPath $fw).Path}
  if($operation -eq 'Program'){
   if($mode.SelectedIndex -eq 1 -and (!$script:ioPassed -or !$ioCheck.Checked)){throw 'Complete I/O programming and functional test before final programming.'}
   if([Windows.Forms.MessageBox]::Show($form,"Program $($board.Text) ($($chip.Text)) with $($mode.Text)?`r`nConfirm target power and matching logic voltage.`r`n$fw`r`nExisting flash may be erased. EEPROM may also be affected by chip erase depending on fuses. No fuse writes will be requested.",'Confirm programming','YesNo','Warning') -ne 'Yes'){return}
   if($mode.SelectedIndex -eq 0){ResetEvidence}else{if(!$script:ioPassed -or !$ioCheck.Checked){Log 'WARNING: Final firmware selected without a recorded I/O test pass. Board PASS will require both stages.'}; $script:finalPassed=$false; $finalCheck.Checked=$false}
  }
  $ctx=Context $fw; $script:attempt=0; $script:retryRates=@(); $script:context=$ctx
  $script:pendingProgram=$null; $script:pendingArgs=$null; $script:detectCfg=$cfg
  if($operation -in @('Detect','Program')){
   $script:retryRates=@($baud.Text)
   $fallback=@($script:rates | Where-Object {[int]$_ -lt [int]$baud.Text})
   for($j=0;$j -lt [int]$retries.Value;$j++){if($j -eq 0 -or !$fallback.Count){$script:retryRates+=@($baud.Text)}else{$script:retryRates+=@($fallback[[math]::Min($j-1,$fallback.Count-1)])}}
  }
  if($operation -eq 'Benchmark'){
   $script:benchRows=@(); $summaryBox.Text='Benchmark running - keep fixture stationary.'
   $script:retryRates=@(foreach($r in $script:rates){for($j=0;$j -lt [int]$reps.Value;$j++){$r}})
   $ctx.Baud=$script:retryRates[0]
  }
   $script:last=$operation; $script:stopRequested=$false
  $tag="$(Get-Date -Format 'yyyyMMdd_HHmmss_fff')_${PID}_$operation"; $script:runLog=Join-Path $logs "$tag.log"; $ctx.Log=$script:runLog
  if($operation -eq 'Benchmark'){$script:benchCsv=Join-Path $logs "$tag.csv"}
  $script:outputFile=Join-Path $logs "$tag.stdout.tmp"; $script:errorFile=Join-Path $logs "$tag.stderr.tmp"; $script:offsets=@{}; $script:offsets[$script:outputFile]=0L; $script:offsets[$script:errorFile]=0L
  $argsList=@('-C',$cfg,'-c','serialupdi','-p',$ctx.Part,'-P',$ctx.Port,'-b',$baud.Text)
  switch($operation){
   'Detect' {$argsList=DetectArgs $ctx.Baud}
   'Benchmark' {$argsList=DetectArgs $ctx.Baud}
   'Program' {$argsList+=@('-U',"flash:w:${fw}:i")}
   'Verify' {$argsList+=@('-n','-U',"flash:v:${fw}:i")}
   'Backup' {$dir=Join-Path $logs "Backup_$tag"; New-Item -ItemType Directory -Path $dir -Force|Out-Null; $argsList+=@('-n','-A','-U',"flash:r:${dir}\flash.bin:r",'-U',"eeprom:r:${dir}\eeprom.hex:i"); Log "Backup directory: $dir"}
  }
  Log "START $operation | Board=$($ctx.Board) | Operator=$($ctx.Operator) | Mode=$($mode.Text) | MCU=$($ctx.Device) | SHA256=$($ctx.Hash)"
  SetBusy $true; SetStatus "$operation in progress..."
  if($operation -eq 'Program'){
   $script:pendingProgram=@($argsList); $script:last='Preflight'; Log 'Read-only communication check before single programming attempt.'
   LaunchAttempt (DetectArgs $ctx.Baud)
  }else{LaunchAttempt $argsList}
 }catch{Log "ERROR: $($_.Exception.Message)"; SetStatus 'ERROR - operation not completed' fail; SetBusy $false; $script:runLog=$null; ErrorBox $_.Exception.Message}
}

#endregion

#region 13 - Operation state machine
# Launch queued work, drain output, enforce detection timeout, classify completion and transition or persist results.
$timer=New-Object Windows.Forms.Timer; $timer.Interval=250
$timer.Add_Tick({
 if($script:pendingArgs -and !$script:proc -and (Get-Date) -ge $script:nextAt){
  $a=$script:pendingArgs; $script:pendingArgs=$null
  try{if($script:last -eq 'Program' -and (Get-FileHash -LiteralPath $script:context.Firmware -Algorithm SHA256 -ErrorAction Stop).Hash -ne $script:context.Hash){throw 'Firmware changed before programming.'}; LaunchAttempt $a}catch{Log "Launch failed: $_"; $timer.Stop(); SetBusy $false; SetStatus 'Launch failed' fail; $script:runLog=$null}
  return
 }
 Drain
 if($script:proc -and !$script:proc.HasExited -and $script:last -in @('Detect','Benchmark','Preflight') -and ((Get-Date)-$script:started).TotalSeconds -gt 20){
  $script:exitTimedOut=$true; Log 'Detection timed out after 20 seconds.'; try{$script:proc.Kill()}catch{Log "Timeout stop error: $_"}
 }
 if($script:proc -and $script:proc.HasExited){
  $timer.Stop(); $script:proc.WaitForExit(); Drain
  $code=$null; try{$code=$script:proc.ExitCode}catch{Log "Exit code unavailable: $_"}
  $duration=[int]((Get-Date)-$script:started).TotalMilliseconds
  $signatureOK=$script:operationText -match '(?i)device signature\s*=\s*(?:0x)?[0-9a-f]{2}\s*[0-9a-f]{2}\s*[0-9a-f]{2}'
  $result=if($script:stopRequested){'CANCELLED'}elseif(!$script:exitTimedOut -and $null -ne $code -and $code -eq 0 -and ($script:last -notin @('Detect','Benchmark','Preflight') -or $signatureOK)){'PASS'}else{'FAIL'}
  $classification=if($result -eq 'PASS'){'OK'}elseif($script:stopRequested){'Cancelled'}elseif($script:exitTimedOut){'Timeout'}elseif($script:operationText -match '(?i)UPDI link initialization failed|initialization failed'){'UPDI communication'}elseif($script:operationText -match '(?i)signature.*(?:invalid|expected|mismatch)'){'Device signature'}elseif($script:operationText -match '(?i)dummy write operation failed|wait NVM ready|updi_nvm_wait_ready|unable to write flash'){'NVM programming'}elseif($script:operationText -match '(?i)verification error|verify failed'){'Verification'}elseif($script:operationText -match '(?i)cannot open|access is denied|ser_open'){'Serial port'}else{'Unknown failure'}
  if($null -eq $code){$code='UNAVAILABLE'}
  Log "ATTEMPT END | $result | Exit code=$code | Duration=${duration}ms | Classification=$classification"
  if($script:last -eq 'Benchmark'){
   $row=[pscustomobject][ordered]@{Timestamp=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss');Port=$script:context.Port;Baud=[int]$script:context.Baud;Attempt=$script:attempt;Result=$result;ExitCode=$code;DurationMS=$duration;Classification=$classification}
   $script:benchRows+=@($row); try{$row | Export-Csv -LiteralPath $script:benchCsv -Append -NoTypeInformation -Encoding UTF8 -ErrorAction Stop}catch{Log "Benchmark CSV error: $_"; $script:stopRequested=$true}; ShowBenchmark
   if(!$script:stopRequested -and $script:attempt -lt $script:retryRates.Count){
    $script:proc.Dispose(); $script:proc=$null; $script:context.Baud=$script:retryRates[$script:attempt]; SetStatus "Benchmark $($script:attempt+1)/$($script:retryRates.Count) at $($script:context.Baud) baud"; QueueAttempt (DetectArgs $script:context.Baud); return
   }
   $best=@($script:benchRows | Group-Object Baud | Where-Object {$_.Count -eq [int]$reps.Value -and @($_.Group | Where-Object Result -ne 'PASS').Count -eq 0} | Sort-Object {[int]$_.Name} -Descending)
   if(!$script:stopRequested -and $best.Count){$baud.SelectedItem=[string]$best[0].Name; Log "Fastest fully passing baud: $($baud.Text)"; $summaryBox.AppendText("`r`nSelected $($baud.Text) baud.")}
   elseif(!$script:stopRequested){Log 'No baud rate passed every attempt; baud unchanged.'}
   $result=if($script:stopRequested){'CANCELLED'}elseif($best.Count){'PASS'}else{'FAIL'}
   Log "Benchmark CSV: $script:benchCsv"; $code=if($result -eq 'PASS'){0}else{1}; $classification='Benchmark summary'
  }
  if($script:last -in @('Detect','Preflight') -and $result -eq 'FAIL'  -and $classification -in @('UPDI communication','Timeout') -and $script:attempt -lt $script:retryRates.Count){
   try{AddRecord "$($script:last) attempt" $result $code $script:context "Attempt $script:attempt; $classification; ${duration}ms"}catch{Log "CSV ERROR: $_"}
   $script:proc.Dispose(); $script:proc=$null
   $next=$script:retryRates[$script:attempt]; $script:context.Baud=$next
   Log "Retrying detection at $next baud. No firmware writes."
   SetStatus "Detect attempt $($script:attempt+1) at $next baud..."
   try{QueueAttempt (DetectArgs $next); return}catch{Log "Retry launch failed: $_"; $code='UNAVAILABLE'; $classification='Launch failure'; $result='FAIL'}
  }
  if($script:last -eq 'Preflight' -and $result -eq 'PASS'){
   try{
    if((Get-FileHash -LiteralPath $script:context.Firmware -Algorithm SHA256 -ErrorAction Stop).Hash -ne $script:context.Hash){throw 'Firmware changed after confirmation.'}
    AddRecord 'Preflight' 'PASS' $code $script:context 'Read-only MCU detection before programming'
    $baud.SelectedItem=[string]$script:context.Baud
    $a=@($script:pendingProgram); for($k=0;$k -lt $a.Count-1;$k++){if($a[$k] -eq '-b'){$a[$k+1]=[string]$script:context.Baud;break}}
    $script:proc.Dispose(); $script:proc=$null; $script:last='Program'; $script:attempt=0; $script:pendingProgram=$null
    SetStatus 'Programming and verifying (single attempt)...'; QueueAttempt $a; return
   }catch{Log "Preflight aborted: $_"; $result='FAIL'; $classification='Preflight failure'}
  }
  if($script:last -eq 'Preflight' -and $result -ne 'PASS'){Log 'Programming not started.'; $script:pendingProgram=$null}
  if($script:last -eq 'Detect' -and $result -eq 'PASS'){$baud.SelectedItem=[string]$script:context.Baud; Log "Confirmed $($script:context.Device) at $($script:context.Baud) baud."}
  if($script:last -eq 'Detect' -and $result -eq 'FAIL'){Log 'Check target power, common ground, UPDI contact, voltage selector and COM port. Power-cycle target and reconnect USB before retrying. Do not force signature or apply high voltage.'}
  if($script:last -eq 'Program' -and $result -eq 'PASS'){if($script:context.Mode -eq 0){$script:ioPassed=$true; $script:ioHash=$script:context.Hash}else{$script:finalPassed=$true; $script:finalHash=$script:context.Hash}}
  if($script:last -eq 'Verify' -and $result -ne 'PASS'){if($script:context.Mode -eq 0){$script:ioPassed=$false;$ioCheck.Checked=$false}else{$script:finalPassed=$false;$finalCheck.Checked=$false}}
  Log "END $($script:last) | $result | Exit code $code"; try{AddRecord $script:last $result $code $script:context "$classification; attempts=$script:attempt; last duration=${duration}ms; $($notes.Text)"}catch{ErrorBox "Could not write production CSV: $_"; Log "CSV ERROR: $_"}
  SetStatus "$($script:last.ToUpper()) $result (exit $code)" $(if($result -eq 'PASS'){'pass'}else{'fail'}); if($script:proc){$script:proc.Dispose()}; $script:proc=$null; SetBusy $false
  Remove-Item -LiteralPath $script:outputFile,$script:errorFile -ErrorAction SilentlyContinue; $script:runLog=$null
 }
})

#endregion

#region 14 - Event wiring
# Route operations through StartOperation. Keep functional test evidence distinct from programming evidence.
$browseExe.Add_Click({PickFile $exe 'AVRDUDE executable|avrdude.exe'}); $browseIO.Add_Click({PickFile $io 'Intel HEX|*.hex'}); $browseFinal.Add_Click({PickFile $final 'Intel HEX|*.hex'})
$refresh.Add_Click({RefreshPorts}); $save.Add_Click({try{SaveSettings; Log 'Settings saved.'}catch{ErrorBox $_.Exception.Message}}); $openLogs.Add_Click({Start-Process explorer.exe -ArgumentList (QuoteArg $logs)})
$benchmark.Add_Click({StartOperation 'Benchmark'}); $detect.Add_Click({StartOperation 'Detect'}); $program.Add_Click({StartOperation 'Program'}); $verify.Add_Click({StartOperation 'Verify'}); $backup.Add_Click({StartOperation 'Backup'})
$cancel.Add_Click({
 if($script:pendingArgs -and !$script:proc){
  $script:pendingArgs=$null; $script:pendingProgram=$null; $timer.Stop(); Log 'Cancelled before next attempt.'
  try{AddRecord $script:last 'CANCELLED' '' $script:context 'Cancelled between attempts'}catch{Log "CSV ERROR: $_"}
  SetBusy $false; SetStatus 'CANCELLED' fail; $script:runLog=$null; return
 }
 if($script:proc -and !$script:proc.HasExited){
  $timer.Stop()
  $ok=$true
  if($script:last -eq 'Program'){$ok=([Windows.Forms.MessageBox]::Show($form,'Stopping may leave firmware incomplete. Reprogram before use. Continue?','Cancel programming','YesNo','Warning') -eq 'Yes')}
  if($ok -and !$script:proc.HasExited){$script:stopRequested=$true; try{$script:proc.Kill()}catch{Log "Cancel error: $_"}}
  $timer.Start()
 }
})
$newBoard.Add_Click({$board.Clear(); $notes.Clear(); ResetEvidence; $mode.SelectedIndex=0; SetStatus 'READY - enter next board ID'; $board.Focus()})
$clear.Add_Click({$console.Clear()})
$chip.Add_SelectedIndexChanged({ResetEvidence}); $operator.Add_TextChanged({ResetEvidence}); $board.Add_TextChanged({ResetEvidence}); $io.Add_TextChanged({ResetEvidence}); $final.Add_TextChanged({ResetEvidence}); $port.Add_SelectedIndexChanged({ResetEvidence}); $exe.Add_TextChanged({ResetEvidence})
$record.Add_Click({try{if(!$board.Text.Trim() -or !$operator.Text.Trim()){throw 'Enter board ID and operator.'}; if(!$script:ioPassed -or !$script:finalPassed -or !$ioCheck.Checked -or !$finalCheck.Checked){throw 'Both firmware programming operations and both functional tests must pass before recording board PASS.'}; if((Get-FileHash -LiteralPath $io.Text -Algorithm SHA256).Hash -ne $script:ioHash -or (Get-FileHash -LiteralPath $final.Text -Algorithm SHA256).Hash -ne $script:finalHash){throw 'Firmware files changed since programming. Repeat the workflow.'}; $ctx=Context; AddRecord 'Board disposition' 'PASS' '' $ctx $notes.Text; Log "BOARD PASS | $($ctx.Board) | $($notes.Text)"; SetStatus 'BOARD PASS RECORDED' pass; ResetEvidence}catch{ErrorBox $_.Exception.Message}})
$fail.Add_Click({try{if(!$board.Text.Trim() -or !$operator.Text.Trim() -or !$notes.Text.Trim()){throw 'Enter board ID, operator and failure reason.'}; $ctx=Context; AddRecord 'Board disposition' 'FAIL' '' $ctx $notes.Text; Log "BOARD FAIL | $($ctx.Board) | $($notes.Text)"; SetStatus 'BOARD FAIL RECORDED' fail; ResetEvidence}catch{ErrorBox $_.Exception.Message}})
$form.Add_FormClosing({param($sender,$e) if($script:busy){$e.Cancel=$true; ErrorBox 'Wait for the operation to finish or cancel it before closing.'}else{try{SaveSettings}catch{}}})

#endregion

#region 15 - Startup and shutdown
# Restore preferences, not board-pass evidence. Render raw ports before friendly-name discovery.
$exe.Text=FindExe; RefreshPorts -RawOnly
if(Test-Path -LiteralPath $settings){try{$s=Get-Content -LiteralPath $settings -Raw|ConvertFrom-Json; if($s.Exe -and (Test-Path -LiteralPath $s.Exe)){$exe.Text=$s.Exe}; if($s.Schema -eq 12){if($s.Device -and $chip.Items.Contains($s.Device)){$chip.SelectedItem=$s.Device};if($baud.Items.Contains($s.Baud)){$baud.SelectedItem=$s.Baud}; if($null -ne $s.Reps){$reps.Value=$s.Reps}; if($null -ne $s.Delay){$delay.Value=$s.Delay}; if($null -ne $s.Retries){$retries.Value=$s.Retries}; $verbose.Checked=[bool]$s.Debug}; $io.Text=[string]$s.IO; $final.Text=[string]$s.Final; if($s.Operator){$operator.Text=$s.Operator}}catch{Log 'Saved settings could not be loaded.'}}
ResetEvidence; Log "Session started. Logs: $logs"
# Render the raw port list first, then resolve friendly names shortly after display.
$portDiscoveryTimer=New-Object Windows.Forms.Timer
$portDiscoveryTimer.Interval=100
$portDiscoveryTimer.Add_Tick({
 $portDiscoveryTimer.Stop()
 RefreshPorts
})
$form.Add_Shown({$portDiscoveryTimer.Start()})
[void]$form.ShowDialog(); $portDiscoveryTimer.Stop(); $portDiscoveryTimer.Dispose(); $timer.Dispose(); $form.Dispose()
#endregion
