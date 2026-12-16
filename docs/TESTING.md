# Testing and qualification

## Static validation

On a Windows development machine, run from the repository root:

```powershell
$tokens = $null
$errors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PWD 'UPDI-Programmer.ps1'),
    [ref]$tokens,
    [ref]$errors
)
if ($errors.Count) { $errors | Format-List; throw 'Parse failed' }
```

This checks parsing without launching the GUI or programming a device. It is not hardware validation.

## Manual regression matrix

| Area | Test | Expected result |
| --- | --- | --- |
| Startup | No programmer attached | No unsafe automatic selection or writes |
| Port discovery | One CH340; different COM assignment | Friendly name shown; correct COM passed to backend |
| Port discovery | Multiple CH340 devices | Explicit selection required |
| Backend | Portable, DxCore, PATH and browse | Executable and matching configuration located |
| Missing backend | Invalid path or config | Clear error; no programming |
| Target selection | Change profile | Old board evidence cleared; part ID and capacity updated |
| HEX validation | Invalid checksum, missing EOF, overflow | Rejected before write |
| Detection | Correct target | Zero exit code and signature reported |
| Detection | Wrong target or disconnected device | Fail safely; no forced signature |
| Benchmark | Mixed passing and failing rates | Only fully passing rates eligible |
| Program | Decline confirmation or fail preflight | No write launched |
| Program | Successful write | Automatic verification and logged result |
| Program | Write fails or cancelled | No automatic write retry; board not accepted |
| Evidence | Change firmware or target | Previous evidence invalidated |
| Disposition | Missing test confirmations | Board PASS rejected |
| Logging | Complete operation and restart | Local logs and preferences retained |
| Shutdown | Attempt close during operation | Close blocked until complete or cancelled |

## Hardware qualification

Use an engineering sample, a known-good adapter and approved firmware. Apply rated target power and match logic voltage. Confirm correct wiring. Test detection, write and verify on each supported device and fixture. Verify the actual target behavior with the applicable functional test instruction.

Record backend version, device, adapter, baud, firmware hash, fixture and result in a local qualification record. Never commit customer firmware, logs or real serial numbers.

The original AVR128DB48 workflow was exercised on hardware. The generalized profiles and subsequent source changes are not independently hardware-qualified.

## Automated tests

Run `powershell.exe -NoProfile -File .\tests\Programmer.Tests.ps1` from the repository root. The script parses the application and loads only the HEX validator and operation outcome classifier via its AST; no GUI or hardware is opened. Twenty cases cover Intel HEX records, checksums, EOF, flash boundaries, extended addressing, and native operation outcome classification. All twenty cases passed Windows CI ([run 49677851411](https://github.com/jn90z/avr-programmer-gui/actions/runs/49677851411)). CI runs these checks on Windows. Additional coverage is planned.

## Future automated tests

Use synthetic fixtures generated at test runtime (not customer firmware). Extract pure HEX validation, target selection, command construction, retry planning, and result classification. Mock the native process for timeout, nonzero exit, cancellation, and verification cases. Run PowerShell 5.1 parsing and tests on Windows CI. Hardware qualification remains separate.
