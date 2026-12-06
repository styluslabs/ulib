# Makefile fragment for MSVC x86 (32-bit) - v. 2018-11-28
# - for use with gnu make built for Windows: http://www.equation.com/servlet/equation.cmd?fa=make

# should we also define _UNICODE to use for C stdlib fns?
# common C and C++ flags
# /MD to use dynamic C runtime (msvcrt DLL); /MT to statically link C runtime (libcmt)
# if link complains about defaultlib ('LIBCMT' or 'MSVCRT'), try /verbose switch to which .lib is requesting
#  LIBCMT vs. MSVCRT
CFLAGS += /MT /Zc:preprocessor /utf-8
# C++
CXX = cl.exe /nologo
CXXFLAGS += /std:$(CXX_STD) $(if $(filter 0,$(RTTI)),/GR-) $(if $(filter 0,$(EXCEPTIONS)),/D_HAS_EXCEPTIONS=0)
# C
CC = cl.exe /nologo
CCFLAGS +=
# linkerc
LD = link.exe /nologo
LDFLAGS += /SUBSYSTEM:WINDOWS
# resource compiler
RC = rc.exe
# WiX - tool for creating MSI installer
WIXDIR ?= c:\Program Files (x86)\WiX Toolset v3.14\bin
WIXCANDLE = "$(WIXDIR)\candle.exe"
WIXLIGHT = "$(WIXDIR)\light.exe"

# cmd.exe commands (copy, move, rmdir, cd, ...) need '\' path separators; paths are also quoted, so '/' isn't
#  taken as a switch
WINPATH = "$(subst /,\,$(1))"

DEBUG ?= 0
ifneq ($(DEBUG), 0)
  CFLAGS += /Od /Z7 /DDEBUG
  LDFLAGS += /DEBUG
else
  # /GL + /LTCG for dist?
  CFLAGS += /O2 /Z7 /DNDEBUG
  LDFLAGS += /DEBUG /INCREMENTAL:NO /OPT:REF /OPT:ICF
endif

# disable optimizations which make profiling difficult, esp. inlining
PROFILE ?= 0
ifneq ($(PROFILE), 0)
  CFLAGS += -fno-inline -g
endif

# allow overriding directory for compile_commands.json
COMPILE_CMDS_DIR ?= $(PWD)

# assumes *FLAGS variables use deferred evaluation
CFLAGS += $(CFLAGS_PRIVATE)
CCFLAGS += $(CCFLAGS_PRIVATE)
CXXFLAGS += $(CXXFLAGS_PRIVATE)

# include paths
INCFLAGS = $(INC:%=/I%) $(INC_PRIVATE:%=/I%) $(INCSYS:%=/I%)

# defines
CFLAGS += $(DEFS:%=/D%) $(DEFS_PRIVATE:%=/D%)

# filter for cl with /showIncludes.  If the 5th character of line printed by cl happens to be ':'
#  it will get swallowed - we could add more matches, e.g., /C:"^[^N]" /C:"^N[^o] etc. if this is a problem.
DEPENDFILT = findstr /I /R /C:"^....[^:]" /C:"^Note:[ ]including[ ]file:[ ][ ]*$(DEPENDBASE)"

SRCBASE=$(basename $(SOURCES))
OBJ=$(SRCBASE:%=$(OBJDIR)/%.obj)
QUOTEOBJ=$(SRCBASE:%="$(OBJDIR)/%.obj")
DEPS=$(SRCBASE:%=$(OBJDIR)/%.d)
RESBASE=$(basename $(RESOURCES))
RES=$(RESBASE:%=$(OBJDIR)/%.res)
TGT=$(BUILDDIR)/$(TARGET).exe
# compiler will not create directories, so depend on existence of all directories in output folder
# sort removes duplicates (which cause make error)
BUILDDIRS=$(sort $(dir $(OBJ)))
# on Windows, existence check doesn't work for directories (?), so use an empty file in each directory instead
BUILDDIRSMADE=$(BUILDDIRS:%=%.made)
# packaging: project defines ZIPDIR (folder in zip and msi), DISTRES (files and folders copied into it, besides
#  $(TGT)), ZIPFILE, and for msi WXS (WiX source), APP_VERSION (version.mk), optional MSIFILE
ZIP = $(BUILDDIR)/$(ZIPFILE)
WIXBASE=$(basename $(WXS))
MSIFILE ?= $(WIXBASE).msi
MSI = $(BUILDDIR)/$(MSIFILE)
DISTDIR = $(BUILDDIR)/$(ZIPDIR)
# fresh $(DISTDIR) w/ $(TGT) and $(DISTRES), w/o any .git folders or files (e.g. from submodules in DISTRES)
define MAKE_DISTDIR
if exist $(call WINPATH,$(DISTDIR)) rmdir /s /q $(call WINPATH,$(DISTDIR))
mkdir $(call WINPATH,$(DISTDIR))
copy $(call WINPATH,$(TGT)) $(call WINPATH,$(DISTDIR))
cmd /C for %I in ( $(DISTRES) ) do powershell cp -r %I "$(DISTDIR)"
powershell "Get-ChildItem -Path '$(DISTDIR)' -Recurse -Force -Filter .git | Remove-Item -Recurse -Force"
endef

