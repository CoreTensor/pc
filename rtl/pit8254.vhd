-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: pit8254.vhd
-- Standard: VHDL-2008
-- 8254 Programmable Interval Timer (3 channels)
--
-- Ports 0x40-0x43. Channel 0 output → IRQ0.
-- Modes 0 (interrupt on terminal count), 2 (rate generator), 3 (square wave).
-- Two-byte read/write (LSB-then-MSB). Readback command (0xC2+).
-- 1.193182 MHz tick derived from 50 MHz (÷42 prescaler).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;
use work.safe_numeric_pkg.all;

entity pit8254 is
    generic (
        G_PRESCALE : natural := 42
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        pio_in  : in  pio_slave_in_t;
        pio_out : out pio_slave_out_t;

        ch0_out : out std_logic;
        ch2_out : out std_logic
    );
end entity pit8254;

architecture rtl of pit8254 is

    type access_mode_t is (AM_LATCH, AM_LO, AM_HI, AM_LOHI);

    subtype op_mode_t is unsigned(2 downto 0);
    constant MODE_0 : op_mode_t := "000";
    constant MODE_2 : op_mode_t := "010";
    constant MODE_3 : op_mode_t := "011";

    type channel_t is record
        count       : unsigned(15 downto 0);
        reload      : unsigned(15 downto 0);
        latched     : unsigned(15 downto 0);
        latch_valid : std_logic;
        output      : std_logic;
        access_mode : access_mode_t;
        op_mode     : op_mode_t;
        bcd         : std_logic;
        lo_loaded   : std_logic;
        lo_read     : std_logic;
        null_count  : std_logic;
        running     : std_logic;
    end record channel_t;

    constant CHANNEL_INIT : channel_t := (
        count => (others => '0'), reload => (others => '0'),
        latched => (others => '0'), latch_valid => '0', output => '0',
        access_mode => AM_LOHI, op_mode => MODE_0, bcd => '0',
        lo_loaded => '0', lo_read => '0', null_count => '1', running => '0'
    );

    type channel_array_t is array (0 to 2) of channel_t;
    signal ch : channel_array_t := (others => CHANNEL_INIT);

    signal prescale_cnt : natural range 0 to G_PRESCALE-1 := 0;
    signal tick         : std_logic := '0';

    signal rdata_r : std_logic_vector(31 downto 0) := (others => '0');
    signal ready_r : std_logic := '0';

