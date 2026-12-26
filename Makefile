.PHONY: build install clean icon selftest

build:
	./build.sh

install:
	./build.sh --install

icon:
	bash scripts/make-icon.sh assets/icon.png build/AppIcon.icns

selftest:
	./scripts/run-selftest.sh

clean:
	rm -rf build
