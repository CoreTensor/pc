-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: acpi_tables_pkg.vhd
-- Standard: VHDL-2008
-- Static ACPI table data for boot ROM embedding
--
-- RSDP at 0xFFFF_E000 (within Linux RSDP scan range 0xE0000-0xFFFFF)
-- RSDT → MADT, FADT, HPET table
-- MADT: LAPIC entries, I/O APIC entry
-- FADT: PM timer port, SCI interrupt
-- HPET table: base 0xFED00000

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package acpi_tables_pkg is

    -- ACPI placement in boot ROM (offset from FFFF_0000 base)
    constant ACPI_ROM_OFFSET : natural := 16#E000#;  -- → physical 0xFFFF_E000

    -- Memory-mapped peripheral bases
    constant IOAPIC_BASE_ADDR : std_logic_vector(31 downto 0) := x"FEC00000";
    constant HPET_BASE_ADDR   : std_logic_vector(31 downto 0) := x"FED00000";
    constant LAPIC_BASE_ADDR  : std_logic_vector(31 downto 0) := x"FEE00000";

    -- PM Timer I/O port
    constant PM_TIMER_PORT : std_logic_vector(31 downto 0) := x"00000408";

    -- Table byte array type
    type acpi_byte_array_t is array (natural range <>) of std_logic_vector(7 downto 0);

    -- RSDP (Root System Description Pointer) — 20 bytes for ACPI 1.0
    constant ACPI_RSDP : acpi_byte_array_t(0 to 19) := (
        -- Signature: "RSD PTR " (8 bytes)
        x"52", x"53", x"44", x"20", x"50", x"54", x"52", x"20",
        -- Checksum (placeholder, 0 for sim)
        x"00",
        -- OEM ID: "G6SoC " (6 bytes)
        x"47", x"36", x"53", x"6F", x"43", x"20",
        -- Revision: 0 (ACPI 1.0)
        x"00",
        -- RSDT Address: 0xFFFE_0024 (ROM offset 0xE024)
        x"24", x"E0", x"FF", x"FF"
    );

end package acpi_tables_pkg;
