# AVR Programmer GUI

Windows PowerShell 5.1 / Windows Forms production programming front end for AVRDUDE 8.1 and SerialUPDI adapters such as the Adafruit UPDI Friend.

## Project status

This is the v1.3 development branch. Main remains the documented v1.2 baseline. See [changelog](CHANGELOG.md) for changes and qualification status.

## Repository layout

| Path | Purpose |
| --- | --- |
| `UPDI-Programmer.ps1` | Windows Forms application, organized by numbered source sections |
| `Launch-UPDI-Programmer.cmd` | Windows launcher |
| `docs/ARCHITECTURE.md` | Source map, state machine and extension points |
| `docs/TESTING.md` | Regression matrix and hardware qualification |
| `CONTRIBUTING.md` | Coding conventions, privacy and review practices |
| `tests/Programmer.Tests.ps1` | Hardware-free parser and HEX regression checks |
| `.github/workflows/ci.yml` | Windows PowerShell CI |
| `CHANGELOG.md` | Baseline changes and development history |

## Setup

1. Obtain AVRDUDE 8.1 from its official releases, or install DxCore 1.6.2 through Arduino IDE Boards Manager using `http://drazzy.com/package_drazzy.com_index.json`.
2. Extract the standalone distribution to the ignored local `avrdude/` directory, or browse to its executable. The DxCore installation is discovered automatically. The executable and matching configuration are required.
3. Connect the programmer and target ground/UPDI; verify wiring, rated external target power and matching logic voltage. Never apply board input voltage directly to UPDI. Install the USB serial driver if necessary.
4. Run `Launch-UPDI-Programmer.cmd` under the organization's approved PowerShell execution policy.
5. Select the correct target MCU, COM device and qualified baud. A single CH340 is selected automatically; otherwise select manually.
6. Detect MCU. Enter board ID and operator, select approved local firmware files, then Program + verify. Complete functional checks before recording board PASS.

## Target support

The selectable profiles cover AVR128DB48, AVR128DA48, AVR64DB32, AVR32DA32, ATmega4809, ATtiny1616, ATtiny3216, ATtiny1604 and ATtiny817. The profile controls AVRDUDE part ID and flash capacity; AVRDUDE checks the device signature without forced overrides. These are initial SerialUPDI profiles, not hardware-qualified for every target. Add new profiles in the device table after checking the installed AVRDUDE configuration and datasheet. Classic ISP-only AVR parts require a different programmer backend and are not supported yet.

## Safety and traceability

Detection and benchmarking do not write firmware. Flash-only Intel HEX files are validated against selected flash capacity. A read-only preflight precedes a single programming attempt, and AVRDUDE's automatic verification remains enabled. No fuse writes or signature overrides are requested. Flash programming can erase existing flash and may affect EEPROM depending on device configuration. Back up as appropriate. Do not release hardware solely on programming verification.

Settings and logs remain in the current user's local application data directory under UPDI-Production. Firmware, logs, backups, user settings and downloaded executables are excluded from Git. Do not commit customer data; inspect staged files before pushing.

## Validation

Original AVR128DB48 workflow was exercised on hardware before import. The expanded profiles and portable discovery require Windows runtime and target hardware qualification. Default baud is 57600; use a qualified rate for your fixture. The initial import preserves v1.2 naming and production workflow.

## References

- https://github.com/avrdudes/avrdude
- https://github.com/SpenceKonde/DxCore
- https://learn.adafruit.com/adafruit-updi-friend

## Developer documentation

Read the [architecture guide](docs/ARCHITECTURE.md) before changing operation handling. Follow the [contribution guide](CONTRIBUTING.md) and use the [testing guide](docs/TESTING.md) before proposing a release. The application deliberately remains a single PowerShell script, organized with collapsible regions and independently testable functions. No application modules or additional runtime dependencies are planned.

## Troubleshooting

- Missing AVRDUDE: check executable and matching configuration; browse to the executable if discovery fails.
- Missing CH340: check Device Manager, driver, USB cable and refresh; select manually if discovery is ambiguous.
- UPDI initialization or NVM timeout: check rated target power, ground, fixture contact and logic voltage before changing baud. Do not force a signature.
- Verification failure: quarantine the target and investigate before another programming attempt.
- Startup policy error: follow your organization's approved PowerShell execution policy; the launcher does not bypass it.
