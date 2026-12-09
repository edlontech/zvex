ZVEX_VERSION ?= 0.9.0
SDK_DIR  = _build/zvec-sdk/$(ZVEX_VERSION)
PRIV_DIR = $(MIX_APP_PATH)/priv

UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)

ifeq ($(UNAME_S),Darwin)
  SHARED_LIB = libzvec_c_api.dylib
  SDK_OS = osx
else ifeq ($(UNAME_S),Linux)
  SHARED_LIB = libzvec_c_api.so
  SDK_OS = $(if $(shell ldd --version 2>&1 | grep -i musl),linux-musl,linux)
endif
SDK_ARCH = $(if $(filter x86_64 amd64,$(UNAME_M)),amd64,$(if $(filter arm64 aarch64,$(UNAME_M)),arm64,))
SDK_PLATFORM = $(SDK_OS)-$(SDK_ARCH)

# SHA-256 of the zvec release SDK assets. Keep these lines free of trailing
# spaces and inline comments: make would include them in the value.
SHA256_linux-amd64      = 0cd86dc933617d0e7936f9119bbcba70bbe2462a840263ae97a8a65b651c1689
SHA256_linux-arm64      = 70c33edbf4226153506e937d578f1165a98b968ba6278a6aed4ab4523fd9c519
SHA256_linux-musl-amd64 = fe29ff3d4c7d6ee1a71408decfc07661bcfde8eaccc22f9126e4387c06529fdd
SHA256_linux-musl-arm64 = 8343032520068fded1117cb531716041adf1e40378e274a0db299b814b47f184
SHA256_osx-amd64        = 7588311f544663babf14200bd95521e32474099d6d58ad88226c651d34a5d39f
SHA256_osx-arm64        = c2ebce22a65a4abe11b8e4003d746bfa88e4ba5f3f94b8f5675dea3c5e4482f8
SDK_SHA256  = $(SHA256_$(SDK_PLATFORM))

SDK_TARBALL = $(SDK_DIR)/zvec-sdk-$(SDK_PLATFORM).tar.gz
SDK_URL     = https://github.com/alibaba/zvec/releases/download/v$(ZVEX_VERSION)/zvec-sdk-$(SDK_PLATFORM).tar.gz
SHA256SUM  := $(shell command -v sha256sum >/dev/null 2>&1 && echo sha256sum || echo "shasum -a 256")

SDK_FILES = lib/$(SHARED_LIB) include/zvec/c_api.h

.PHONY: all clean
# Install paths stay out of target names, so a MIX_APP_PATH with spaces works.
all: $(SDK_TARBALL)
	@for f in $(SDK_FILES); do \
	  if [ ! -f "$(PRIV_DIR)/$$f" ] || [ $< -nt "$(PRIV_DIR)/$$f" ]; then \
	    echo "[zvex] installing $$f"; \
	    mkdir -p "$(PRIV_DIR)" && tar -xzf $< -C "$(PRIV_DIR)" "./$$f" && touch "$(PRIV_DIR)/$$f" || exit 1; \
	  fi; \
	done

$(SDK_TARBALL):
	@test -n "$(SDK_SHA256)" || { echo "[zvex] no prebuilt zvec SDK for $(UNAME_S)/$(UNAME_M)" >&2; exit 1; }
	@mkdir -p $(SDK_DIR)
	curl -fsSL -o $@.tmp $(SDK_URL)
	@test "$$($(SHA256SUM) $@.tmp | cut -d' ' -f1)" = "$(SDK_SHA256)" || { echo "[zvex] checksum mismatch for $@" >&2; rm -f $@.tmp; exit 1; }
	mv $@.tmp $@

clean:
	rm -rf _build/zvec-sdk "$(PRIV_DIR)/include/zvec"
	rm -f "$(PRIV_DIR)/lib/$(SHARED_LIB)"
