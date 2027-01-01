NAME := RyukSign
PLATFORM := iphoneos
SCHEMES := RyukSign
TMP := $(TMPDIR)/$(NAME)
STAGE := $(TMP)/stage
APP := $(TMP)/Build/Products/Release-$(PLATFORM)

.PHONY: all clean maccatalyst $(SCHEMES)

all: $(SCHEMES)

clean:
	rm -rf $(TMP)
	rm -rf packages
	rm -rf Payload

$(SCHEMES):
	xcodebuild \
	    -project RyukSign.xcodeproj \
	    -scheme "$@" \
	    -configuration Release \
	    -arch arm64 \
	    -sdk $(PLATFORM) \
	    -derivedDataPath $(TMP) \
	    -skipPackagePluginValidation \
	    CODE_SIGNING_ALLOWED=NO \
	    ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO \
	    SUPPORTS_MACCATALYST=NO \
	    COMPILER_INDEX_STORE_ENABLE=NO \
	    SWIFT_COMPILATION_MODE=wholemodule COPY_PHASE_STRIP=YES STRIP_INSTALLED_PRODUCT=YES \
	    DEBUG_INFORMATION_FORMAT=dwarf \
	    RYUKSIGN_BUILD_COMMIT="$$(git rev-parse --short=7 HEAD 2>/dev/null || echo unknown)" \
	    RYUKSIGN_BUILD_DATE="$$(date -u +%Y%m%d%H%M)"

	rm -rf Payload
	rm -rf $(STAGE)/
	mkdir -p $(STAGE)/Payload

	mv "$(APP)/$@.app" "$(STAGE)/Payload/$@.app"

	# Bundled fixes must ship in BOTH the bundle root and Frameworks/:
	# self-signing once stripped/relocated the root copy and the app
	# then failed every sign with "Missing file: FilePickerFix.dylib".
	@for dylib in FilePickerFix.dylib SandboxEscapeBlock.dylib; do \
	    for dir in "$(STAGE)/Payload/$@.app" "$(STAGE)/Payload/$@.app/Frameworks"; do \
	        test -s "$$dir/$$dylib" || { echo "error: $$dylib missing from $$dir" >&2; exit 1; }; \
	    done; \
	done
	@echo "Bundled dylibs verified in bundle root and Frameworks/"
	python3 scripts/verify-bundled-dylibs.py "$(STAGE)/Payload/$@.app"
	# Arcade Games icon is bundled artwork, never a remote URL.
	@test -s "$(STAGE)/Payload/$@.app/ArcadeGames.png" \
	    || { echo "error: ArcadeGames.png missing from bundle root" >&2; exit 1; }
	@echo "Arcade Games icon verified in bundle"
	# EVERY alternate icon verified, not just the newest: Info.plist
	# declarations (both sections), loose @2x/@3x at the bundle root
	# (preview loads them; LaunchServices refuses name-only icons
	# after self-signing) and Assets.car renditions.
	python3 scripts/normalize-alternate-icons.py "$(STAGE)/Payload/$@.app"
	python3 scripts/verify-alternate-icons.py "$(STAGE)/Payload/$@.app"

	chmod -R 0755 "$(STAGE)/Payload/$@.app"
	codesign --force --sign - --timestamp=none "$(STAGE)/Payload/$@.app"

	rm -rf "$(STAGE)/Payload/$@.app/_CodeSignature"
	ln -sf "$(STAGE)/Payload" Payload
	
	mkdir -p packages
	zip -r9 "packages/WasmSign.ipa" Payload

	@for entry in \
	    "Payload/$@.app/FilePickerFix.dylib" \
	    "Payload/$@.app/Frameworks/FilePickerFix.dylib" \
	    "Payload/$@.app/SandboxEscapeBlock.dylib" \
	    "Payload/$@.app/Frameworks/SandboxEscapeBlock.dylib" \
	    "Payload/$@.app/ArcadeGames.png"; do \
	    unzip -l "packages/WasmSign.ipa" "$$entry" >/dev/null 2>&1 \
	        || { echo "error: $$entry missing from packages/WasmSign.ipa" >&2; exit 1; }; \
	done
	@echo "Bundled dylibs verified inside packages/WasmSign.ipa"
	# Same alternate-icon verification against the final IPA
	# itself: staging checks cannot catch a zip step that
	# dropped or mangled icon files/declarations.
	python3 scripts/verify-alternate-icons.py "packages/WasmSign.ipa"

maccatalyst:
	xcodebuild \
	    -project RyukSign.xcodeproj \
	    -scheme $(NAME) \
	    -configuration Release \
	    -destination "generic/platform=macOS,variant=Mac Catalyst" \
	    -derivedDataPath $(TMP)/maccatalyst \
	    -skipPackagePluginValidation \
	    CODE_SIGNING_ALLOWED=NO

	rm -rf $(STAGE)/Catalyst
	mkdir -p $(STAGE)/Catalyst
	cp -R "$(TMP)/maccatalyst/Build/Products/Release-maccatalyst/$(NAME).app" "$(STAGE)/Catalyst/"
	codesign --force --deep --sign - --timestamp=none \
	    --entitlements "RyukSign/Supporting Files/RyukSign-Catalyst.entitlements" \
	    "$(STAGE)/Catalyst/$(NAME).app"

	mkdir -p packages
	ditto -c -k --sequesterRsrc --keepParent "$(STAGE)/Catalyst/$(NAME).app" "packages/$(NAME)_Catalyst.zip"
