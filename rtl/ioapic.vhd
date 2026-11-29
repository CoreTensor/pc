-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: ioapic.vhd
-- Standard: VHDL-2008
-- I/O APIC (24 redirection entries)
--
-- MMIO at 0xFEC00000 (4KB). AXI4-Lite slave.
-- Register-indirect access via IOREGSEL/IOWIN.
-- On unmasked pin assertion → AXI-Lite write to 0xFEE0_xxxx (MSI to LAPIC).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.safe_numeric_pkg.all;

entity ioapic is
    generic (
        G_APIC_ID   : std_logic_vector(7 downto 0) := x"01";
        G_NUM_PINS  : natural := 24
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- AXI4-Lite slave (register access from CPU)
        s_axi_in  : in  axi4lite_slave_in_t;
        s_axi_out : out axi4lite_slave_out_t;

        -- IRQ pin inputs (active high, directly from peripherals)
        irq_pins : in  std_logic_vector(G_NUM_PINS-1 downto 0);

        -- AXI4-Lite master (MSI writes to LAPIC)
        m_axi_out : out axi4lite_master_out_t;
        m_axi_in  : in  axi4lite_slave_out_t
    );
end entity ioapic;

architecture rtl of ioapic is

    -- Register-indirect access
    signal ioregsel : unsigned(7 downto 0) := (others => '0');

    -- I/O APIC registers
    constant REG_IOAPIC_ID  : natural := 0;
    constant REG_IOAPIC_VER : natural := 1;
    constant REG_IOAPIC_ARB : natural := 2;
    -- Redirection entries: reg 0x10 + 2*N (low), 0x11 + 2*N (high)

    -- Redirection entry: 64-bit each
    type redir_entry_t is record
        vector   : std_logic_vector(7 downto 0);   -- [7:0]
        delmode  : std_logic_vector(2 downto 0);   -- [10:8]
        destmode : std_logic;                       -- [11]
        polarity : std_logic;                       -- [13]
        trigger  : std_logic;                       -- [15] 0=edge, 1=level
        mask     : std_logic;                       -- [16]
        dest     : std_logic_vector(7 downto 0);   -- [63:56]
    end record redir_entry_t;

    constant REDIR_INIT : redir_entry_t := (
        vector => x"00", delmode => "000", destmode => '0',
        polarity => '0', trigger => '0', mask => '1', dest => x"00"
    );

    type redir_array_t is array (0 to G_NUM_PINS-1) of redir_entry_t;
    signal redir : redir_array_t := (others => REDIR_INIT);

    -- Edge detection
    signal irq_prev : std_logic_vector(G_NUM_PINS-1 downto 0) := (others => '0');

    -- AXI slave state
    type axi_state_t is (AXI_IDLE, AXI_RD_RESP, AXI_WR_RESP);
    signal axi_state : axi_state_t := AXI_IDLE;
    signal axi_out_r : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;

    -- MSI delivery state
    type msi_state_t is (MSI_IDLE, MSI_SEND, MSI_WAIT);
    signal msi_state : msi_state_t := MSI_IDLE;
    signal msi_out_r : axi4lite_master_out_t := AXIL_MASTER_OUT_INIT;
    signal msi_pin   : natural range 0 to G_NUM_PINS-1 := 0;

    -- Pending IRQ bitmap
    signal irq_pending : std_logic_vector(G_NUM_PINS-1 downto 0) := (others => '0');

