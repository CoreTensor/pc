-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: io_port_decoder.vhd
-- Standard: VHDL-2008
-- I/O Port Address Decoder and Multiplexer
--
-- Decodes CPU I/O port addresses and routes read/write to the correct
-- peripheral slave. Unmatched ports return 0xFF with ready=1.
-- PCI CF8/CFC decode is handled at SoC level (outside legacy bridge).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity io_port_decoder is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- CPU I/O bus (directly from cpu_core)
        cpu_addr     : in  std_logic_vector(15 downto 0);
        cpu_wdata    : in  std_logic_vector(31 downto 0);
        cpu_rdata    : out std_logic_vector(31 downto 0);
        cpu_rd       : in  std_logic;
        cpu_wr       : in  std_logic;
        cpu_ready    : out std_logic;

        -- PIT 8254 (ports 0x40-0x43)
        pit_in       : out pio_slave_in_t;
        pit_out      : in  pio_slave_out_t;

        -- PIC Master (ports 0x20-0x21)
        pic1_in      : out pio_slave_in_t;
        pic1_out     : in  pio_slave_out_t;

        -- PIC Slave (ports 0xA0-0xA1)
        pic2_in      : out pio_slave_in_t;
        pic2_out     : in  pio_slave_out_t;

        -- RTC/CMOS (ports 0x70-0x71)
        rtc_in       : out pio_slave_in_t;
        rtc_out      : in  pio_slave_out_t;

        -- UART COM1 (ports 0x3F8-0x3FF)
        com1_in      : out pio_slave_in_t;
        com1_out     : in  pio_slave_out_t;

        -- PS/2 Controller (ports 0x60, 0x64)
        ps2_in       : out pio_slave_in_t;
        ps2_out      : in  pio_slave_out_t;

        -- PM Timer (port 0x408)
        pmtmr_in     : out pio_slave_in_t;
        pmtmr_out    : in  pio_slave_out_t
    );
end entity io_port_decoder;

architecture rtl of io_port_decoder is

    -- Slave select enumeration
    type slave_sel_t is (
        SEL_NONE,
        SEL_PIT,
        SEL_PIC1,
        SEL_PIC2,
        SEL_RTC,
        SEL_COM1,
        SEL_PS2,
        SEL_PMTMR
    );

    signal slave_sel : slave_sel_t;

    -- Default slave input (no transaction)
    constant PIO_IDLE : pio_slave_in_t := PIO_SLAVE_IN_INIT;

begin

    ---------------------------------------------------------------------------
    -- Address Decode (combinational)
    ---------------------------------------------------------------------------
    process(cpu_addr, cpu_rd, cpu_wr)
    begin
        if (cpu_rd = '1' or cpu_wr = '1') then
            if pio_addr_match(cpu_addr, PIO_PIT_BASE, PIO_PIT_LAST) then
                slave_sel <= SEL_PIT;
            elsif pio_addr_match(cpu_addr, PIO_PIC1_BASE, PIO_PIC1_LAST) then
                slave_sel <= SEL_PIC1;
            elsif pio_addr_match(cpu_addr, PIO_PIC2_BASE, PIO_PIC2_LAST) then
                slave_sel <= SEL_PIC2;
            elsif pio_addr_match(cpu_addr, PIO_PS2_DATA) or
                  pio_addr_match(cpu_addr, PIO_PS2_CMD) then
                slave_sel <= SEL_PS2;
            elsif pio_addr_match(cpu_addr, PIO_RTC_INDEX) or
                  pio_addr_match(cpu_addr, PIO_RTC_DATA) then
                slave_sel <= SEL_RTC;
            elsif pio_addr_match(cpu_addr, PIO_COM1_BASE, PIO_COM1_LAST) then
                slave_sel <= SEL_COM1;
            elsif pio_addr_match(cpu_addr, PIO_PMTMR) then
                slave_sel <= SEL_PMTMR;
            else
                slave_sel <= SEL_NONE;
            end if;
        else
            slave_sel <= SEL_NONE;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Fan-out: Route CPU request to selected slave
    ---------------------------------------------------------------------------
    -- Common fields for all slaves
    process(all)
        variable common_in : pio_slave_in_t;
    begin
        common_in.addr  := cpu_addr;
        common_in.wdata := cpu_wdata;
        common_in.rd    := cpu_rd;
        common_in.wr    := cpu_wr;

        -- Default: all slaves idle
        pit_in      <= PIO_IDLE;
        pic1_in     <= PIO_IDLE;
        pic2_in     <= PIO_IDLE;
        rtc_in      <= PIO_IDLE;
        com1_in     <= PIO_IDLE;
        ps2_in      <= PIO_IDLE;
        pmtmr_in    <= PIO_IDLE;

        case slave_sel is
            when SEL_PIT      => pit_in      <= common_in;
            when SEL_PIC1     => pic1_in     <= common_in;
            when SEL_PIC2     => pic2_in     <= common_in;
            when SEL_RTC      => rtc_in      <= common_in;
            when SEL_COM1     => com1_in     <= common_in;
            when SEL_PS2      => ps2_in      <= common_in;
            when SEL_PMTMR    => pmtmr_in    <= common_in;
            when SEL_NONE     => null;
        end case;
    end process;

    ---------------------------------------------------------------------------
    -- Mux: Select response from active slave
    ---------------------------------------------------------------------------
    process(all)
    begin
        case slave_sel is
            when SEL_PIT      => cpu_rdata <= pit_out.rdata;     cpu_ready <= pit_out.ready;
            when SEL_PIC1     => cpu_rdata <= pic1_out.rdata;    cpu_ready <= pic1_out.ready;
            when SEL_PIC2     => cpu_rdata <= pic2_out.rdata;    cpu_ready <= pic2_out.ready;
            when SEL_RTC      => cpu_rdata <= rtc_out.rdata;     cpu_ready <= rtc_out.ready;
            when SEL_COM1     => cpu_rdata <= com1_out.rdata;    cpu_ready <= com1_out.ready;
            when SEL_PS2      => cpu_rdata <= ps2_out.rdata;     cpu_ready <= ps2_out.ready;
            when SEL_PMTMR    => cpu_rdata <= pmtmr_out.rdata;   cpu_ready <= pmtmr_out.ready;
            when SEL_NONE     =>
                cpu_rdata <= x"000000FF";  -- Unmatched: return 0xFF
                cpu_ready <= cpu_rd or cpu_wr;  -- Immediate ready for unmatched
        end case;
    end process;

end architecture rtl;
