-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: uart16550.vhd
-- Standard: VHDL-2008
-- 16550 UART (COM1)
--
-- Ports 0x3F8-0x3FF. 8 registers: RBR/THR, IER, IIR/FCR, LCR, MCR, LSR, MSR, SCR.
-- 16-byte TX FIFO. IRQ4. DLAB for baud divisor.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;
use work.safe_numeric_pkg.all;

entity uart16550 is
    generic (
        G_CLK_FREQ : natural := 50_000_000;
        G_DEFAULT_BAUD : natural := 115200
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        pio_in  : in  pio_slave_in_t;
        pio_out : out pio_slave_out_t;

        -- Serial pins
        tx_pin : out std_logic;
        rx_pin : in  std_logic := '1';

        -- Interrupt output (IRQ4)
        irq_out : out std_logic
    );
end entity uart16550;

architecture rtl of uart16550 is

    -- Registers
    signal rbr       : std_logic_vector(7 downto 0) := (others => '0');  -- Receive Buffer
    signal thr       : std_logic_vector(7 downto 0) := (others => '0');  -- Transmit Holding
    signal ier       : std_logic_vector(7 downto 0) := (others => '0');  -- Interrupt Enable
    signal lcr       : std_logic_vector(7 downto 0) := x"03";           -- Line Control (8N1)
    signal mcr       : std_logic_vector(7 downto 0) := (others => '0');  -- Modem Control
    signal scr       : std_logic_vector(7 downto 0) := (others => '0');  -- Scratch

    -- Divisor latch
    signal dll       : std_logic_vector(7 downto 0) := x"01";
    signal dlm       : std_logic_vector(7 downto 0) := x"00";

    -- FIFO control
    signal fcr_fifo_en : std_logic := '0';

    -- TX state
    type tx_state_t is (TX_IDLE, TX_START, TX_DATA, TX_STOP);
    signal tx_state   : tx_state_t := TX_IDLE;
    signal tx_shift   : std_logic_vector(7 downto 0) := (others => '0');
    signal tx_bit_cnt : natural range 0 to 7 := 0;
    signal tx_baud_cnt: unsigned(15 downto 0) := (others => '0');
    signal tx_baud_div: unsigned(15 downto 0) := (others => '0');

    -- TX FIFO (16-deep)
    type fifo_t is array (0 to 15) of std_logic_vector(7 downto 0);
    signal tx_fifo    : fifo_t := (others => (others => '0'));
    signal tx_wr_ptr  : unsigned(3 downto 0) := (others => '0');
    signal tx_rd_ptr  : unsigned(3 downto 0) := (others => '0');
    signal tx_count   : unsigned(4 downto 0) := (others => '0');

    -- Status
    signal thr_empty  : std_logic := '1';
    signal tx_empty   : std_logic := '1';

    -- DLAB (bit 7 of LCR)
    signal dlab : std_logic;

