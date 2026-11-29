-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: pm_timer.vhd
-- Standard: VHDL-2008
-- ACPI PM Timer (port 0x408)
--
-- 32-bit free-running counter at 3.579545 MHz.
-- Read-only. Prescaler from 50 MHz (÷14).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;

entity pm_timer is
    generic (
        G_PRESCALE : natural := 14  -- 50 MHz / 14 ≈ 3.579 MHz
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- I/O port bus
        pio_in  : in  pio_slave_in_t;
        pio_out : out pio_slave_out_t
    );
end entity pm_timer;

architecture rtl of pm_timer is

    signal counter     : unsigned(31 downto 0) := (others => '0');
    signal prescale_cnt: natural range 0 to G_PRESCALE-1 := 0;

begin

    ---------------------------------------------------------------------------
    -- Free-running counter with prescaler
    ---------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                counter <= (others => '0');
                prescale_cnt <= 0;
            else
                if prescale_cnt = G_PRESCALE - 1 then
                    prescale_cnt <= 0;
                    counter <= counter + 1;
                else
                    prescale_cnt <= prescale_cnt + 1;
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- Read interface (read-only, writes ignored)
    ---------------------------------------------------------------------------
    pio_out.rdata <= std_logic_vector(counter);
    pio_out.ready <= pio_in.rd or pio_in.wr;

end architecture rtl;
