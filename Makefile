KYOGRE ?= $(if $(wildcard /home/sky/Projects/kyogre/kyogre),/home/sky/Projects/kyogre/kyogre,/home/sky/projects/asm/kyogre)
HOST_ARCH := $(shell uname -m)
TARGET ?= $(if $(filter aarch64 arm64,$(HOST_ARCH)),aapcs64,sysv_x64)

.PHONY: all check check-both test test-smoke win32 test-win32 clean

all: rotom

rotom: src/main.asm $(wildcard src/*.asm)
	$(KYOGRE) build --target $(TARGET) --prune -I src src/main.asm -o $@.tmp
	chmod +x $@.tmp
	mv -f $@.tmp $@

WIN32_OUT ?= /mnt/c/Users/skyjohnson/rotom.exe

win32: rotom.exe
	@if [ -d "$$(dirname "$(WIN32_OUT)")" ]; then \
		cp -f rotom.exe "$(WIN32_OUT)" && chmod +x "$(WIN32_OUT)"; \
	fi

rotom.exe: src/win32/main.asm $(wildcard src/win32/*.asm) $(wildcard src/*.asm)
	$(KYOGRE) build --target aapcs64 -I src -I src/win32 src/win32/main.asm -o $@.tmp
	mv -f $@.tmp $@

test-win32: rotom.exe
	@wtmp=$$(wslpath -u "$$(cmd.exe /c 'echo %TEMP%' 2>/dev/null | tr -d '\r\n')"); \
	cp rotom.exe "$$wtmp/rotom_test.exe" && chmod +x "$$wtmp/rotom_test.exe" && \
	"$$wtmp/rotom_test.exe" --test-card --self-test && \
	"$$wtmp/rotom_test.exe" --self-test && \
	rm -f "$$wtmp/rotom_test.exe" && \
	echo "PASS test-win32 (native Windows 11 ARM64 PE32+ GUI + CascadiaMono TTF + ConPTY + Phosphor icons + 734k premul sweep)"

check: $(wildcard src/*.asm)
	@for f in src/*.asm; do \
		echo "Checking $$f..."; \
		$(KYOGRE) check --target $(TARGET) --contracts -I src "$$f" || exit 1; \
	done

check-both: $(wildcard src/*.asm)
	$(KYOGRE) check --target sysv_x64,aapcs64 --contracts -I src src/main.asm

tests/bin:
	mkdir -p tests/bin

test-smoke: tests/test_smoke.asm src/abi.asm src/linux.asm | tests/bin
	$(KYOGRE) check --target $(TARGET) --contracts -I src tests/test_smoke.asm
	$(KYOGRE) build --target $(TARGET) --prune -I src tests/test_smoke.asm -o tests/bin/test_smoke
	chmod +x tests/bin/test_smoke
	readelf -lW tests/bin/test_smoke | grep -q 'GNU_STACK.*RW '
	! readelf -lW tests/bin/test_smoke | grep -q 'RWE'
	./tests/bin/test_smoke

test: test-smoke
	@for t in tests/test_*.asm; do \
		base=$$(basename "$$t" .asm); \
		if [ "$$base" = "test_smoke" ]; then continue; fi; \
		echo "=== Running $$base ==="; \
		$(KYOGRE) check --target $(TARGET) --contracts -I src "$$t" || exit 1; \
		$(KYOGRE) build --target $(TARGET) --prune -I src "$$t" -o "tests/bin/$$base" || exit 1; \
		chmod +x "tests/bin/$$base"; \
		"./tests/bin/$$base" || exit 1; \
	done

clean:
	rm -rf rotom rotom.exe tests/bin build *.lst *.map *.ppm *.png
