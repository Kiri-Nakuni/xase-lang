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
	$(MAKE) --no-print-directory check-vectors

# 照合用のベクトル tests/vectors.txt。単体テストの入力すべてと、乱数で作った100万件のうち
# 先頭2000件と結果の形が新しいものを収める。参照実装の解析結果を変えたら作り直す
VECTORS = build/test --vectors 1000000 | python3 tests/vectors.py build/vectors-head.txt 2000

vectors: build/test
	build/test --vectors 0 > build/vectors-head.txt
	$(VECTORS) > tests/vectors.txt

check-vectors: build/test
	build/test --vectors 0 > build/vectors-head.txt
	$(VECTORS) > build/vectors-check.txt
	cmp build/vectors-check.txt tests/vectors.txt || (echo 'tests/vectors.txt が古い。make vectors で作り直す' && false)

# 以下は、tests/vectors.txt と同じ結果になるかを調べる。より多くの入力で調べるには、
# build/test --vectors 回数 [種] の出力を標準入力に渡す

# .NET SDK が要る
test-csharp:
	dotnet build csharp/tests -c Release --artifacts-path build/csharp -v q -nologo
	dotnet build/csharp/bin/tests/release/tests.dll < tests/vectors.txt

# Node.js 22.18 以降が要る
test-ts:
	node ts/tests/test.ts < tests/vectors.txt

# Lua 5.1、5.4、LuaJIT、Luau のうち、入っているものすべてで調べる
test-lua:
	mkdir -p build
	python3 lua/tests/luau.py < tests/vectors.txt > build/vectors.luau
	for lua in lua5.1 lua5.4 luajit; do ! command -v $$lua >/dev/null || $$lua lua/tests/test.lua < tests/vectors.txt || exit 1; done
	! command -v luau >/dev/null || luau lua/tests/test.lua

# JDK 8 以降が要る。本体は Java 8 の文法でコンパイルできるかも調べる
test-java:
	javac -Xlint:all,-options -Werror --release 8 -d build/java8 java/Xase.java
	javac -Xlint:all -Werror -d build/java java/Xase.java java/tests/XaseTest.java
	java -cp build/java io.github.kirinakuni.xase.XaseTest < tests/vectors.txt

# Gleam と Node.js が要る。JavaScript に出力したもので調べる
test-gleam:
	cd gleam && gleam build --target javascript
	cd gleam && node test/vectors.mjs < ../tests/vectors.txt

# x86-64 のアセンブリ版。C のテストと CLI のテストを、c/xase.c の代わりにリンクして回し、
# 照合用の出力が C 版と1バイトも違わないことと、入力の外を読まないことを調べる
build/xase-asm.o: asm/xase_x86_64.S | build
	$(CC) -c asm/xase_x86_64.S -o $@

build/test-asm: c/tests/test.c c/xase.h build/xase-asm.o
	$(CC) $(WARN) -g -O1 c/tests/test.c build/xase-asm.o -o $@

build/xase-asm: cli/main.c c/xase.h build/xase-asm.o
	$(CC) $(WARN) -O2 cli/main.c build/xase-asm.o -o $@

build/guard-asm: asm/tests/guard.c c/xase.h build/xase-asm.o
	$(CC) $(WARN) -g -O1 asm/tests/guard.c build/xase-asm.o -o $@

test-asm: build/test build/test-asm build/xase-asm build/guard-asm
	build/test-asm
	build/test --vectors 300000 > build/vectors.txt
	build/test-asm --vectors 300000 > build/vectors-asm.txt
	cmp build/vectors.txt build/vectors-asm.txt
	python3 cli/tests/cli.py build/xase-asm
	build/guard-asm

clean:
	rm -rf build

.PHONY: all test vectors check-vectors test-csharp test-ts test-lua test-java test-gleam test-asm clean
