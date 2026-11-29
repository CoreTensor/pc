# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-P-2.0
#
# PC legacy peripheral sources (ISA bridge southbridge)

ifndef PC_SOURCES_MK
PC_SOURCES_MK := 1
# Self-locating: paths below are relative to this file's directory,
# so an integration repo can include it from a submodule.
PC_DIR := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

PC_PKGS := $(PC_DIR)/rtl/io_port_pkg.vhd \
           $(PC_DIR)/rtl/acpi_tables_pkg.vhd

PC_RTL := $(PC_DIR)/rtl/io_port_decoder.vhd \
          $(PC_DIR)/rtl/pit8254.vhd \
          $(PC_DIR)/rtl/pic8259.vhd \
          $(PC_DIR)/rtl/ioapic.vhd \
          $(PC_DIR)/rtl/hpet.vhd \
          $(PC_DIR)/rtl/pm_timer.vhd \
          $(PC_DIR)/rtl/rtc_cmos.vhd \
          $(PC_DIR)/rtl/uart16550.vhd \
          $(PC_DIR)/rtl/ps2_ctrl.vhd \
          $(PC_DIR)/rtl/legacy_bridge.vhd
endif
