.PHONY: build app app-debug run dmg release clean

build:
	swift build

app-debug:
	bash Scripts/bundle-app.sh debug 0

app:
	bash Scripts/bundle-app.sh release 0

dmg:
	bash Scripts/bundle-app.sh release 1

release:
	bash Scripts/release.sh

run: app-debug
	open build/StratChat.app

clean:
	rm -rf .build build
