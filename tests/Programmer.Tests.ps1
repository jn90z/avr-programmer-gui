#requires -Version 5.1
# Hardware-free regression checks. Extract only pure functions from the AST.
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'UPDI-Programmer.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) {
    $parseErrors | Format-List
    throw 'PowerShell syntax validation failed.'
}
$definition = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Test-IntelHexImage'
}, $false)
if (!$definition) { throw 'HEX validator is missing.' }
. ([scriptblock]::Create($definition.Extent.Text))

function Assert-HexResult {
    param([string]$Name, [string[]]$Records, [long]$Capacity, [bool]$Expected)
    $path = Join-Path $testDirectory ([guid]::NewGuid().ToString() + '.hex')
    Set-Content -LiteralPath $path -Value $Records -Encoding ASCII
    $accepted = $true
    try { Test-IntelHexImage -Path $path -FlashSize $Capacity }
    catch { $accepted = $false }
    if ($accepted -ne $Expected) { throw "Failed: $Name (accepted=$accepted)" }
    Write-Host "PASS: $Name"
}

$testDirectory = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $testDirectory | Out-Null
try {
    # Synthetic one-byte records; no customer firmware is stored in Git.
    Assert-HexResult 'Valid image' @(':0100000001FE', ':00000001FF') 8192 $true
    Assert-HexResult 'Bad checksum' @(':0100000001FF', ':00000001FF') 8192 $false
    Assert-HexResult 'Missing EOF' @(':0100000001FE') 8192 $false
    Assert-HexResult 'Empty image' @(':00000001FF') 8192 $false
    Assert-HexResult 'Data after EOF' @(':00000001FF', ':0100000001FE') 8192 $false
    Assert-HexResult 'Last valid byte' @(':011FFF0001E0', ':00000001FF') 8192 $true
    Assert-HexResult 'Flash overflow' @(':0120000001DE', ':00000001FF') 8192 $false
    Assert-HexResult 'Extended linear address fits' @(':020000040001F9', ':0100000001FE', ':00000001FF') 131072 $true
    Assert-HexResult 'Extended linear address overflow' @(':020000040001F9', ':0100000001FE', ':00000001FF') 65536 $false
} finally {
    Remove-Item -LiteralPath $testDirectory -Recurse -Force
}
# Load the pure classifier from the same parsed application source.
$definition = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -eq 'Get-OperationOutcome'
}, $false)
if (!$definition) { throw 'Operation classifier is missing.' }
. ([scriptblock]::Create($definition.Extent.Text))

function Assert-Outcome {
    param([string]$Name, [hashtable]$Arguments, [string]$Result, [string]$Classification)
    $actual = Get-OperationOutcome @Arguments
    if ($actual.Result -ne $Result -or $actual.Classification -ne $Classification) {
        throw "Failed: $Name ($($actual.Result), $($actual.Classification))"
    }
    Write-Host "PASS: $Name"
}

Assert-Outcome 'Successful detect' @{Operation='Detect';ExitCode=0;OutputText='Device signature = 1E 97 0C'} 'PASS' 'OK'
Assert-Outcome 'Missing signature' @{Operation='Detect';ExitCode=0;OutputText='Done'} 'FAIL' 'Missing signature evidence'
Assert-Outcome 'Signature mismatch' @{Operation='Detect';ExitCode=1;OutputText='Device signature mismatch; initialization failed'} 'FAIL' 'Device signature'
Assert-Outcome 'UPDI failure' @{Operation='Preflight';ExitCode=1;OutputText='UPDI link initialization failed'} 'FAIL' 'UPDI communication'
Assert-Outcome 'Serial port failure' @{Operation='Detect';ExitCode=1;OutputText='ser_open: access is denied'} 'FAIL' 'Serial port'
Assert-Outcome 'NVM failure' @{Operation='Program';ExitCode=1;OutputText='wait NVM ready timed out'} 'FAIL' 'NVM programming'
Assert-Outcome 'Verification failure' @{Operation='Program';ExitCode=1;OutputText='verification error'} 'FAIL' 'Verification'
Assert-Outcome 'Cancellation overrides exit code' @{Operation='Program';ExitCode=0;Cancelled=$true} 'CANCELLED' 'Cancelled'
Assert-Outcome 'Timeout overrides exit code' @{Operation='Detect';ExitCode=0;TimedOut=$true;OutputText='Device signature = 1E 97 0C'} 'FAIL' 'Timeout'
Assert-Outcome 'Missing exit code' @{Operation='Program';ExitCode=$null} 'FAIL' 'Unknown failure'
Assert-Outcome 'Successful program' @{Operation='Program';ExitCode=0;OutputText='14680 bytes of flash verified'} 'PASS' 'OK'
Write-Host 'All regression checks passed.'
