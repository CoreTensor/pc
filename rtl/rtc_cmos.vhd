-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: rtc_cmos.vhd
-- Standard: VHDL-2008
-- MC146818 RTC/CMOS
--
-- Ports 0x70 (index + NMI mask), 0x71 (data).
-- 14 time registers (BCD, hardcoded date), Status A-D, 114 bytes CMOS RAM.
-- IRQ8 for periodic/alarm (optional for initial boot).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;
use work.safe_numeric_pkg.all;

entity rtc_cmos is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        pio_in  : in  pio_slave_in_t;
        pio_out : out pio_slave_out_t;

        irq8_out : out std_logic
    );
end entity rtc_cmos;

architecture rtl of rtc_cmos is

    -- 128-byte CMOS RAM (includes time regs + status + general purpose)
    type cmos_ram_t is array (0 to 127) of std_logic_vector(7 downto 0);

    -- Initialize with plausible values
    function init_cmos return cmos_ram_t is
        variable r : cmos_ram_t := (others => (others => '0'));
    begin
        -- Time registers (BCD)
        r(16#00#) := x"00";  -- Seconds
        r(16#02#) := x"00";  -- Minutes
        r(16#04#) := x"12";  -- Hours (12:00)
        r(16#06#) := x"04";  -- Day of week (Wednesday)
        r(16#07#) := x"11";  -- Day of month
        r(16#08#) := x"02";  -- Month (February)
        r(16#09#) := x"26";  -- Year (26 = 2026)
        -- Status registers
        r(16#0A#) := x"26";  -- Status A: UIP=0, divider=010, rate=0110
        r(16#0B#) := x"02";  -- Status B: 24hr=1, BCD=0 (BCD mode)
        r(16#0C#) := x"00";  -- Status C: interrupt flags (read-only)
        r(16#0D#) := x"80";  -- Status D: valid RAM
        -- Century register (at 0x32 per ACPI convention)
        r(16#32#) := x"20";  -- Century = 20
        return r;
    end function;

    signal cmos : cmos_ram_t := init_cmos;

    -- Index register (7 bits) + NMI mask (bit 7)
    signal index_reg : std_logic_vector(6 downto 0) := (others => '0');
    signal nmi_mask  : std_logic := '0';

begin

    irq8_out <= '0';  -- No periodic interrupts for now

    process(clk)
        variable idx : natural range 0 to 127;
    begin
        if rising_edge(clk) then
            pio_out.ready <= '0';
            pio_out.rdata <= (others => '0');

            if rst = '1' then
                index_reg <= (others => '0');
                nmi_mask  <= '0';
                cmos      <= init_cmos;
            elsif pio_in.rd = '1' or pio_in.wr = '1' then
                pio_out.ready <= '1';

                if pio_in.addr(0) = '0' then
                    -- Port 0x70: Index register
                    if pio_in.wr = '1' then
                        nmi_mask  <= pio_in.wdata(7);
                        index_reg <= pio_in.wdata(6 downto 0);
                    elsif pio_in.rd = '1' then
                        pio_out.rdata(7) <= nmi_mask;
                        pio_out.rdata(6 downto 0) <= index_reg;
                    end if;
                else
                    -- Port 0x71: Data register
                    idx := safe_to_nat(unsigned(index_reg));
                    if pio_in.wr = '1' then
                        -- Status A-D are mostly read-only; allow writes to A, B
                        cmos(idx) <= pio_in.wdata(7 downto 0);
                    elsif pio_in.rd = '1' then
                        pio_out.rdata(7 downto 0) <= cmos(idx);
                        -- Reading Status C clears interrupt flags
                        if idx = 16#0C# then
                            cmos(16#0C#) <= (others => '0');
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process;

end architecture rtl;
