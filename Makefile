# Copyright (C) 2026 Johnathon Weare
# Author: Johnathon Weare <jrweare@gmail.com>
# SPDX-License-Identifier: GPL-2.0-only

EMACS ?= emacs
BATCH = $(EMACS) --batch -L .

.PHONY: all check compile test clean

all: check

compile:
	$(BATCH) --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile rattle-mode.el rattle-mode-test.el

test:
	$(BATCH) -l ert -l rattle-mode-test -f ert-run-tests-batch-and-exit

check: clean compile test

clean:
	rm -f *.elc
