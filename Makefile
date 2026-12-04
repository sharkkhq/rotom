KYOGRE ?= $(if $(wildcard /home/sky/Projects/kyogre/kyogre),/home/sky/Projects/kyogre/kyogre,/home/sky/projects/asm/kyogre)
HOST_ARCH := $(shell uname -m)
TARGET ?= $(if $(filter aarch64 arm64,$(HOST_ARCH)),aapcs64,sysv_x64)

.PHONY: all check check-both test test-smoke clean

all: rotom

rotom: src/main.asm $(wildcard src/*.asm)
	$(KYOGRE) build --target $(TARGET) --prune -I src src/main.asm -o $@.tmp
	chmod +x $@.tmp
	mv -f $@.tmp $@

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
	rm -rf rotom tests/bin build *.lst *.map *.ppm *.png
