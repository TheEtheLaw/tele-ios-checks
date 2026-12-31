#!/bin/bash
# results.sh BRANCH: the results, on a branch of their own (each run's take the last one's place).
mkdir -p out
cd out
rm -rf ./*.xcresult
pip3 install -q --break-system-packages pillow > /dev/null 2>&1 || true
[ -d pictures ] && python3 - <<'P'
import glob, json, os, re
from PIL import Image
try:
    for t in json.load(open('pictures/manifest.json')):
        for a in t['attachments']:
            n = re.sub(r'_\d+_[0-9A-Fa-f-]{36}', '', a.get('suggestedHumanReadableName') or a['exportedFileName'])
            os.rename(f"pictures/{a['exportedFileName']}", f"pictures/{n.replace(' ', '-').replace(chr(39), '').replace(',', '')}")
    os.remove('pictures/manifest.json')
except Exception as e:
    print('pictures:', e)
for f in glob.glob('pictures/*.mp4') + glob.glob('pictures/Synthesized-Event*'): os.remove(f) # the recording of each tap
# One sheet with all of them, in the order they were taken.
f = sorted(glob.glob('pictures/*.png'), key=lambda p: (int((re.match(r'\d+', os.path.basename(p)) or [999])[0]), p))
if f:
    im = [Image.open(p).convert('RGB') for p in f]
    im = [i.resize((330, int(330 * i.height / i.width))) for i in im]
    rows = [im[i:i + 6] for i in range(0, len(im), 6)]
    s = Image.new('RGB', (6 * 342, sum(max(i.height for i in r) + 12 for r in rows)), (120, 120, 120))
    y = 0
    for r in rows:
        for n, i in enumerate(r): s.paste(i, (n * 342, y))
        y += max(i.height for i in r) + 12
    s.save('sheet.jpg', quality=82)
    print('\n'.join(f))
P
find . -type f | head -100
git init -q -b results .
git add -A .
git -c user.name=results -c user.email=results@users.noreply.github.com commit -q -m "Results of $GITHUB_SHA"
git push -q -f "https://x-access-token:$TOKEN@github.com/$GITHUB_REPOSITORY.git" "results:$1"
