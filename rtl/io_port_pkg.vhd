-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: io_port_pkg.vhd
-- Standard: VHDL-2008
-- Shared I/O port bus types and address constants for PC peripherals

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package io_port_pkg is

    ---------------------------------------------------------------------------
    -- I/O Port Bus Types
    ---------------------------------------------------------------------------
    type pio_slave_in_t is record
        addr  : std_logic_vector(15 downto 0);
        wdata : std_logic_vector(31 downto 0);
        rd    : std_logic;
        wr    : std_logic;
    end record pio_slave_in_t;

    type pio_slave_out_t is record
        rdata : std_logic_vector(31 downto 0);
        ready : std_logic;
    end record pio_slave_out_t;

    constant PIO_SLAVE_IN_INIT : pio_slave_in_t := (
        addr  => (others => '0'),
        wdata => (others => '0'),
        rd    => '0',
        wr    => '0'
    );

    constant PIO_SLAVE_OUT_INIT : pio_slave_out_t := (
        rdata => (others => '0'),
        ready => '0'
    );

    ---------------------------------------------------------------------------
    -- I/O Port Address Ranges
    ---------------------------------------------------------------------------
    -- PIT 8254 (Programmable Interval Timer)
    constant PIO_PIT_BASE  : unsigned(15 downto 0) := x"0040";  -- 0x40-0x43
    constant PIO_PIT_LAST  : unsigned(15 downto 0) := x"0043";

    -- PS/2 Controller (8042)
    constant PIO_PS2_DATA  : unsigned(15 downto 0) := x"0060";  -- Data port
    constant PIO_PS2_CMD   : unsigned(15 downto 0) := x"0064";  -- Status/Command

    -- RTC/CMOS (MC146818)
    constant PIO_RTC_INDEX : unsigned(15 downto 0) := x"0070";  -- Index + NMI mask
    constant PIO_RTC_DATA  : unsigned(15 downto 0) := x"0071";  -- Data

    -- PIC 8259 Master
    constant PIO_PIC1_BASE : unsigned(15 downto 0) := x"0020";  -- 0x20-0x21
    constant PIO_PIC1_LAST : unsigned(15 downto 0) := x"0021";

    -- PIC 8259 Slave
    constant PIO_PIC2_BASE : unsigned(15 downto 0) := x"00A0";  -- 0xA0-0xA1
    constant PIO_PIC2_LAST : unsigned(15 downto 0) := x"00A1";

    -- UART 16550 (COM1)
    constant PIO_COM1_BASE : unsigned(15 downto 0) := x"03F8";  -- 0x3F8-0x3FF
    constant PIO_COM1_LAST : unsigned(15 downto 0) := x"03FF";

    -- ACPI PM Timer
    constant PIO_PMTMR     : unsigned(15 downto 0) := x"0408";

    -- PCI Configuration Mechanism 1
    constant PIO_PCI_CF8   : unsigned(15 downto 0) := x"0CF8";  -- CONFIG_ADDRESS
    constant PIO_PCI_CFC_BASE : unsigned(15 downto 0) := x"0CFC";  -- CONFIG_DATA
    constant PIO_PCI_CFC_LAST : unsigned(15 downto 0) := x"0CFF";

    ---------------------------------------------------------------------------
    -- Helper: Check if address is in range (inclusive)
    ---------------------------------------------------------------------------
    function pio_addr_match(
        addr : std_logic_vector(15 downto 0);
        base : unsigned(15 downto 0);
        last : unsigned(15 downto 0)
    ) return boolean;

    -- Single-port match
    function pio_addr_match(
        addr     : std_logic_vector(15 downto 0);
        port_num : unsigned(15 downto 0)
    ) return boolean;

end package io_port_pkg;

package body io_port_pkg is

    function pio_addr_match(
        addr : std_logic_vector(15 downto 0);
        base : unsigned(15 downto 0);
        last : unsigned(15 downto 0)
    ) return boolean is
        variable a : unsigned(15 downto 0);
    begin
        a := unsigned(addr);
        return a >= base and a <= last;
    end function;

    function pio_addr_match(
        addr     : std_logic_vector(15 downto 0);
        port_num : unsigned(15 downto 0)
    ) return boolean is
    begin
        return unsigned(addr) = port_num;
    end function;

end package body io_port_pkg;
