import os
from pathlib import Path
import plistlib
import sys

options = plistlib.loads(Path(__file__).with_name('ExportOptions.plist').read_bytes())
options['teamID'] = os.environ['TEAM_ID']
options['provisioningProfiles'] = {
    os.environ.get('APP_ID', 'com.hgsldswk.video2live'): os.environ.get('APP_PROFILE', 'Video2Live AppStore'),
}
sys.stdout.buffer.write(plistlib.dumps(options))
