CC ?= cc
CFLAGS ?= -O2
WARN = -std=c99 -pedantic -Wall -Wextra -Wshadow -Wconversion -Wstrict-prototypes
SAN = -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all

all: build/xase build/libxase.a

build:
	mkdir -p build

build/xase.o: c/xase.c c/xase.h | build
	$(CC) $(WARN) $(CFLAGS) -ffreestanding -c c/xase.c -o $@

build/libxase.a: build/xase.o
	$(AR) rcs $@ build/xase.o

build/xase: cli/main.c c/xase.h build/libxase.a
	$(CC) $(WARN) $(CFLAGS) cli/main.c build/libxase.a -o $@

build/xase-san: cli/main.c c/xase.c c/xase.h | build
	$(CC) $(WARN) $(SAN) cli/main.c c/xase.c -o $@

build/test: c/tests/test.c c/xase.c c/xase.h | build
	$(CC) $(WARN) $(SAN) c/tests/test.c c/xase.c -o $@

test: build/test build/xase-san
	build/test
	python3 cli/tests/cli.py build/xase-san

# .NET SDK が要る。C の参照実装と同じ結果になるかを調べる
test-csharp: build/test
	build/test --vectors > build/vectors.txt
	dotnet build csharp/tests -c Release --artifacts-path build/csharp -v q -nologo
	dotnet build/csharp/bin/tests/release/tests.dll < build/vectors.txt

# Node.js 22.18 以降が要る
test-ts: build/test
	build/test --vectors > build/vectors.txt
	node ts/tests/test.ts < build/vectors.txt

# Lua 5.1、5.4、LuaJIT、Luau のうち、入っているものすべてで調べる
test-lua: build/test
	build/test --vectors > build/vectors.txt
	python3 lua/tests/luau.py < build/vectors.txt > build/vectors.luau
	for lua in lua5.1 lua5.4 luajit; do ! command -v $$lua >/dev/null || $$lua lua/tests/test.lua < build/vectors.txt || exit 1; done
	! command -v luau >/dev/null || luau lua/tests/test.lua

# JDK 8 以降が要る。本体は Java 8 の文法でコンパイルできるかも調べる
test-java: build/test
	build/test --vectors > build/vectors.txt
	javac -Xlint:all,-options -Werror --release 8 -d build/java8 java/Xase.java
	javac -Xlint:all -Werror -d build/java java/Xase.java java/tests/XaseTest.java
	java -cp build/java io.github.kirinakuni.xase.XaseTest < build/vectors.txt

# Gleam と Node.js が要る。JavaScript に出力したもので調べる
test-gleam: build/test
	build/test --vectors > build/vectors.txt
	cd gleam && gleam build --target javascript
	cd gleam && node test/vectors.mjs < ../build/vectors.txt

clean:
	rm -rf build

.PHONY: all test test-csharp test-ts test-lua test-java test-gleam clean
