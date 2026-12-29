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

	chmod -R 0755 "$(STAGE)/Payload/$@.app"
	codesign --force --sign - --timestamp=none "$(STAGE)/Payload/$@.app"

	rm -rf "$(STAGE)/Payload/$@.app/_CodeSignature"
	ln -sf "$(STAGE)/Payload" Payload
	
	mkdir -p packages
	zip -r9 "packages/WasmSign.ipa" Payload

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
