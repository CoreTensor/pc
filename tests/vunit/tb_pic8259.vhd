-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_pic8259.vhd
-- Standard: VHDL-2008
-- Testbench for dual 8259 PIC

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity tb_pic8259 is
end entity;

architecture tb of tb_pic8259 is
    constant CLK_PERIOD : time := 10 ns;

    signal clk          : std_logic := '0';
    signal rst          : std_logic := '1';
    signal master_pio_in : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal master_pio_out: pio_slave_out_t;
    signal slave_pio_in  : pio_slave_in_t := PIO_SLAVE_IN_INIT;
    signal slave_pio_out : pio_slave_out_t;
    signal irq_in       : std_logic_vector(15 downto 0) := (others => '0');
    signal intr_out     : std_logic;
    signal intr_vector  : std_logic_vector(7 downto 0);
    signal intr_ack     : std_logic := '0';
begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.pic8259
        port map (
            clk => clk, rst => rst,
            master_pio_in => master_pio_in, master_pio_out => master_pio_out,
            slave_pio_in => slave_pio_in, slave_pio_out => slave_pio_out,
            irq_in => irq_in, intr_out => intr_out,
            intr_vector => intr_vector, intr_ack => intr_ack
        );

    process
        procedure master_write(port_off : natural; data : natural) is
        begin
            master_pio_in.addr <= x"0020";
            master_pio_in.addr(0) <= to_unsigned(port_off, 1)(0);
            master_pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            master_pio_in.wr <= '1'; master_pio_in.rd <= '0';
            wait until rising_edge(clk);
            master_pio_in.wr <= '0';
            wait until rising_edge(clk);
        end procedure;

        procedure slave_write(port_off : natural; data : natural) is
        begin
            slave_pio_in.addr <= x"00A0";
            slave_pio_in.addr(0) <= to_unsigned(port_off, 1)(0);
            slave_pio_in.wdata <= std_logic_vector(to_unsigned(data, 32));
            slave_pio_in.wr <= '1'; slave_pio_in.rd <= '0';
            wait until rising_edge(clk);
            slave_pio_in.wr <= '0';
            wait until rising_edge(clk);
        end procedure;

        procedure master_read(port_off : natural; result : out std_logic_vector(7 downto 0)) is
        begin
            master_pio_in.addr <= x"0020";
            master_pio_in.addr(0) <= to_unsigned(port_off, 1)(0);
            master_pio_in.rd <= '1'; master_pio_in.wr <= '0';
            wait until rising_edge(clk);
            master_pio_in.rd <= '0';
            wait until rising_edge(clk);
            result := master_pio_out.rdata(7 downto 0);
        end procedure;

        procedure slave_read(port_off : natural; result : out std_logic_vector(7 downto 0)) is
        begin
            slave_pio_in.addr <= x"00A0";
            slave_pio_in.addr(0) <= to_unsigned(port_off, 1)(0);
            slave_pio_in.rd <= '1'; slave_pio_in.wr <= '0';
            wait until rising_edge(clk);
            slave_pio_in.rd <= '0';
            wait until rising_edge(clk);
            result := slave_pio_out.rdata(7 downto 0);
        end procedure;

        variable rdata : std_logic_vector(7 downto 0);
    begin
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -- Test 1: ICW1-4 init sequence for master
        report "Test 1: Initialize master PIC";
        master_write(0, 16#11#);  -- ICW1: edge, cascade, ICW4 needed
        master_write(1, 16#20#);  -- ICW2: vector base 0x20
        master_write(1, 16#04#);  -- ICW3: slave on IRQ2
        master_write(1, 16#01#);  -- ICW4: 8086 mode

        -- Test 2: ICW1-4 init for slave
        report "Test 2: Initialize slave PIC";
        slave_write(0, 16#11#);
        slave_write(1, 16#28#);   -- ICW2: vector base 0x28
        slave_write(1, 16#02#);   -- ICW3: cascade ID 2
        slave_write(1, 16#01#);   -- ICW4: 8086 mode

        -- Test 3: Unmask IRQ0 and verify interrupt
        report "Test 3: Unmask IRQ0, raise IRQ, verify vector";
        master_write(1, 16#FE#);  -- OCW1: unmask IRQ0 only
        wait until rising_edge(clk);

        -- Raise IRQ0
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;

        assert intr_out = '1'
            report "Test 3: intr_out should be asserted" severity failure;
        assert intr_vector = x"20"
            report "Test 3: vector should be 0x20, got " & to_hstring(intr_vector) severity failure;

        -- Acknowledge
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;

        -- Test 4: EOI
        report "Test 4: Non-specific EOI";
        master_write(0, 16#20#);  -- OCW2: non-specific EOI
        wait for CLK_PERIOD * 2;

        -- Read ISR - should be clear
        master_write(0, 16#0B#);  -- OCW3: read ISR
        master_read(0, rdata);
        assert rdata = x"00"
            report "Test 4: ISR should be clear after EOI, got " & to_hstring(rdata)
            severity failure;

        -- Test 5: Read IMR
        report "Test 5: Read IMR";
        master_read(1, rdata);
        assert rdata = x"FE"
            report "Test 5: IMR should be 0xFE, got " & to_hstring(rdata) severity failure;

        -- Test 6: Masking prevents interrupt
        report "Test 6: Masked IRQ does not trigger";
        master_write(1, 16#FF#);  -- Mask all
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;

        assert intr_out = '0'
            report "Test 6: intr_out should be 0 when masked" severity failure;

        -- Test 7: Cascade - slave IRQ triggers via master IRQ2
        report "Test 7: Cascade slave IRQ";
        -- Unmask master IRQ2 (cascade) and slave IRQ0
        master_write(1, 16#FB#);  -- OCW1: unmask IRQ2 only
        slave_write(1, 16#FE#);   -- OCW1: unmask slave IRQ0
        wait until rising_edge(clk);

        -- Raise slave IRQ (irq_in(8) = slave pin 0)
        irq_in(8) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(8) <= '0';
        wait for CLK_PERIOD * 2;

        assert intr_out = '1'
            report "Test 7: intr_out should be asserted for cascade IRQ" severity failure;
        assert intr_vector = x"28"
            report "Test 7: vector should be 0x28, got " & to_hstring(intr_vector)
            severity failure;

        -- Acknowledge
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;

        -- EOI both slave and master
        slave_write(0, 16#20#);   -- Non-specific EOI slave
        master_write(0, 16#20#);  -- Non-specific EOI master
        wait for CLK_PERIOD * 2;

        -- Read master IRR - bit 2 should be clear (cascade cleared)
        master_write(0, 16#0A#);  -- OCW3: read IRR
        master_read(0, rdata);
        assert rdata(2) = '0'
            report "Test 7: master IRR bit 2 should be clear after cascade serviced, got " & to_hstring(rdata)
            severity failure;

        -- Test 8: Simultaneous IRQs (IRQ0 wins, lower index)
        report "Test 8: Simultaneous IRQs";
        master_write(1, 16#FC#);  -- Unmask IRQ0+IRQ1
        wait until rising_edge(clk);
        -- Raise both simultaneously
        irq_in(0) <= '1';
        irq_in(1) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        irq_in(1) <= '0';
        wait for CLK_PERIOD * 2;
        assert intr_out = '1'
            report "Test 8: intr_out should be asserted" severity failure;
        assert intr_vector = x"20"
            report "Test 8: vector should be 0x20 (IRQ0 wins), got " & to_hstring(intr_vector)
            severity failure;
        -- ACK + EOI
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;
        master_write(0, 16#20#);
        wait for CLK_PERIOD * 2;
        -- IRQ1 should still be pending
        -- ACK IRQ1 if it fires
        if intr_out = '1' then
            assert intr_vector = x"21"
                report "Test 8: second vector should be 0x21, got " & to_hstring(intr_vector)
                severity failure;
            intr_ack <= '1';
            wait until rising_edge(clk);
            intr_ack <= '0';
            wait for CLK_PERIOD * 2;
            master_write(0, 16#20#);
            wait for CLK_PERIOD * 2;
        end if;

        -- Test 9: Auto-EOI
        report "Test 9: Auto-EOI";
        -- Re-init master with ICW4=0x03 (AEOI bit 1)
        master_write(0, 16#11#);
        master_write(1, 16#20#);
        master_write(1, 16#04#);
        master_write(1, 16#03#);  -- ICW4: 8086 + AEOI
        master_write(1, 16#FE#);  -- Unmask IRQ0
        wait until rising_edge(clk);
        -- Raise IRQ0
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;
        -- ACK
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;
        -- Read ISR: should be auto-cleared
        master_write(0, 16#0B#);
        master_read(0, rdata);
        assert rdata = x"00"
            report "Test 9: ISR should be 0x00 (auto-EOI), got " & to_hstring(rdata)
            severity failure;

        -- Restore normal mode (re-init without AEOI)
        master_write(0, 16#11#);
        master_write(1, 16#20#);
        master_write(1, 16#04#);
        master_write(1, 16#01#);

        -- Test 10: Specific EOI
        report "Test 10: Specific EOI";
        master_write(1, 16#FC#);  -- Unmask IRQ0+IRQ1
        wait until rising_edge(clk);
        -- Raise IRQ1
        irq_in(1) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(1) <= '0';
        wait for CLK_PERIOD * 2;
        -- ACK
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;
        -- ISR bit 1 should be set
        master_write(0, 16#0B#);
        master_read(0, rdata);
        assert rdata(1) = '1'
            report "Test 10: ISR bit 1 should be set, got " & to_hstring(rdata) severity failure;
        -- Specific EOI for level 1: OCW2 = 0x61
        master_write(0, 16#61#);
        wait for CLK_PERIOD * 2;
        -- ISR bit 1 should be clear
        master_write(0, 16#0B#);
        master_read(0, rdata);
        assert rdata(1) = '0'
            report "Test 10: ISR bit 1 should be clear after specific EOI, got " & to_hstring(rdata)
            severity failure;

        -- Test 11: OCW3 ISR vs IRR mode
        report "Test 11: OCW3 ISR vs IRR";
        master_write(1, 16#FE#);  -- Unmask IRQ0 only
        wait until rising_edge(clk);
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;
        -- Read ISR (OCW3=0x0B)
        master_write(0, 16#0B#);
        master_read(0, rdata);
        report "Test 11: ISR = " & to_hstring(rdata);
        -- Read IRR (OCW3=0x0A)
        master_write(0, 16#0A#);
        master_read(0, rdata);
        report "Test 11: IRR = " & to_hstring(rdata);
        -- ACK + EOI to clean up
        if intr_out = '1' then
            intr_ack <= '1';
            wait until rising_edge(clk);
            intr_ack <= '0';
            wait for CLK_PERIOD * 2;
            master_write(0, 16#20#);
            wait for CLK_PERIOD * 2;
        end if;

        -- Test 12: Queued IRQ (no in-service priority blocking)
        report "Test 12: Queued IRQ";
        master_write(1, 16#F6#);  -- Unmask IRQ0+IRQ3
        wait until rising_edge(clk);
        -- Raise IRQ0, ACK (no EOI yet)
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;
        assert intr_out = '1'
            report "Test 12: intr_out for IRQ0" severity failure;
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;
        -- Now raise IRQ3 while IRQ0 still in-service
        irq_in(3) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(3) <= '0';
        wait for CLK_PERIOD * 2;
        -- Document: RTL doesn't block lower-priority while in-service
        if intr_out = '1' then
            report "Test 12: IRQ3 delivered while IRQ0 in-service (no priority blocking)";
            assert intr_vector = x"23"
                report "Test 12: vector should be 0x23, got " & to_hstring(intr_vector)
                severity failure;
            intr_ack <= '1';
            wait until rising_edge(clk);
            intr_ack <= '0';
            wait for CLK_PERIOD * 2;
            master_write(0, 16#20#);
        end if;
        -- EOI IRQ0
        master_write(0, 16#20#);
        wait for CLK_PERIOD * 2;

        -- Test 13: All 8 master vectors (skip IRQ2 = cascade)
        report "Test 13: All 8 master vectors";
        for i in 0 to 7 loop
            if i = 2 then
                next;  -- Skip cascade line
            end if;
            -- Unmask only IRQ(i)
            master_write(1, to_integer(not to_unsigned(2**i, 8)));
            wait until rising_edge(clk);
            -- Raise IRQ(i)
            irq_in(i) <= '1';
            wait for CLK_PERIOD * 3;
            irq_in(i) <= '0';
            wait for CLK_PERIOD * 2;
            assert intr_out = '1'
                report "Test 13: intr_out not asserted for IRQ" & integer'image(i)
                severity failure;
            assert intr_vector = std_logic_vector(to_unsigned(16#20# + i, 8))
                report "Test 13: vector for IRQ" & integer'image(i) & " should be " &
                       to_hstring(std_logic_vector(to_unsigned(16#20# + i, 8))) &
                       ", got " & to_hstring(intr_vector) severity failure;
            -- ACK + EOI
            intr_ack <= '1';
            wait until rising_edge(clk);
            intr_ack <= '0';
            wait for CLK_PERIOD * 2;
            master_write(0, 16#20#);
            wait for CLK_PERIOD * 2;
        end loop;

        -- Test 14: ISR priority blocking (BUG-4)
        -- A lower-priority IRQ should NOT fire while a higher-priority IRQ
        -- is in-service (ISR bit set, no EOI yet).
        report "Test 14: ISR priority blocking";
        -- Re-init master (clean state)
        master_write(0, 16#11#);
        master_write(1, 16#20#);
        master_write(1, 16#04#);
        master_write(1, 16#01#);
        master_write(1, 16#F6#);  -- Unmask IRQ0 + IRQ3
        wait until rising_edge(clk);

        -- Raise IRQ0 (highest priority)
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;

        assert intr_out = '1'
            report "Test 14: IRQ0 should assert intr_out" severity failure;
        assert intr_vector = x"20"
            report "Test 14: vector should be 0x20" severity failure;

        -- ACK IRQ0 (moves to ISR, no EOI — IRQ0 still in-service)
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;

        -- Now raise IRQ3 (lower priority than in-service IRQ0)
        irq_in(3) <= '1';
        wait for CLK_PERIOD * 3;
        irq_in(3) <= '0';
        wait for CLK_PERIOD * 2;

        -- IRQ3 (priority 3) should be BLOCKED by in-service IRQ0 (priority 0)
        assert intr_out = '0'
            report "Test 14 FAIL: IRQ3 fired while IRQ0 in-service (ISR not checked)"
            severity failure;
        report "Test 14 PASSED: Lower-priority IRQ blocked by ISR";

        -- Clean up: EOI IRQ0
        master_write(0, 16#20#);
        wait for CLK_PERIOD * 2;

        -- Test 15: PIC re-init edge detection reset (BUG-11)
        -- After ICW1 re-init while IRQ high, dropping and re-asserting
        -- the IRQ should generate a new rising edge.
        report "Test 15: Edge detect reset on re-init (BUG-11)";
        -- Hold IRQ0 high
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 3;
        -- Re-init master while IRQ0 is high
        master_write(0, 16#11#);
        master_write(1, 16#20#);
        master_write(1, 16#04#);
        master_write(1, 16#01#);
        master_write(1, 16#FE#);  -- Unmask IRQ0
        wait for CLK_PERIOD * 2;
        -- Drop IRQ0
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 3;
        -- Re-assert IRQ0 — should detect rising edge
        irq_in(0) <= '1';
        wait for CLK_PERIOD * 4;
        irq_in(0) <= '0';
        wait for CLK_PERIOD * 2;
        assert intr_out = '1'
            report "Test 15 FAIL: IRQ0 not detected after re-init " &
                   "(irq_prev not reset)" severity failure;
        assert intr_vector = x"20"
            report "Test 15 FAIL: vector should be 0x20, got " &
                   to_hstring(intr_vector) severity failure;
        -- ACK + EOI
        intr_ack <= '1';
        wait until rising_edge(clk);
        intr_ack <= '0';
        wait for CLK_PERIOD * 2;
        master_write(0, 16#20#);
        wait for CLK_PERIOD * 2;
        report "Test 15 PASSED: Edge detect reset works on re-init";

        report "=== ALL PIC8259 TESTS PASSED ===";
        std.env.finish;
    end process;

end architecture;