begin

    pio_out.rdata <= rdata_r;
    pio_out.ready <= ready_r;
    ch0_out <= ch(0).output;
    ch2_out <= ch(2).output;

    -- Prescaler
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                prescale_cnt <= 0;
                tick <= '0';
            else
                if prescale_cnt = G_PRESCALE - 1 then
                    prescale_cnt <= 0;
                    tick <= '1';
                else
                    prescale_cnt <= prescale_cnt + 1;
                    tick <= '0';
                end if;
            end if;
        end if;
    end process;

    -- Unified counter + register interface (single driver for ch)
    process(clk)
        variable port_off  : unsigned(1 downto 0);
        variable ch_sel    : natural range 0 to 3;
        variable rw_bits   : std_logic_vector(1 downto 0);
        variable mode_bits : std_logic_vector(2 downto 0);
    begin
        if rising_edge(clk) then
            ready_r <= '0';
            rdata_r <= (others => '0');

            if rst = '1' then
                ch <= (others => CHANNEL_INIT);
            else
                -- Counter tick logic
                if tick = '1' then
                    for i in 0 to 2 loop
                        if ch(i).running = '1' and ch(i).null_count = '0' then
                            case ch(i).op_mode is
                                when MODE_0 =>
                                    if ch(i).count = x"0000" then
                                        ch(i).output  <= '1';
                                        ch(i).running <= '0';
                                    else
                                        ch(i).count <= ch(i).count - 1;
                                        if ch(i).count = x"0001" then
                                            ch(i).output <= '1';
                                        end if;
                                    end if;

                                when MODE_2 =>
                                    if ch(i).count = x"0001" then
                                        ch(i).output <= '0';
                                        ch(i).count  <= ch(i).reload;
                                    elsif ch(i).count = x"0000" then
                                        ch(i).output <= '1';
                                        ch(i).count  <= ch(i).count - 1;
                                    else
                                        ch(i).output <= '1';
                                        ch(i).count  <= ch(i).count - 1;
                                    end if;

                                when MODE_3 =>
                                    if ch(i).count <= x"0001" then
                                        ch(i).output <= not ch(i).output;
                                        ch(i).count  <= ch(i).reload;
                                    else
                                        ch(i).count <= ch(i).count - 2;
                                    end if;

                                when others =>
                                    if ch(i).count /= x"0000" then
                                        ch(i).count <= ch(i).count - 1;
                                    end if;
                            end case;
                        end if;
                    end loop;
                end if;

                -- Register interface (PIO writes take priority over tick)
                if pio_in.rd = '1' or pio_in.wr = '1' then
                    port_off := unsigned(pio_in.addr(1 downto 0));
                    ready_r <= '1';

                    if pio_in.wr = '1' and port_off = "11" then
                        -- Command register
                        ch_sel := safe_to_nat(unsigned(pio_in.wdata(7 downto 6)));

                        if pio_in.wdata(7 downto 6) = "11" then
                            -- Readback command
                            for i in 0 to 2 loop
                                if pio_in.wdata(i + 1) = '1' and pio_in.wdata(5) = '0' then
                                    ch(i).latched     <= ch(i).count;
                                    ch(i).latch_valid <= '1';
                                end if;
                            end loop;
                        else
                            rw_bits   := pio_in.wdata(5 downto 4);
                            mode_bits := pio_in.wdata(3 downto 1);

                            if rw_bits = "00" then
                                ch(ch_sel).latched     <= ch(ch_sel).count;
                                ch(ch_sel).latch_valid <= '1';
                            else
                                case rw_bits is
                                    when "01"   => ch(ch_sel).access_mode <= AM_LO;
                                    when "10"   => ch(ch_sel).access_mode <= AM_HI;
                                    when others => ch(ch_sel).access_mode <= AM_LOHI;
                                end case;
                                ch(ch_sel).op_mode    <= unsigned(mode_bits);
                                ch(ch_sel).bcd        <= pio_in.wdata(0);
                                ch(ch_sel).lo_loaded  <= '0';
                                ch(ch_sel).lo_read    <= '0';
                                ch(ch_sel).null_count <= '1';
                                if mode_bits = "010" or mode_bits = "011" then
                                    ch(ch_sel).output <= '1';
                                else
                                    ch(ch_sel).output <= '0';
                                end if;
                            end if;
                        end if;

                    elsif pio_in.wr = '1' and port_off /= "11" then
                        -- Data write
                        ch_sel := safe_to_nat(port_off);
                        if ch_sel <= 2 then
                            case ch(ch_sel).access_mode is
                                when AM_LO =>
                                    ch(ch_sel).reload(7 downto 0)  <= unsigned(pio_in.wdata(7 downto 0));
                                    ch(ch_sel).reload(15 downto 8) <= (others => '0');
                                    ch(ch_sel).count      <= unsigned(x"00" & pio_in.wdata(7 downto 0));
                                    ch(ch_sel).null_count <= '0';
                                    ch(ch_sel).running    <= '1';

                                when AM_HI =>
                                    ch(ch_sel).reload(15 downto 8) <= unsigned(pio_in.wdata(7 downto 0));
                                    ch(ch_sel).reload(7 downto 0)  <= (others => '0');
                                    ch(ch_sel).count      <= unsigned(pio_in.wdata(7 downto 0) & x"00");
                                    ch(ch_sel).null_count <= '0';
                                    ch(ch_sel).running    <= '1';

                                when AM_LOHI =>
                                    if ch(ch_sel).lo_loaded = '0' then
                                        ch(ch_sel).reload(7 downto 0) <= unsigned(pio_in.wdata(7 downto 0));
                                        ch(ch_sel).lo_loaded <= '1';
                                    else
                                        ch(ch_sel).reload(15 downto 8) <= unsigned(pio_in.wdata(7 downto 0));
                                        ch(ch_sel).count      <= unsigned(pio_in.wdata(7 downto 0)) & ch(ch_sel).reload(7 downto 0);
                                        ch(ch_sel).lo_loaded  <= '0';
                                        ch(ch_sel).null_count <= '0';
                                        ch(ch_sel).running    <= '1';
                                    end if;

                                when AM_LATCH =>
                                    null;
                            end case;
                        end if;

                    elsif pio_in.rd = '1' and port_off /= "11" then
                        -- Data read
                        ch_sel := safe_to_nat(port_off);
                        if ch_sel <= 2 then
                            if ch(ch_sel).latch_valid = '1' then
                                case ch(ch_sel).access_mode is
                                    when AM_LO =>
                                        rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).latched(7 downto 0));
                                        ch(ch_sel).latch_valid <= '0';
                                    when AM_HI =>
                                        rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).latched(15 downto 8));
                                        ch(ch_sel).latch_valid <= '0';
                                    when AM_LOHI =>
                                        if ch(ch_sel).lo_read = '0' then
                                            rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).latched(7 downto 0));
                                            ch(ch_sel).lo_read <= '1';
                                        else
                                            rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).latched(15 downto 8));
                                            ch(ch_sel).lo_read     <= '0';
                                            ch(ch_sel).latch_valid <= '0';
                                        end if;
                                    when others =>
                                        rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).latched(7 downto 0));
                                        ch(ch_sel).latch_valid <= '0';
                                end case;
                            else
                                case ch(ch_sel).access_mode is
                                    when AM_LO =>
                                        rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).count(7 downto 0));
                                    when AM_HI =>
                                        rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).count(15 downto 8));
                                    when AM_LOHI =>
                                        if ch(ch_sel).lo_read = '0' then
                                            rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).count(7 downto 0));
                                            ch(ch_sel).lo_read <= '1';
                                        else
                                            rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).count(15 downto 8));
                                            ch(ch_sel).lo_read <= '0';
                                        end if;
                                    when others =>
                                        rdata_r(7 downto 0) <= std_logic_vector(ch(ch_sel).count(7 downto 0));
                                end case;
                            end if;
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
