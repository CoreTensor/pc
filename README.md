<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-P-2.0
-->

# Legacy PC platform peripherals

The PC peripheral RTL provides the timers, interrupt controllers, serial
console and boot-time I/O ports an x86 operating system expects in the
CoreTensor open-source PC. The i686 SoC instantiates them together as a
PIIX4-style legacy bridge. Integrators can also instantiate the devices
individually.

```mermaid
flowchart LR
    CPU["CPU port I/O"] --> DECODE["Legacy I/O decode"] --> DEV["Timers, RTC, UART and 8042"]
    DEV --> IRQ["8259 PIC and I/O APIC"]
    MMIO["System MMIO"] --> IRQ
    MMIO --> HPET["HPET"] --> IRQ
    IRQ --> CORE["CPU interrupt delivery"]
```

| System function | Current RTL |
| --- | --- |
| Timing and CMOS | Three-channel 8254 PIT, BCD RTC with 114 bytes of CMOS RAM, 32-bit ACPI PM timer, and a 64-bit HPET with three comparators. |
| Interrupt delivery | Cascaded 8259s for boot-time interrupt delivery and a separately programmed 24-entry I/O APIC for APIC-mode delivery. |
| Console and boot probes | COM1 exposes a serial line and a divisor-programmed UART with a 16-byte TX FIFO. The 8042 answers basic controller probes for headless boot and has no keyboard or mouse pins. |
| Firmware tables | Static ACPI table data is available for firmware embedding. Platform address decode and PCI configuration routing sit in the SoC. |

## Build and verify

```sh
git clone https://github.com/CoreTensor/pc.git
cd pc
make setup
make check
make unit-test MODULE=uart16550
```

The GHDL suite has ten self-checking benches, including one for the
assembled legacy bridge. FPGA builds use the peripherals through the
[SoC integration](https://github.com/CoreTensor/soc/blob/main/rtl/i686_soc_top.vhd).

See [DESIGN.md](DESIGN.md) for integration and implementation details and [CONTRIBUTING.md](CONTRIBUTING.md) for the development workflow.

## License

Copyright 2026 CoreTensor Inc.

This source describes Open Hardware and is licensed under the CERN-OHL-P v2
(CERN Open Hardware Licence Version 2 - Permissive). You may redistribute
and modify this documentation and make products using it under the terms of
the CERN-OHL-P v2 (https://cern.ch/cern-ohl). This documentation is
distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING OF
MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A PARTICULAR PURPOSE.
Please see the CERN-OHL-P v2 for applicable conditions.

Source location: https://github.com/CoreTensor/pc

See [LICENSE](LICENSE).
