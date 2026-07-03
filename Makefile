.PHONY: all vendor models test test-pipeline sign app install uninstall run clean

all: vendor models app

# Build whisper.cpp + llama.cpp (one-time, ~5 min)
vendor:
	./scripts/build_vendor.sh

# Download STT + cleanup models (~3 GB, one-time; needs network)
models:
	./scripts/download_models.sh

# Unit tests (no servers or permissions needed)
test:
	swift test --package-path LocalFlow

# End-to-end pipeline proof: WAV -> whisper -> LLM cleanup, with assertions
test-pipeline:
	./scripts/test_pipeline.sh

# Create a stable self-signed signing identity (run once) so permission
# grants survive rebuilds. Without it the app is ad-hoc signed.
sign:
	./scripts/setup_signing.sh

# Assemble build/LocalFlow.app
app:
	./scripts/build_app.sh

# Install to /Applications (stable home; needed for reliable launch-at-login)
install: app
	./scripts/install_app.sh

uninstall:
	rm -rf /Applications/LocalFlow.app

run:
	open /Applications/LocalFlow.app 2>/dev/null || open build/LocalFlow.app

clean:
	rm -rf build LocalFlow/.build
