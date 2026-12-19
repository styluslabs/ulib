# Makefile fragment for iOS app build - v. 2019-06-07
# use ios-deploy to deploy the resulting app
# debugging can be accomplished in Xcode by connecting to running app
# ref: https://vojtastavik.com/2018/10/15/building-ios-app-without-xcode/

UNAME_S := $(shell uname -s)
# App Store Connect upload script, next to this file
ASC_UPLOAD := python3 $(dir $(lastword $(MAKEFILE_LIST)))asc_upload.py
SIM ?= 0
# iPhoneOS 27 SDK libc++ requires iOS 15+ (warns "selected platform is no longer supported" otherwise)
IOS_MIN ?= 15.0

ifneq ($(UNAME_S), Darwin)
# Linux cross build: Debian clang + lld, iPhoneOS.sdk extracted from Xcode .xip w/
#  ~/styluslabs/syncscribble/ios/extract_ios_sdk.py (IOS_SDK dir contains iPhoneOS.sdk and
#  clang-rt -> .../usr/lib/clang/<ver>/lib/darwin from Xcode), zsign for signing, ideviceinstaller for
#  `make IOS=1 deploy`.  No ibtool or actool: XIB is replaced by UILaunchScreen (iOS 14+) in Info.plist and app
#  icons are generated as loose PNGs (CFBundleIconFiles) instead of Assets.car, unless the project supplies an
#  Assets.car made by actool on macOS (in IOSRES, w/ ICON1024 unset)
ifneq ($(SIM), 0)
  $(error iOS simulator build not supported on Linux)
endif
IOS_SDK ?= $(HOME)/ios-sdk
SDKROOT = $(IOS_SDK)/iPhoneOS.sdk
TARGET_ARCH = arm64-apple-ios$(IOS_MIN)
CLANG = clang++ -target $(TARGET_ARCH) -isysroot $(SDKROOT)
CROSS_LDFLAGS = -fuse-ld=lld $(IOS_SDK)/clang-rt/libclang_rt.ios.a
# SDK headers (e.g. os_log) use Apple clang only attributes like stack_protector_ignore
CFLAGS += -Wno-unknown-attributes
AR = llvm-ar rcs
ARFLAGS =
STRIP = llvm-strip
# dSYM for symbolicating crash reports (from the unstripped exe, which has the debug map) and where `make IOS=1
#  appstore` archives it: <bundle id>-<version>-<build>-<UUID>.dSYM (keep for every uploaded build; lld UUIDs
#  all start w/ 4C4C44, "LLD")
DSYMUTIL = dsymutil
IOS_DSYM_ARCHIVE ?= $(IOS_SDK)/dsyms
XCASSETS =
XIB =
# MinimumOSVersion always set to IOS_MIN (deployment target the code is compiled for); build info keys Xcode
#  adds to Info.plist (App Store checks them): SDK values from the SDK, Xcode values from
#  the Xcode the SDK was extracted from (IOS_XCODE, needs Contents/version.plist), BuildMachineOSBuild =
#  latest macOS release (27.3 as of 2026-12-19; override w/ BUILD_MACHINE_OS_BUILD)
IOS_XCODE ?= $(IOS_SDK)/Xcode.app
BUILD_MACHINE_OS_BUILD ?= 26C62
PLIST_GET = python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))[sys.argv[2]])'
IOS_SDK_VERSION := $(shell $(PLIST_GET) $(SDKROOT)/SDKSettings.plist Version)
IOS_SDK_BUILD := $(shell $(PLIST_GET) $(SDKROOT)/System/Library/CoreServices/SystemVersion.plist ProductBuildVersion)
XCODE_VERSION := $(shell $(PLIST_GET) $(IOS_XCODE)/Contents/version.plist CFBundleShortVersionString)
XCODE_BUILD := $(shell $(PLIST_GET) $(IOS_XCODE)/Contents/version.plist ProductBuildVersion)
# DTXcode: 4 digits, e.g. 27.2 -> 2720, 16.2.1 -> 1621
DTXCODE := $(shell printf '%02d%d%d' $(subst ., ,$(XCODE_VERSION)) 0 0 | cut -c1-4)
PLIST_DTKEYS = python3 -c 'import plistlib,sys; f=sys.argv[1]; d=plistlib.load(open(f,"rb")); \
  d.update(zip(sys.argv[2::2], sys.argv[3::2])); plistlib.dump(d, open(f,"wb"))' $(TGTDIR)/Info.plist \
  DTPlatformName iphoneos DTPlatformVersion $(IOS_SDK_VERSION) DTPlatformBuild $(IOS_SDK_BUILD) \
  DTSDKName iphoneos$(IOS_SDK_VERSION) DTSDKBuild $(IOS_SDK_BUILD) DTCompiler com.apple.compilers.llvm.clang.1_0 \
  DTXcode $(DTXCODE) DTXcodeBuild $(XCODE_BUILD) BuildMachineOSBuild $(BUILD_MACHINE_OS_BUILD) \
  MinimumOSVersion $(IOS_MIN)
