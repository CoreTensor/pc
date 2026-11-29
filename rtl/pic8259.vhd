-- SPDX-FileCopyrightText: 2026 CoreTensor Inc.
-- SPDX-License-Identifier: CERN-OHL-P-2.0
--
-- File: pic8259.vhd
-- Standard: VHDL-2008
-- Dual 8259 PIC (Master + Slave cascade)
--
-- Master ports 0x20-0x21, Slave ports 0xA0-0xA1.
-- Slave cascaded on master IRQ2. ICW1-4 init FSM.
-- Priority resolver. IRQ mapping: 0=PIT, 1=KB, 2=cascade, 4=COM1, 8=RTC, 12=mouse.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.io_port_pkg.all;
use work.safe_numeric_pkg.all;

entity pic8259 is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;

        -- Master PIO (0x20-0x21)
        master_pio_in  : in  pio_slave_in_t;
        master_pio_out : out pio_slave_out_t;

        -- Slave PIO (0xA0-0xA1)
        slave_pio_in   : in  pio_slave_in_t;
        slave_pio_out  : out pio_slave_out_t;

        -- IRQ inputs (active high, directly from peripherals)
        irq_in : in  std_logic_vector(15 downto 0);

        -- Interrupt output to CPU (active high)
        intr_out    : out std_logic;
        intr_vector : out std_logic_vector(7 downto 0);
        intr_ack    : in  std_logic
    );
end entity pic8259;

architecture rtl of pic8259 is

    -- Per-PIC state
    type init_phase_t is (INIT_IDLE, INIT_ICW2, INIT_ICW3, INIT_ICW4);

    type pic_state_t is record
        init_phase  : init_phase_t;
        vector_base : unsigned(7 downto 0);  -- ICW2: base vector (aligned to 8)
        imr         : std_logic_vector(7 downto 0);  -- OCW1: Interrupt Mask Register
        irr         : std_logic_vector(7 downto 0);  -- Interrupt Request Register
        isr         : std_logic_vector(7 downto 0);  -- In-Service Register
        icw4_aeoi   : std_logic;  -- Auto EOI mode
        read_isr    : std_logic;  -- OCW3: 0=read IRR, 1=read ISR
    end record pic_state_t;

    constant PIC_INIT : pic_state_t := (
        init_phase  => INIT_IDLE,
        vector_base => (others => '0'),
        imr         => (others => '1'),  -- All masked by default
        irr         => (others => '0'),
        isr         => (others => '0'),
        icw4_aeoi   => '0',
        read_isr    => '0'
    );

    signal master : pic_state_t := PIC_INIT;
    signal slave  : pic_state_t := PIC_INIT;

    -- Edge detection for IRQ inputs
    signal irq_prev : std_logic_vector(15 downto 0) := (others => '0');

    -- Priority resolver: returns lowest-numbered unmasked IRR bit
    -- that has higher priority (lower index) than any in-service IRQ.
    function find_highest_irq(irr : std_logic_vector(7 downto 0);
                               imr : std_logic_vector(7 downto 0);
                               isr : std_logic_vector(7 downto 0))
        return integer is
        variable isr_prio : integer := 8;  -- No ISR = lowest priority sentinel
    begin
        -- Find highest-priority (lowest index) in-service IRQ
        for i in 0 to 7 loop
            if isr(i) = '1' then
                isr_prio := i;
                exit;
            end if;
        end loop;
        -- Only return IRQ with strictly higher priority (lower index)
        for i in 0 to 7 loop
            if irr(i) = '1' and imr(i) = '0' and i < isr_prio then
                return i;
            end if;
        end loop;
        return -1;
    end function;

    signal master_irq_num : integer range -1 to 7;
    signal slave_irq_num  : integer range -1 to 7;
    signal pending_vector : std_logic_vector(7 downto 0) := (others => '0');
    signal pending_intr   : std_logic := '0';

