-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: tb_legacy_bridge.vhd
-- Standard: VHDL-2008
-- Integration testbench for legacy_bridge.vhd
-- Tests PIO reads/writes, IRQ wiring, and AXI-Lite MMIO stubs.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.io_port_pkg.all;

entity tb_legacy_bridge is
end entity tb_legacy_bridge;

architecture tb of tb_legacy_bridge is

    constant CLK_PERIOD : time := 10 ns;

    signal clk : std_logic := '0';
    signal rst : std_logic := '1';

    -- PIO bus
    signal pio_addr  : std_logic_vector(15 downto 0) := (others => '0');
    signal pio_wdata : std_logic_vector(31 downto 0) := (others => '0');
    signal pio_rdata : std_logic_vector(31 downto 0);
    signal pio_rd    : std_logic := '0';
    signal pio_wr    : std_logic := '0';
    signal pio_ready : std_logic;

    -- IOAPIC AXI-Lite slave
    signal ioapic_axi_in  : axi4lite_slave_in_t  := AXIL_SLAVE_IN_INIT;
    signal ioapic_axi_out : axi4lite_slave_out_t;

    -- HPET AXI-Lite slave
    signal hpet_axi_in  : axi4lite_slave_in_t  := AXIL_SLAVE_IN_INIT;
    signal hpet_axi_out : axi4lite_slave_out_t;

    -- IOAPIC MSI master
    signal msi_axi_out : axi4lite_master_out_t;
    signal msi_axi_in  : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- PIC
    signal pic_intr   : std_logic;
    signal pic_vector : std_logic_vector(7 downto 0);
    signal pic_ack    : std_logic := '0';

    -- UART
    signal uart_tx : std_logic;
    signal uart_rx : std_logic := '1';

