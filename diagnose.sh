#!/bin/bash
set -euo pipefail
: "${1:?Pass a single local video path}"
video="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
engine="${EXIFTOOL:-/Applications/Clip Inspector.app/Contents/Resources/ExifTool/exiftool}"
if [[ -f "$engine" ]]; then command=(/usr/bin/perl "$engine"); else command=(exiftool); fi
for mode in quick deep; do
  echo "$mode"
  args=()
  if [[ "$mode" == deep ]]; then args=(-ee); fi
  "${command[@]}" -config '' ${args[@]+"${args[@]}"} -G1:3:4 -s -a -n -DeviceManufacturer -DeviceModelName -Make -Model -VideoFrameRate -VideoFormatVideoFrameCaptureFps -ExposureTime -ISO -FNumber -FocalLength -WhiteBalance -ColorTemperature -SampleTime "$video"
done
