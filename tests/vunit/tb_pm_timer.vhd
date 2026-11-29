-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_pm_timer.vhd
-- Standard: VHDL-2008
-- Testbench for ACPI PM Timer

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity tb_pm_timer is
end entity;

architecture tb of tb_pm_timer is

    constant CLK_PERIOD : time := 10 ns;

    signal clk     : std_logic := '0';
    signal rst     : std_logic := '1';
    signal pio_in  : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal pio_out : pio_slave_out_t;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.pm_timer
        generic map (G_PRESCALE => 2)  -- Fast prescale for sim
        port map (
            clk     => clk,
            rst     => rst,
            pio_in  => pio_in,
            pio_out => pio_out
        );

    test_proc : process
        variable val1, val2 : unsigned(31 downto 0);
    begin
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -- Test 1: Read counter (should be non-zero after some clocks)
        report "Test 1: Read PM timer counter";
        pio_in.addr <= x"0408";
        pio_in.rd   <= '1';
        wait until rising_edge(clk);
        assert pio_out.ready = '1'
            report "Test 1: ready not asserted" severity failure;
        val1 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';
        wait until rising_edge(clk);

        -- Wait some cycles
        wait for CLK_PERIOD * 10;

        -- Test 2: Read again, should have incremented
        report "Test 2: Counter increments";
        pio_in.rd <= '1';
        wait until rising_edge(clk);
        val2 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';
        wait until rising_edge(clk);

        assert val2 > val1
            report "Test 2: Counter should have incremented. val1=" &
                   integer'image(to_integer(val1)) & " val2=" &
                   integer'image(to_integer(val2))
            severity failure;
        report "Test 2: Counter incremented from " & integer'image(to_integer(val1)) &
               " to " & integer'image(to_integer(val2));

        -- Test 3: Writes are ignored (read-only)
        report "Test 3: Writes are ignored";
        pio_in.wr    <= '1';
        pio_in.wdata <= x"00000000";
        wait until rising_edge(clk);
        pio_in.wr <= '0';
        wait for CLK_PERIOD * 4;

        pio_in.rd <= '1';
        wait until rising_edge(clk);
        val1 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';

        assert val1 > 0
            report "Test 3: Counter should still be running after write" severity failure;

        -- Test 4: Reset value is 0
        report "Test 4: Reset clears counter to 0";
        rst <= '1';
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait until rising_edge(clk);
        pio_in.rd <= '1';
        wait until rising_edge(clk);
        val1 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';
        wait until rising_edge(clk);
        assert val1 = 0
            report "Test 4: Counter should be 0 after reset, got " &
                   integer'image(to_integer(val1)) severity failure;

        -- Test 5: Monotonic reads (5 consecutive reads, each >= previous)
        report "Test 5: Monotonic reads";
        wait for CLK_PERIOD * 5;
        pio_in.rd <= '1';
        wait until rising_edge(clk);
        val1 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';
        wait until rising_edge(clk);
        for i in 1 to 4 loop
            wait for CLK_PERIOD * 3;
            pio_in.rd <= '1';
            wait until rising_edge(clk);
            val2 := unsigned(pio_out.rdata);
            pio_in.rd <= '0';
            wait until rising_edge(clk);
            assert val2 >= val1
                report "Test 5: Read " & integer'image(i) & " not monotonic: " &
                       integer'image(to_integer(val1)) & " > " &
                       integer'image(to_integer(val2)) severity failure;
            val1 := val2;
        end loop;

        -- Test 6: Write ignored regression (write 0xFFFFFFFF, counter keeps running)
        report "Test 6: Write ignored regression";
        pio_in.rd <= '1';
        wait until rising_edge(clk);
        val1 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';
        wait until rising_edge(clk);

        pio_in.wr    <= '1';
        pio_in.wdata <= x"FFFFFFFF";
        wait until rising_edge(clk);
        pio_in.wr <= '0';
        wait for CLK_PERIOD * 10;

        pio_in.rd <= '1';
        wait until rising_edge(clk);
        val2 := unsigned(pio_out.rdata);
        pio_in.rd <= '0';
        wait until rising_edge(clk);
        assert val2 > val1
            report "Test 6: Counter should have advanced past pre-write value. val1=" &
                   integer'image(to_integer(val1)) & " val2=" &
                   integer'image(to_integer(val2)) severity failure;

        report "=== ALL PM TIMER TESTS PASSED ===";
        std.env.finish;
    end process;

end architecture;