begin

    -- Single process for all PIC state
    process(clk)
        variable port_off : std_logic;
        variable wdata    : std_logic_vector(7 downto 0);
        variable m_irq    : integer range -1 to 7;
        variable s_irq    : integer range -1 to 7;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                master   <= PIC_INIT;
                slave    <= PIC_INIT;
                irq_prev <= (others => '0');
                pending_intr   <= '0';
                pending_vector <= (others => '0');
            else
                -- Edge detect IRQ inputs → set IRR
                for i in 0 to 7 loop
                    if irq_in(i) = '1' and irq_prev(i) = '0' then
                        master.irr(i) <= '1';
                    end if;
                    if irq_in(i + 8) = '1' and irq_prev(i + 8) = '0' then
                        slave.irr(i) <= '1';
                    end if;
                end loop;
                irq_prev <= irq_in;

                -- Slave → Master cascade: if slave has pending unmasked IRQ, set master IRQ2
                s_irq := find_highest_irq(slave.irr, slave.imr, slave.isr);
                if s_irq >= 0 then
                    master.irr(2) <= '1';
                else
                    master.irr(2) <= '0';
                end if;

                -- Priority resolution
                m_irq := find_highest_irq(master.irr, master.imr, master.isr);
                if m_irq >= 0 then
                    if m_irq = 2 and s_irq >= 0 then
                        -- Cascade: vector from slave
                        pending_vector <= std_logic_vector(slave.vector_base + to_unsigned(s_irq, 8));
                    else
                        pending_vector <= std_logic_vector(master.vector_base + to_unsigned(m_irq, 8));
                    end if;
                    pending_intr <= '1';
                else
                    pending_intr <= '0';
                end if;

                -- Interrupt acknowledge
                if intr_ack = '1' then
                    m_irq := find_highest_irq(master.irr, master.imr, master.isr);
                    if m_irq >= 0 then
                        master.irr(m_irq) <= '0';
                        if master.icw4_aeoi = '0' then
                            master.isr(m_irq) <= '1';
                        end if;

                        if m_irq = 2 then
                            -- Cascade: also acknowledge slave
                            s_irq := find_highest_irq(slave.irr, slave.imr, slave.isr);
                            if s_irq >= 0 then
                                slave.irr(s_irq) <= '0';
                                if slave.icw4_aeoi = '0' then
                                    slave.isr(s_irq) <= '1';
                                end if;
                            end if;
                        end if;
                    end if;
                    pending_intr <= '0';
                end if;

                ---------------------------------------------------------------
                -- Master PIO register interface
                ---------------------------------------------------------------
                master_pio_out.ready <= '0';
                master_pio_out.rdata <= (others => '0');

                if master_pio_in.rd = '1' or master_pio_in.wr = '1' then
                    port_off := master_pio_in.addr(0);
                    wdata := master_pio_in.wdata(7 downto 0);
                    master_pio_out.ready <= '1';

                    if master_pio_in.wr = '1' then
                        if port_off = '0' then  -- Port 0x20
                            if wdata(4) = '1' then
                                -- ICW1
                                master.init_phase <= INIT_ICW2;
                                master.imr <= (others => '1');
                                master.isr <= (others => '0');
                                master.irr <= (others => '0');
                                irq_prev(7 downto 0) <= irq_in(7 downto 0);
                            elsif wdata(3) = '0' then
                                -- OCW2
                                if wdata(7 downto 5) = "001" then
                                    -- Non-specific EOI
                                    for i in 0 to 7 loop
                                        if master.isr(i) = '1' then
                                            master.isr(i) <= '0';
                                            exit;
                                        end if;
                                    end loop;
                                elsif wdata(7 downto 5) = "011" then
                                    -- Specific EOI
                                    master.isr(safe_to_nat(unsigned(wdata(2 downto 0)))) <= '0';
                                end if;
                            else
                                -- OCW3
                                if wdata(1 downto 0) = "10" then
                                    master.read_isr <= '0';  -- Read IRR
                                elsif wdata(1 downto 0) = "11" then
                                    master.read_isr <= '1';  -- Read ISR
                                end if;
                            end if;
                        else  -- Port 0x21
                            case master.init_phase is
                                when INIT_ICW2 =>
                                    master.vector_base <= unsigned(wdata);
                                    master.init_phase <= INIT_ICW3;
                                when INIT_ICW3 =>
                                    master.init_phase <= INIT_ICW4;
                                when INIT_ICW4 =>
                                    master.icw4_aeoi <= wdata(1);
                                    master.init_phase <= INIT_IDLE;
                                when INIT_IDLE =>
                                    master.imr <= wdata;  -- OCW1
                            end case;
                        end if;
                    elsif master_pio_in.rd = '1' then
                        if port_off = '0' then
                            if master.read_isr = '1' then
                                master_pio_out.rdata(7 downto 0) <= master.isr;
                            else
                                master_pio_out.rdata(7 downto 0) <= master.irr;
                            end if;
                        else
                            master_pio_out.rdata(7 downto 0) <= master.imr;
                        end if;
                    end if;
                end if;

                ---------------------------------------------------------------
                -- Slave PIO register interface (same logic)
                ---------------------------------------------------------------
                slave_pio_out.ready <= '0';
                slave_pio_out.rdata <= (others => '0');

                if slave_pio_in.rd = '1' or slave_pio_in.wr = '1' then
                    port_off := slave_pio_in.addr(0);
                    wdata := slave_pio_in.wdata(7 downto 0);
                    slave_pio_out.ready <= '1';

                    if slave_pio_in.wr = '1' then
                        if port_off = '0' then
                            if wdata(4) = '1' then
                                slave.init_phase <= INIT_ICW2;
                                slave.imr <= (others => '1');
                                slave.isr <= (others => '0');
                                slave.irr <= (others => '0');
                                irq_prev(15 downto 8) <= irq_in(15 downto 8);
                            elsif wdata(3) = '0' then
                                if wdata(7 downto 5) = "001" then
                                    for i in 0 to 7 loop
                                        if slave.isr(i) = '1' then
                                            slave.isr(i) <= '0';
                                            exit;
                                        end if;
                                    end loop;
                                elsif wdata(7 downto 5) = "011" then
                                    slave.isr(safe_to_nat(unsigned(wdata(2 downto 0)))) <= '0';
                                end if;
                            else
                                if wdata(1 downto 0) = "10" then
                                    slave.read_isr <= '0';
                                elsif wdata(1 downto 0) = "11" then
                                    slave.read_isr <= '1';
                                end if;
                            end if;
                        else
                            case slave.init_phase is
                                when INIT_ICW2 =>
                                    slave.vector_base <= unsigned(wdata);
                                    slave.init_phase <= INIT_ICW3;
                                when INIT_ICW3 =>
                                    slave.init_phase <= INIT_ICW4;
                                when INIT_ICW4 =>
                                    slave.icw4_aeoi <= wdata(1);
                                    slave.init_phase <= INIT_IDLE;
                                when INIT_IDLE =>
                                    slave.imr <= wdata;
                            end case;
                        end if;
                    elsif slave_pio_in.rd = '1' then
                        if port_off = '0' then
                            if slave.read_isr = '1' then
                                slave_pio_out.rdata(7 downto 0) <= slave.isr;
                            else
                                slave_pio_out.rdata(7 downto 0) <= slave.irr;
                            end if;
                        else
                            slave_pio_out.rdata(7 downto 0) <= slave.imr;
                        end if;
                    end if;
                end if;
            end if;
        end if;
    end process;

    intr_out    <= pending_intr;
    intr_vector <= pending_vector;

end architecture rtl;
