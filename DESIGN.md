<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-P-2.0
-->

# Legacy PC platform peripheral design

The bridge implements the programmable PC/AT devices behind the i686 CPU's
I/O port instructions and the memory-mapped interrupt and timing devices
used after APIC bring-up. Port I/O, timer MMIO, and interrupt delivery have
separate interfaces. The SoC owns their routing and provides the local APIC.

```mermaid
flowchart TB
    PIO["CPU port I/O"] --> DEC["Port decoder"]
    DEC --> DEV["PIT, RTC, COM1, 8042 and PM timer"]
    DEC --> PIC["Cascaded 8259"]
    DEV --> PIC
    DEV --> APIC["I/O APIC"]
    MMIO["SoC MMIO"] --> APIC
    MMIO --> HPET["HPET"]
    HPET --> APIC
    PIC --> IRQ["Legacy CPU vector and acknowledge"]
    APIC --> MSI["AXI4-Lite interrupt write"]
```

## Bus and clock boundary

[legacy_bridge](rtl/legacy_bridge.vhd) uses one clock and reset. Its port
I/O input carries a 16-bit address, 32-bit data and read/write strobes.
The decoder uses the byte-oriented ports for the classic devices and
returns a 32-bit value for the PM timer. An unmatched port returns
`0x000000FF`. The SoC handles PCI mechanism 1 at CF8/CFC before routing
other transactions to the bridge.

The bridge exposes two AXI4-Lite slaves with local offsets for I/O APIC
and HPET. The i686 platform maps them at `0xFEC00000` and `0xFED00000`.
The I/O APIC sends message writes through a separate AXI4-Lite master to
the system's interrupt router. The legacy PIC instead exposes interrupt,
vector and acknowledge wires.

## Firmware-visible devices

| Host address | Device and behavior |
| --- | --- |
| I/O `0x20–0x21`, `0xA0–0xA1` | Cascaded PICs. Initialization words set vector bases and initialization mode. The master acknowledges slave delivery through IRQ2. |
| I/O `0x40–0x43` | 8254 counter channels and control. Modes 0, 2 and 3 support interrupt-on-terminal-count, rate generation and square wave. Counter 0 feeds IRQ0. |
| I/O `0x60`, `0x64` | 8042 data and command/status. The bridge responds to self-test and command-byte accesses for headless startup. |
| I/O `0x70–0x71` | RTC index/data. Time and date are BCD, with status registers A–D and CMOS storage. |
| I/O `0x3F8–0x3FF` | COM1 UART. Software programs the divisor latch and transmits through the 16-byte TX FIFO. Serial TX/RX are board pins. |
| I/O `0x408` | Free-running ACPI PM counter. |
| MMIO `0xFEC00000` | I/O APIC register selector and data window. Software programs 24 redirection entries. |
| MMIO `0xFED00000` | HPET global registers, 64-bit main counter and comparator registers. |

The PIT divides the input clock by 42 by default, which approximates its
nominal 1.193182 MHz tick at 50 MHz. The HPET's divide-by-five default
gives 10 MHz at 50 MHz. Match the timer configuration to the board clock
when reusing the peripherals. See [PIT](rtl/pit8254.vhd),
[HPET](rtl/hpet.vhd), and [PM timer](rtl/pm_timer.vhd).

## Interrupt routing

| Source | 8259 input | I/O APIC pin |
| --- | --- | --- |
| PIT channel 0 | IRQ0 | 0 |
| 8042 keyboard | IRQ1 | 1 |
| COM1 | IRQ4 | 4 |
| RTC | IRQ8 | — |
| 8042 auxiliary | IRQ12 | 12 |
| HPET timers 0, 1, 2 | — | 2, 8, 14 |

The current bridge hardwires those connections. In particular, APIC pin 8
comes from HPET timer 1, while RTC IRQ8 reaches the PIC only. Routing to
the final CPU and interrupt-mode selection are system responsibilities.
See [legacy bridge wiring](rtl/legacy_bridge.vhd).

## Firmware and verification

[acpi_tables_pkg](rtl/acpi_tables_pkg.vhd) defines static RSDP, RSDT,
MADT, FADT and HPET data for firmware embedding. The surrounding platform
must place the tables in the physical address map and route the devices
they describe. `make check` runs warning-as-error analysis and the ten
device and bridge benches. See [tests/vunit](tests/vunit).
[sources.mk](sources.mk) exports `PC_PKGS` and `PC_RTL` for integration.
