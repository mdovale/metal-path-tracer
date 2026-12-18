#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
make PathTracer >/dev/null

run() {
  ./PathTracer "$@"
}

cpu=$(run -d 1 -w 8 -h 4 -s 2 -b 3 -t 2 -p 2)
printf '%s\n' "$cpu" | grep -F -q "Rendering using CPU"
printf '%s\n' "$cpu" | grep -F -q "$(printf 'Dimensions: [8, 4]\tSamples: 2\tBounces: 3\tThreads: 2')"
printf '%s\n' "$cpu" | grep -F -q "Output result to output.bmp"

run -d 1 -w 8 -h 4 -s 1 -b 1 -t 2 -p 2 >/dev/null
cp output.bmp /tmp/mpt-cli-a.bmp
run -d 1 -w 8 -h 4 -s 1 -b 1 -t 2 -p 2 >/dev/null
cmp /tmp/mpt-cli-a.bmp output.bmp

heat=$(run -d 1 -w 16 -h 8 -s 9 -b 9 -a -t 4 -p 2)
printf '%s\n' "$heat" | grep -F -q "$(printf 'Samples: 1\tBounces: 1')"
printf '%s\n' "$heat" | grep -F -q "Maximum BVH tests:"
run -d 1 -w 16 -h 8 -s 9 -b 9 -a -t 4 -p 2 >/dev/null
cp output.bmp /tmp/mpt-cli-heat-a.bmp
run -d 1 -w 16 -h 8 -a -t 4 -p 2 >/dev/null
cmp /tmp/mpt-cli-heat-a.bmp output.bmp

if run -d 1 -p 9 -w 4 -h 4 >/tmp/mpt-cli-bad.txt 2>/tmp/mpt-cli-bad.err; then
  echo "invalid preset should fail" >&2
  exit 1
fi
grep -F -q "Scene 9 is not defined" /tmp/mpt-cli-bad.txt

run -z | grep -F -q "0: Metal (default)"

echo ok
