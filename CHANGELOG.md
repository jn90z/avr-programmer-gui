# Changelog

## v1.2 baseline

- Imported the existing Windows Forms production programmer and CH340-friendly port discovery.
- Added selectable SerialUPDI profiles, device-specific flash validation and portable backend discovery.
- Added NVM programming error classification.
- Documented architecture, source sections, contribution standards and regression testing.
- Preserved the existing two-stage production workflow and local storage.
- Additional targets and source changes require Windows and hardware qualification.

## v1.3 (integrated development snapshot)

- Retain a single application script with collapsible regions.
- Improve readability and isolate the pure HEX validator within the main script.
- Add hardware-free regression checks and Windows CI.
- Further source cleanup, device discovery and programming workflow improvements remain planned.
- Correct Windows HEX file-handle lifetime on validation failure.
- Clarify backend discovery, operation context, settings and CSV helpers.
- Extract operation outcome classification and add eleven regression cases.

- Document the Adafruit UPDI Friend cable colors and externally powered target wiring.
- Integrate the development snapshot into main after passing 20 Windows regression checks; target hardware qualification remains separate.
