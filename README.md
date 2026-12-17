# AVR Programmer GUI

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Windows PowerShell 5.1 / Windows Forms production programming front end for AVRDUDE 8.1 and SerialUPDI adapters such as the Adafruit UPDI Friend.

## Production status

The SerialUPDI production programming workflow is in regular use and has demonstrated consistent operation in the maintainer's production environment. The application provides a repeatable two-stage programming and functional-test process with device detection, flash verification, firmware SHA-256 tracking and local production records.

Main contains the current production-use application; `v1.3-dev` is retained for ongoing development. Qualification of additional MCU profiles, adapters and fixtures remains application-specific. See [changelog](CHANGELOG.md) for development history.

## Repository layout

| Path | Purpose |
| --- | --- |
| `UPDI-Programmer.ps1` | Windows Forms application, organized by numbered source sections |
| `Launch-UPDI-Programmer.cmd` | Windows launcher |
| `docs/ARCHITECTURE.md` | Source map, state machine and extension points |
| `docs/TESTING.md` | Regression matrix and hardware qualification |
| `CONTRIBUTING.md` | Coding conventions, privacy and review practices |
| `tests/Programmer.Tests.ps1` | Hardware-free parser, HEX and operation outcome regression checks |
| `.github/workflows/ci.yml` | Windows PowerShell CI |
| `CHANGELOG.md` | Baseline changes and development history |

## Setup

1. Obtain AVRDUDE 8.1 from its official releases, or install DxCore 1.6.2 through Arduino IDE Boards Manager using `http://drazzy.com/package_drazzy.com_index.json`.
2. Extract the standalone distribution to the ignored local `avrdude/` directory, or browse to its executable. The DxCore installation is discovered automatically. The executable and matching configuration are required.
3. Connect the programmer as described in [Programmer wiring](#programmer-wiring--adafruit-updi-friend). Verify rated target power and matching logic voltage. Install the USB serial driver if necessary.
4. Run `Launch-UPDI-Programmer.cmd` under the organization's approved PowerShell execution policy.
5. Select the correct target MCU, COM device and qualified baud. A single CH340 is selected automatically; otherwise select manually.
6. Detect MCU. Enter board ID and operator, select approved local firmware files, then Program + verify. Complete functional checks before recording board PASS.

## Programmer wiring — Adafruit UPDI Friend

The standard three-wire JST-SH cable supplied with the Adafruit UPDI Friend uses the following pinout. Verify the adapter labels and target schematic before connecting; other adapters may use different wire colors.

| Wire color | Programmer signal | Externally powered target |
| --- | --- | --- |
| Red | PWR (USB-derived 3.3 V or 5 V output) | Leave disconnected and insulate the terminal |
| White | UPDI | Connect to the target MCU's UPDI data pin |
| Black | GND | Connect to the target board's common ground |

```text
UPDI Friend                   Target board
Red   (PWR)  ---- X           Not connected
White (UPDI) ---------------- UPDI
Black (GND)  ---------------- GND

External rated DC supply ---- Target board's normal power input
```

- Connect with power removed; verify wiring and polarity before applying power.
- For a board requiring external power, supply its specified input voltage separately. A 12 V-rated board receives 12 V at its normal power input, not at the programmer or MCU pin.
- The programmer's voltage selector sets both the PWR output and UPDI logic level. Match it to the MCU's actual operating logic voltage, not necessarily the board input voltage.
- Leave the red wire disconnected when using a separate target power supply to avoid connecting competing supplies. Do not feed external voltage into the programmer's PWR output.
- Apply rated target power before Detect or Program. A common ground is required.

Reference: [Adafruit UPDI Friend pinouts](https://learn.adafruit.com/adafruit-updi-friend/pinouts).

## Optional Arduino IDE ZIP setup (Windows)

If AVRDUDE is not already available, Arduino IDE can install it through DxCore.

1. Visit the [official Arduino software download page](https://www.arduino.cc/en/software/) and select the Windows 64-bit ZIP package, or use the [Arduino IDE release archives](https://github.com/arduino/arduino-ide/releases) to select a specific version.
2. Extract the ZIP to a writable local folder and launch Arduino IDE. No IDE installer is required.
3. Open File > Preferences and add `http://drazzy.com/package_drazzy.com_index.json` to Additional Boards Manager URLs.
4. Open Boards Manager, search for DxCore, and install version 1.6.2.
5. Close Arduino IDE after installation. The PowerShell GUI discovers the installed AVRDUDE under the current user's Arduino15 directory. Keep the installed tool files and matching configuration.

Arduino IDE is only needed for this installation route. Board, port and programmer selections in Arduino IDE are not required for the PowerShell workflow. Alternatively, obtain AVRDUDE directly from its [official releases](https://github.com/avrdudes/avrdude/releases). USB driver installation may require administrator approval.

## Target support

The selectable profiles cover AVR128DB48, AVR128DA48, AVR64DB32, AVR32DA32, ATmega4809, ATtiny1616, ATtiny3216, ATtiny1604 and ATtiny817. The profile controls AVRDUDE part ID and flash capacity; AVRDUDE checks the device signature without forced overrides. These are initial SerialUPDI profiles, not hardware-qualified for every target. Add new profiles in the device table after checking the installed AVRDUDE configuration and datasheet. Classic ISP-only AVR parts require a different programmer backend and are not supported yet.

## Safety and traceability

Detection and benchmarking do not write firmware. Flash-only Intel HEX files are validated against selected flash capacity. A read-only preflight precedes a single programming attempt, and AVRDUDE's automatic verification remains enabled. No fuse writes or signature overrides are requested. Flash programming can erase existing flash and may affect EEPROM depending on device configuration. Back up as appropriate. Do not release hardware solely on programming verification.

Settings and logs remain in the current user's local application data directory under UPDI-Production. Firmware, logs, backups, user settings and downloaded executables are excluded from Git. Do not commit customer data; inspect staged files before pushing.

## Validation

The AVR128DB48 SerialUPDI workflow has been exercised on hardware and is reported by the maintainer to work consistently in production. Windows CI has passed 20 hardware-free regression cases covering Intel HEX validation and operation outcome classification. These checks complement, rather than replace, target-specific hardware and functional testing.

The default baud is 57600; use the qualified rate for your fixture. A rate of 4800 is available for troubleshooting and slower links. Qualify additional device profiles and fixtures before introducing them into production.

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

## License

This project's original source code and documentation are licensed under the [MIT License](LICENSE). AVRDUDE, Arduino IDE, DxCore and other third-party components are separately licensed and are not relicensed by this repository. Firmware is not included.
