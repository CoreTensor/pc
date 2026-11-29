-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_io_port_decoder.vhd
-- Standard: VHDL-2008
-- Testbench for I/O port address decoder
-- (PCI CF8/CFC decode handled at SoC level, not in this decoder)

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity tb_io_port_decoder is
end entity;

architecture tb of tb_io_port_decoder is

    constant CLK_PERIOD : time := 10 ns;

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal cpu_addr  : std_logic_vector(15 downto 0) := (others => '0');
    signal cpu_wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal cpu_rdata : std_logic_vector(31 downto 0);
    signal cpu_rd    : std_logic := '0';
    signal cpu_wr    : std_logic := '0';
    signal cpu_ready : std_logic;

    -- Slave interfaces
    signal pit_in,  pit_out_s  : pio_slave_in_t;
    signal pit_out             : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pic1_in, pic1_out_s : pio_slave_in_t;
    signal pic1_out            : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pic2_in, pic2_out_s : pio_slave_in_t;
    signal pic2_out            : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal rtc_in              : pio_slave_in_t;
    signal rtc_out             : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal com1_in             : pio_slave_in_t;
    signal com1_out            : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal ps2_in              : pio_slave_in_t;
    signal ps2_out             : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pmtmr_in            : pio_slave_in_t;
    signal pmtmr_out           : pio_slave_out_t := PIO_SLAVE_OUT_INIT;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.io_port_decoder
        port map (
            clk        => clk,
            rst        => rst,
            cpu_addr   => cpu_addr,
            cpu_wdata  => cpu_wdata,
            cpu_rdata  => cpu_rdata,
            cpu_rd     => cpu_rd,
            cpu_wr     => cpu_wr,
            cpu_ready  => cpu_ready,
            pit_in     => pit_in,
            pit_out    => pit_out,
            pic1_in    => pic1_in,
            pic1_out   => pic1_out,
            pic2_in    => pic2_in,
            pic2_out   => pic2_out,
            rtc_in     => rtc_in,
            rtc_out    => rtc_out,
            com1_in    => com1_in,
            com1_out   => com1_out,
            ps2_in     => ps2_in,
            ps2_out    => ps2_out,
            pmtmr_in   => pmtmr_in,
            pmtmr_out  => pmtmr_out
        );

    -- Stub slaves: each returns a unique signature on read, ready=1
    pit_out.rdata  <= x"00000040";  pit_out.ready  <= pit_in.rd or pit_in.wr;
    pic1_out.rdata <= x"00000020";  pic1_out.ready <= pic1_in.rd or pic1_in.wr;
    pic2_out.rdata <= x"000000A0";  pic2_out.ready <= pic2_in.rd or pic2_in.wr;
    rtc_out.rdata  <= x"00000070";  rtc_out.ready  <= rtc_in.rd or rtc_in.wr;
    com1_out.rdata <= x"000003F8";  com1_out.ready <= com1_in.rd or com1_in.wr;
    ps2_out.rdata  <= x"00000060";  ps2_out.ready  <= ps2_in.rd or ps2_in.wr;
    pmtmr_out.rdata<= x"00000408";  pmtmr_out.ready<= pmtmr_in.rd or pmtmr_in.wr;

    test_proc : process
        -- Read helper: set address, assert rd, check rdata matches expected
        procedure check_read(
            addr     : std_logic_vector(15 downto 0);
            expected : std_logic_vector(31 downto 0);
            msg      : string
        ) is
        begin
            cpu_addr <= addr;
            cpu_rd   <= '1';
            cpu_wr   <= '0';
            wait for CLK_PERIOD;
            assert cpu_ready = '1'
                report msg & ": ready not asserted" severity failure;
            assert cpu_rdata = expected
                report msg & ": expected " & to_hstring(expected) &
                       " got " & to_hstring(cpu_rdata) severity failure;
            cpu_rd <= '0';
            wait for CLK_PERIOD;
        end procedure;

        -- Write helper: set address + wdata, assert wr, check ready
        procedure check_write(
            addr : std_logic_vector(15 downto 0);
            data : std_logic_vector(31 downto 0);
            msg  : string
        ) is
        begin
            cpu_addr  <= addr;
            cpu_wdata <= data;
            cpu_wr    <= '1';
            cpu_rd    <= '0';
            wait for CLK_PERIOD;
            assert cpu_ready = '1'
                report msg & ": ready not asserted on write" severity failure;
            cpu_wr <= '0';
            wait for CLK_PERIOD;
        end procedure;

    begin
        wait for CLK_PERIOD * 2;
        rst <= '0';
        wait for CLK_PERIOD;

        -- Test 1: PIT ports (0x40-0x43)
        report "Test 1: PIT address decode";
        check_read(x"0040", x"00000040", "PIT port 0x40");
        check_read(x"0043", x"00000040", "PIT port 0x43");

        -- Test 2: PIC Master (0x20-0x21)
        report "Test 2: PIC Master address decode";
        check_read(x"0020", x"00000020", "PIC1 port 0x20");
        check_read(x"0021", x"00000020", "PIC1 port 0x21");

        -- Test 3: PIC Slave (0xA0-0xA1)
        report "Test 3: PIC Slave address decode";
        check_read(x"00A0", x"000000A0", "PIC2 port 0xA0");
        check_read(x"00A1", x"000000A0", "PIC2 port 0xA1");

        -- Test 4: PS/2 (0x60, 0x64)
        report "Test 4: PS/2 address decode";
        check_read(x"0060", x"00000060", "PS2 data port");
        check_read(x"0064", x"00000060", "PS2 cmd port");

        -- Test 5: RTC (0x70, 0x71)
        report "Test 5: RTC address decode";
        check_read(x"0070", x"00000070", "RTC index port");
        check_read(x"0071", x"00000070", "RTC data port");

        -- Test 6: UART COM1 (0x3F8-0x3FF)
        report "Test 6: UART COM1 address decode";
        check_read(x"03F8", x"000003F8", "COM1 port 0x3F8");
        check_read(x"03FF", x"000003F8", "COM1 port 0x3FF");

        -- Test 7: PM Timer (0x408)
        report "Test 7: PM Timer address decode";
        check_read(x"0408", x"00000408", "PM Timer");

        -- Test 8: CF8/CFC now unmatched (handled at SoC level)
        report "Test 8: CF8/CFC returns 0xFF (not decoded here)";
        check_read(x"0CF8", x"000000FF", "CF8 unmatched");
        check_read(x"0CFC", x"000000FF", "CFC unmatched");

        -- Test 9: Unmatched address returns 0xFF
        report "Test 9: Unmatched address returns 0xFF";
        check_read(x"0000", x"000000FF", "Unmatched port 0x0000");
        check_read(x"FFFF", x"000000FF", "Unmatched port 0xFFFF");
        check_read(x"0080", x"000000FF", "Unmatched port 0x0080");

        -- Test 10: Write to PIT
        report "Test 10: Write routing";
        check_write(x"0043", x"000000B6", "Write PIT command");

        -- Test 11: No rd/wr → no ready
        report "Test 11: Idle state";
        cpu_rd <= '0';
        cpu_wr <= '0';
        cpu_addr <= x"0040";
        wait for CLK_PERIOD;
        assert cpu_ready = '0'
            report "Ready should be 0 when no rd/wr" severity failure;

        -- Test 12: Write routing all devices
        report "Test 12: Write routing all devices";
        check_write(x"0020", x"00000011", "Write PIC1");
        check_write(x"00A0", x"00000011", "Write PIC2");
        check_write(x"0060", x"000000FF", "Write PS2");
        check_write(x"0070", x"00000004", "Write RTC");
        check_write(x"03F8", x"00000055", "Write COM1");
        check_write(x"0408", x"00000000", "Write PM Timer");

        -- Test 13: Back-to-back different devices (no idle gap)
        report "Test 13: Back-to-back different devices";
        -- PIT read
        cpu_addr <= x"0040"; cpu_rd <= '1'; cpu_wr <= '0';
        wait for CLK_PERIOD;
        assert cpu_ready = '1' report "B2B PIT: ready not asserted" severity failure;
        assert cpu_rdata = x"00000040" report "B2B PIT: wrong data" severity failure;
        -- Immediately switch to PIC1 (no idle cycle)
        cpu_addr <= x"0020";
        wait for CLK_PERIOD;
        assert cpu_ready = '1' report "B2B PIC1: ready not asserted" severity failure;
        assert cpu_rdata = x"00000020" report "B2B PIC1: wrong data" severity failure;
        -- Immediately switch to COM1
        cpu_addr <= x"03F8";
        wait for CLK_PERIOD;
        assert cpu_ready = '1' report "B2B COM1: ready not asserted" severity failure;
        assert cpu_rdata = x"000003F8" report "B2B COM1: wrong data" severity failure;
        -- Immediately switch to PM Timer
        cpu_addr <= x"0408";
        wait for CLK_PERIOD;
        assert cpu_ready = '1' report "B2B PM: ready not asserted" severity failure;
        assert cpu_rdata = x"00000408" report "B2B PM: wrong data" severity failure;
        cpu_rd <= '0';
        wait for CLK_PERIOD;

        report "=== ALL I/O PORT DECODER TESTS PASSED ===";
        std.env.finish;
    end process;

end architecture;
