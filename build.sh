#!/usr/bin/bash
set -eu

PLUGIN_NAME="${1:-panelsplus}"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
OUT_DIR="$SCRIPT_DIR/dist"
BUNDLED_DIR="$OUT_DIR/with_ocrmodels/${PLUGIN_NAME}.koplugin"
MANUAL_DIR="$OUT_DIR/${PLUGIN_NAME}.koplugin"
OCR_DIR="$SCRIPT_DIR/data/ocr"

# A package missing a model would silently fall back to KOReader's data.
# Keep builds reproducible by checking both pinned files first.
if command -v sha256sum >/dev/null 2>&1; then
    (cd "$OCR_DIR" && sha256sum -c SHA256SUMS)
elif command -v shasum >/dev/null 2>&1; then
    (cd "$OCR_DIR" && shasum -a 256 -c SHA256SUMS)
else
    echo "A SHA-256 checker (sha256sum or shasum) is required to package OCR data" >&2
    exit 1
fi

copy_plugin() {
    local destination="$1"
    mkdir -p "$destination"
    find "$SCRIPT_DIR" -maxdepth 1 -type f \( -name "*.lua" -o -name "_meta.lua" \) \
        -exec cp -p {} "$destination/" \;
    cp -p "$SCRIPT_DIR/CHANGELOG.md" "$destination/"
    cp -Rp "$SCRIPT_DIR/src" "$destination/"
    cp -Rp "$SCRIPT_DIR/locales" "$destination/"
    cp -Rp "$SCRIPT_DIR/assets" "$destination/"
    cp -Rp "$SCRIPT_DIR/data" "$destination/"
    # Development-tool caches are not plugin data and must not leak into releases.
    rm -rf "$destination/data/ocr/.ruff_cache"
}

rm -rf "$BUNDLED_DIR" "$MANUAL_DIR" "$OUT_DIR/${PLUGIN_NAME}_with_ocrmodels.koplugin" "$OUT_DIR/${PLUGIN_NAME}-manual-ocr.koplugin"
copy_plugin "$BUNDLED_DIR"
copy_plugin "$MANUAL_DIR"
rm -rf "$MANUAL_DIR/data/ocr"

python3 - "$OUT_DIR" "$PLUGIN_NAME" <<'PY'
import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

out_dir = Path(sys.argv[1])
plugin_dir = f"{sys.argv[2]}.koplugin"
zip_dir = out_dir / "zips"
zip_dir.mkdir(exist_ok=True)
packages = {
    "panels_plus.koplugin.zip": out_dir / plugin_dir,
    "panelsplus_with_ocrmodels.koplugin.zip": out_dir / "with_ocrmodels" / plugin_dir,
}
for archive_name, source_dir in packages.items():
    with ZipFile(zip_dir / archive_name, "w", ZIP_DEFLATED) as archive:
        for path in sorted(source_dir.rglob("*")):
            if path.is_file():
                archive.write(path, Path(plugin_dir) / path.relative_to(source_dir))
PY

echo "Bundled OCR: $BUNDLED_DIR"
echo "Manual OCR:  $MANUAL_DIR"
echo "ZIP archives: $OUT_DIR/zips"
echo "Each edition installs as ${PLUGIN_NAME}.koplugin; install only one."
