.PHONY: build install clean icon

build:
	./build.sh

install:
	./build.sh --install

icon:
	bash scripts/make-icon.sh assets/icon.png build/AppIcon.icns

clean:
	rm -rf build
