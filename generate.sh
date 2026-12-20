#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.faber/emitters:$PATH"
compiler="${FABER_BIN:-faber}"
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT
"$compiler" check --deny-warnings Faber/Radio.fab
"$compiler" emit -t swift --library Faber/Radio.fab -o "$temporary/Radio.swift"
cp "$temporary/Radio.swift" Sources/Ether/GeneratedRadio.swift
root="${FABERLANG_ROOT:-$HOME/repos/faberlang}"
export PATH="$root/faber-emit-metal/target/release:$PATH"
"$compiler" check --deny-warnings Faber/Relief.fab
"$compiler" emit -t metal Faber/Relief.fab -o "$temporary/Relief.metal"
for token in 'kernel void kir_k0(' kir_global_lane_x 'b_b0 [[buffer(0)]]' 'b_b1 [[buffer(1)]]' 'b_b2 [[buffer(2)]]' 'kir_fault [[buffer(3)]]'; do
    grep -Fq "$token" "$temporary/Relief.metal" || { echo "Unexpected Metal ABI $token" >&2; exit 1; }
done
cp "$temporary/Relief.metal" Resources/
"$compiler" check --deny-warnings Faber/Audio.fab
"$compiler" emit --library -t swift Faber/Audio.fab -o "$temporary/Audio.swift"
"$compiler" check --deny-warnings Faber/Spectrum.fab
"$compiler" emit -t metal Faber/Spectrum.fab -o "$temporary/Spectrum.metal"
for token in 'kernel void kir_k0(' kir_global_lane_x 'b_b0 [[buffer(0)]]' 'b_b1 [[buffer(1)]]' 'b_b2 [[buffer(2)]]' 'b_b3 [[buffer(3)]]'; do
    grep -Fq "$token" "$temporary/Spectrum.metal" || { echo "Unexpected spectrum ABI $token" >&2; exit 1; }
done
cp "$temporary/Audio.swift" Sources/RadioDSP/
cp "$temporary/Spectrum.metal" Resources/
"$compiler" check --deny-warnings Faber/Scope.fab
"$compiler" emit -t metal Faber/Scope.fab -o "$temporary/Scope.metal"
for token in 'kernel void kir_k0(' 'b_b0 [[buffer(0)]]' 'b_b1 [[buffer(1)]]' '>= 514ul'; do
    grep -Fq "$token" "$temporary/Scope.metal" || { echo "Unexpected scope ABI $token" >&2; exit 1; }
done
cp "$temporary/Scope.metal" Resources/
