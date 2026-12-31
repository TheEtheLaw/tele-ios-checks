#!/bin/bash
# The results, on a branch of their own (each run's take the last one's place).
mkdir -p out
cd out
rm -rf ./*.xcresult
python3 - <<'P'
import glob, json, os, re
for d in sorted(glob.glob('pictures-*')):
    try:
        for t in json.load(open(d + '/manifest.json')):
            for a in t['attachments']:
                n = re.sub(r'_\d+_[0-9A-Fa-f-]{36}', '', a.get('suggestedHumanReadableName') or a['exportedFileName'])
                os.rename(f"{d}/{a['exportedFileName']}", f"{d}/{n.replace(' ', '-').replace(chr(39), '')}")
        os.remove(d + '/manifest.json')
    except Exception as e:
        print('pictures:', e)
# A small copy of each, to look at them quickly.
P
pip3 install -q --break-system-packages pillow > /dev/null 2>&1 || true
for d in pictures-*; do
    [ -d "$d" ] || continue
    rm -f "$d"/*.mp4 "$d"/Synthesized-Event* # the recording of each tap: large, and never looked at
    mkdir -p "small/$d"
    for f in "$d"/*.png; do [ -f "$f" ] && sips -s format jpeg -s formatOptions 70 --resampleWidth 400 "$f" --out "small/$d/$(basename "${f%.png}").jpg" > /dev/null; done
done
# One sheet with all of them, in the order they were taken.
python3 - <<'P' || true
import glob, os, re
from PIL import Image
f = sorted(glob.glob('small/pictures-*/*.jpg'), key=lambda p: (os.path.dirname(p), int((re.match(r'\d+', os.path.basename(p)) or [999])[0]), p))
if f:
    im = [Image.open(p).resize((330, int(330 * Image.open(p).height / Image.open(p).width))) for p in f]
    rows = [im[i:i + 6] for i in range(0, len(im), 6)]
    s = Image.new('RGB', (6 * 342, sum(max(i.height for i in r) + 12 for r in rows)), (120, 120, 120))
    y = 0
    for r in rows:
        for n, i in enumerate(r): s.paste(i, (n * 342, y))
        y += max(i.height for i in r) + 12
    s.save('sheet.jpg', quality=82)
    print('\n'.join(f))
P
find . -type f | grep -v '^./.git' | head -100
git init -q -b results .
git add -A .
git -c user.name=results -c user.email=results@users.noreply.github.com commit -q -m "Results of $GITHUB_SHA"
git push -q -f "https://x-access-token:$TOKEN@github.com/$GITHUB_REPOSITORY.git" results
