CC ?= cc
CFLAGS ?= -O2
WARN = -std=c99 -pedantic -Wall -Wextra -Wshadow -Wconversion -Wstrict-prototypes
SAN = -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all

all: build/xase build/libxase.a

build:
	mkdir -p build

build/xase.o: src/xase.c src/xase.h | build
	$(CC) $(WARN) $(CFLAGS) -ffreestanding -c src/xase.c -o $@

build/libxase.a: build/xase.o
	$(AR) rcs $@ build/xase.o

build/xase: cli/main.c src/xase.h build/libxase.a
	$(CC) $(WARN) $(CFLAGS) cli/main.c build/libxase.a -o $@

build/xase-san: cli/main.c src/xase.c src/xase.h | build
	$(CC) $(WARN) $(SAN) cli/main.c src/xase.c -o $@

build/test: tests/test.c src/xase.c src/xase.h | build
	$(CC) $(WARN) $(SAN) tests/test.c src/xase.c -o $@

test: build/test build/xase-san
	build/test
	python3 tests/cli.py build/xase-san

clean:
	rm -rf build

.PHONY: all test clean