begin

    clk <= not clk after CLK_PERIOD / 2;

    -- Stub MSI slave: always accept writes immediately
    msi_axi_in.awready <= '1';
    msi_axi_in.wready  <= '1';
    msi_axi_in.bvalid  <= '1';
    msi_axi_in.bresp   <= AXIL_RESP_OKAY;
    msi_axi_in.arready <= '1';
    msi_axi_in.rdata   <= (others => '0');
    msi_axi_in.rresp   <= AXIL_RESP_OKAY;
    msi_axi_in.rvalid  <= '0';

    dut : entity work.legacy_bridge
        port map (
            clk   => clk,
            rst   => rst,
            pio_addr     => pio_addr,
            pio_wdata    => pio_wdata,
            pio_rdata    => pio_rdata,
            pio_rd       => pio_rd,
            pio_wr       => pio_wr,
            pio_ready    => pio_ready,
            ioapic_axi_in  => ioapic_axi_in,
            ioapic_axi_out => ioapic_axi_out,
            hpet_axi_in  => hpet_axi_in,
            hpet_axi_out => hpet_axi_out,
            msi_axi_out => msi_axi_out,
            msi_axi_in  => msi_axi_in,
            pic_intr    => pic_intr,
            pic_vector  => pic_vector,
            pic_ack     => pic_ack,
            uart_tx     => uart_tx,
            uart_rx     => uart_rx
        );

    test_proc : process
        -- PIO helper: read
        procedure pio_read(
            addr     : std_logic_vector(15 downto 0);
            expected : std_logic_vector(31 downto 0);
            msg      : string
        ) is
        begin
            pio_addr <= addr;
            pio_rd   <= '1';
            pio_wr   <= '0';
            wait for CLK_PERIOD;
            assert pio_ready = '1'
                report msg & ": ready not asserted" severity failure;
            assert pio_rdata = expected
                report msg & ": expected " & to_hstring(expected) &
                       " got " & to_hstring(pio_rdata) severity failure;
            pio_rd <= '0';
            wait for CLK_PERIOD;
        end procedure;

        -- PIO helper: write
        procedure pio_write(
            addr : std_logic_vector(15 downto 0);
            data : std_logic_vector(31 downto 0);
            msg  : string
        ) is
        begin
            pio_addr  <= addr;
            pio_wdata <= data;
            pio_wr    <= '1';
            pio_rd    <= '0';
            wait for CLK_PERIOD;
            assert pio_ready = '1'
                report msg & ": ready not asserted" severity failure;
            pio_wr <= '0';
            wait for CLK_PERIOD;
        end procedure;

        -- AXI-Lite write to IOAPIC
        procedure ioapic_write(addr : std_logic_vector(31 downto 0);
                               data : std_logic_vector(31 downto 0)) is
        begin
            ioapic_axi_in.awaddr  <= addr;
            ioapic_axi_in.awvalid <= '1';
            ioapic_axi_in.wdata   <= data;
            ioapic_axi_in.wstrb   <= "1111";
            ioapic_axi_in.wvalid  <= '1';
            ioapic_axi_in.bready  <= '1';
            wait until rising_edge(clk) and ioapic_axi_out.awready = '1';
            ioapic_axi_in.awvalid <= '0';
            ioapic_axi_in.wvalid  <= '0';
            if ioapic_axi_out.bvalid = '0' then
                wait until rising_edge(clk) and ioapic_axi_out.bvalid = '1';
            end if;
            ioapic_axi_in.bready <= '0';
            wait until rising_edge(clk);
        end procedure;

        -- AXI-Lite write to HPET
        procedure hpet_write(addr : std_logic_vector(31 downto 0);
                             data : std_logic_vector(31 downto 0)) is
        begin
            hpet_axi_in.awaddr  <= addr;
            hpet_axi_in.awvalid <= '1';
            hpet_axi_in.wdata   <= data;
            hpet_axi_in.wstrb   <= "1111";
            hpet_axi_in.wvalid  <= '1';
            hpet_axi_in.bready  <= '1';
            wait until rising_edge(clk) and hpet_axi_out.awready = '1';
            hpet_axi_in.awvalid <= '0';
            hpet_axi_in.wvalid  <= '0';
            if hpet_axi_out.bvalid = '0' then
                wait until rising_edge(clk) and hpet_axi_out.bvalid = '1';
            end if;
            hpet_axi_in.bready <= '0';
            wait until rising_edge(clk);
        end procedure;

    begin
        wait for CLK_PERIOD * 2;
        rst <= '0';
        wait for CLK_PERIOD;

        -- Test 1: PIT read (port 0x43, command register)
        report "Test 1: PIT PIO access";
        pio_write(x"0043", x"000000B6", "PIT write cmd");
        -- Read back PIT status (readback not expected to match write, but
        -- verifies the decoder routes to PIT without error)
        pio_read(x"0040", x"00000000", "PIT read ch0");

        -- Test 2: PIC Master read (port 0x20)
        report "Test 2: PIC Master PIO access";
        -- Initialize master PIC: ICW1
        pio_write(x"0020", x"00000011", "PIC1 ICW1");
        -- ICW2: vector base 0x20
        pio_write(x"0021", x"00000020", "PIC1 ICW2");
        -- ICW3: slave on IRQ2
        pio_write(x"0021", x"00000004", "PIC1 ICW3");
        -- ICW4: 8086 mode
        pio_write(x"0021", x"00000001", "PIC1 ICW4");

        -- Test 3: PIC Slave read (port 0xA0)
        report "Test 3: PIC Slave PIO access";
        pio_write(x"00A0", x"00000011", "PIC2 ICW1");
        pio_write(x"00A1", x"00000028", "PIC2 ICW2");
        pio_write(x"00A1", x"00000002", "PIC2 ICW3");
        pio_write(x"00A1", x"00000001", "PIC2 ICW4");

        -- Test 4: RTC read (port 0x70/0x71)
        report "Test 4: RTC PIO access";
        -- Select register 0x04 (hours)
        pio_write(x"0070", x"00000004", "RTC index");
        -- Read hours value
        pio_addr <= x"0071";
        pio_rd   <= '1';
        wait for CLK_PERIOD;
        assert pio_ready = '1'
            report "RTC data: ready not asserted" severity failure;
        pio_rd <= '0';
        wait for CLK_PERIOD;

        -- Test 5: UART scratch register (port 0x3FF = offset 7)
        report "Test 5: UART COM1 PIO access";
        pio_write(x"03FF", x"000000A5", "UART scratch write");
        pio_read(x"03FF", x"000000A5", "UART scratch read");

        -- Test 6: PS/2 status read (port 0x64)
        report "Test 6: PS/2 PIO access";
        pio_addr <= x"0064";
        pio_rd   <= '1';
        wait for CLK_PERIOD;
        assert pio_ready = '1'
            report "PS/2 status: ready not asserted" severity failure;
        pio_rd <= '0';
        wait for CLK_PERIOD;

        -- Test 7: PM Timer read (port 0x408)
        report "Test 7: PM Timer PIO access";
        pio_addr <= x"0408";
        pio_rd   <= '1';
        wait for CLK_PERIOD;
        assert pio_ready = '1'
            report "PM Timer: ready not asserted" severity failure;
        pio_rd <= '0';
        wait for CLK_PERIOD;

        -- Test 8: Unmatched port returns 0xFF
        report "Test 8: Unmatched port";
        pio_read(x"0080", x"000000FF", "Port 0x80 unmatched");

        -- Test 9: CF8/CFC not decoded (returns 0xFF)
        report "Test 9: CF8/CFC not decoded here";
        pio_read(x"0CF8", x"000000FF", "CF8 unmatched");
        pio_read(x"0CFC", x"000000FF", "CFC unmatched");

        -- Test 10: No rd/wr → no ready
        report "Test 10: Idle state";
        pio_rd <= '0';
        pio_wr <= '0';
        pio_addr <= x"0040";
        wait for CLK_PERIOD;
        assert pio_ready = '0'
            report "Ready should be 0 when idle" severity failure;

        -- Test 11: PIT→PIC IRQ0 chain
        report "Test 11: PIT->PIC IRQ0 chain";
        -- Init master PIC: ICW1-4, unmask IRQ0
        pio_write(x"0020", x"00000011", "T11 PIC1 ICW1");
        pio_write(x"0021", x"00000020", "T11 PIC1 ICW2");
        pio_write(x"0021", x"00000004", "T11 PIC1 ICW3");
        pio_write(x"0021", x"00000001", "T11 PIC1 ICW4");
        pio_write(x"0021", x"000000FE", "T11 PIC1 unmask IRQ0");
        -- Init slave PIC
        pio_write(x"00A0", x"00000011", "T11 PIC2 ICW1");
        pio_write(x"00A1", x"00000028", "T11 PIC2 ICW2");
        pio_write(x"00A1", x"00000002", "T11 PIC2 ICW3");
        pio_write(x"00A1", x"00000001", "T11 PIC2 ICW4");
        -- Program PIT: mode 0, count=3 on CH0
        pio_write(x"0043", x"00000030", "T11 PIT cmd mode0");
        pio_write(x"0040", x"00000003", "T11 PIT count lo");
        pio_write(x"0040", x"00000000", "T11 PIT count hi");
        -- Wait for PIT to expire: prescale=42, count=3 → ~126+ clocks
        wait for CLK_PERIOD * 200;
        assert pic_intr = '1'
            report "Test 11: pic_intr should be 1 after PIT IRQ0" severity failure;
        assert pic_vector = x"20"
            report "Test 11: pic_vector should be 0x20, got " & to_hstring(pic_vector)
            severity failure;
        -- ACK + EOI (use CLK_PERIOD waits to stay aligned with PIO timing)
        pic_ack <= '1';
        wait for CLK_PERIOD;
        pic_ack <= '0';
        wait for CLK_PERIOD;
        pio_write(x"0020", x"00000020", "T11 PIC1 EOI");

        -- Test 12: UART THRE→IRQ4→PIC
        report "Test 12: UART THRE->IRQ4->PIC";
        -- Unmask IRQ4 on master PIC
        pio_write(x"0021", x"000000EE", "T12 unmask IRQ0+IRQ4");
        -- Enable UART THRE interrupt (IER bit 1, port 0x3F9)
        pio_write(x"03F9", x"00000002", "T12 UART IER THRE");
        -- UART FIFO is empty → THRE interrupt fires → IRQ4 → PIC
        wait for CLK_PERIOD * 10;
        assert pic_intr = '1'
            report "Test 12: pic_intr should be 1 (UART THRE IRQ4)" severity failure;
        assert pic_vector = x"24"
            report "Test 12: pic_vector should be 0x24, got " & to_hstring(pic_vector)
            severity failure;
        -- ACK + EOI
        pic_ack <= '1';
        wait for CLK_PERIOD;
        pic_ack <= '0';
        wait for CLK_PERIOD;
        pio_write(x"0020", x"00000020", "T12 PIC1 EOI");
        -- Disable UART interrupt
        pio_write(x"03F9", x"00000000", "T12 UART IER disable");

        -- Test 13: HPET timer0→IOAPIC→MSI
        report "Test 13: HPET timer0->IOAPIC->MSI";
        -- Program IOAPIC pin 2 (HPET timer 0 route) vector=0x50 unmasked
        ioapic_write(x"00000000", x"00000014");  -- IOREGSEL = 0x14 (pin 2 low)
        ioapic_write(x"00000010", x"00000050");  -- Vector=0x50, unmasked
        ioapic_write(x"00000000", x"00000015");  -- IOREGSEL = 0x15 (pin 2 high)
        ioapic_write(x"00000010", x"00000000");  -- Dest APIC 0
        -- Program HPET: disable counter, reset, set timer 0 comp=3, enable
        hpet_write(x"00000010", x"00000000");  -- GCONF disable
        hpet_write(x"000000F0", x"00000000");  -- MCNT_LO = 0
        hpet_write(x"000000F4", x"00000000");  -- MCNT_HI = 0
        hpet_write(x"00000100", x"00000004");  -- Timer 0 config: int_en=1
        hpet_write(x"00000108", x"00000003");  -- Timer 0 comparator = 3
        hpet_write(x"00000010", x"00000001");  -- Enable counter
        -- Wait for HPET to fire (prescale=5, comp=3 → ~15 clocks + IOAPIC MSI latency)
        -- Use generous timeout
        for cyc in 1 to 200 loop
            wait until rising_edge(clk);
            if msi_axi_out.awvalid = '1' then
                assert msi_axi_out.wdata(7 downto 0) = x"50"
                    report "Test 13: MSI data should be 0x50, got " &
                           to_hstring(msi_axi_out.wdata(7 downto 0)) severity failure;
                exit;
            end if;
            assert cyc < 200
                report "Test 13: MSI never fired" severity failure;
        end loop;

        report "=== ALL LEGACY BRIDGE TESTS PASSED ===";
        std.env.finish;
    end process;

end architecture tb;
