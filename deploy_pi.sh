#!/bin/bash

PI_USER="pi1"
PI_HOST=""        # e.g. 192.168.1.42
DEVICE_ID=""      # e.g. barber_001
DEVICE_NAME=""    # e.g. "Joe's Barbershop"
DEVICE_CATEGORY=""  # e.g. barber
DEVICE_LOCATION=""  # e.g. "123 Main St"
SERVER_URL="https://lightbulbads-server.onrender.com"

if [ -z "$PI_HOST" ] || [ -z "$DEVICE_ID" ]; then
    echo "Error: set PI_HOST and DEVICE_ID before running"
    exit 1
fi

echo "Deploying to $PI_HOST as device $DEVICE_ID..."

ssh ${PI_USER}@${PI_HOST} "cat > /home/pi1/player.py" << PLAYERSCRIPT
import requests
import os
import time
import subprocess
from datetime import datetime

SERVER_URL = "${SERVER_URL}"
DEVICE_ID = "${DEVICE_ID}"
MEDIA_FOLDER = "/home/pi1/media"
CHECK_INTERVAL = 30
HEARTBEAT_INTERVAL = 300

os.makedirs(MEDIA_FOLDER, exist_ok=True)
os.environ['DISPLAY'] = ':0'
os.environ['XAUTHORITY'] = '/home/pi1/.Xauthority'

def send_heartbeat():
    try:
        requests.post(f"{SERVER_URL}/heartbeat/{DEVICE_ID}", timeout=10)
        print(f"Heartbeat sent at {datetime.now().strftime('%H:%M:%S')}")
    except Exception as e:
        print(f"Heartbeat failed: {e}")

def get_playlist():
    try:
        r = requests.get(f"{SERVER_URL}/playlist/{DEVICE_ID}", timeout=10)
        return r.json()
    except Exception as e:
        print(f"Playlist fetch failed: {e}")
        return []

def download_media(filename, url):
    path = os.path.join(MEDIA_FOLDER, filename)
    if not os.path.exists(path):
        print(f"Downloading {filename}...")
        r = requests.get(url, timeout=30)
        with open(path, 'wb') as f:
            f.write(r.content)
    return path

def cleanup_media(playlist):
    valid_files = [item['filename'] for item in playlist]
    for f in os.listdir(MEDIA_FOLDER):
        if f not in valid_files:
            os.remove(os.path.join(MEDIA_FOLDER, f))
            print(f"Removed old file: {f}")

def start_feh(playlist):
    paths = []
    for item in playlist:
        path = download_media(item['filename'], item['url'])
        paths.append((path, item.get('duration', 10)))

    filelist = '/tmp/feh_playlist.txt'
    with open(filelist, 'w') as f:
        for path, duration in paths:
            f.write(path + '\n')

    duration = paths[0][1] if paths else 10

    proc = subprocess.Popen([
        'feh',
        '--fullscreen',
        '--auto-zoom',
        '--slideshow-delay', str(duration),
        '--filelist', filelist,
        '--hide-pointer',
        '--quiet'
    ])
    return proc

last_heartbeat = 0
last_playlist_check = 0
current_playlist = []
feh_proc = None

while True:
    now = time.time()

    if now - last_heartbeat >= HEARTBEAT_INTERVAL:
        send_heartbeat()
        last_heartbeat = now

    if now - last_playlist_check >= CHECK_INTERVAL:
        new_playlist = get_playlist()
        if new_playlist and new_playlist != current_playlist:
            print("Playlist updated, restarting player...")
            current_playlist = new_playlist
            cleanup_media(current_playlist)
            if feh_proc:
                feh_proc.terminate()
                feh_proc = None
        last_playlist_check = now

    if current_playlist and (feh_proc is None or feh_proc.poll() is not None):
        feh_proc = start_feh(current_playlist)

    time.sleep(5)
PLAYERSCRIPT

echo "Registering device with server..."
curl -s -X POST ${SERVER_URL}/device/register \
    -H "Content-Type: application/json" \
    -d "{\"id\": \"${DEVICE_ID}\", \"name\": \"${DEVICE_NAME}\", \"category\": \"${DEVICE_CATEGORY}\", \"location\": \"${DEVICE_LOCATION}\"}"

echo ""
echo "Restarting player on Pi..."
ssh ${PI_USER}@${PI_HOST} "pkill -f player.py; sleep 1; nohup python3 /home/pi1/player.py > /home/pi1/player.log 2>&1 &"

echo "Done. Device $DEVICE_ID deployed and registered."
