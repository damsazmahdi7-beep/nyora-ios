#!/usr/bin/env bash
# Install the separately distributed ML Kit 9.0.3 OCR resources into an iOS app.
# These assets belong to the exact SwiftPM release pinned in Package.resolved.
set -euo pipefail

version=9.0.3
release="https://github.com/d-date/google-mlkit-swiftpm/releases/download/$version"
languages=(Latin Chinese Japanese Korean)
checksums=(
  c790283599f67708c06fd93de61d96823ce2ad984ad00bfda5922afda0861758
  570404236a24d0064ff048e2dba28caac2c273df4c9098ae264776af2368c7a7
  a0c19995b3cb77b8d28ea526fb3fd3ccfe50e85d6885f214fb29d55abc7ced13
  f1bbb26a63cb6d2c2c1b3f9478dbaf413f75df5f5d2aa25d08d7b7765e1c7797
)
models=(
  tflite_lstm_recognizer_latin_0.3.lstm_model
  tflite_lstm_recognizer_zh_0.1.class_lst
  tflite_lstm_recognizer_ja_0.1.lstm_model
  tflite_lstm_recognizer_ko_0.1.lstm_model
)

verify_models() {
  local root="$1" i bundle
  for i in "${!languages[@]}"; do
    bundle="$root/${languages[$i]}OCRResources.bundle"
    if [[ ! -s "$bundle/${models[$i]}" || ! -s "$bundle/tflite_langid.tflite" ||
          ! -s "$bundle/rpn_text_detector_mobile_space_to_depth_quantized_v2.tflite" ]]; then
      echo "error: ML Kit OCR resources missing or incomplete: $bundle" >&2
      return 1
    fi
  done
  echo "Verified all four ML Kit OCR resource bundles."
}

if [[ "${1:-}" == "--verify" ]]; then
  verify_models "${2:?app resource directory required}"
  exit
fi

destination="${1:?app resource directory required}"
cache="${2:?download cache directory required}"
mkdir -p "$destination" "$cache"
staging=$(mktemp -d "$cache/staging.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT

for i in "${!languages[@]}"; do
  bundle="${languages[$i]}OCRResources.bundle"
  archive="$cache/$version-$bundle.zip"
  expected="${checksums[$i]}"
  if [[ ! -f "$archive" ]] || ! printf '%s  %s\n' "$expected" "$archive" | shasum -a 256 -c - >/dev/null; then
    echo "Downloading $bundle ($version)"
    curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 \
      --max-time 180 "$release/$bundle.zip" -o "$staging/download.zip"
    printf '%s  %s\n' "$expected" "$staging/download.zip" | shasum -a 256 -c -
    mv "$staging/download.zip" "$archive"
  fi
  unzip -q "$archive" -d "$staging"
done

verify_models "$staging"
for language in "${languages[@]}"; do
  bundle="${language}OCRResources.bundle"
  # Only replace the known, generated OCR bundles in the build product.
  rm -rf "$destination/$bundle"
  cp -R "$staging/$bundle" "$destination/$bundle"
done
verify_models "$destination"
