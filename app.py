from flask import Flask, jsonify, request, send_from_directory, render_template
from datetime import datetime, timezone
import cloudinary
import cloudinary.uploader
import os
import time
import threading
from supabase import create_client
from sendgrid import SendGridAPIClient
from sendgrid.helpers.mail import Mail

app = Flask(__name__)

SUPABASE_URL = os.environ.get("SUPABASE_URL")
SUPABASE_KEY = os.environ.get("SUPABASE_KEY")
CLOUDINARY_CLOUD = os.environ.get("CLOUDINARY_CLOUD")
CLOUDINARY_API_KEY = os.environ.get("CLOUDINARY_API_KEY")
CLOUDINARY_API_SECRET = os.environ.get("CLOUDINARY_API_SECRET")

supabase = create_client(SUPABASE_URL, SUPABASE_KEY)

cloudinary.config(
    cloud_name=CLOUDINARY_CLOUD,
    api_key=CLOUDINARY_API_KEY,
    api_secret=CLOUDINARY_API_SECRET
)

def send_offline_alert(device_id, device_name):
    try:
        sg = SendGridAPIClient(os.environ.get('SENDGRID_API_KEY'))
        message = Mail(
            from_email=os.environ.get('ALERT_EMAIL'),
            to_emails=os.environ.get('ALERT_EMAIL'),
            subject=f'Lightbulb Alert: {device_name} is offline',
            html_content=f'<h2>Device Offline Alert</h2><p>Device <strong>{device_name}</strong> ({device_id}) has not sent a heartbeat in over 10 minutes.</p><p>Please check the device at the business location.</p>'
        )
        sg.send(message)
        print(f"Alert sent for {device_id}")
    except Exception as e:
        print(f"Failed to send alert: {e}")

def monitor_devices():
    print("Monitor thread started")
    alerted = set()
    while True:
        try:
            print("Monitor checking devices...")
            devices = supabase.table('devices').select('*').execute().data
            heartbeats = supabase.table('heartbeats').select('*').execute().data
            hb_map = {h['device_id']: h['last_seen'] for h in heartbeats}
            now = datetime.now(timezone.utc)
            for device in devices:
                device_id = device['id']
                last = hb_map.get(device_id)
                if last:
                    last_seen = datetime.fromisoformat(last)
                    if last_seen.tzinfo is None:
                        last_seen = last_seen.replace(tzinfo=timezone.utc)
                    diff = (now - last_seen).total_seconds()
                    print(f"Device {device_id}: last seen {int(diff)}s ago")
                    if diff > 600 and device_id not in alerted:
                        print(f"Device {device_id} is offline, sending alert...")
                        send_offline_alert(device_id, device.get('name', device_id))
                        alerted.add(device_id)
                    elif diff <= 600 and device_id in alerted:
                        alerted.discard(device_id)
                else:
                    print(f"Device {device_id}: no heartbeat on record")
        except Exception as e:
            print(f"Monitor error: {e}")
        time.sleep(60)

monitor_thread = threading.Thread(target=monitor_devices, daemon=True)
monitor_thread.start()
