-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: legacy_bridge.vhd
-- Standard: VHDL-2008
-- Legacy ISA Bridge (PIIX4-style Southbridge)
--
-- Wraps all legacy PC peripherals (PIT, PIC, RTC, UART, PS/2, PM Timer,
-- IOAPIC, HPET) into a single module. Internal IRQ wiring follows the
-- standard PC/AT interrupt topology.
--
-- External interfaces:
--   PIO bus (I/O ports, minus CF8/CFC which stay at SoC level)
--   IOAPIC MMIO (AXI-Lite slave)
--   HPET MMIO (AXI-Lite slave)
--   IOAPIC MSI master (AXI-Lite master → LAPIC via MSI router)
--   PIC interrupt output (for BSP LINT0)
--   UART serial pins

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.io_port_pkg.all;

entity legacy_bridge is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- CPU PIO bus (raw I/O port interface, CF8/CFC excluded)
        pio_addr     : in  std_logic_vector(15 downto 0);
        pio_wdata    : in  std_logic_vector(31 downto 0);
        pio_rdata    : out std_logic_vector(31 downto 0);
        pio_rd       : in  std_logic;
        pio_wr       : in  std_logic;
        pio_ready    : out std_logic;

        -- IOAPIC MMIO (AXI-Lite slave, from irq_mmio_mux)
        ioapic_axi_in  : in  axi4lite_slave_in_t;
        ioapic_axi_out : out axi4lite_slave_out_t;

        -- HPET MMIO (AXI-Lite slave, from irq_mmio_mux)
        hpet_axi_in  : in  axi4lite_slave_in_t;
        hpet_axi_out : out axi4lite_slave_out_t;

        -- IOAPIC MSI master (→ LAPIC via MSI router)
        msi_axi_out : out axi4lite_master_out_t;
        msi_axi_in  : in  axi4lite_slave_out_t;

        -- PIC output (BSP legacy interrupt)
        pic_intr    : out std_logic;
        pic_vector  : out std_logic_vector(7 downto 0);
        pic_ack     : in  std_logic;

        -- UART pins
        uart_tx     : out std_logic;
        uart_rx     : in  std_logic
    );
end entity legacy_bridge;

architecture rtl of legacy_bridge is

    ---------------------------------------------------------------------------
    -- PIO decoder ↔ peripheral buses
    ---------------------------------------------------------------------------
    signal pio_pit_in      : pio_slave_in_t;
    signal pio_pit_out     : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pio_pic1_in     : pio_slave_in_t;
    signal pio_pic1_out    : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pio_pic2_in     : pio_slave_in_t;
    signal pio_pic2_out    : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pio_rtc_in      : pio_slave_in_t;
    signal pio_rtc_out     : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pio_com1_in     : pio_slave_in_t;
    signal pio_com1_out    : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pio_ps2_in      : pio_slave_in_t;
    signal pio_ps2_out     : pio_slave_out_t := PIO_SLAVE_OUT_INIT;
    signal pio_pmtmr_in    : pio_slave_in_t;
    signal pio_pmtmr_out   : pio_slave_out_t := PIO_SLAVE_OUT_INIT;

    -- IRQ lines from peripherals
    signal pit_ch0_out     : std_logic;
    signal ps2_irq1        : std_logic;
    signal ps2_irq12       : std_logic;
    signal com1_irq        : std_logic;
    signal rtc_irq8        : std_logic;
    signal pic_irq_in      : std_logic_vector(15 downto 0);

    -- IOAPIC IRQ inputs
    signal ioapic_irq_in   : std_logic_vector(23 downto 0);

    -- HPET timer IRQ outputs
    signal hpet_irq        : std_logic_vector(2 downto 0);

