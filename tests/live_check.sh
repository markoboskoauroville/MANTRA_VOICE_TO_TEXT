# zsh tests/live_check.sh <version>: the released build from a scratch folder: self test, clips in room noise at the same time, a failed first key
S=${TMPDIR:-/tmp}/vox-check; V=$1; mkdir -p $S/v$V/c; cd $S/v$V
gh release download v$V -R markoboskoauroville/MANTRA_VOICE_TO_TEXT -p app.zip --clobber && ditto -x -k app.zip . || exit 1
B="$S/v$V/Vox to Txt (Mantra).app/Contents/MacOS/Vox to Txt (Mantra)"; C=~/Library/Caches/vox-speed-bench
"$B" --selftest > self.txt 2>&1; grep -E "FAIL|selftest:" self.txt
for x in en-05 en-20 en-60 hr-20 hr-60; do [ -f c/$x.wav ] || ffmpeg -v error -y -i $C/$x.aiff -filter_complex "anoisesrc=c=pink:a=0.002:r=48000[n];[0:a]aresample=48000[a];[a][n]amix=2:duration=first:normalize=0" -ac 1 c/$x.wav; done
for x in en-05 en-20 en-60 hr-60; do "$B" --chunk-test c/$x.wav assemblyai ${x%%-*} > t-$x.txt 2>&1 & done
"$B" --chunk-test c/en-05.wav assemblyai en -testDropKeys 1 > t-drop.txt 2>&1 &
wait
for f in t-*.txt; do echo "== $f"; grep -E "chunk |CUT|WHOLE|fail" $f | cut -c1-120; done
grep "live:" ~/Library/Logs/voice-to-text-mantra.log | tail -5 | cut -c1-200
python3 - <<'P'
import re,glob,difflib
n=lambda s:re.findall(r'\w+',s.lower())
for f in sorted(glob.glob('t-*.txt')):
    t=re.findall(r'  text: (.*)',open(f).read())
    if len(t)>1:
        a,b=n(t[0]),n(t[1]); print(f,len(a),len(b),[(a[i:j][:6],b[k:l][:6]) for o,i,j,k,l in difflib.SequenceMatcher(None,a,b,False).get_opcodes() if o!='equal'][:5])
P