begin

    s_axi_out <= axi_out_r;
    m_axi_out <= msi_out_r;

    process(clk)
        variable reg_idx    : natural;
        variable pin_idx    : natural;
        variable is_high    : boolean;
        variable rd_val     : std_logic_vector(31 downto 0);
        variable found_pin  : integer;
    begin
        if rising_edge(clk) then
            axi_out_r.awready <= '0';
            axi_out_r.wready  <= '0';
            axi_out_r.bvalid  <= '0';
            axi_out_r.arready <= '0';
            axi_out_r.rvalid  <= '0';

            if rst = '1' then
                axi_state   <= AXI_IDLE;
                axi_out_r   <= AXIL_SLAVE_OUT_INIT;
                msi_state   <= MSI_IDLE;
                msi_out_r   <= AXIL_MASTER_OUT_INIT;
                ioregsel    <= (others => '0');
                redir       <= (others => REDIR_INIT);
                irq_prev    <= (others => '0');
                irq_pending <= (others => '0');
            else
                -- Edge detect IRQ pins
                for i in 0 to G_NUM_PINS-1 loop
                    if irq_pins(i) = '1' and irq_prev(i) = '0' then
                        if redir(i).mask = '0' then
                            irq_pending(i) <= '1';
                        end if;
                    end if;
                end loop;
                irq_prev <= irq_pins;

                ---------------------------------------------------------------
                -- MSI Delivery FSM
                ---------------------------------------------------------------
                case msi_state is
                    when MSI_IDLE =>
                        -- Find first pending IRQ
                        found_pin := -1;
                        for i in 0 to G_NUM_PINS-1 loop
                            if irq_pending(i) = '1' then
                                found_pin := i;
                                exit;
                            end if;
                        end loop;

                        if found_pin >= 0 then
                            msi_pin <= found_pin;
                            -- Build MSI write: addr = 0xFEE0_xxxx, data = vector
                            msi_out_r.awaddr <= x"FEE0" &
                                redir(found_pin).dest & x"00";
                            msi_out_r.awvalid <= '1';
                            msi_out_r.wdata   <= x"000000" & redir(found_pin).vector;
                            msi_out_r.wstrb   <= "1111";
                            msi_out_r.wvalid  <= '1';
                            -- bready deferred to MSI_WAIT to avoid early handshake
                            msi_state <= MSI_SEND;
                        end if;

                    when MSI_SEND =>
                        if m_axi_in.awready = '1' then
                            msi_out_r.awvalid <= '0';
                        end if;
                        if m_axi_in.wready = '1' then
                            msi_out_r.wvalid <= '0';
                        end if;
                        if msi_out_r.awvalid = '0' and msi_out_r.wvalid = '0' then
                            msi_state <= MSI_WAIT;
                        end if;

                    when MSI_WAIT =>
                        msi_out_r.bready <= '1';
                        if m_axi_in.bvalid = '1' then
                            irq_pending(msi_pin) <= '0';
                            -- Level-trigger re-fire: if pin still high,
                            -- re-assert pending for next MSI delivery
                            if redir(msi_pin).trigger = '1' and
                               irq_pins(msi_pin) = '1' then
                                irq_pending(msi_pin) <= '1';
                            end if;
                            msi_out_r.bready <= '0';
                            msi_state <= MSI_IDLE;
                        end if;
                end case;

                ---------------------------------------------------------------
                -- AXI4-Lite Register Interface
                ---------------------------------------------------------------
                case axi_state is
                    when AXI_IDLE =>
                        if s_axi_in.arvalid = '1' then
                            axi_out_r.arready <= '1';

                            -- Read: IOREGSEL at offset 0, IOWIN at offset 0x10
                            if s_axi_in.araddr(7 downto 0) = x"00" then
                                axi_out_r.rdata <= x"000000" & std_logic_vector(ioregsel);
                            else
                                -- IOWIN: read register selected by ioregsel
                                reg_idx := safe_to_nat(ioregsel);
                                rd_val := (others => '0');

                                if reg_idx = REG_IOAPIC_ID then
                                    rd_val(27 downto 24) := G_APIC_ID(3 downto 0);
                                elsif reg_idx = REG_IOAPIC_VER then
                                    rd_val(7 downto 0) := x"11";  -- Version 0x11
                                    rd_val(23 downto 16) := std_logic_vector(to_unsigned(G_NUM_PINS - 1, 8));
                                elsif reg_idx >= 16#10# and reg_idx < 16#10# + 2 * G_NUM_PINS then
                                    pin_idx := (reg_idx - 16#10#) / 2;
                                    is_high := ((reg_idx - 16#10#) mod 2) = 1;

                                    if is_high then
                                        rd_val(31 downto 24) := redir(pin_idx).dest;
                                    else
                                        rd_val(7 downto 0)   := redir(pin_idx).vector;
                                        rd_val(10 downto 8)  := redir(pin_idx).delmode;
                                        rd_val(11)           := redir(pin_idx).destmode;
                                        rd_val(13)           := redir(pin_idx).polarity;
                                        rd_val(15)           := redir(pin_idx).trigger;
                                        rd_val(16)           := redir(pin_idx).mask;
                                    end if;
                                end if;

                                axi_out_r.rdata <= rd_val;
                            end if;

                            axi_out_r.rresp  <= "00";
                            axi_out_r.rvalid <= '1';
                            axi_state <= AXI_RD_RESP;

                        elsif s_axi_in.awvalid = '1' and s_axi_in.wvalid = '1' then
                            axi_out_r.awready <= '1';
                            axi_out_r.wready  <= '1';

                            if s_axi_in.awaddr(7 downto 0) = x"00" then
                                ioregsel <= unsigned(s_axi_in.wdata(7 downto 0));
                            else
                                -- IOWIN: write register selected by ioregsel
                                reg_idx := safe_to_nat(ioregsel);

                                if reg_idx >= 16#10# and reg_idx < 16#10# + 2 * G_NUM_PINS then
                                    pin_idx := (reg_idx - 16#10#) / 2;
                                    is_high := ((reg_idx - 16#10#) mod 2) = 1;

                                    if is_high then
                                        redir(pin_idx).dest <= s_axi_in.wdata(31 downto 24);
                                    else
                                        redir(pin_idx).vector   <= s_axi_in.wdata(7 downto 0);
                                        redir(pin_idx).delmode  <= s_axi_in.wdata(10 downto 8);
                                        redir(pin_idx).destmode <= s_axi_in.wdata(11);
                                        redir(pin_idx).polarity <= s_axi_in.wdata(13);
                                        redir(pin_idx).trigger  <= s_axi_in.wdata(15);
                                        redir(pin_idx).mask     <= s_axi_in.wdata(16);
                                    end if;
                                end if;
                            end if;
                            axi_state <= AXI_WR_RESP;
                        end if;

                    when AXI_RD_RESP =>
                        axi_out_r.rvalid <= '1';
                        if s_axi_in.rready = '1' then
                            axi_state <= AXI_IDLE;
                        end if;

                    when AXI_WR_RESP =>
                        axi_out_r.bresp  <= "00";
                        axi_out_r.bvalid <= '1';
                        if s_axi_in.bready = '1' then
                            axi_state <= AXI_IDLE;
                        end if;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