begin

    dlab <= lcr(7);
    tx_pin <= '1' when tx_state = TX_IDLE else
              '0' when tx_state = TX_START else
              tx_shift(0) when tx_state = TX_DATA else
              '1';

    -- Baud rate: clk / (16 * divisor). For sim, use divisor directly
    tx_baud_div <= unsigned(std_logic_vector'(dlm & dll));

    -- LSR bits
    thr_empty <= '1' when tx_count = 0 else '0';
    tx_empty  <= '1' when tx_count = 0 and tx_state = TX_IDLE else '0';

    -- IRQ: THRE interrupt when enabled and THR empty
    irq_out <= '1' when ier(1) = '1' and thr_empty = '1' else '0';

    -- Unified process
    process(clk)
        variable reg_off : unsigned(2 downto 0);
    begin
        if rising_edge(clk) then
            pio_out.ready <= '0';
            pio_out.rdata <= (others => '0');

            if rst = '1' then
                tx_state   <= TX_IDLE;
                tx_wr_ptr  <= (others => '0');
                tx_rd_ptr  <= (others => '0');
                tx_count   <= (others => '0');
                tx_baud_cnt<= (others => '0');
                ier        <= (others => '0');
                lcr        <= x"03";
                mcr        <= (others => '0');
                scr        <= (others => '0');
                dll        <= x"01";
                dlm        <= x"00";
                fcr_fifo_en<= '0';
            else
                ---------------------------------------------------------------
                -- TX state machine
                ---------------------------------------------------------------
                if tx_state = TX_IDLE then
                    if tx_count > 0 then
                        tx_shift   <= tx_fifo(safe_to_nat(tx_rd_ptr));
                        tx_rd_ptr  <= tx_rd_ptr + 1;
                        tx_count   <= tx_count - 1;
                        tx_baud_cnt<= tx_baud_div;
                        tx_state   <= TX_START;
                    end if;
                else
                    if tx_baud_cnt = 0 then
                        tx_baud_cnt <= tx_baud_div;
                        case tx_state is
                            when TX_START =>
                                tx_bit_cnt <= 0;
                                tx_state   <= TX_DATA;
                            when TX_DATA =>
                                tx_shift <= '0' & tx_shift(7 downto 1);
                                if tx_bit_cnt = 7 then
                                    tx_state <= TX_STOP;
                                else
                                    tx_bit_cnt <= tx_bit_cnt + 1;
                                end if;
                            when TX_STOP =>
                                tx_state <= TX_IDLE;
                            when others =>
                                tx_state <= TX_IDLE;
                        end case;
                    else
                        tx_baud_cnt <= tx_baud_cnt - 1;
                    end if;
                end if;

                ---------------------------------------------------------------
                -- Register interface
                ---------------------------------------------------------------
                if pio_in.rd = '1' or pio_in.wr = '1' then
                    reg_off := unsigned(pio_in.addr(2 downto 0));
                    pio_out.ready <= '1';

                    if pio_in.wr = '1' then
                        case safe_to_nat(reg_off) is
                            when 0 =>
                                if dlab = '1' then
                                    dll <= pio_in.wdata(7 downto 0);
                                else
                                    -- THR: write to TX FIFO
                                    if tx_count < 16 then
                                        tx_fifo(safe_to_nat(tx_wr_ptr)) <= pio_in.wdata(7 downto 0);
                                        tx_wr_ptr <= tx_wr_ptr + 1;
                                        tx_count  <= tx_count + 1;
                                    end if;
                                end if;
                            when 1 =>
                                if dlab = '1' then
                                    dlm <= pio_in.wdata(7 downto 0);
                                else
                                    ier <= pio_in.wdata(7 downto 0);
                                end if;
                            when 2 =>  -- FCR (write-only)
                                fcr_fifo_en <= pio_in.wdata(0);
                                if pio_in.wdata(1) = '1' then
                                    -- Clear RX FIFO (no-op, no RX impl)
                                    null;
                                end if;
                                if pio_in.wdata(2) = '1' then
                                    -- Clear TX FIFO
                                    tx_wr_ptr <= (others => '0');
                                    tx_rd_ptr <= (others => '0');
                                    tx_count  <= (others => '0');
                                end if;
                            when 3 => lcr <= pio_in.wdata(7 downto 0);
                            when 4 => mcr <= pio_in.wdata(7 downto 0);
                            when 7 => scr <= pio_in.wdata(7 downto 0);
                            when others => null;
                        end case;
                    elsif pio_in.rd = '1' then
                        case safe_to_nat(reg_off) is
                            when 0 =>
                                if dlab = '1' then
                                    pio_out.rdata(7 downto 0) <= dll;
                                else
                                    pio_out.rdata(7 downto 0) <= rbr;
                                end if;
                            when 1 =>
                                if dlab = '1' then
                                    pio_out.rdata(7 downto 0) <= dlm;
                                else
                                    pio_out.rdata(7 downto 0) <= ier;
                                end if;
                            when 2 =>  -- IIR (read-only)
                                -- Simplified: report no pending interrupt
                                pio_out.rdata(7 downto 0) <= "11" & "0000" & "0" & "1";
                                -- bits 7:6 = FIFO enabled, bit 0 = no interrupt pending
                            when 3 => pio_out.rdata(7 downto 0) <= lcr;
                            when 4 => pio_out.rdata(7 downto 0) <= mcr;
                            when 5 =>  -- LSR
                                pio_out.rdata(0) <= '0';         -- No data ready (RX)
                                pio_out.rdata(5) <= thr_empty;   -- THRE
                                pio_out.rdata(6) <= tx_empty;    -- TEMT
                            when 6 =>  -- MSR
                                pio_out.rdata(7 downto 0) <= (others => '0');
                            when 7 => pio_out.rdata(7 downto 0) <= scr;
                            when others => null;
                        end case;
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
