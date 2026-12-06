# app version from git, w/o a version file: release tags (e.g. v1.1, v1.1-rc2) name and count releases
# set before including (optional):
#  RELEASE_TAGS: patterns of tags that count as releases (default v*)
#  VERSION_CODE_BASE: added to the release count, for releases made before counting tags (default 0)
# defines:
#  GIT_REV: short commit hash (fixed length, so the binary doesn't depend on the number of objects in the repo)
#  GIT_DATE: commit date (instead of __DATE__, for reproducible builds)
#  GIT_DESCRIBE: e.g. v1.1-rc2 for a release, v1.1-rc2-5-g1f8e975c for a later commit, hash w/o any v* tag
#  VERSION_CODE: VERSION_CODE_BASE + number of release tags reachable from HEAD: the same for a commit whenever it is
#   built (incl. reproducible builds of old releases), goes up w/ each release (tag before building a release!);
#   builds between releases (nightlies) keep the last release's code
#  VERSION_MAJOR, VERSION_MINOR: from the latest v* tag (0.0 w/o one); APP_VERSION: MAJOR.MINOR.VERSION_CODE
#  VERSION_CSV: for Windows resources (MAJOR,MINOR,VERSION_CODE,0)
# Android builds pass the same code and name to gradle (-Papp_versioncode, -Papp_versionname) from gww: keep the
#  commands there (and in any reproducible build recipe) in sync w/ these
# (git || wsl git: Windows builds w/o git in PATH; patterns double quoted for cmd.exe)
RELEASE_TAGS ?= v*
VERSION_CODE_BASE ?= 0

GIT_REV := $(shell git rev-parse --short=8 HEAD || wsl git rev-parse --short=8 HEAD)
GIT_DATE := $(shell git log -1 --format=%cs || wsl git log -1 --format=%cs)
GIT_DESCRIBE := $(shell git describe --tags --match "v*" --dirty --always || wsl git describe --tags --match "v*" --dirty --always)
RELEASE_TAG_LIST := $(shell git tag -l --merged HEAD $(foreach p,$(RELEASE_TAGS),"$(p)") || wsl git tag -l --merged HEAD $(foreach p,$(RELEASE_TAGS),"$(p)"))
# (addition in make, since Windows builds use cmd.exe: list of $(1) words, extended one at a time)
_version_words = $(if $(filter $(1),$(words $(2))),$(2),$(call _version_words,$(1),$(2) x))
VERSION_CODE := $(words $(call _version_words,$(VERSION_CODE_BASE)) $(RELEASE_TAG_LIST))

LAST_V_TAG := $(filter v%,$(firstword $(subst -, ,$(GIT_DESCRIBE))))
VERSION_MAJOR := $(or $(word 1,$(subst ., ,$(LAST_V_TAG:v%=%))),0)
VERSION_MINOR := $(or $(word 2,$(subst ., ,$(LAST_V_TAG:v%=%))),0)
APP_VERSION := $(VERSION_MAJOR).$(VERSION_MINOR).$(VERSION_CODE)
VERSION_CSV := $(VERSION_MAJOR),$(VERSION_MINOR),$(VERSION_CODE),0