.PHONY: all zip msi clean distclean

all: $(TGT)

zip: $(ZIP)

msi: $(MSI)

# force C/C++
$(OBJDIR)/$(FORCECPP): CFLAGS += /TP

# echo | set /p x="..." is trick to suppress newline; also used for each dependency added to file because I was
#  unable to get rid of trailing whitespace otherwise (code that didn't add trailing whitespace when run from
#  batch file did add one when pasted here!).  If the 5th character of line printed by cl happens to be ':'
#  it will get swallowed - we could add more matches, e.g., /C:"^[^N]" /C:"^N[^o] etc. if this is a problem.
$(OBJDIR)/%.obj: %.cpp
	@echo|set /p x="$@: " > $(basename $@).d
	($(CXX) /showIncludes $(CFLAGS) $(CXXFLAGS) $(INCFLAGS) /Fo:$@ /c $< || echo XXXDIE) | @FOR /F "tokens=1,2,3,*" %%A IN ('$(DEPENDFILT)') DO @IF "%%A"=="Note:" (echo|set /p x="%%D ">>$(basename $@).d) ELSE (@IF "%%A"=="XXXDIE" (exit 2) ELSE echo %%A %%B %%C %%D)

$(OBJDIR)/%.obj: %.cc
	@echo|set /p x="$@: " > $(basename $@).d
	($(CXX) /showIncludes $(CFLAGS) $(CXXFLAGS) $(INCFLAGS) /Fo:$@ /c $< || echo XXXDIE) | @FOR /F "tokens=1,2,3,*" %%A IN ('$(DEPENDFILT)') DO @IF "%%A"=="Note:" (echo|set /p x="%%D ">>$(basename $@).d) ELSE (@IF "%%A"=="XXXDIE" (exit 2) ELSE echo %%A %%B %%C %%D)

$(OBJDIR)/%.obj: %.c
	@echo|set /p x="$@: " > $(basename $@).d
	($(CC) /showIncludes $(CFLAGS) $(CCFLAGS) $(INCFLAGS) /Fo:$@ /c $< || echo XXXDIE) | @FOR /F "tokens=1,2,3,*" %%A IN ('$(DEPENDFILT)') DO @IF "%%A"=="Note:" (echo|set /p x="%%D ">>$(basename $@).d) ELSE (@IF "%%A"=="XXXDIE" (exit 2) ELSE echo %%A %%B %%C %%D)

$(OBJDIR)/%.res: %.rc
	$(RC) $(RCFLAGS) /fo $@ $<

$(TGT): $(OBJ) $(RES)
	$(LD) /out:$@ $^ $(LDFLAGS) $(LIBS)
	@echo Built $@

# unbelievable how difficult it is to get behavior of unix cp in Windows (powershell cp -r for files and folders)
$(ZIP): $(TGT) $(DISTRES)
	$(MAKE_DISTDIR)
	(cd $(call WINPATH,$(BUILDDIR)) && tar.exe -acf $(ZIPFILE) $(ZIPDIR))
	rmdir /s /q $(call WINPATH,$(DISTDIR))

$(MSI): $(TGT) $(DISTRES)
	$(MAKE_DISTDIR)
	$(WIXCANDLE) -arch x64 -dProductVersion="$(APP_VERSION)" -out $(call WINPATH,$(DISTDIR)/$(WIXBASE).wixobj) $(WXS)
	(cd $(call WINPATH,$(DISTDIR)) && $(WIXLIGHT) -ext WixUIExtension -cultures:en-us -out $(call WINPATH,$(WIXBASE).msi) $(call WINPATH,$(WIXBASE).wixobj))
	move $(call WINPATH,$(DISTDIR)/$(WIXBASE).msi) $(call WINPATH,$(MSI))
	rmdir /s /q $(call WINPATH,$(DISTDIR))

# | (pipe) operator causes make to just check for existence instead of timestamp
$(OBJ): | $(BUILDDIRSMADE)

# files that need to be generated, downloaded, etc.
$(OBJ): | $(GENERATED)

# use quoted arg so that mkdir doesn't think '/' path separators are option switches
# || VER>NUL suppresses errors thrown if folders already exist
$(BUILDDIRSMADE):
	mkdir "$(dir $@)" || VER>NUL
	type nul > $@

clean:
	cd $(call WINPATH,$(BUILDDIR)) && del /S "*.obj" "*.d" "$(TARGET).exe"

# remove build dir for current configuration and generated/downloaded files (rd and del need backslashes)
distclean:
	if exist "$(subst /,\,$(BUILDDIR))" rd /s /q "$(subst /,\,$(BUILDDIR))"
	del /q $(subst /,\,$(GENERATED)) 2>NUL || VER>NUL

# run `make COMPILE_CMDS_DIR="C:/<path to repo>" OS=Windows_NT compile_commands` from WSL bash
compile_commands:
	make CXX=clang-cl CC=clang-cl --always-make --dry-run | grep -oP '^\(\Kclang[^|]*(?= \|\|)' | jq -nR '[inputs | {directory: "$(COMPILE_CMDS_DIR)", command: ., file: (split(" ") | last)}]' > compile_commands.json

# header dependency files
-include $(DEPS)
