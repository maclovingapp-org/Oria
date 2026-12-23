#!/bin/zsh
# Generates a synthetic development test set with macOS text-to-speech.
# Output (gitignored): TestAudio/<name>.aiff + <name>.txt reference transcript.
# Real recordings can be added to the same folder later using the same naming scheme.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=TestAudio
mkdir -p "$OUT"

# name | voice | words-per-minute | reference text
cases=(
  "01-clean|Samantha|175|The quick brown fox jumps over the lazy dog while the sun sets behind the hills."
  "02-fast|Samantha|260|I think we should move the launch to next Tuesday so the team has enough time to finish testing."
  "03-kevin-false-start|Samantha|180|Hey Kevin um I looked at the new homepage and I think we should make the headline a little smaller actually keep the headline but add more space below it."
  "04-technical|Daniel|180|Create a new Swift file called speech recognition manager and implement the speech recognition provider protocol using fluid audio."
  "05-names|Karen|180|Please send the Figma file to Priya, Mateo and Siobhan before the Vercel deploy on Friday."
  "06-numbers|Samantha|175|The invoice total is 4,250 dollars and 75 cents, due on March 3rd, 2027 at 5 PM."
  "07-url-email|Daniel|170|The docs are at docs dot example dot com slash api and you can email support at example dot com."
  "08-long|Samantha|185|When we met with the client last week they said the onboarding flow felt too long, so we removed two screens, simplified the permission prompts, and added a short video that explains how everything works in under a minute."
  "09-correction|Samantha|180|Let's meet Thursday afternoon actually Friday afternoon around three."
  "10-punctuation|Karen|175|Wait, really? That's amazing! Can you send me the details, the budget, and the timeline by tomorrow?"
  "11-quiet|Samantha|175|This sentence is spoken quietly to check how the model handles a low input level."
  "12-question|Daniel|175|What is the capital of France?"
)

for entry in "${cases[@]}"; do
  IFS='|' read -r name voice rate text <<< "$entry"
  say -v "$voice" -r "$rate" -o "$OUT/$name.aiff" "$text"
  print -r -- "$text" > "$OUT/$name.txt"
done

# Quiet sample: attenuate by ~18 dB.
if command -v afconvert >/dev/null; then
  afconvert -f WAVE -d LEI16@16000 -c 1 "$OUT/11-quiet.aiff" "$OUT/11-quiet.tmp.wav"
  rm "$OUT/11-quiet.aiff"
  python3 - "$OUT/11-quiet.tmp.wav" "$OUT/11-quiet.wav" <<'PY'
import sys, wave, struct
src, dst = sys.argv[1], sys.argv[2]
r = wave.open(src, 'rb'); p = r.getparams(); frames = r.readframes(p.nframes); r.close()
samples = struct.unpack('<%dh' % (len(frames)//2), frames)
quiet = struct.pack('<%dh' % len(samples), *[int(s*0.125) for s in samples])
w = wave.open(dst, 'wb'); w.setparams(p); w.writeframes(quiet); w.close()
PY
  rm "$OUT/11-quiet.tmp.wav"
fi

# Background noise sample: mix pink-ish noise under a clean sentence.
say -v Samantha -r 175 -o "$OUT/13-noise.aiff" "Background noise should not stop Oria from understanding this sentence."
print -r -- "Background noise should not stop Oria from understanding this sentence." > "$OUT/13-noise.txt"
afconvert -f WAVE -d LEI16@16000 -c 1 "$OUT/13-noise.aiff" "$OUT/13-noise.tmp.wav" && rm "$OUT/13-noise.aiff"
python3 - "$OUT/13-noise.tmp.wav" "$OUT/13-noise.wav" <<'PY'
import sys, wave, struct, random
src, dst = sys.argv[1], sys.argv[2]
random.seed(7)
r = wave.open(src, 'rb'); p = r.getparams(); frames = r.readframes(p.nframes); r.close()
samples = struct.unpack('<%dh' % (len(frames)//2), frames)
out = []; b = 0.0
for s in samples:
    b = 0.97 * b + random.uniform(-1, 1) * 900
    out.append(max(-32768, min(32767, int(s + b))))
w = wave.open(dst, 'wb'); w.setparams(p); w.writeframes(struct.pack('<%dh' % len(out), *out)); w.close()
PY
rm "$OUT/13-noise.tmp.wav"
echo "Generated $(ls "$OUT"/*.txt | wc -l | tr -d ' ') samples in $OUT/"
