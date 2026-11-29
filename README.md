<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-P-2.0
-->

# pc

Legacy PC platform peripherals in VHDL-2008: the classic PC/AT devices an
x86 operating system expects to find, plus the APIC-era timers and
interrupt routing, packaged as a PIIX4-style southbridge (`legacy_bridge`).

The `soc` repository integrates these into the i686 SoC; each block can
also be used on its own.

## Blocks

| File | Entity / package | Purpose |
|---|---|---|
| `rtl/legacy_bridge.vhd` | `legacy_bridge` | Southbridge wrapper: instantiates all devices below, decodes I/O ports, wires IRQs the PC way (PIT→IRQ0, PS/2→IRQ1, UART→IRQ4, RTC→IRQ8) and exposes IOAPIC/HPET MMIO slaves |
| `rtl/io_port_decoder.vhd` | `io_port_decoder` | CPU I/O-port decoder and read multiplexer; unmatched ports read 0xFF |
| `rtl/io_port_pkg.vhd` | `io_port_pkg` | I/O port bus types and port address constants |
| `rtl/pit8254.vhd` | `pit8254` | 8254 programmable interval timer, 3 channels, ports 0x40–0x43, modes 0/2/3 |
| `rtl/pic8259.vhd` | `pic8259` | Dual 8259 interrupt controller (master 0x20, slave 0xA0 cascaded on IRQ2), ICW1–4 init sequence |
| `rtl/rtc_cmos.vhd` | `rtc_cmos` | MC146818 RTC/CMOS, ports 0x70/0x71: BCD time registers, status A–D, 114 bytes CMOS RAM |
| `rtl/uart16550.vhd` | `uart16550` | 16550 UART (COM1, 0x3F8, IRQ4) with 16-byte TX FIFO and divisor latch |
| `rtl/ps2_ctrl.vhd` | `ps2_ctrl` | Minimal 8042 PS/2 controller for headless boot (self-test, command byte) |
| `rtl/pm_timer.vhd` | `pm_timer` | ACPI PM timer, port 0x408, 32-bit at 3.579545 MHz |
| `rtl/ioapic.vhd` | `ioapic` | I/O APIC with 24 redirection entries, MMIO at 0xFEC00000 (AXI4-Lite) |
| `rtl/hpet.vhd` | `hpet` | High Precision Event Timer, MMIO at 0xFED00000: 64-bit counter, 3 comparators, 10 MHz tick |
| `rtl/acpi_tables_pkg.vhd` | `acpi_tables_pkg` | Static ACPI tables (RSDP, RSDT, MADT, FADT, HPET) for boot-ROM embedding |

The crossbar-to-LAPIC/IOAPIC/HPET MMIO sub-decoder (`irq_mmio_mux`) is
SoC-specific and lives in the `soc` repository.

`sources.mk` exports `PC_PKGS` and `PC_RTL` (compile order, prefixed with
`$(PC_DIR)`). Dependencies: `common` (`safe_numeric_pkg`, AXI4-Lite types).

## Quick start

```sh
git clone https://github.com/CoreTensor/pc.git
cd pc
make setup        # pinned rtl-build and common submodules
make check        # lint (--warn-error) + 10 unit testbenches
make unit-test MODULE=uart16550
```

Use live dependency checkouts with
`make check RTL_BUILD=../rtl-build COMMON=../common`.

## Tests

One self-checking testbench per block in `tests/vunit/tb_<block>.vhd`
(hpet, ioapic, io_port_decoder, legacy_bridge, pic8259, pit8254, pm_timer,
ps2_ctrl, rtc_cmos, uart16550). Skip lists: `tests/skip.mk`.

## Validation status

Simulation (GHDL). Synthesized for FPGA only as part of SoC builds in the
`soc` repository. Not silicon-validated.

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
