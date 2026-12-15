# Architecture

## Scope and baseline

The v1.2 baseline is a Windows PowerShell 5.1 / Windows Forms front end for AVRDUDE SerialUPDI. The single script is intentional for compatibility with existing deployments. The UI, backend orchestration and production evidence are logically separated by numbered source sections. Physical qualification of new device profiles remains necessary.

## Source navigation

| Section | Responsibility |
| --- | --- |
| 01 | Runtime dependencies and local data paths |
| 02 | Shared operation state |
| 03 | Form construction and device profiles |
| 04 | Logging and feedback |
| 05 | AVRDUDE discovery |
| 06 | Serial device discovery |
| 07 | Settings and production evidence |
| 08 | Operation context snapshot |
| 09 | Intel HEX validation |
| 10 | Native process execution |
| 11 | Read-only detection and scheduling |
| 12 | Operation entry point |
| 13 | Timer-driven operation state machine |
| 14 | Event wiring |
| 15 | Startup and shutdown |

## Execution flow

```mermaid
flowchart TD
    A[Operator selects operation] --> B[Validate inputs and capture context]
    B --> C{Programming?}
    C -->|Yes| D[Confirm write and perform read-only preflight]
    D --> E{Detection passed?}
    E -->|No| F[Bounded detection retry or fail]
    E -->|Yes| G[Recheck firmware hash and launch one write]
    C -->|No| H[Launch requested read-only operation]
    G --> I[AVRDUDE automatic verification]
    I --> J[Classify outcome and persist logs]
    H --> J
    F --> J
    J --> K[Restore UI controls]
```

A benchmark is a sequence of read-only detections. Only completed rates with every attempt passing are eligible for automatic baud selection. Detection retries are not write retries.

## State and ownership

The WinForms UI thread owns controls and state. A timer polls the native process, drains redirected output, handles timeouts and schedules retries. The UI does not run a blocking native command during normal operation. The operation context captures board ID, operator, target, port, baud, firmware and hash; the baud can be updated by detection fallback. One operation may own a process or queued command at a time.

Do not add background control updates without an explicit UI-thread marshaling strategy. Keep cancellation, failure cleanup and timer disposal consistent. Preserve the native process handle for reliable exit-code retrieval.

## Trust boundaries

- AVRDUDE enforces the configured target signature. Detection also requires signature output and a zero exit code.
- Intel HEX validation is structural and bounds-based; it does not establish firmware suitability.
- Flash programming can erase prior contents and may affect EEPROM depending on configuration.
- Do not add forced signature overrides, automatic fuse writes or blind retries of destructive operations.
- A successful write/verify is distinct from functional test acceptance.
- Production settings, firmware paths, logs and backups remain local. Never commit real production data.

## Extension points

Add target profiles in the ordered device table (display name, AVRDUDE ID, flash bytes). Check the backend configuration and device datasheet; qualify physical hardware before production. SerialUPDI is not compatible with every AVR interface. Adding ISP/PDI requires explicit backend capability and hardware checks.

For v1.3, retain one primary PowerShell file and isolate pure device, HEX and argument functions within collapsible regions. Extract function definitions via the PowerShell AST for hardware-free tests. Keep process execution, UI state and storage logically separate, without adding deployment dependencies.
