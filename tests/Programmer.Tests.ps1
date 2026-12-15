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
Write-Host 'All regression checks passed.'