begin

    ---------------------------------------------------------------------------
    -- I/O Port Decoder (no CF8/CFC — handled at SoC level)
    ---------------------------------------------------------------------------
    u_io_decoder : entity work.io_port_decoder
        port map (
            clk       => clk,
            rst       => rst,
            cpu_addr  => pio_addr,
            cpu_wdata => pio_wdata,
            cpu_rdata => pio_rdata,
            cpu_rd    => pio_rd,
            cpu_wr    => pio_wr,
            cpu_ready => pio_ready,
            pit_in    => pio_pit_in,
            pit_out   => pio_pit_out,
            pic1_in   => pio_pic1_in,
            pic1_out  => pio_pic1_out,
            pic2_in   => pio_pic2_in,
            pic2_out  => pio_pic2_out,
            rtc_in    => pio_rtc_in,
            rtc_out   => pio_rtc_out,
            com1_in   => pio_com1_in,
            com1_out  => pio_com1_out,
            ps2_in    => pio_ps2_in,
            ps2_out   => pio_ps2_out,
            pmtmr_in  => pio_pmtmr_in,
            pmtmr_out => pio_pmtmr_out
        );

    ---------------------------------------------------------------------------
    -- PIT 8254 (Programmable Interval Timer)
    ---------------------------------------------------------------------------
    u_pit : entity work.pit8254
        port map (
            clk     => clk,
            rst     => rst,
            pio_in  => pio_pit_in,
            pio_out => pio_pit_out,
            ch0_out => pit_ch0_out,
            ch2_out => open
        );

    ---------------------------------------------------------------------------
    -- Dual 8259 PIC (Master + Slave)
    ---------------------------------------------------------------------------
    -- IRQ mapping: 0=PIT, 1=KB, 2=cascade, 4=COM1, 8=RTC, 12=mouse
    pic_irq_in <= (0 => pit_ch0_out, 1 => ps2_irq1, 4 => com1_irq,
                   8 => rtc_irq8, 12 => ps2_irq12, others => '0');

    u_pic : entity work.pic8259
        port map (
            clk            => clk,
            rst            => rst,
            master_pio_in  => pio_pic1_in,
            master_pio_out => pio_pic1_out,
            slave_pio_in   => pio_pic2_in,
            slave_pio_out  => pio_pic2_out,
            irq_in         => pic_irq_in,
            intr_out       => pic_intr,
            intr_vector    => pic_vector,
            intr_ack       => pic_ack
        );

    ---------------------------------------------------------------------------
    -- RTC/CMOS (MC146818)
    ---------------------------------------------------------------------------
    u_rtc : entity work.rtc_cmos
        port map (
            clk      => clk,
            rst      => rst,
            pio_in   => pio_rtc_in,
            pio_out  => pio_rtc_out,
            irq8_out => rtc_irq8
        );

    ---------------------------------------------------------------------------
    -- UART 16550 (COM1)
    ---------------------------------------------------------------------------
    u_uart : entity work.uart16550
        port map (
            clk     => clk,
            rst     => rst,
            pio_in  => pio_com1_in,
            pio_out => pio_com1_out,
            tx_pin  => uart_tx,
            rx_pin  => uart_rx,
            irq_out => com1_irq
        );

    ---------------------------------------------------------------------------
    -- PS/2 Controller (8042)
    ---------------------------------------------------------------------------
    u_ps2 : entity work.ps2_ctrl
        port map (
            clk       => clk,
            rst       => rst,
            pio_in    => pio_ps2_in,
            pio_out   => pio_ps2_out,
            irq1_out  => ps2_irq1,
            irq12_out => ps2_irq12
        );

    ---------------------------------------------------------------------------
    -- ACPI PM Timer
    ---------------------------------------------------------------------------
    u_pmtmr : entity work.pm_timer
        port map (
            clk     => clk,
            rst     => rst,
            pio_in  => pio_pmtmr_in,
            pio_out => pio_pmtmr_out
        );

    ---------------------------------------------------------------------------
    -- IOAPIC (24 redirection entries)
    ---------------------------------------------------------------------------
    u_ioapic : entity work.ioapic
        port map (
            clk       => clk,
            rst       => rst,
            s_axi_in  => ioapic_axi_in,
            s_axi_out => ioapic_axi_out,
            irq_pins  => ioapic_irq_in,
            m_axi_out => msi_axi_out,
            m_axi_in  => msi_axi_in
        );

    -- IRQ wiring to IOAPIC
    -- HPET legacy replacement: timer 0 → pin 2, timer 1 → pin 8
    ioapic_irq_in <= (0 => pit_ch0_out, 1 => ps2_irq1,
                      2 => hpet_irq(0), 4 => com1_irq,
                      8 => hpet_irq(1), 12 => ps2_irq12,
                      14 => hpet_irq(2),
                      others => '0');

    ---------------------------------------------------------------------------
    -- HPET (3 timers)
    ---------------------------------------------------------------------------
    u_hpet : entity work.hpet
        port map (
            clk       => clk,
            rst       => rst,
            s_axi_in  => hpet_axi_in,
            s_axi_out => hpet_axi_out,
            timer_irq => hpet_irq
        );

end architecture rtl;
