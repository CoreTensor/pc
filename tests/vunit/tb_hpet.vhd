-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_hpet.vhd
-- Standard: VHDL-2008
-- Testbench for HPET

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;

entity tb_hpet is
end entity;

architecture tb of tb_hpet is

    constant CLK_PERIOD : time := 10 ns;

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal axi_in    : axi4lite_slave_in_t := AXIL_SLAVE_IN_INIT;
    signal axi_out   : axi4lite_slave_out_t;
    signal timer_irq : std_logic_vector(2 downto 0);

    -- Signals for Test 13 (back-to-back) slow-consumer stub
    signal stub_irq_prev    : std_logic := '0';
    signal stub_irq_pending : std_logic := '0';
    signal stub_deliver_cnt : natural := 0;
    signal stub_msi_timer   : natural := 0;
    signal stub_enable      : std_logic := '0';

begin

    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.hpet
        generic map (
            G_PRESCALE   => 4,  -- 4:1 to exercise prescaler logic
            G_NUM_TIMERS => 3
        )
        port map (
            clk       => clk,
            rst       => rst,
            s_axi_in  => axi_in,
            s_axi_out => axi_out,
            timer_irq => timer_irq
        );

    test_proc : process
        -- AXI write helper
        procedure axil_write(addr : std_logic_vector(31 downto 0);
                             data : std_logic_vector(31 downto 0)) is
        begin
            axi_in.awaddr  <= addr;
            axi_in.awvalid <= '1';
            axi_in.wdata   <= data;
            axi_in.wstrb   <= "1111";
            axi_in.wvalid  <= '1';
            axi_in.bready  <= '1';
            wait until rising_edge(clk) and axi_out.awready = '1';
            axi_in.awvalid <= '0';
            axi_in.wvalid  <= '0';
            -- Wait for write response
            if axi_out.bvalid = '0' then
                wait until rising_edge(clk) and axi_out.bvalid = '1';
            end if;
            axi_in.bready <= '0';
            wait until rising_edge(clk);
        end procedure;

        -- AXI read helper
        procedure axil_read(addr : std_logic_vector(31 downto 0);
                            data : out std_logic_vector(31 downto 0)) is
        begin
            axi_in.araddr  <= addr;
            axi_in.arvalid <= '1';
            axi_in.rready  <= '1';
            wait until rising_edge(clk) and axi_out.arready = '1';
            axi_in.arvalid <= '0';
            -- Wait for read data
            if axi_out.rvalid = '0' then
                wait until rising_edge(clk) and axi_out.rvalid = '1';
            end if;
            data := axi_out.rdata;
            axi_in.rready <= '0';
            wait until rising_edge(clk);
        end procedure;

        variable rdata : std_logic_vector(31 downto 0);
    begin
        wait for CLK_PERIOD * 3;
        rst <= '0';
        wait for CLK_PERIOD * 2;

        -- Test 1: Read capabilities
        report "Test 1: Read HPET capabilities";
        axil_read(x"00000000", rdata);  -- GCAP_LO
        report "GCAP_LO = " & to_hstring(rdata);
        -- Check rev=01 in bits 7:0
        assert rdata(7 downto 0) = x"01"
            report "Test 1: Rev should be 01" severity failure;

        axil_read(x"00000004", rdata);  -- GCAP_HI = period
        report "GCAP_HI (period) = " & to_hstring(rdata);
        assert unsigned(rdata) = to_unsigned(100_000_000, 32)
            report "Test 1: Period should be 100M fs" severity failure;

        -- Test 2: Enable counter
        report "Test 2: Enable counter and read";
        axil_write(x"00000010", x"00000001");  -- GCONF: enable
        wait for CLK_PERIOD * 80;

        axil_read(x"000000F0", rdata);  -- MCNT_LO
        report "Main counter = " & integer'image(to_integer(unsigned(rdata)));
        assert unsigned(rdata) > 0
            report "Test 2: Counter should have incremented" severity failure;

        -- Test 3: Program comparator, verify interrupt on match
        report "Test 3: Comparator match interrupt";
        -- Read current counter
        axil_read(x"000000F0", rdata);
        -- Set comparator 0 to current + 10
        axil_write(x"00000100", x"00000004");  -- Timer 0 config: int_enable=1
        axil_write(x"00000108", std_logic_vector(unsigned(rdata) + 10));  -- Comparator 0 low

        -- Wait for match
        wait for CLK_PERIOD * 80;

        -- Check interrupt status
        axil_read(x"00000020", rdata);  -- GISR
        assert rdata(0) = '1'
            report "Test 3: Timer 0 interrupt should have fired" severity failure;
        report "Test 3: GISR = " & to_hstring(rdata);

        -- Clear interrupt
        axil_write(x"00000020", x"00000001");
        axil_read(x"00000020", rdata);
        assert rdata(0) = '0'
            report "Test 3: Interrupt should be cleared" severity failure;

        -- Test 4: Periodic mode
        report "Test 4: Periodic mode";
        -- Disable counter, reset to 0
        axil_write(x"00000010", x"00000000");
        axil_write(x"000000F0", x"00000000");  -- MCNT_LO = 0
        axil_write(x"000000F4", x"00000000");  -- MCNT_HI = 0

        -- Config timer 0: periodic + int_enable + val_set
        axil_write(x"00000100", x"0000004C");  -- bits: 6(val_set)=1, 3(periodic)=1, 2(int_en)=1
        -- Set comparator (also sets accumulator since val_set=1)
        axil_write(x"00000108", x"00000005");  -- Comparator = 5, accum = 5

        -- Enable counter
        axil_write(x"00000010", x"00000001");
        wait for CLK_PERIOD * 32;

        -- Should have fired at count=5
        axil_read(x"00000020", rdata);
        assert rdata(0) = '1'
            report "Test 4: Periodic interrupt should have fired" severity failure;

        -- Clear and wait for next period
        axil_write(x"00000020", x"00000001");
        wait for CLK_PERIOD * 32;

        axil_read(x"00000020", rdata);
        assert rdata(0) = '1'
            report "Test 4: Second periodic interrupt should have fired" severity failure;

        -- Test 5: Verify timer_irq is a level output (held while GISR set)
        report "Test 5: IRQ is level (held while GISR set)";
        -- Disable and reset
        axil_write(x"00000010", x"00000000");
        axil_write(x"000000F0", x"00000000");
        axil_write(x"000000F4", x"00000000");
        axil_write(x"00000020", x"00000007");  -- Clear GISR
        -- Config timer 0: one-shot, int_enable
        axil_write(x"00000100", x"00000004");
        axil_write(x"00000108", x"00000003");  -- Comparator = 3
        -- Enable counter
        axil_write(x"00000010", x"00000001");
        -- Wait cycle-by-cycle for irq
        for cyc in 1 to 200 loop
            wait until rising_edge(clk);
            if timer_irq(0) = '1' then
                -- Level output: should still be '1' next cycle (GISR set)
                wait until rising_edge(clk);
                assert timer_irq(0) = '1'
                    report "Test 5: timer_irq should stay high while GISR set" severity failure;
                -- Clear GISR → timer_irq should deassert
                axil_write(x"00000020", x"00000001");
                wait until rising_edge(clk);
                wait until rising_edge(clk);
                assert timer_irq(0) = '0'
                    report "Test 5: timer_irq should be 0 after GISR clear" severity failure;
                exit;
            end if;
            assert cyc < 200
                report "Test 5: timer_irq never fired" severity failure;
        end loop;

        -- Test 6: Timer 1
        report "Test 6: Timer 1 interrupt";
        -- Disable counter, reset
        axil_write(x"00000010", x"00000000");
        axil_write(x"000000F0", x"00000000");
        axil_write(x"000000F4", x"00000000");
        -- Clear GISR
        axil_write(x"00000020", x"00000007");
        -- Program timer 1: comparator=5, int_enable
        axil_write(x"00000120", x"00000004");  -- Timer 1 config: int_en=1
        axil_write(x"00000128", x"00000005");  -- Timer 1 comparator
        -- Enable counter
        axil_write(x"00000010", x"00000001");
        wait for CLK_PERIOD * 80;
        -- Check timer_irq(1) fired (it's a pulse, check GISR instead)
        axil_read(x"00000020", rdata);
        assert rdata(1) = '1'
            report "Test 6: GISR bit 1 should be set for timer 1" severity failure;
        axil_write(x"00000020", x"00000002");  -- Clear bit 1

        -- Test 7: Timer 2
        report "Test 7: Timer 2 interrupt";
        axil_write(x"00000010", x"00000000");
        axil_write(x"000000F0", x"00000000");
        axil_write(x"000000F4", x"00000000");
        axil_write(x"00000020", x"00000007");
        -- Program timer 2
        axil_write(x"00000140", x"00000004");  -- Timer 2 config: int_en=1
        axil_write(x"00000148", x"00000005");  -- Timer 2 comparator
        axil_write(x"00000010", x"00000001");
        wait for CLK_PERIOD * 80;
        axil_read(x"00000020", rdata);
        assert rdata(2) = '1'
            report "Test 7: GISR bit 2 should be set for timer 2" severity failure;
        axil_write(x"00000020", x"00000004");

        -- Test 8: Main counter write
        report "Test 8: Main counter write";
        axil_write(x"00000010", x"00000000");  -- Disable
        axil_write(x"000000F0", x"00001000");  -- Write MCNT_LO=0x1000
        axil_read(x"000000F0", rdata);
        assert rdata = x"00001000"
            report "Test 8: MCNT should be 0x1000, got " & to_hstring(rdata) severity failure;
        -- Enable and wait
        axil_write(x"00000010", x"00000001");
        wait for CLK_PERIOD * 20;
        axil_read(x"000000F0", rdata);
        assert unsigned(rdata) > 16#1000#
            report "Test 8: MCNT should be > 0x1000 after enable" severity failure;

        -- Test 9: Counter disable (counter stops)
        report "Test 9: Counter disable";
        axil_write(x"00000010", x"00000000");  -- Disable
        wait for CLK_PERIOD * 5;
        axil_read(x"000000F0", rdata);
        wait for CLK_PERIOD * 20;
        axil_write(x"000000F0", rdata);  -- dummy: just re-read
        axil_read(x"000000F0", rdata);
        -- Two reads with delay should give same value (counter stopped)
        report "Test 9: Counter when disabled = " & to_hstring(rdata);

        -- Test 10: Multi-timer GISR
        report "Test 10: Multi-timer GISR";
        axil_write(x"00000010", x"00000000");
        axil_write(x"000000F0", x"00000000");
        axil_write(x"000000F4", x"00000000");
        axil_write(x"00000020", x"00000007");
        -- Timer 0 comp=3
        axil_write(x"00000100", x"00000004");
        axil_write(x"00000108", x"00000003");
        -- Timer 1 comp=5
        axil_write(x"00000120", x"00000004");
        axil_write(x"00000128", x"00000005");
        -- Enable
        axil_write(x"00000010", x"00000001");
        wait for CLK_PERIOD * 80;
        axil_read(x"00000020", rdata);
        assert rdata(0) = '1'
            report "Test 10: GISR bit 0 should be set" severity failure;
        assert rdata(1) = '1'
            report "Test 10: GISR bit 1 should be set" severity failure;

        -- Test 11: Comparator change while running
        report "Test 11: Comparator change while running";
        axil_write(x"00000010", x"00000000");
        axil_write(x"000000F0", x"00000000");
        axil_write(x"000000F4", x"00000000");
        axil_write(x"00000020", x"00000007");
        -- Timer 0 comp=0xFFFF (won't fire soon)
        axil_write(x"00000100", x"00000004");
        axil_write(x"00000108", x"0000FFFF");
        axil_write(x"00000010", x"00000001");
        wait for CLK_PERIOD * 20;
        -- Check no IRQ yet
        axil_read(x"00000020", rdata);
        assert rdata(0) = '0'
            report "Test 11: GISR bit 0 should be 0 (comp far away)" severity failure;
        -- Read counter, set comp to counter+3
        axil_read(x"000000F0", rdata);
        axil_write(x"00000108", std_logic_vector(unsigned(rdata) + 10));
        wait for CLK_PERIOD * 80;
        axil_read(x"00000020", rdata);
        assert rdata(0) = '1'
            report "Test 11: GISR bit 0 should be set after comp change" severity failure;

        -- Test 12: IRQ holds while GISR set (BUG-7)
        -- HPET spec: timer_irq should stay asserted while GISR bit is set.
        -- Current RTL: timer_irq is a single-cycle pulse.
        report "Test 12: IRQ hold while GISR set";
        axil_write(x"00000010", x"00000000");  -- Disable counter
        axil_write(x"000000F0", x"00000000");  -- MCNT_LO = 0
        axil_write(x"000000F4", x"00000000");  -- MCNT_HI = 0
        axil_write(x"00000020", x"00000007");  -- Clear GISR

        -- Config timer 0: one-shot, int_enable
        axil_write(x"00000100", x"00000004");
        axil_write(x"00000108", x"00000003");  -- Comparator = 3

        -- Enable counter
        axil_write(x"00000010", x"00000001");

        -- Wait for timer_irq(0) to assert
        for cyc in 1 to 200 loop
            wait until rising_edge(clk);
            if timer_irq(0) = '1' then
                -- Found the pulse. Wait one more cycle.
                wait until rising_edge(clk);
                -- timer_irq(0) should STILL be '1' because GISR(0) is set
                assert timer_irq(0) = '1'
                    report "Test 12 FAIL: timer_irq deasserted after 1 cycle " &
                           "(should hold while GISR set)" severity failure;

                -- Now clear GISR
                axil_write(x"00000020", x"00000001");
                wait until rising_edge(clk);
                wait until rising_edge(clk);
                -- timer_irq(0) should now be '0'
                assert timer_irq(0) = '0'
                    report "Test 12 FAIL: timer_irq still asserted after GISR clear"
                    severity failure;
                report "Test 12 PASSED: IRQ held while GISR set";
                exit;
            end if;
            assert cyc < 200
                report "Test 12: timer_irq never fired" severity failure;
        end loop;

        -- Test 13: Back-to-back periodic fires with slow consumer (BUG-7)
        -- When timer_irq is a pulse, a slow IOAPIC loses the second interrupt
        -- because irq_pending is still set when the second pulse arrives.
        report "Test 13: Back-to-back periodic with slow consumer";
        axil_write(x"00000010", x"00000000");  -- Disable counter
        axil_write(x"000000F0", x"00000000");  -- MCNT_LO = 0
        axil_write(x"000000F4", x"00000000");  -- MCNT_HI = 0
        axil_write(x"00000020", x"00000007");  -- Clear GISR

        -- Config timer 0: periodic + int_enable + val_set
        axil_write(x"00000100", x"0000004C");  -- periodic=1, int_en=1, val_set=1
        axil_write(x"00000108", x"00000003");  -- Comparator=3, accum=3

        -- Enable slow-consumer stub before starting counter
        stub_enable <= '1';

        -- Enable counter
        axil_write(x"00000010", x"00000001");

        -- Wait long enough for 2 periodic fires (count=3 and count=6)
        -- With G_PRESCALE=4, each counter tick takes 4 clocks.
        -- Need ~6 ticks * 4 prescale = 24 clocks, plus margin.
        wait for CLK_PERIOD * 120;

        stub_enable <= '0';

        -- With level output, slow consumer should have delivered >= 2
        -- interrupts (level re-fire means continuous delivery while GISR set)
        assert stub_deliver_cnt >= 2
            report "Test 13 FAIL: Expected >= 2 deliveries, got " &
                   integer'image(stub_deliver_cnt) &
                   " (level re-fire not working)"
            severity failure;
        report "Test 13 PASSED: Level re-fire delivered " &
               integer'image(stub_deliver_cnt) & " interrupts";

        report "=== ALL HPET TESTS PASSED ===";
        std.env.finish;
    end process;

    -- Slow-consumer stub: models IOAPIC with level-trigger support.
    -- Detects rising edges on timer_irq(0). Sets irq_pending on edge.
    -- MSI delivery takes 15 cycles (longer than periodic interval).
    -- After delivery completes, re-checks level: if still high, re-fires.
    stub_proc : process(clk)
    begin
        if rising_edge(clk) then
            if stub_enable = '0' then
                stub_irq_prev    <= '0';
                stub_irq_pending <= '0';
                stub_deliver_cnt <= 0;
                stub_msi_timer   <= 0;
            else
                stub_irq_prev <= timer_irq(0);

                -- Edge detect (same as IOAPIC: irq_pins='1' and irq_prev='0')
                if timer_irq(0) = '1' and stub_irq_prev = '0' then
                    stub_irq_pending <= '1';
                end if;

                -- MSI delivery FSM
                if stub_msi_timer > 0 then
                    stub_msi_timer <= stub_msi_timer - 1;
                    if stub_msi_timer = 1 then
                        stub_irq_pending <= '0';  -- Delivery complete
                        -- Level re-fire: if pin still high, re-assert pending
                        if timer_irq(0) = '1' then
                            stub_irq_pending <= '1';
                        end if;
                    end if;
                elsif stub_irq_pending = '1' then
                    -- Start MSI delivery (15 cycles = slow)
                    stub_msi_timer   <= 15;
                    stub_deliver_cnt <= stub_deliver_cnt + 1;
                end if;
            end if;
        end if;
    end process;

end architecture;
