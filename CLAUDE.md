<!--
SPDX-FileCopyrightText: 2026 CoreTensor Inc.
SPDX-License-Identifier: CERN-OHL-P-2.0
-->

# CLAUDE.md

## Project Overview

pc: legacy PC platform peripherals (8254 PIT, dual 8259 PIC, MC146818
RTC/CMOS, 16550 UART, 8042 PS/2, ACPI PM timer, IOAPIC, HPET) and the
PIIX4-style `legacy_bridge` wrapper. Consumed by the `soc` repository.

**Language constraint:** VHDL-2008 only.

## Layout

```
rtl/            synthesizable sources
tests/vunit/    tb_<module>.vhd testbenches (auto-discovered), skip lists in tests/skip.mk
sources.mk      compile-order manifest (PC_PKGS, PC_RTL)
pc.mk           project rules; Makefile: thin entry point
rtl-build/      pinned submodule: shared make rules
common/         pinned submodule: shared packages
```

## Build

```bash
make check                        # lint (--warn-error) + unit tests
make unit-test MODULE=pit8254     # one testbench
make check RTL_BUILD=../rtl-build COMMON=../common   # live dependency checkouts
```

## Policies

- If the test is correct, fix the RTL. Run `make check` before committing.
- Generic build changes go to rtl-build; shared packages to common.
- New files carry the SPDX header (copyright CoreTensor Inc.,
  license CERN-OHL-P-2.0).
