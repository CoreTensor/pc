-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_ioapic.vhd
-- Standard: VHDL-2008
-- Testbench for I/O APIC

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;

entity tb_ioapic is
end entity;

architecture tb of tb_ioapic is
    constant CLK_PERIOD : time := 10 ns;

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal s_axi_in  : axi4lite_slave_in_t := AXIL_SLAVE_IN_INIT;
    signal s_axi_out : axi4lite_slave_out_t;
    signal irq_pins  : std_logic_vector(23 downto 0) := (others => '0');
    signal m_axi_out : axi4lite_master_out_t;
    signal m_axi_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.ioapic
        port map (
            clk => clk, rst => rst,
            s_axi_in => s_axi_in, s_axi_out => s_axi_out,
            irq_pins => irq_pins,
            m_axi_out => m_axi_out, m_axi_in => m_axi_in
        );

    -- Stub MSI target (always accepts writes, proper AXI-Lite handshake)
    m_axi_in.awready <= m_axi_out.awvalid;
    m_axi_in.wready  <= m_axi_out.wvalid;
    process(clk)
    begin
        if rising_edge(clk) then
            if m_axi_in.bvalid = '1' and m_axi_out.bready = '1' then
                m_axi_in.bvalid <= '0';
            elsif m_axi_out.awvalid = '1' and m_axi_out.wvalid = '1' then
                m_axi_in.bvalid <= '1';
                m_axi_in.bresp  <= "00";
            end if;
        end if;
    end process;

    process
        procedure axil_write(addr, data : std_logic_vector(31 downto 0)) is
        begin
            s_axi_in.awaddr <= addr; s_axi_in.awvalid <= '1';
            s_axi_in.wdata <= data; s_axi_in.wstrb <= "1111"; s_axi_in.wvalid <= '1';
            s_axi_in.bready <= '1';
            wait until rising_edge(clk) and s_axi_out.awready = '1';
            s_axi_in.awvalid <= '0'; s_axi_in.wvalid <= '0';
            if s_axi_out.bvalid = '0' then
                wait until rising_edge(clk) and s_axi_out.bvalid = '1';
            end if;
            s_axi_in.bready <= '0';
            wait until rising_edge(clk);
        end procedure;

        procedure axil_read(addr : std_logic_vector(31 downto 0);
                            data : out std_logic_vector(31 downto 0)) is
        begin
            s_axi_in.araddr <= addr; s_axi_in.arvalid <= '1'; s_axi_in.rready <= '1';
            wait until rising_edge(clk) and s_axi_out.arready = '1';
            s_axi_in.arvalid <= '0';
            if s_axi_out.rvalid = '0' then
                wait until rising_edge(clk) and s_axi_out.rvalid = '1';
            end if;
            data := s_axi_out.rdata;
            s_axi_in.rready <= '0';
            wait until rising_edge(clk);
        end procedure;

        variable rdata : std_logic_vector(31 downto 0);
    begin
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -- Test 1: Read ID
        report "Test 1: Read IOAPIC ID";
        axil_write(x"00000000", x"00000000");  -- IOREGSEL = 0
        axil_read(x"00000010", rdata);          -- IOWIN
        report "IOAPIC ID reg = " & to_hstring(rdata);

        -- Test 2: Read version
        report "Test 2: Read version";
        axil_write(x"00000000", x"00000001");  -- IOREGSEL = 1
        axil_read(x"00000010", rdata);
        assert rdata(7 downto 0) = x"11"
            report "Test 2: Version should be 0x11" severity failure;
        assert rdata(23 downto 16) = x"17"
            report "Test 2: Max redir should be 23" severity failure;

        -- Test 3: Write redirection entry for pin 0 (unmask, vector 0x30, dest APIC 0)
        report "Test 3: Program redirection entry pin 0";
        axil_write(x"00000000", x"00000010");  -- IOREGSEL = 0x10 (pin 0 low)
        axil_write(x"00000010", x"00000030");  -- Vector=0x30, unmasked
        axil_write(x"00000000", x"00000011");  -- IOREGSEL = 0x11 (pin 0 high)
        axil_write(x"00000010", x"00000000");  -- Dest APIC 0

        -- Verify readback
        axil_write(x"00000000", x"00000010");
        axil_read(x"00000010", rdata);
        assert rdata(7 downto 0) = x"30"
            report "Test 3: Vector should be 0x30" severity failure;
        assert rdata(16) = '0'
            report "Test 3: Should be unmasked" severity failure;

        -- Test 4: Assert pin, verify MSI address and data
        report "Test 4: Pin assertion triggers MSI with correct addr/data";
        irq_pins(0) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        irq_pins(0) <= '0';

        -- Check MSI address (dest APIC 0 → 0xFEE00000)
        assert m_axi_out.awaddr = x"FEE00000"
            report "Test 4: MSI addr should be FEE00000, got " & to_hstring(m_axi_out.awaddr)
            severity failure;
        -- Check MSI data (vector 0x30)
        assert m_axi_out.wdata(7 downto 0) = x"30"
            report "Test 4: MSI data vector should be 0x30, got " & to_hstring(m_axi_out.wdata(7 downto 0))
            severity failure;

        -- Wait for MSI to complete
        wait for CLK_PERIOD * 20;

        -- Test 5: Pin 1 different vector
        report "Test 5: Pin 1 different vector";
        axil_write(x"00000000", x"00000012");  -- IOREGSEL = 0x12 (pin 1 low)
        axil_write(x"00000010", x"00000040");  -- Vector=0x40, unmasked
        axil_write(x"00000000", x"00000013");  -- IOREGSEL = 0x13 (pin 1 high)
        axil_write(x"00000010", x"00000000");  -- Dest APIC 0
        -- Assert pin 1
        irq_pins(1) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        irq_pins(1) <= '0';
        assert m_axi_out.wdata(7 downto 0) = x"40"
            report "Test 5: MSI data vector should be 0x40, got " & to_hstring(m_axi_out.wdata(7 downto 0))
            severity failure;
        wait for CLK_PERIOD * 20;

        -- Test 6: Masked pin (no MSI)
        report "Test 6: Masked pin";
        -- Program pin 0 with mask bit 16=1
        axil_write(x"00000000", x"00000010");  -- Pin 0 low
        axil_write(x"00000010", x"00010030");  -- Vector=0x30, MASKED (bit 16)
        -- Assert pin 0
        irq_pins(0) <= '1';
        wait for CLK_PERIOD * 10;
        -- Should NOT see MSI
        assert m_axi_out.awvalid = '0'
            report "Test 6: awvalid should be 0 for masked pin" severity failure;
        irq_pins(0) <= '0';
        wait for CLK_PERIOD * 5;
        -- Restore pin 0 unmasked
        axil_write(x"00000000", x"00000010");
        axil_write(x"00000010", x"00000030");

        -- Test 7: Redir HI dest field
        report "Test 7: Redir HI dest field";
        axil_write(x"00000000", x"00000011");  -- Pin 0 high
        axil_write(x"00000010", x"0F000000");  -- Dest=0x0F
        -- Assert pin 0
        irq_pins(0) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        irq_pins(0) <= '0';
        assert m_axi_out.awaddr = x"FEE00F00"
            report "Test 7: MSI addr should be FEE00F00, got " & to_hstring(m_axi_out.awaddr)
            severity failure;
        wait for CLK_PERIOD * 20;
        -- Restore dest to 0
        axil_write(x"00000000", x"00000011");
        axil_write(x"00000010", x"00000000");

        -- Test 8: Sequential multi-pin delivery
        report "Test 8: Sequential multi-pin";
        -- Pin 0 already programmed (vector=0x30)
        -- Pin 1 already programmed (vector=0x40)
        -- Trigger pin 0
        irq_pins(0) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        irq_pins(0) <= '0';
        assert m_axi_out.wdata(7 downto 0) = x"30"
            report "Test 8: First MSI should be vector 0x30" severity failure;
        wait for CLK_PERIOD * 20;
        -- Trigger pin 1
        irq_pins(1) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        irq_pins(1) <= '0';
        assert m_axi_out.wdata(7 downto 0) = x"40"
            report "Test 8: Second MSI should be vector 0x40" severity failure;
        wait for CLK_PERIOD * 20;

        -- Test 9: Arb register (returns 0)
        report "Test 9: Arb register";
        axil_write(x"00000000", x"00000002");  -- IOREGSEL = 2 (arb)
        axil_read(x"00000010", rdata);
        assert rdata = x"00000000"
            report "Test 9: Arb reg should be 0, got " & to_hstring(rdata) severity failure;

        -- Test 10: No double-fire (edge-triggered)
        report "Test 10: No double-fire";
        -- Pin 0 unmasked, vector 0x30
        irq_pins(0) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        -- Keep pin high
        wait for CLK_PERIOD * 20;
        -- Should NOT see second MSI while pin stays high
        assert m_axi_out.awvalid = '0'
            report "Test 10: No second MSI while pin held high" severity failure;
        -- Deassert and reassert
        irq_pins(0) <= '0';
        wait for CLK_PERIOD * 5;
        irq_pins(0) <= '1';
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        irq_pins(0) <= '0';
        assert m_axi_out.wdata(7 downto 0) = x"30"
            report "Test 10: Second MSI after re-edge should be vector 0x30" severity failure;
        wait for CLK_PERIOD * 20;

        -- Test 11: Level-trigger mode re-fire (STUB-1)
        -- When redir entry is programmed for level-trigger (bit 15=1),
        -- IOAPIC should re-fire MSI as long as pin stays asserted.
        report "Test 11: Level-trigger re-fire";

        -- First ensure clean state: deassert all pins, wait for completion
        irq_pins <= (others => '0');
        wait for CLK_PERIOD * 20;

        -- Program pin 0: vector=0x30, trigger=1 (level), unmasked
        -- Bit 15 = trigger mode (1=level), bits 7:0 = vector
        axil_write(x"00000000", x"00000010");  -- IOREGSEL = 0x10 (pin 0 low)
        axil_write(x"00000010", x"00008030");  -- Vector=0x30, level-trigger, unmasked
        axil_write(x"00000000", x"00000011");  -- IOREGSEL = 0x11 (pin 0 high)
        axil_write(x"00000010", x"00000000");  -- Dest APIC 0

        -- Assert pin 0 (level high)
        irq_pins(0) <= '1';

        -- Wait for first MSI delivery
        wait until rising_edge(clk) and m_axi_out.awvalid = '1';
        assert m_axi_out.wdata(7 downto 0) = x"30"
            report "Test 11: First MSI vector should be 0x30" severity failure;

        -- Wait for MSI to complete
        wait for CLK_PERIOD * 30;

        -- Pin 0 is STILL high. In level-trigger mode, IOAPIC should
        -- re-fire because the level condition is still active.
        -- Wait for second MSI to appear.
        for cyc in 1 to 50 loop
            wait until rising_edge(clk);
            if m_axi_out.awvalid = '1' then
                assert m_axi_out.wdata(7 downto 0) = x"30"
                    report "Test 11: Re-fire MSI vector should be 0x30" severity failure;
                report "Test 11 PASSED: Level-trigger re-fire occurred";
                irq_pins(0) <= '0';
                wait for CLK_PERIOD * 20;
                exit;
            end if;
            if cyc = 50 then
                assert false
                    report "Test 11 FAIL: No level-trigger re-fire (edge detection only)"
                    severity failure;
            end if;
        end loop;

        irq_pins(0) <= '0';
        wait for CLK_PERIOD * 20;

        report "=== ALL IOAPIC TESTS PASSED ===";
        std.env.finish;
    end process;

end architecture;