PLIST_FIXUP = perl -0777 -pi -e 's{<key>UILaunchStoryboardName</key>\s*<string>[^<]*</string>}{<key>UILaunchScreen</key>\n\t<dict/>}' $(TGTDIR)/Info.plist && \
  $(PLIST_DTKEYS)
# app icons: loose PNGs generated from single 1024x1024 icon (ICON1024) - names must match CFBundleIconFiles
ICONSIZES = 60x60@2x:120 60x60@3x:180 76x76@2x:152 83.5x83.5@2x:167
ICONPNGS = $(if $(ICON1024),$(foreach s,$(ICONSIZES),$(OBJDIR)/icons/AppIcon$(word 1,$(subst :, ,$(s))).png))
# signing: IOS_SIGN_KEY (.p12, or PEM private key w/ IOS_SIGN_CERT = .cer/.pem), IOS_SIGN_PASS (if needed), and
#  PROVISIONING_PROFILE - set in $(IOS_SIGNING)/signing.mk (read if present) or on make command line; ad-hoc
#  signature (won't install on device) if IOS_SIGN_KEY not set
IOS_SIGNING ?= $(IOS_SDK)/signing
-include $(IOS_SIGNING)/signing.mk
ifneq ($(IOS_SIGN_KEY),)
  SIGN = zsign -q -f -k $(IOS_SIGN_KEY) $(if $(IOS_SIGN_CERT),-c $(IOS_SIGN_CERT)) \
    $(if $(IOS_SIGN_PASS),-p '$(IOS_SIGN_PASS)') -m $(PROVISIONING_PROFILE) -e $(XCENT) $(TGTDIR)
else
  SIGN = @echo "*** IOS_SIGN_KEY not set - ad-hoc signing only" && zsign -q -f -a $(TGTDIR)
endif
# App Store distribution: `make IOS=1 appstore` copies the (dev signed) app and re-signs the copy w/
#  IOS_DIST_KEY (+ IOS_DIST_CERT, IOS_DIST_PASS), IOS_DIST_PROFILE (App Store profile; default from
#  IOS_DIST_PROFILE_<bundle id> in signing.mk, bundle id = IOS_BUNDLE_ID set by project) and XCENT_DIST
#  entitlements (set by project), giving $(BUILDDIR)/appstore/$(TARGET).ipa for upload
IOS_DIST_PROFILE ?= $(IOS_DIST_PROFILE_$(IOS_BUNDLE_ID))
APPSTORE_SIGN = zsign -q -f -k $(IOS_DIST_KEY) $(if $(IOS_DIST_CERT),-c $(IOS_DIST_CERT)) \
  $(if $(IOS_DIST_PASS),-p '$(IOS_DIST_PASS)') -m $(IOS_DIST_PROFILE) -e $(XCENT_DIST)

else
# run `xcrun --sdk iphoneos --find clang` to get path to clang
# run `xcrun --sdk iphoneos --show-sdk-path` to get arg for -isysroot
XCODE = /Applications/Xcode.app/Contents/Developer
ifneq ($(SIM), 0)
  SDKROOT = $(XCODE)/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk
  TARGET_ARCH = x86_64-apple-ios12.0-simulator
  ARCH_ONLY = x86_64
