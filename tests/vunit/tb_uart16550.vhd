-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_uart16550.vhd
-- Standard: VHDL-2008
-- Testbench for 16550 UART

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.io_port_pkg.all;

entity tb_uart16550 is
end entity;

architecture tb of tb_uart16550 is
    constant CLK_PERIOD : time := 10 ns;
    signal clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal pio_in : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal pio_out : pio_slave_out_t;
    signal tx_pin : std_logic;
    signal irq4 : std_logic;
begin
    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.uart16550
        generic map (G_CLK_FREQ => 50_000_000, G_DEFAULT_BAUD => 115200)
        port map (clk => clk, rst => rst, pio_in => pio_in, pio_out => pio_out,
                  tx_pin => tx_pin, rx_pin => '1', irq_out => irq4);

    process
        procedure uart_write(reg_off : natural; data : natural) is
        begin
            pio_in.addr <= std_logic_vector(to_unsigned(16#3F8# + reg_off, 16));
            pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            pio_in.wr <= '1'; pio_in.rd <= '0';
            wait until rising_edge(clk); pio_in.wr <= '0'; wait until rising_edge(clk);
        end procedure;

        procedure uart_read(reg_off : natural; result : out std_logic_vector(7 downto 0)) is
        begin
            pio_in.addr <= std_logic_vector(to_unsigned(16#3F8# + reg_off, 16));
            pio_in.rd <= '1'; pio_in.wr <= '0';
            wait until rising_edge(clk); pio_in.rd <= '0';
            wait until rising_edge(clk); result := pio_out.rdata(7 downto 0);
        end procedure;

        variable rdata : std_logic_vector(7 downto 0);
    begin
        wait for CLK_PERIOD * 3; rst <= '0'; wait for CLK_PERIOD * 2;

        -- Test 1: Read LSR (should show THR empty)
        report "Test 1: LSR shows THRE and TEMT";
        uart_read(5, rdata);
        assert rdata(5) = '1' report "LSR THRE should be 1, got " & to_hstring(rdata) severity failure;
        assert rdata(6) = '1' report "LSR TEMT should be 1, got " & to_hstring(rdata) severity failure;

        -- Test 2: Write/read scratch register
        report "Test 2: Scratch register write/read";
        uart_write(7, 16#A5#);
        uart_read(7, rdata);
        assert rdata = x"A5" report "SCR should be 0xA5, got " & to_hstring(rdata) severity failure;

        -- Test 3: Write/read LCR
        report "Test 3: LCR write/read";
        uart_write(3, 16#1B#);  -- 8N1 + break
        uart_read(3, rdata);
        assert rdata = x"1B" report "LCR should be 0x1B, got " & to_hstring(rdata) severity failure;

        -- Test 4: DLAB divisor latch
        report "Test 4: DLAB divisor latch";
        uart_write(3, 16#83#);  -- Set DLAB (LCR bit 7)
        uart_write(0, 16#0C#);  -- DLL = 0x0C
        uart_write(1, 16#00#);  -- DLM = 0x00
        uart_read(0, rdata);
        assert rdata = x"0C" report "DLL should be 0x0C, got " & to_hstring(rdata) severity failure;
        uart_read(1, rdata);
        assert rdata = x"00" report "DLM should be 0x00, got " & to_hstring(rdata) severity failure;
        uart_write(3, 16#03#);  -- Clear DLAB

        -- Test 5: Write THR, verify TX starts
        report "Test 5: Write THR, verify TX pin goes low (start bit)";
        uart_write(0, 16#55#);  -- Write char to THR
        -- Wait enough for TX state machine to pick up the character
        wait for CLK_PERIOD * 5;
        assert tx_pin = '0' report "TX pin should be low (start bit)" severity failure;

        -- Test 6: IER and IRQ
        report "Test 6: IER write/read";
        -- After TX completes, THRE should be empty again eventually
        -- But for now just test IER read/write
        uart_write(1, 16#02#);  -- Enable THRE interrupt
        uart_read(1, rdata);
        assert rdata = x"02" report "IER should be 0x02, got " & to_hstring(rdata) severity failure;

        -- Test 7: Read IIR
        report "Test 7: Read IIR";
        uart_read(2, rdata);
        -- IIR should show FIFOs enabled status in bits 7:6
        report "IIR = " & to_hstring(rdata);

        -- Test 8: MCR write/read
        report "Test 8: MCR write/read";
        uart_write(4, 16#0B#);
        uart_read(4, rdata);
        assert rdata = x"0B" report "MCR should be 0x0B, got " & to_hstring(rdata) severity failure;

        -- Test 9: Full TX character (sample tx_pin at baud rate)
        -- Set DLL=1 (fast baud): div=1 → 2 clks/bit → 20 clks total per char
        report "Test 9: Full TX character";
        -- Wait for any previous TX to finish
        wait for CLK_PERIOD * 200;
        uart_write(3, 16#83#);  -- Set DLAB
        uart_write(0, 16#01#);  -- DLL = 1
        uart_write(1, 16#00#);  -- DLM = 0
        uart_write(3, 16#03#);  -- Clear DLAB (8N1)
        -- Write 0x55 to THR
        uart_write(0, 16#55#);
        -- Wait for start bit to begin (TX_START state)
        wait for CLK_PERIOD * 2;
        -- Sample start bit (should be 0)
        assert tx_pin = '0'
            report "Test 9: Start bit should be 0" severity failure;
        -- Skip rest of start bit (2 clks total, already waited ~2)
        wait for CLK_PERIOD * 2;
        -- Sample 8 data bits (LSB first): 0x55 = 10101010 LSB-first = 1,0,1,0,1,0,1,0
        for i in 0 to 7 loop
            -- Sample at middle of bit time
            if i = 0 then
                -- bit 0 of 0x55 = 1
                assert tx_pin = '1'
                    report "Test 9: Data bit 0 should be 1" severity failure;
            elsif i = 1 then
                assert tx_pin = '0'
                    report "Test 9: Data bit 1 should be 0" severity failure;
            elsif i = 2 then
                assert tx_pin = '1'
                    report "Test 9: Data bit 2 should be 1" severity failure;
            elsif i = 3 then
                assert tx_pin = '0'
                    report "Test 9: Data bit 3 should be 0" severity failure;
            elsif i = 4 then
                assert tx_pin = '1'
                    report "Test 9: Data bit 4 should be 1" severity failure;
            elsif i = 5 then
                assert tx_pin = '0'
                    report "Test 9: Data bit 5 should be 0" severity failure;
            elsif i = 6 then
                assert tx_pin = '1'
                    report "Test 9: Data bit 6 should be 1" severity failure;
            else
                assert tx_pin = '0'
                    report "Test 9: Data bit 7 should be 0" severity failure;
            end if;
            wait for CLK_PERIOD * 2;  -- advance to next bit
        end loop;
        -- Stop bit (should be 1)
        assert tx_pin = '1'
            report "Test 9: Stop bit should be 1" severity failure;
        wait for CLK_PERIOD * 4;

        -- Test 10: TX FIFO 2 bytes
        report "Test 10: TX FIFO 2 bytes";
        uart_write(0, 16#AA#);
        uart_write(0, 16#55#);
        -- Wait for both chars to transmit (2 * 20 clks + margin)
        wait for CLK_PERIOD * 60;
        uart_read(5, rdata);  -- LSR
        assert rdata(5) = '1' report "Test 10: THRE should be 1" severity failure;
        assert rdata(6) = '1' report "Test 10: TEMT should be 1" severity failure;

        -- Test 11: TEMT clears during TX
        report "Test 11: TEMT clears during TX";
        uart_write(0, 16#CC#);  -- Write THR
        -- Immediately read LSR
        uart_read(5, rdata);
        -- Either THRE=0 (still in FIFO) or TEMT=0 (transmitting)
        assert rdata(6) = '0' or rdata(5) = '0'
            report "Test 11: TEMT or THRE should be 0 during TX" severity failure;
        -- Wait for TX done
        wait for CLK_PERIOD * 30;
        uart_read(5, rdata);
        assert rdata(6) = '1' report "Test 11: TEMT should be 1 after TX done" severity failure;

        -- Test 12: FCR TX FIFO clear
        report "Test 12: FCR TX FIFO clear";
        uart_write(0, 16#11#);
        uart_write(0, 16#22#);
        uart_write(0, 16#33#);
        -- Clear TX FIFO via FCR bit 2
        uart_write(2, 16#04#);
        -- Wait a bit for state to settle
        wait for CLK_PERIOD * 30;
        uart_read(5, rdata);
        assert rdata(5) = '1' report "Test 12: THRE should be 1 after FIFO clear" severity failure;

        -- Test 13: THRE interrupt
        report "Test 13: THRE interrupt";
        -- Wait for any pending TX
        wait for CLK_PERIOD * 40;
        -- Enable THRE interrupt (IER bit 1)
        uart_write(1, 16#02#);
        wait for CLK_PERIOD * 2;
        -- FIFO empty → THRE interrupt should fire
        assert irq4 = '1'
            report "Test 13: irq should be 1 (THRE, FIFO empty)" severity failure;
        -- Write 2 chars to keep FIFO non-empty (TX dequeues 1st char in 1 cycle)
        uart_write(0, 16#77#);
        uart_write(0, 16#88#);
        -- FIFO has 1 char (2nd), TX busy with 1st → thr_empty='0' → irq='0'
        assert irq4 = '0'
            report "Test 13: irq should be 0 after THR write" severity failure;
        -- Wait for both chars to TX (baud_div=1: 20 clks/char + margin)
        wait for CLK_PERIOD * 50;
        assert irq4 = '1'
            report "Test 13: irq should be 1 after TX done (FIFO empty again)" severity failure;
        -- Disable THRE interrupt
        uart_write(1, 16#00#);

        report "=== ALL UART16550 TESTS PASSED ===";
        std.env.finish;
    end process;
end architecture;
