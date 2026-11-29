-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_rtc_cmos.vhd
-- Standard: VHDL-2008
-- Testbench for MC146818 RTC/CMOS

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.io_port_pkg.all;

entity tb_rtc_cmos is
end entity;

architecture tb of tb_rtc_cmos is
    constant CLK_PERIOD : time := 10 ns;
    signal clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal pio_in : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal pio_out : pio_slave_out_t;
    signal irq8 : std_logic;
begin
    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.rtc_cmos
        port map (clk => clk, rst => rst, pio_in => pio_in, pio_out => pio_out, irq8_out => irq8);

    process
        procedure rtc_write_idx(idx : natural) is
        begin
            pio_in.addr <= x"0070"; pio_in.wdata <= std_logic_vector(to_unsigned(idx, 32));
            pio_in.wr <= '1'; pio_in.rd <= '0';
            wait until rising_edge(clk); pio_in.wr <= '0'; wait until rising_edge(clk);
        end procedure;

        procedure rtc_read_data(result : out std_logic_vector(7 downto 0)) is
        begin
            pio_in.addr <= x"0071"; pio_in.rd <= '1'; pio_in.wr <= '0';
            wait until rising_edge(clk); pio_in.rd <= '0';
            wait until rising_edge(clk); result := pio_out.rdata(7 downto 0);
        end procedure;

        procedure rtc_write_data(data : natural) is
        begin
            pio_in.addr <= x"0071"; pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            pio_in.wr <= '1'; pio_in.rd <= '0';
            wait until rising_edge(clk); pio_in.wr <= '0'; wait until rising_edge(clk);
        end procedure;

        variable rdata : std_logic_vector(7 downto 0);
    begin
        wait for CLK_PERIOD * 3; rst <= '0'; wait for CLK_PERIOD * 2;

        -- Test 1: Read hours register
        report "Test 1: Read hours (should be 0x12)";
        rtc_write_idx(16#04#);
        rtc_read_data(rdata);
        assert rdata = x"12" report "Hours should be 0x12, got " & to_hstring(rdata) severity failure;

        -- Test 2: Read year register
        report "Test 2: Read year (should be 0x26)";
        rtc_write_idx(16#09#);
        rtc_read_data(rdata);
        assert rdata = x"26" report "Year should be 0x26, got " & to_hstring(rdata) severity failure;

        -- Test 3: Status D (valid RAM bit)
        report "Test 3: Status D valid RAM";
        rtc_write_idx(16#0D#);
        rtc_read_data(rdata);
        assert rdata(7) = '1' report "Status D bit 7 should be 1" severity failure;

        -- Test 4: CMOS RAM write/read
        report "Test 4: CMOS RAM write/read";
        rtc_write_idx(16#40#);
        rtc_write_data(16#A5#);
        rtc_write_idx(16#40#);
        rtc_read_data(rdata);
        assert rdata = x"A5" report "CMOS[0x40] should be 0xA5, got " & to_hstring(rdata) severity failure;

        -- Test 5: NMI mask bit
        report "Test 5: NMI mask in index port";
        pio_in.addr <= x"0070"; pio_in.wdata <= x"00000080";  -- NMI mask + index 0
        pio_in.wr <= '1'; wait until rising_edge(clk); pio_in.wr <= '0'; wait until rising_edge(clk);
        pio_in.addr <= x"0070"; pio_in.rd <= '1';
        wait until rising_edge(clk); pio_in.rd <= '0';
        wait until rising_edge(clk); rdata := pio_out.rdata(7 downto 0);
        assert rdata(7) = '1' report "NMI mask should be set" severity failure;

        -- Test 6: All time registers
        report "Test 6: All time registers";
        rtc_write_idx(16#00#);
        rtc_read_data(rdata);
        assert rdata = x"00" report "Seconds should be 0x00, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#02#);
        rtc_read_data(rdata);
        assert rdata = x"00" report "Minutes should be 0x00, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#06#);
        rtc_read_data(rdata);
        assert rdata = x"04" report "DOW should be 0x04, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#07#);
        rtc_read_data(rdata);
        assert rdata = x"11" report "DOM should be 0x11, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#08#);
        rtc_read_data(rdata);
        assert rdata = x"02" report "Month should be 0x02, got " & to_hstring(rdata) severity failure;

        -- Test 7: Century register
        report "Test 7: Century register";
        rtc_write_idx(16#32#);
        rtc_read_data(rdata);
        assert rdata = x"20" report "Century should be 0x20, got " & to_hstring(rdata) severity failure;

        -- Test 8: Status A
        report "Test 8: Status A";
        rtc_write_idx(16#0A#);
        rtc_read_data(rdata);
        assert rdata = x"26" report "Status A should be 0x26, got " & to_hstring(rdata) severity failure;

        -- Test 9: Status B read/write
        report "Test 9: Status B R/W";
        rtc_write_idx(16#0B#);
        rtc_read_data(rdata);
        assert rdata = x"02" report "Status B default should be 0x02, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#0B#);
        rtc_write_data(16#06#);
        rtc_write_idx(16#0B#);
        rtc_read_data(rdata);
        assert rdata = x"06" report "Status B should be 0x06 after write, got " & to_hstring(rdata) severity failure;

        -- Test 10: Status C read-clears
        report "Test 10: Status C read-clears";
        rtc_write_idx(16#0C#);
        rtc_write_data(16#B0#);
        rtc_write_idx(16#0C#);
        rtc_read_data(rdata);
        assert rdata = x"B0" report "Status C should be 0xB0, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#0C#);
        rtc_read_data(rdata);
        assert rdata = x"00" report "Status C should clear on read, got " & to_hstring(rdata) severity failure;

        -- Test 11: CMOS RAM multi-location
        report "Test 11: CMOS RAM multi-location";
        rtc_write_idx(16#50#);
        rtc_write_data(16#DE#);
        rtc_write_idx(16#7F#);
        rtc_write_data(16#AD#);
        rtc_write_idx(16#50#);
        rtc_read_data(rdata);
        assert rdata = x"DE" report "CMOS[0x50] should be 0xDE, got " & to_hstring(rdata) severity failure;
        rtc_write_idx(16#7F#);
        rtc_read_data(rdata);
        assert rdata = x"AD" report "CMOS[0x7F] should be 0xAD, got " & to_hstring(rdata) severity failure;

        -- Test 12: NMI mask + index
        report "Test 12: NMI mask + index";
        rtc_write_idx(16#84#);  -- NMI=1 (bit 7), idx=0x04 (hours)
        rtc_read_data(rdata);
        assert rdata = x"12" report "Hours via NMI+idx should be 0x12, got " & to_hstring(rdata) severity failure;

        -- Test 13: Time register writability
        report "Test 13: Time register writability";
        rtc_write_idx(16#04#);
        rtc_write_data(16#09#);
        rtc_write_idx(16#04#);
        rtc_read_data(rdata);
        assert rdata = x"09" report "Hours should be 0x09 after write, got " & to_hstring(rdata) severity failure;

        report "=== ALL RTC/CMOS TESTS PASSED ===";
        std.env.finish;
    end process;
end architecture;