# no signing id need for sim; mobileprovision file also not needed
  CODESIGN = /usr/bin/codesign --force --sign - --timestamp=none
  XCENT = ios/Sim.app.xcent
else
  SDKROOT = $(XCODE)/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk
  TARGET_ARCH = arm64-apple-ios12.0
  ARCH_ONLY = arm64
endif
CLANG = $(XCODE)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang++ -target $(TARGET_ARCH) -isysroot $(SDKROOT)
#-arch arm64 / x86_64  -miphoneos-version-min=11.0
# note that we omit --output-partial-info-plist and assume it will not be needed
IBTOOL = XCODE_DEVELOPER_USR_PATH=$(XCODE)/usr $(XCODE)/usr/bin/ibtool --errors --warnings --notices --auto-activate-custom-fonts --target-device iphone --target-device ipad --minimum-deployment-target 12.0 --output-format human-readable-text
ACTOOL = $(XCODE)/usr/bin/actool --output-format human-readable-text --notices --warnings --app-icon AppIcon --compress-pngs --enable-on-demand-resources YES --development-region en --target-device iphone --target-device ipad --minimum-deployment-target 12.0 --platform iphoneos --product-type com.apple.product-type.application
# ar
AR = $(XCODE)/Toolchains/XcodeDefault.xctoolchain/usr/bin/libtool -static -arch_only $(ARCH_ONLY) -syslibroot $(SDKROOT)
ARFLAGS =
# strip (removes debug symbols from exe) - what Xcode uses and smaller result than '-Xlinker -S' (or -s)
STRIP = $(XCODE)/Toolchains/XcodeDefault.xctoolchain/usr/bin/strip
SIGN = cp $(PROVISIONING_PROFILE) $(TGTDIR)/embedded.mobileprovision && \
  $(CODESIGN) --generate-entitlement-der --entitlements $(XCENT) $(TGTDIR)
endif

# -gz has no effect on Mach-O (clang ignores it), kept for consistency w/ other platforms
CFLAGS += -MMD -MP -Wall -Werror=return-type -gz $(WARN_FLAGS)
CXX = $(CLANG)
CXXFLAGS += --std=$(CXX_STD) $(EXCEPTIONS_FLAG) $(NO_RTTI_FLAG)
CC = $(CLANG) -x c
CCFLAGS += --std=c99
MC = $(CLANG) -x objective-c
# not MFLAGS, which is set by make (e.g. -j2 from command line)
OBJCFLAGS += -fobjc-arc
MXX = $(CLANG) -x objective-c++
MXXFLAGS += $(CXXFLAGS) -fobjc-arc
# linker
LD = $(CXX)
LDFLAGS += $(CROSS_LDFLAGS)

DEBUG ?= 1
ifneq ($(DEBUG), 0)
  CFLAGS += -O0 -g
  LDFLAGS += -rdynamic
else
  CFLAGS += -O2 -fno-omit-frame-pointer -g1 -DNDEBUG
  LDFLAGS += -dead_strip
endif

#ifneq ($(SIM), 0)
#  BUILDDIR := Sim$(BUILDDIR)
#endif


# bundle ID for Info.plist ($(PRODUCT_BUNDLE_IDENTIFIER)) and App Store profile lookup
PLISTENV += $(if $(IOS_BUNDLE_ID),PRODUCT_BUNDLE_IDENTIFIER=$(IOS_BUNDLE_ID))

# project independent stuff

# assumes *FLAGS variables use deferred evaluation
CFLAGS += $(CFLAGS_PRIVATE)
CCFLAGS += $(CCFLAGS_PRIVATE)
CXXFLAGS += $(CXXFLAGS_PRIVATE)

# include files
INCFLAGS = $(INC:%=-I%) $(INC_PRIVATE:%=-I%) $(INCSYS:%=-isystem %) $(INCFILES:%=-include %)

# defines
CFLAGS += $(DEFS:%=-D%) $(DEFS_PRIVATE:%=-D%)

# frameworks
LIBS += $(FRAMEWORKS:%=-framework %)

