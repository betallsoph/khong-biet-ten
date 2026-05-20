.PHONY: metal build clean

metal:
	@./Scripts/build-metal.sh

build: metal
	xcodebuild -scheme zzbooth -destination 'platform=macOS' build

clean:
	xcodebuild -scheme zzbooth clean
