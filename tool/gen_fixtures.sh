#!/usr/bin/env bash
# Regenerates the tiny audio fixtures used by tag reader / importer tests.
# Requires ffmpeg. Outputs are committed (each < 20 KB).
set -euo pipefail
out="test/fixtures/audio"; mkdir -p "$out"
meta=(-metadata title="Tone" -metadata artist="Fixture Artist" -metadata album="Fixture Album" -metadata track=3 -metadata date=2020 -metadata genre=Test)
src=(-f lavfi -i "sine=frequency=440:duration=1" -ac 1 -ar 44100)
ffmpeg -loglevel error -y "${src[@]}" -b:a 128k "${meta[@]}" "$out/tone.mp3"
ffmpeg -loglevel error -y "${src[@]}" "${meta[@]}" "$out/tone.flac"
ffmpeg -loglevel error -y "${src[@]}" -c:a aac -b:a 32k "${meta[@]}" "$out/tone.m4a"
ffmpeg -loglevel error -y "${src[@]}" -b:a 32k "$out/untagged.mp3"
ls -l "$out"
