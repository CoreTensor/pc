-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_ps2_ctrl.vhd
-- Standard: VHDL-2008
-- Testbench for 8042 PS/2 Controller

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.io_port_pkg.all;

entity tb_ps2_ctrl is
end entity;

architecture tb of tb_ps2_ctrl is
    constant CLK_PERIOD : time := 10 ns;
    signal clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal pio_in : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal pio_out : pio_slave_out_t;
    signal irq1 : std_logic;
    signal irq12 : std_logic;
begin
    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.ps2_ctrl
        port map (clk => clk, rst => rst, pio_in => pio_in, pio_out => pio_out,
                  irq1_out => irq1, irq12_out => irq12);

    process
        procedure ps2_write_cmd(data : natural) is
        begin
            pio_in.addr <= x"0064";
            pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            pio_in.wr <= '1'; pio_in.rd <= '0';
            wait until rising_edge(clk); pio_in.wr <= '0'; wait until rising_edge(clk);
        end procedure;

        procedure ps2_write_data(data : natural) is
        begin
            pio_in.addr <= x"0060";
            pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            pio_in.wr <= '1'; pio_in.rd <= '0';
            wait until rising_edge(clk); pio_in.wr <= '0'; wait until rising_edge(clk);
        end procedure;

        procedure ps2_read_data(result : out std_logic_vector(7 downto 0)) is
        begin
            pio_in.addr <= x"0060";
            pio_in.rd <= '1'; pio_in.wr <= '0';
            wait until rising_edge(clk); pio_in.rd <= '0';
            wait until rising_edge(clk); result := pio_out.rdata(7 downto 0);
        end procedure;

        procedure ps2_read_status(result : out std_logic_vector(7 downto 0)) is
        begin
            pio_in.addr <= x"0064";
            pio_in.rd <= '1'; pio_in.wr <= '0';
            wait until rising_edge(clk); pio_in.rd <= '0';
            wait until rising_edge(clk); result := pio_out.rdata(7 downto 0);
        end procedure;

        variable rdata : std_logic_vector(7 downto 0);
    begin
        wait for CLK_PERIOD * 3; rst <= '0'; wait for CLK_PERIOD * 2;

        -- Test 1: Self-test (0xAA → 0x55)
        report "Test 1: Self-test";
        ps2_write_cmd(16#AA#);
        ps2_read_data(rdata);
        assert rdata = x"55" report "Self-test should return 0x55, got " & to_hstring(rdata) severity failure;

        -- Test 2: Status register OBF after self-test
        report "Test 2: Status OBF clear after reading data";
        ps2_read_status(rdata);
        assert rdata(0) = '0' report "OBF should be clear after read" severity failure;
        assert rdata(2) = '1' report "System flag (bit 2) should be set" severity failure;

        -- Test 3: Read command byte (0x20)
        report "Test 3: Read command byte";
        ps2_write_cmd(16#20#);
        ps2_read_data(rdata);
        assert rdata = x"65" report "Default cmd byte should be 0x65, got " & to_hstring(rdata) severity failure;

        -- Test 4: Write/read command byte (0x60 + data)
        report "Test 4: Write/read command byte";
        ps2_write_cmd(16#60#);
        ps2_write_data(16#47#);
        ps2_write_cmd(16#20#);
        ps2_read_data(rdata);
        assert rdata = x"47" report "Cmd byte should be 0x47, got " & to_hstring(rdata) severity failure;

        -- Test 5: Keyboard test (0xAB → 0x00)
        report "Test 5: Keyboard interface test";
        ps2_write_cmd(16#AB#);
        ps2_read_data(rdata);
        assert rdata = x"00" report "Keyboard test should return 0x00, got " & to_hstring(rdata) severity failure;

        -- Test 6: Mouse test (0xA9 → 0x00)
        report "Test 6: Mouse interface test";
        ps2_write_cmd(16#A9#);
        ps2_read_data(rdata);
        assert rdata = x"00" report "Mouse test should return 0x00, got " & to_hstring(rdata) severity failure;

        -- Test 7: Read output port (0xD0)
        report "Test 7: Read output port";
        ps2_write_cmd(16#D0#);
        ps2_read_data(rdata);
        assert rdata = x"CF" report "Output port should be 0xCF, got " & to_hstring(rdata) severity failure;

        -- Test 8: IRQs should be 0 (headless)
        report "Test 8: IRQs inactive";
        assert irq1 = '0' report "IRQ1 should be 0" severity failure;
        assert irq12 = '0' report "IRQ12 should be 0" severity failure;

        -- Test 9: Write output port 0xD1 (no-op, verify no hang)
        report "Test 9: Write output port 0xD1";
        ps2_write_cmd(16#D1#);
        ps2_write_data(16#DF#);
        wait for CLK_PERIOD * 5;
        ps2_read_status(rdata);
        assert rdata(2) = '1' report "System flag should still be set after 0xD1" severity failure;

        -- Test 10: Disable keyboard 0xAD (no-op, verify no hang)
        report "Test 10: Disable keyboard 0xAD";
        ps2_write_cmd(16#AD#);
        wait for CLK_PERIOD * 5;
        ps2_write_cmd(16#20#);
        ps2_read_data(rdata);
        report "Test 10: Cmd byte after 0xAD = " & to_hstring(rdata);

        -- Test 11: Enable keyboard 0xAE (no-op, verify no hang)
        report "Test 11: Enable keyboard 0xAE";
        ps2_write_cmd(16#AE#);
        wait for CLK_PERIOD * 5;
        ps2_write_cmd(16#20#);
        ps2_read_data(rdata);
        report "Test 11: Cmd byte after 0xAE = " & to_hstring(rdata);

        -- Test 12: Disable/Enable mouse 0xA7/0xA8 (no-ops, verify no hang)
        report "Test 12: Disable/Enable mouse 0xA7/0xA8";
        ps2_write_cmd(16#A7#);
        wait for CLK_PERIOD * 3;
        ps2_write_cmd(16#A8#);
        wait for CLK_PERIOD * 3;
        ps2_read_status(rdata);
        report "Test 12: Status after 0xA7/0xA8 = " & to_hstring(rdata);

        -- Test 13: System reset 0xFE (verify system still responsive)
        report "Test 13: System reset 0xFE";
        ps2_write_cmd(16#FE#);
        wait for CLK_PERIOD * 5;
        ps2_read_status(rdata);
        report "Test 13: Status after 0xFE = " & to_hstring(rdata);

        report "=== ALL PS2_CTRL TESTS PASSED ===";
        std.env.finish;
    end process;
end architecture;
