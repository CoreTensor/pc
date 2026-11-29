# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-P-2.0
#
# PC test discovery
# Auto-discover PC tests from tests/vunit/

PC_TESTS_ALL := $(patsubst tests/vunit/tb_%.vhd,%,$(wildcard tests/vunit/tb_*.vhd))
PC_TESTS_ENABLED := $(filter-out $(BROKEN_PC) $(QUIRKS_PC),$(PC_TESTS_ALL))
