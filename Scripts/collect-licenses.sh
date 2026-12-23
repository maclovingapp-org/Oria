#!/bin/zsh
# Regenerates App/Resources/Acknowledgements.txt from the packages resolved in the last
# build (build/DerivedData/SourcePackages/checkouts). Run after changing dependencies.
set -euo pipefail
setopt extendedglob
cd "$(dirname "$0")/.."
CHECKOUTS=build/DerivedData/SourcePackages/checkouts
OUT=App/Resources/Acknowledgements.txt
[[ -d $CHECKOUTS ]] || { echo "Build Oria first (Scripts/build.sh)"; exit 1; }

{
  cat <<'HEADER'
ORIA — ACKNOWLEDGEMENTS

Oria includes the open-source software listed below and downloads machine-learning models
from their publishers at first use. Full license texts follow.

MODELS (downloaded from huggingface.co when you choose to install them)

• Parakeet TDT 0.6B v2 and v3 by NVIDIA Corporation — CC BY 4.0
  https://creativecommons.org/licenses/by/4.0/
  Converted to Core ML and quantized by FluidInference (modified).
• Parakeet Ultra by Moondream (M87 Labs), a post-training of NVIDIA Parakeet TDT 0.6B v3 —
  CC BY 4.0. Converted to Core ML by FluidInference (modified).
• Qwen3-4B-Instruct-2507 by Alibaba Cloud (Qwen team) — Apache License 2.0.
  4-bit MLX conversion by mlx-community (modified).
• Whisper large-v3-turbo by OpenAI — MIT License. Core ML conversion by Argmax (modified).
• Cohere Transcribe (03-2026) by Cohere Labs — Apache License 2.0.
  5-bit MLX conversion by aufklarer (modified).

FONTS (bundled)

• Space Grotesk by Florian Karsten (based on Space Mono by Colophon Foundry) —
  SIL Open Font License 1.1. Full text at the end of this file.

SOFTWARE
HEADER
  for dir in $CHECKOUTS/*(/); do
    name=${dir:t}
    # Build-time-only tools that are not part of the app binary.
    [[ $name == swift-syntax || $name == swift-argument-parser ]] && continue
    print "\n\n================================================================================"
    print "$name"
    print "================================================================================\n"
    for f in $dir/(#i)(license|licence|copying)*(N.); do cat $f; print; done
    for f in $dir/(#i)notice*(N.); do print "\n--- NOTICE ---\n"; cat $f; print; done
    [[ -f $dir/ACKNOWLEDGMENTS.md ]] && { print "\n--- ACKNOWLEDGMENTS ---\n"; cat $dir/ACKNOWLEDGMENTS.md; }
    if [[ -d $dir/ThirdPartyLicenses ]]; then
      for f in $dir/ThirdPartyLicenses/*(N.); do print "\n--- ${f:t} ---\n"; cat $f; done
    fi
  done
  # Code vendored into OriaKit (not a package checkout).
  print "\n\n================================================================================"
  print "speech-swift (Cohere Transcribe code, vendored in OriaCohere)"
  print "Portions adapted from mlx-audio-swift (MIT License), Copyright (c) 2025 Blaizzy and contributors."
  print "================================================================================\n"
  cat Packages/OriaKit/Sources/OriaCohere/Vendored/LICENSE-speech-swift.txt
  print "\n\n================================================================================"
  print "Space Grotesk (font)"
  print "================================================================================\n"
  cat App/Resources/Fonts/OFL.txt
} > $OUT
echo "Wrote $OUT ($(wc -l < $OUT | tr -d ' ') lines)"
