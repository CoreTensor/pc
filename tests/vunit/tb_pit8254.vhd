-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_pit8254.vhd
-- Standard: VHDL-2008
-- Testbench for 8254 PIT

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity tb_pit8254 is
end entity;

architecture tb of tb_pit8254 is

    constant CLK_PERIOD : time := 10 ns;
    constant PRESCALE : natural := 1;

    signal clk     : std_logic := '0';
    signal rst     : std_logic := '1';
    signal pio_in  : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal pio_out : pio_slave_out_t;
    signal ch0_out : std_logic;
    signal ch2_out : std_logic;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.pit8254
        generic map (G_PRESCALE => PRESCALE)
        port map (
            clk     => clk,
            rst     => rst,
            pio_in  => pio_in,
            pio_out => pio_out,
            ch0_out => ch0_out,
            ch2_out => ch2_out
        );

    test_proc : process
        procedure pio_write(addr_off : natural; data : natural) is
        begin
            pio_in.addr  <= x"0040";
            pio_in.addr(1 downto 0) <= std_logic_vector(to_unsigned(addr_off, 2));
            pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            pio_in.wr    <= '1';
            pio_in.rd    <= '0';
            wait until rising_edge(clk);
            pio_in.wr <= '0';
            wait until rising_edge(clk);
        end procedure;

        procedure pio_read(addr_off : natural; result : out std_logic_vector(7 downto 0)) is
        begin
            pio_in.addr  <= x"0040";
            pio_in.addr(1 downto 0) <= std_logic_vector(to_unsigned(addr_off, 2));
            pio_in.rd    <= '1';
            pio_in.wr    <= '0';
            wait until rising_edge(clk);
            pio_in.rd <= '0';
            wait until rising_edge(clk);
            result := pio_out.rdata(7 downto 0);
        end procedure;

        variable read_lo, read_hi : std_logic_vector(7 downto 0);
        variable count16 : unsigned(15 downto 0);
    begin
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -----------------------------------------------------------------
        -- Test 1: Mode 2 (rate generator) on channel 0, count=100
        -----------------------------------------------------------------
        report "Test 1: Mode 2 rate generator on CH0";
        pio_write(3, 16#34#);  -- CH0, LSB+MSB, Mode 2
        pio_write(0, 100);     -- low byte
        pio_write(0, 0);       -- high byte → count=100, starts

        -- CH0 output should be high in mode 2 (goes low for 1 tick at terminal)
        assert ch0_out = '1'
            report "Test 1: CH0 should be high in mode 2" severity failure;

        -- Let some ticks pass
        wait for CLK_PERIOD * 10;

        -- Latch and read count
        pio_write(3, 16#00#);  -- Latch CH0
        pio_read(0, read_lo);
        pio_read(0, read_hi);
        count16 := unsigned(read_hi) & unsigned(read_lo);
        report "Test 1: Latched CH0 count = " & integer'image(to_integer(count16));
        assert count16 < 100
            report "Test 1: Count should have decremented from 100" severity failure;

        -----------------------------------------------------------------
        -- Test 2: Mode 3 (square wave) on channel 2, count=20
        -----------------------------------------------------------------
        report "Test 2: Mode 3 square wave on CH2";
        pio_write(3, 16#B6#);  -- CH2, LSB+MSB, Mode 3
        pio_write(2, 20);
        pio_write(2, 0);

        -- Let some toggles happen
        wait for CLK_PERIOD * 50;

        -----------------------------------------------------------------
        -- Test 3: Mode 0 on channel 0
        -----------------------------------------------------------------
        report "Test 3: Mode 0 interrupt on terminal count";
        pio_write(3, 16#30#);  -- CH0, LSB+MSB, Mode 0

        -- After command, output should be 0 (before loading count)
        wait until rising_edge(clk);
        assert ch0_out = '0'
            report "Test 3: CH0 should be low after mode 0 command" severity failure;

        -- Load count = 50 (enough to observe before terminal)
        pio_write(0, 50);
        pio_write(0, 0);

        -- Output still low while counting
        assert ch0_out = '0'
            report "Test 3: CH0 should be low while counting" severity failure;

        -- Wait for count to expire (>50 ticks)
        wait for CLK_PERIOD * 60;

        -- Output should be high after terminal count
        assert ch0_out = '1'
            report "Test 3: CH0 should be high after terminal count" severity failure;

        -----------------------------------------------------------------
        -- Test 4: Readback command
        -----------------------------------------------------------------
        report "Test 4: Readback command";
        pio_write(3, 16#34#);  -- CH0, LSB+MSB, Mode 2
        pio_write(0, 200);
        pio_write(0, 0);
        wait for CLK_PERIOD * 5;

        -- Readback: latch count for CH0 (0xC2)
        pio_write(3, 16#C2#);
        pio_read(0, read_lo);
        pio_read(0, read_hi);
        count16 := unsigned(read_hi) & unsigned(read_lo);
        report "Test 4: Readback CH0 count = " & integer'image(to_integer(count16));
        assert count16 < 200
            report "Test 4: Count should be less than 200" severity failure;

        -----------------------------------------------------------------
        -- Test 5: CH1 operation
        -----------------------------------------------------------------
        report "Test 5: CH1 operation";
        pio_write(3, 16#74#);  -- CH1, LOHI, Mode 2
        pio_write(1, 50);      -- low byte
        pio_write(1, 0);       -- high byte → count=50
        wait for CLK_PERIOD * 10;
        -- Latch CH1 (cmd=0x40)
        pio_write(3, 16#40#);
        pio_read(1, read_lo);
        pio_read(1, read_hi);
        count16 := unsigned(read_hi) & unsigned(read_lo);
        report "Test 5: CH1 count = " & integer'image(to_integer(count16));
        assert count16 < 50
            report "Test 5: CH1 count should have decremented from 50" severity failure;

        -----------------------------------------------------------------
        -- Test 6: LO-only access
        -----------------------------------------------------------------
        report "Test 6: LO-only access";
        pio_write(3, 16#12#);  -- CH0, LO only, Mode 1
        pio_write(0, 200);     -- low byte only
        wait for CLK_PERIOD * 5;
        -- Latch CH0
        pio_write(3, 16#00#);
        pio_read(0, read_lo);  -- single byte read
        report "Test 6: CH0 lo-only count = " & integer'image(to_integer(unsigned(read_lo)));
        assert unsigned(read_lo) < 200
            report "Test 6: Count should be less than 200" severity failure;

        -----------------------------------------------------------------
        -- Test 7: HI-only access
        -----------------------------------------------------------------
        report "Test 7: HI-only access";
        pio_write(3, 16#22#);  -- CH0, HI only, Mode 1
        pio_write(0, 1);       -- high byte only → count=256
        wait for CLK_PERIOD * 10;
        -- Latch CH0
        pio_write(3, 16#00#);
        pio_read(0, read_hi);  -- single byte (high byte)
        report "Test 7: CH0 hi-only count = " & integer'image(to_integer(unsigned(read_hi)));

        -----------------------------------------------------------------
        -- Test 8: Count=1 boundary
        -----------------------------------------------------------------
        report "Test 8: Count=1 boundary";
        pio_write(3, 16#30#);  -- CH0, LOHI, Mode 0
        pio_write(0, 1);       -- low byte
        pio_write(0, 0);       -- high byte → count=1
        wait for CLK_PERIOD * 5;
        assert ch0_out = '1'
            report "Test 8: CH0 should be high (terminal) after count=1" severity failure;

        -----------------------------------------------------------------
        -- Test 9: Count=0xFFFF boundary
        -----------------------------------------------------------------
        report "Test 9: Count=0xFFFF boundary";
        pio_write(3, 16#34#);  -- CH0, LOHI, Mode 2
        pio_write(0, 16#FF#);  -- low byte
        pio_write(0, 16#FF#);  -- high byte → count=0xFFFF
        wait for CLK_PERIOD * 3;
        -- Latch immediately
        pio_write(3, 16#00#);
        pio_read(0, read_lo);
        pio_read(0, read_hi);
        count16 := unsigned(read_hi) & unsigned(read_lo);
        report "Test 9: Count = " & integer'image(to_integer(count16));
        assert count16 > 65000
            report "Test 9: Count should be close to 0xFFFF" severity failure;

        -----------------------------------------------------------------
        -- Test 10: Reprogram while running
        -----------------------------------------------------------------
        report "Test 10: Reprogram while running";
        pio_write(3, 16#34#);  -- CH0, LOHI, Mode 2
        pio_write(0, 100);
        pio_write(0, 0);       -- count=100
        wait for CLK_PERIOD * 5;
        -- Reprogram to count=200
        pio_write(3, 16#34#);
        pio_write(0, 200);
        pio_write(0, 0);
        wait for CLK_PERIOD * 3;
        -- Latch
        pio_write(3, 16#00#);
        pio_read(0, read_lo);
        pio_read(0, read_hi);
        count16 := unsigned(read_hi) & unsigned(read_lo);
        report "Test 10: Count after reprogram = " & integer'image(to_integer(count16));
        assert count16 <= 200
            report "Test 10: Count should be <= 200" severity failure;

        -----------------------------------------------------------------
        -- Test 11: Mode 2 reload (counter reloads after reaching 1)
        -----------------------------------------------------------------
        report "Test 11: Mode 2 reload";
        pio_write(3, 16#34#);  -- CH0, LOHI, Mode 2
        pio_write(0, 5);       -- count=5
        pio_write(0, 0);
        -- Wait long enough for multiple reloads (>10 ticks, avoid count=5 LOW boundary)
        wait for CLK_PERIOD * 17;
        -- In Mode 2, output stays high except 1-tick low at terminal
        assert ch0_out = '1'
            report "Test 11: CH0 should be high in mode 2 (rate generator)" severity failure;

        report "=== ALL PIT8254 TESTS PASSED ===";
        std.env.finish;
    end process;

end architecture;