SRCBASE=$(basename $(SOURCES))
OBJ=$(SRCBASE:%=$(OBJDIR)/%.o)
DEPS=$(SRCBASE:%=$(OBJDIR)/%.d)
TGTDIR=$(BUILDDIR)/$(APPDIR)
TGT=$(TGTDIR)/$(TARGET)
IPA=$(BUILDDIR)/$(TARGET).ipa
LIBTGT=$(BUILDDIR)/lib$(TARGET).a
# interface builder
XIBBASE=$(basename $(XIB))
NIB=$(XIBBASE:%=$(OBJDIR)/%.nib)
# gcc will not create directories, so depend on existence of all directories in output folder
# sort removes duplicates (which cause make error)
BUILDDIRS=$(sort $(dir $(OBJ))) $(TGTDIR)

.PHONY: all ipa deploy appstore upload upload-check clean distclean

all: $(TGT)

ipa: $(IPA)

lib: $(LIBTGT)

$(OBJDIR)/%.o: %.cpp
	$(CXX) -c $(CFLAGS) $(CXXFLAGS) $(INCFLAGS) -o $@ $<

$(OBJDIR)/%.o: %.cc
	$(CXX) -c $(CFLAGS) $(CXXFLAGS) $(INCFLAGS) -o $@ $<

$(OBJDIR)/%.o: %.c
	$(CC) -c $(CFLAGS) $(CCFLAGS) $(INCFLAGS) -o $@ $<

$(OBJDIR)/%.o: %.m
	$(MC) -c $(CFLAGS) $(OBJCFLAGS) $(INCFLAGS) -o $@ $<

$(OBJDIR)/%.o: %.mm
	$(MXX) -c $(CFLAGS) $(MXXFLAGS) $(INCFLAGS) -o $@ $<

$(OBJDIR)/%.nib: %.xib
	$(IBTOOL) --module $(TARGET) --compile $@ $<

# note that you can use, e.g., ifeq($DEBUG),0) *unindented* instead of bash test
$(TGT): $(OBJ) $(IOSRES) $(NIB) $(ICONPNGS) $(INFOPLIST)
	$(LD) -o $@ $(OBJ) $(LDFLAGS) $(LIBS)
	test $(DEBUG) -ne 0 -o -z "$(DSYMUTIL)" || (rm -rf $(DSYM) && $(DSYMUTIL) $@ -o $(DSYM))
	test $(DEBUG) -ne 0 || $(STRIP) $@
	test -z "$(IOSRES)$(ICONPNGS)" || cp -R $(IOSRES) $(ICONPNGS) $(TGTDIR)
	rm -rf $(addprefix $(TGTDIR)/,$(IOSRES_GIT))
	test -z "$(IOSRES_GIT)" || git ls-files -z --recurse-submodules $(IOSRES_GIT) | tar -c --null -T - | tar -x -C $(TGTDIR)
	$(PLISTENV) perl -pe 's{\$$\((\w+)\)}{$$ENV{$$1} // $$&}ge' < $(INFOPLIST) > $(TGTDIR)/Info.plist
	$(PLIST_FIXUP)
	test -z "$(XCASSETS)" || $(ACTOOL) --export-dependency-info $(OBJDIR)/assetcatalog_dependencies --output-partial-info-plist $(OBJDIR)/assetcatalog_info.plist --compile $(TGTDIR) $(XCASSETS)
	test -z "$(NIB)" || cp -R $(NIB) $(TGTDIR)
	$(SIGN)

# resize w/ Pillow (no sips on Linux)
$(OBJDIR)/icons/AppIcon%.png: $(ICON1024)
	@mkdir -p $(dir $@)
	python3 -c "import sys; from PIL import Image; Image.open(sys.argv[1]).convert('RGB').resize((int(sys.argv[2]),)*2, Image.LANCZOS).save(sys.argv[3])" $< $(lastword $(subst :, ,$(filter $*:%,$(ICONSIZES)))) $@

$(IPA): $(TGT)
	(cd $(BUILDDIR) && zip -rXm $(TARGET).ipa Payload)

