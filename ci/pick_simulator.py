import argparse
import json
import re
import sys

parser = argparse.ArgumentParser()
parser.add_argument('--promax', action='store_true')
args = parser.parse_args()
devices = json.load(sys.stdin)['devices']
choices = []
for runtime, entries in devices.items():
    match = re.search(r'\.iOS-(\d+)-(\d+)(?:-(\d+))?$', runtime)
    if match is None:
        continue
    release = tuple(int(part or 0) for part in match.groups())
    for device in entries:
        name = device['name']
        if not device.get('isAvailable') or not name.startswith('iPhone'):
            continue
        generation = re.search(r'\biPhone (\d+)', name)
        promax = 'Pro Max' in name
        score = (release, args.promax and promax, int(generation.group(1)) if generation else 0, promax)
        choices.append((score, device['udid']))
if not choices:
    sys.exit('No available iPhone simulator')
print(max(choices)[1])
