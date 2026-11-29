-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: hpet.vhd
-- Standard: VHDL-2008
-- High Precision Event Timer (HPET)
--
-- MMIO at 0xFED00000 (1KB). AXI4-Lite slave.
-- 64-bit main counter, 3 comparators, 10 MHz tick (÷5 from 50 MHz).
-- Legacy replacement mode: timer 0 → IRQ2, timer 1 → IRQ8.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.axi4lite_pkg.all;
use work.safe_numeric_pkg.all;

entity hpet is
    generic (
        G_PRESCALE   : natural := 5;
        G_NUM_TIMERS : natural := 3
    );
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        s_axi_in  : in  axi4lite_slave_in_t;
        s_axi_out : out axi4lite_slave_out_t;

        timer_irq : out std_logic_vector(G_NUM_TIMERS-1 downto 0)
    );
end entity hpet;

architecture rtl of hpet is

    constant REG_GCAP_LO : natural := 16#000#;
    constant REG_GCAP_HI : natural := 16#004#;
    constant REG_GCONF   : natural := 16#010#;
    constant REG_GISR    : natural := 16#020#;
    constant REG_MCNT_LO : natural := 16#0F0#;
    constant REG_MCNT_HI : natural := 16#0F4#;

    constant HPET_PERIOD_FS : unsigned(31 downto 0) := to_unsigned(100_000_000, 32);

    signal gconf_enable : std_logic := '0';
    signal gconf_legacy : std_logic := '0';

    signal main_counter : unsigned(63 downto 0) := (others => '0');
    signal prescale_cnt : natural range 0 to G_PRESCALE-1 := 0;

    signal gisr : std_logic_vector(G_NUM_TIMERS-1 downto 0) := (others => '0');

    type timer_conf_t is record
        int_enable : std_logic;
        int_type   : std_logic;
        periodic   : std_logic;
        val_set    : std_logic;
        is_32bit   : std_logic;
    end record timer_conf_t;

    constant TIMER_CONF_INIT : timer_conf_t := (
        int_enable => '0', int_type => '0', periodic => '0',
        val_set => '0', is_32bit => '0'
    );

    type timer_conf_array_t is array (0 to G_NUM_TIMERS-1) of timer_conf_t;
    signal tconf : timer_conf_array_t := (others => TIMER_CONF_INIT);

    type u64_array_t is array (0 to G_NUM_TIMERS-1) of unsigned(63 downto 0);
    signal comparator : u64_array_t := (others => (others => '0'));
    signal accum      : u64_array_t := (others => (others => '0'));

    type axi_state_t is (AXI_IDLE, AXI_RD_RESP, AXI_WR_RESP);
    signal axi_state : axi_state_t := AXI_IDLE;

    signal axi_out_r : axi4lite_slave_out_t := AXIL_SLAVE_OUT_INIT;
    signal rd_addr   : unsigned(11 downto 0) := (others => '0');