# install dev build on connected device (Linux; on macOS use ios-deploy)
DEVIPA = $(BUILDDIR)/deploy/$(TARGET).ipa
deploy: $(TGT)
	rm -rf $(BUILDDIR)/deploy && mkdir -p $(BUILDDIR)/deploy/Payload
	cp -R $(TGTDIR) $(BUILDDIR)/deploy/Payload/
	(cd $(BUILDDIR)/deploy && zip -qrX $(TARGET).ipa Payload)
	ideviceinstaller install $(DEVIPA)

# App Store build: requires a release build (DEBUG=0, also checked by App Store for get-task-allow)
APPSTOREDIR = $(BUILDDIR)/appstore
DSYM = $(BUILDDIR)/$(TARGET).dSYM
appstore: $(TGT)
	@test -n "$(IOS_DIST_KEY)" -a -n "$(IOS_DIST_PROFILE)" -a -n "$(XCENT_DIST)" || \
	  (echo "*** IOS_DIST_KEY, IOS_DIST_PROFILE (or IOS_DIST_PROFILE_$(IOS_BUNDLE_ID)) and XCENT_DIST must be set for App Store signing" && false)
	@test $(DEBUG) -eq 0 || (echo "*** App Store build must be a release build (DEBUG=0)" && false)
	$(PACKAGE_CHECK)
	rm -rf $(APPSTOREDIR) && mkdir -p $(APPSTOREDIR)/Payload
	cp -R $(TGTDIR) $(APPSTOREDIR)/Payload/
	$(APPSTORE_SIGN) $(APPSTOREDIR)/Payload/$(APPDIR)
	(cd $(APPSTOREDIR) && zip -qrX $(TARGET).ipa Payload)
	@test -z "$(DSYMUTIL)" || { \
	  u=$$(llvm-dwarfdump --uuid $(TGT) | awk '{print $$2}'); \
	  test -n "$$u" -a "$$u" = "$$(llvm-dwarfdump --uuid $(DSYM)/Contents/Resources/DWARF/$(TARGET) 2>/dev/null | awk '{print $$2}')" || \
	    { echo "*** $(DSYM) missing or doesn't match $(TGT) ($$u)" && false; }; \
	  n=$$(python3 -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); \
	    print("%s-%s-%s" % (d["CFBundleIdentifier"], d["CFBundleShortVersionString"], d["CFBundleVersion"]))' $(TGTDIR)/Info.plist); \
	  d=$(IOS_DSYM_ARCHIVE)/$$n-$$u.dSYM; mkdir -p $(IOS_DSYM_ARCHIVE) && rm -rf $$d && cp -R $(DSYM) $$d && echo "dSYM: $$d"; }

# upload App Store build to App Store Connect (then add it to TestFlight and/or an App Store version on the
#  website); needs ASC_KEY (.p8), ASC_KEY_ID, ASC_ISSUER_ID (App Store Connect API key, e.g. in signing.mk);
#  upload-check only checks the key and looks up the app
ASC_ARGS = --key '$(ASC_KEY)' --key-id '$(ASC_KEY_ID)' --issuer-id '$(ASC_ISSUER_ID)'
upload: appstore
	$(ASC_UPLOAD) $(ASC_ARGS) $(APPSTOREDIR)/$(TARGET).ipa

upload-check: appstore
	$(ASC_UPLOAD) $(ASC_ARGS) --check $(APPSTOREDIR)/$(TARGET).ipa

$(LIBTGT): $(OBJ)
	$(AR) -o $@ $^ $(ARFLAGS)

# | (pipe) operator causes make to just check for existence instead of timestamp
$(OBJ): | $(GENERATED)

$(OBJ): | $(BUILDDIRS)

$(BUILDDIRS):
	mkdir -p $(BUILDDIRS)

clean:
	rm -f $(TGT) $(OBJ) $(DEPS)
	rm -r $(TGTDIR)

# remove build dir for current configuration and generated/downloaded files
distclean:
	rm -rf $(BUILDDIR) $(GENERATED)

# dependency files generated by gcc (-MMD switch) ("-include" ignores file if missing)
-include $(DEPS)
