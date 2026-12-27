OUT := build/standard
APP_ID := io.github.rayout.stageleft
SIGN_ID ?= -

APP := $(OUT)/StageLeft.app
BUNDLE := $(APP)/Contents
ARCH := $(shell uname -m)
SOURCES := $(sort $(wildcard Sources/*.swift))
SWIFT := xcrun swiftc -swift-version 5 -parse-as-library -target $(ARCH)-apple-macosx14.0 -module-cache-path "$(CURDIR)/build/swift-cache"
TESTS := $(patsubst Tests/%.swift,$(OUT)/%,$(wildcard Tests/*.swift))

.PHONY: all app verify test render zip tools sign film-assets
all: app
app: $(BUNDLE)/_CodeSignature/CodeResources
verify: app
	@test "$$(plutil -extract version raw App/WhatsNew.json)" = "$$(plutil -extract CFBundleShortVersionString raw $(BUNDLE)/Info.plist)" || { echo "Update App/WhatsNew.json for this version"; exit 1; }
	plutil -lint $(BUNDLE)/Info.plist $(BUNDLE)/Resources/ru.lproj/InfoPlist.strings
	codesign --verify --strict --verbose=2 "$(APP)"
	file "$(BUNDLE)/MacOS/StageLeft"

$(OUT):
	mkdir -p "$@"

$(OUT)/StageLeft: $(SOURCES) App/Main.swift Makefile | $(OUT)
	$(SWIFT) -O -whole-module-optimization -module-name StageLeft $(SOURCES) App/Main.swift -o "$@"

$(OUT)/MakeIcon: Sources/Brand.swift App/MakeIcon.swift | $(OUT)
	$(SWIFT) $^ -o "$@"

$(OUT)/StageLeft.icns: $(OUT)/MakeIcon
	./$(OUT)/MakeIcon $(OUT)/StageLeft.iconset
	iconutil --convert icns -o "$@" $(OUT)/StageLeft.iconset

# Re-sign even when only SIGN_ID changed. Never ship a stale ad hoc signature.
$(BUNDLE)/_CodeSignature/CodeResources: $(OUT)/StageLeft $(OUT)/StageLeft.icns App/Info.plist App/ru.lproj/InfoPlist.strings sign
	mkdir -p "$(BUNDLE)/MacOS" "$(BUNDLE)/Resources/ru.lproj"
	cp $(OUT)/StageLeft "$(BUNDLE)/MacOS/StageLeft"
	cp App/Info.plist "$(BUNDLE)/Info.plist"
	cp $(OUT)/StageLeft.icns "$(BUNDLE)/Resources/"
	cp App/ru.lproj/InfoPlist.strings "$(BUNDLE)/Resources/ru.lproj/"
	codesign --force --sign "$(SIGN_ID)" --identifier "$(APP_ID)" --timestamp=none "$(APP)"
$(OUT)/%: Tests/%.swift $(SOURCES) Makefile | $(OUT)
	$(SWIFT) $(SOURCES) "$<" -o "$@"

# Compile the fixture and its probes in one file. This lets test extensions
# seed the switcher without installing a global keyboard or mouse monitor.
$(OUT)/PreviewBench: $(SOURCES) Tests/Support/PreviewBench.swift Makefile | $(OUT)
	@for source in $(filter %.swift,$^); do cat "$$source"; echo; done | \
	    $(SWIFT) -O -whole-module-optimization -module-name PreviewBench - -o "$@"

CHECKS := $(addprefix $(OUT)/,CoreTests DragTest PolicyTests SnapshotTests WindowActionTests AppDockTests)
test: $(CHECKS)
	@set -e; for check in $(CHECKS); do "./$$check"; done

tools: $(TESTS)

render: $(OUT)/Render
	./$(OUT)/Render $(OUT)/render-ru -AppleLanguages '(ru)'
	./$(OUT)/Render $(OUT)/render-en -AppleLanguages '(en)'

zip: verify
	ditto -c -k --keepParent --sequesterRsrc "$(APP)" $(OUT)/StageLeft.zip

build/FilmShots: $(SOURCES) Tools/Film/Canvas.swift Tools/Film/Posters.swift Tools/Film/Shots.swift
	mkdir -p build/film
	$(SWIFT) -O $^ -o "$@"

film-assets: build/FilmShots $(OUT)/StageLeft.icns
	mkdir -p build/film
	cp $(OUT)/StageLeft.iconset/icon_512x512@2x.png build/film/logo.png
	./build/FilmShots -AppleLanguages '(en)'
	./build/FilmShots --ru -AppleLanguages '(ru)'

build/MakeFilm: Tools/Film/Canvas.swift Tools/Film/Sequence.swift Tools/Film/Export.swift
	mkdir -p build/film
	$(SWIFT) -O $^ -o "$@"

.PHONY: film-proof
film-proof: build/MakeFilm
	./build/MakeFilm --proof
	./build/MakeFilm --proof --ru

.PHONY: universal dmg release
universal:
	bash Tools/Release.sh

dmg:
	bash Tools/Release.sh --dmg

release:
	bash Tools/Release.sh --release
