-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: ps2_ctrl.vhd
-- Standard: VHDL-2008
-- 8042 PS/2 Controller (minimal for headless boot)
--
-- Ports 0x60 (data), 0x64 (status/cmd).
-- Self-test (0xAA → 0x55), command byte R/W, empty buffers.
-- IRQ1 (keyboard), IRQ12 (mouse). Headless = no actual key data.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity ps2_ctrl is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        pio_in  : in  pio_slave_in_t;
        pio_out : out pio_slave_out_t;

        irq1_out  : out std_logic;  -- Keyboard IRQ
        irq12_out : out std_logic   -- Mouse IRQ
    );
end entity ps2_ctrl;

architecture rtl of ps2_ctrl is

    -- Status register bits
    -- Bit 0: Output buffer full (OBF) — data available for CPU to read
    -- Bit 1: Input buffer full (IBF) — controller busy processing command
    -- Bit 5: Mouse OBF

    signal output_buf     : std_logic_vector(7 downto 0) := (others => '0');
    signal output_valid   : std_logic := '0';
    signal cmd_byte       : std_logic_vector(7 downto 0) := x"65";  -- Default: KBD int, translation
    signal awaiting_data  : std_logic := '0';  -- Expecting data byte for previous command
    signal pending_cmd    : std_logic_vector(7 downto 0) := (others => '0');

begin

    irq1_out  <= '0';  -- No keyboard data in headless mode
    irq12_out <= '0';  -- No mouse data in headless mode

    process(clk)
    begin
        if rising_edge(clk) then
            pio_out.ready <= '0';
            pio_out.rdata <= (others => '0');

            if rst = '1' then
                output_buf    <= (others => '0');
                output_valid  <= '0';
                cmd_byte      <= x"65";
                awaiting_data <= '0';
                pending_cmd   <= (others => '0');
            elsif pio_in.rd = '1' or pio_in.wr = '1' then
                pio_out.ready <= '1';

                if pio_in.addr = std_logic_vector(PIO_PS2_DATA) then
                    -- Port 0x60: Data register
                    if pio_in.rd = '1' then
                        pio_out.rdata(7 downto 0) <= output_buf;
                        output_valid <= '0';
                    elsif pio_in.wr = '1' then
                        if awaiting_data = '1' then
                            -- Data byte for previous command
                            case pending_cmd is
                                when x"60" =>
                                    -- Write command byte
                                    cmd_byte <= pio_in.wdata(7 downto 0);
                                when others => null;
                            end case;
                            awaiting_data <= '0';
                        end if;
                    end if;

                elsif pio_in.addr = std_logic_vector(PIO_PS2_CMD) then
                    -- Port 0x64: Status (read) / Command (write)
                    if pio_in.rd = '1' then
                        -- Status register
                        pio_out.rdata(0) <= output_valid;  -- OBF
                        pio_out.rdata(1) <= '0';           -- IBF (always ready)
                        pio_out.rdata(2) <= '1';           -- System flag (POST passed)
                        pio_out.rdata(3) <= '0';           -- Command/data flag
                        pio_out.rdata(5) <= '0';           -- Mouse OBF
                    elsif pio_in.wr = '1' then
                        -- Command register
                        case pio_in.wdata(7 downto 0) is
                            when x"20" =>
                                -- Read command byte
                                output_buf   <= cmd_byte;
                                output_valid <= '1';
                            when x"60" =>
                                -- Write command byte (next write to 0x60)
                                awaiting_data <= '1';
                                pending_cmd   <= x"60";
                            when x"A7" =>
                                -- Disable mouse port
                                null;
                            when x"A8" =>
                                -- Enable mouse port
                                null;
                            when x"A9" =>
                                -- Test mouse port → result in output buffer
                                output_buf   <= x"00";  -- No error
                                output_valid <= '1';
                            when x"AA" =>
                                -- Self-test → result 0x55 = pass
                                output_buf   <= x"55";
                                output_valid <= '1';
                            when x"AB" =>
                                -- Test keyboard port → result 0x00 = no error
                                output_buf   <= x"00";
                                output_valid <= '1';
                            when x"AD" =>
                                -- Disable keyboard
                                null;
                            when x"AE" =>
                                -- Enable keyboard
                                null;
                            when x"D0" =>
                                -- Read output port
                                output_buf   <= x"CF";  -- A20 enabled, keyboard enabled
                                output_valid <= '1';
                            when x"D1" =>
                                -- Write output port (next write to 0x60)
                                awaiting_data <= '1';
                                pending_cmd   <= x"D1";
                            when x"FE" =>
                                -- System reset (ignored in sim)
                                null;
                            when others =>
                                null;
                        end case;
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
