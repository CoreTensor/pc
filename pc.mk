# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-P-2.0
#
# PC legacy peripheral build and test rules

CT_GROUP := pc

-include $(COMMON)/sources.mk
include sources.mk
include tests/skip.mk
include tests/tests.mk

PC_VHDL_ALL := $(COMMON_PKGS) $(PC_PKGS) $(PC_RTL)

$(eval $(call GROUP_RULES,pc,PC,tests))

check: check-pc
lint: lint-pc
analyze: analyze-pc
unit-tests: unit-tests-pc

clean: clean-work

help::
	@echo "pc targets:"
	@echo "  check              Lint (--warn-error) + unit tests"
	@echo "  lint               Lint only"
	@echo "  unit-tests         Unit tests only"
	@echo ""

.PHONY: check lint analyze unit-tests clean
