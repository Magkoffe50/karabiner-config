SWIFTC ?= /usr/bin/swiftc

all: bin/focus-center

bin/%: src/%.swift
	@mkdir -p bin
	$(SWIFTC) -O -o $@ $<

clean:
	rm -f bin/focus-center

.PHONY: all clean