begin

    s_axi_out <= axi_out_r;

    -- Single process for all state (avoid multiple drivers)
    process(clk)
        variable reg_off   : natural;
        variable timer_idx : natural;
        variable timer_reg : natural;
    begin
        if rising_edge(clk) then
            -- Default: deassert handshakes
            axi_out_r.awready <= '0';
            axi_out_r.wready  <= '0';
            axi_out_r.bvalid  <= '0';
            axi_out_r.arready <= '0';
            axi_out_r.rvalid  <= '0';
            -- timer_irq is level: asserted while GISR bit set and int_enable
            for i in 0 to G_NUM_TIMERS-1 loop
                timer_irq(i) <= gisr(i) and tconf(i).int_enable;
            end loop;

            if rst = '1' then
                axi_state    <= AXI_IDLE;
                axi_out_r    <= AXIL_SLAVE_OUT_INIT;
                gconf_enable <= '0';
                gconf_legacy <= '0';
                main_counter <= (others => '0');
                prescale_cnt <= 0;
                gisr         <= (others => '0');
                tconf        <= (others => TIMER_CONF_INIT);
                comparator   <= (others => (others => '0'));
                accum        <= (others => (others => '0'));
            else
                ---------------------------------------------------------------
                -- Counter increment
                ---------------------------------------------------------------
                if gconf_enable = '1' then
                    if prescale_cnt = G_PRESCALE - 1 then
                        prescale_cnt <= 0;
                        main_counter <= main_counter + 1;
                        -- Comparator check on same cycle counter increments
                        for i in 0 to G_NUM_TIMERS-1 loop
                            if tconf(i).int_enable = '1' then
                                if main_counter + 1 = comparator(i) then
                                    gisr(i) <= '1';
                                    if tconf(i).periodic = '1' then
                                        comparator(i) <= comparator(i) + accum(i);
                                    end if;
                                end if;
                            end if;
                        end loop;
                    else
                        prescale_cnt <= prescale_cnt + 1;
                    end if;
                end if;

                ---------------------------------------------------------------
                -- AXI4-Lite register interface
                ---------------------------------------------------------------
                case axi_state is
                    when AXI_IDLE =>
                        if s_axi_in.arvalid = '1' then
                            axi_out_r.arready <= '1';
                            rd_addr <= unsigned(s_axi_in.araddr(11 downto 0));
                            axi_state <= AXI_RD_RESP;

                        elsif s_axi_in.awvalid = '1' and s_axi_in.wvalid = '1' then
                            axi_out_r.awready <= '1';
                            axi_out_r.wready  <= '1';

                            reg_off := safe_to_nat(unsigned(s_axi_in.awaddr(11 downto 0)));
                            case reg_off is
                                when REG_GCONF =>
                                    gconf_enable <= s_axi_in.wdata(0);
                                    gconf_legacy <= s_axi_in.wdata(1);

                                when REG_GISR =>
                                    for i in 0 to G_NUM_TIMERS-1 loop
                                        if s_axi_in.wdata(i) = '1' then
                                            gisr(i) <= '0';
                                        end if;
                                    end loop;

                                when REG_MCNT_LO =>
                                    main_counter(31 downto 0) <= unsigned(s_axi_in.wdata);

                                when REG_MCNT_HI =>
                                    main_counter(63 downto 32) <= unsigned(s_axi_in.wdata);

                                when others =>
                                    if reg_off >= 16#100# and reg_off < 16#100# + 16#20# * G_NUM_TIMERS then
                                        timer_idx := (reg_off - 16#100#) / 16#20#;
                                        timer_reg := (reg_off - 16#100#) mod 16#20#;
                                        case timer_reg is
                                            when 16#00# =>
                                                tconf(timer_idx).int_type   <= s_axi_in.wdata(1);
                                                tconf(timer_idx).int_enable <= s_axi_in.wdata(2);
                                                tconf(timer_idx).periodic   <= s_axi_in.wdata(3);
                                                tconf(timer_idx).val_set    <= s_axi_in.wdata(6);
                                                tconf(timer_idx).is_32bit   <= s_axi_in.wdata(8);
                                            when 16#08# =>
                                                comparator(timer_idx)(31 downto 0) <= unsigned(s_axi_in.wdata);
                                                if tconf(timer_idx).val_set = '1' and tconf(timer_idx).periodic = '1' then
                                                    accum(timer_idx)(31 downto 0) <= unsigned(s_axi_in.wdata);
                                                    tconf(timer_idx).val_set <= '0';
                                                end if;
                                            when 16#0C# =>
                                                comparator(timer_idx)(63 downto 32) <= unsigned(s_axi_in.wdata);
                                                if tconf(timer_idx).val_set = '1' and tconf(timer_idx).periodic = '1' then
                                                    accum(timer_idx)(63 downto 32) <= unsigned(s_axi_in.wdata);
                                                    tconf(timer_idx).val_set <= '0';
                                                end if;
                                            when others => null;
                                        end case;
                                    end if;
                            end case;
                            axi_state <= AXI_WR_RESP;
                        end if;

                    when AXI_RD_RESP =>
                        reg_off := safe_to_nat(rd_addr);
                        axi_out_r.rdata <= (others => '0');

                        case reg_off is
                            when REG_GCAP_LO =>
                                axi_out_r.rdata <= x"00" &
                                    std_logic_vector(to_unsigned(G_NUM_TIMERS - 1, 5)) &
                                    "1" & "0" & "1" &
                                    x"00" & x"01";

                            when REG_GCAP_HI =>
                                axi_out_r.rdata <= std_logic_vector(HPET_PERIOD_FS);

                            when REG_GCONF =>
                                axi_out_r.rdata(0) <= gconf_enable;
                                axi_out_r.rdata(1) <= gconf_legacy;

                            when REG_GISR =>
                                axi_out_r.rdata(G_NUM_TIMERS-1 downto 0) <= gisr;

                            when REG_MCNT_LO =>
                                axi_out_r.rdata <= std_logic_vector(main_counter(31 downto 0));

                            when REG_MCNT_HI =>
                                axi_out_r.rdata <= std_logic_vector(main_counter(63 downto 32));

                            when others =>
                                if reg_off >= 16#100# and reg_off < 16#100# + 16#20# * G_NUM_TIMERS then
                                    timer_idx := (reg_off - 16#100#) / 16#20#;
                                    timer_reg := (reg_off - 16#100#) mod 16#20#;
                                    case timer_reg is
                                        when 16#00# =>
                                            axi_out_r.rdata(1) <= tconf(timer_idx).int_type;
                                            axi_out_r.rdata(2) <= tconf(timer_idx).int_enable;
                                            axi_out_r.rdata(3) <= tconf(timer_idx).periodic;
                                            axi_out_r.rdata(4) <= '1';
                                            axi_out_r.rdata(5) <= '1';
                                            axi_out_r.rdata(6) <= tconf(timer_idx).val_set;
                                            axi_out_r.rdata(8) <= tconf(timer_idx).is_32bit;
                                        when 16#08# =>
                                            axi_out_r.rdata <= std_logic_vector(comparator(timer_idx)(31 downto 0));
                                        when 16#0C# =>
                                            axi_out_r.rdata <= std_logic_vector(comparator(timer_idx)(63 downto 32));
                                        when others => null;
                                    end case;
                                end if;
                        end case;

                        axi_out_r.rresp <= "00";
                        axi_out_r.rvalid <= '1';

                        if s_axi_in.rready = '1' then
                            axi_state <= AXI_IDLE;
                        end if;

                    when AXI_WR_RESP =>
                        axi_out_r.bresp <= "00";
                        axi_out_r.bvalid <= '1';

                        if s_axi_in.bready = '1' then
                            axi_state <= AXI_IDLE;
                        end if;
                end case;
            end if;
        end if;
    end process;

end architecture rtl;
