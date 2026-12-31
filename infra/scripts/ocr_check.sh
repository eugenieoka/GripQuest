#!/usr/bin/env bash
# Check overlay code readability with tesseract on 10 evenly spaced frames.
#
# Usage:
#   infra/scripts/ocr_check.sh <video> [expected-code]
#
# If expected-code is omitted, the code is read from the sidecar JSON next to the
# video (same basename, .json), as written by the iOS recording spike.
# Dependencies: ffmpeg, ffprobe, tesseract.
#
# Crop coordinates are top-left pixels in the 720x1280 portrait frame. They must
# stay in sync with OverlayLayout in ios/GripQuest/Recording/RecordingConfig.swift.
set -euo pipefail

readonly ALPHABET="ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
readonly SAMPLES=10
readonly PASS_THRESHOLD=9
readonly CROP_WIDTH=352
readonly CROP_HEIGHT=176
readonly CROP_X=16
readonly CROP_Y=16
readonly OCR_SCALE=2

usage() {
    cat >&2 <<'EOF'
Usage: infra/scripts/ocr_check.sh <video> [expected-code]

Samples 10 evenly spaced frames from the middle of the video (excluding the
first and last 0.5 seconds), crops the overlay code area, and runs tesseract.
Prints one line per frame and a summary "N/10 matched". Exits 0 when at least
9 of 10 frames match.
EOF
}

fail() {
    echo "error: $*" >&2
    exit 2
}

if [[ $# -lt 1 || $# -gt 2 ]]; then
    usage
    exit 2
fi

video=$1
[[ -f "$video" ]] || fail "video not found: $video"

for tool in ffmpeg ffprobe tesseract; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        fail "missing dependency: $tool (install with: brew install ffmpeg tesseract)"
    fi
done

expected=${2:-}
if [[ -z "$expected" ]]; then
    metadata="${video%.*}.json"
    if [[ -f "$metadata" ]]; then
        expected=$(sed -nE 's/.*"code"[[:space:]]*:[[:space:]]*"([A-Z0-9]{4})".*/\1/p' "$metadata" | sed -n '1p')
    fi
fi
if [[ -z "$expected" ]]; then
    fail "expected code is required (pass it as the second argument or keep the sidecar JSON next to the video)"
fi

expected=$(printf '%s' "$expected" | tr '[:lower:]' '[:upper:]')
if ! printf '%s\n' "$expected" | grep -Eq '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}$'; then
    fail "expected code must be 4 characters from the overlay alphabet: $expected"
fi

duration=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$video")
if ! awk -v d="$duration" 'BEGIN { exit !(d ~ /^[0-9]+(\.[0-9]+)?$/ && d > 1.0) }'; then
    fail "could not determine a video duration greater than 1 second: $duration"
fi

tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/gripquest-ocr.XXXXXX")
cleanup() {
    rm -rf "$tmp_dir"
}
trap cleanup EXIT

matched=0
printf 'video: %s\n' "$video"
printf 'expected: %s\n' "$expected"
printf 'duration_s: %s\n' "$duration"
printf '%-6s %-9s %-9s %-9s %s\n' "frame" "time_s" "expected" "read" "result"

for ((i = 0; i < SAMPLES; i++)); do
    timestamp=$(awk -v d="$duration" -v i="$i" -v n="$SAMPLES" \
        'BEGIN { printf "%.3f", 0.5 + (d - 1.0) * (i + 0.5) / n }')
    frame="$tmp_dir/frame_${i}.png"

    ffmpeg -hide_banner -loglevel error -ss "$timestamp" -i "$video" -frames:v 1 \
        -vf "crop=${CROP_WIDTH}:${CROP_HEIGHT}:${CROP_X}:${CROP_Y},scale=iw*${OCR_SCALE}:ih*${OCR_SCALE}:flags=lanczos,format=gray" \
        -y "$frame"

    recognized=$(tesseract "$frame" stdout -l eng --psm 7 \
        -c "tessedit_char_whitelist=${ALPHABET}" 2>/dev/null \
        | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]')
    recognized=${recognized:-<empty>}

    if [[ "$recognized" == "$expected" ]]; then
        result="MATCH"
        matched=$((matched + 1))
    else
        result="MISMATCH"
    fi

    printf '%-6d %-9s %-9s %-9s %s\n' "$((i + 1))" "$timestamp" "$expected" "$recognized" "$result"
done

printf 'Result: %d/%d matched (expected %s, threshold %d/10)\n' \
    "$matched" "$SAMPLES" "$expected" "$PASS_THRESHOLD"

if ((matched >= PASS_THRESHOLD)); then
    exit 0
fi
exit 1
