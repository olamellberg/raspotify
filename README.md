# Raspotify Bluetooth Bridge

Turn a Raspberry Pi into a Spotify Connect receiver that plays through any Bluetooth speaker.

```
Spotify App  -->  WiFi  -->  Pi (librespot)  -->  PipeWire  -->  Bluetooth  -->  Speaker
```

## What You Need

- **Raspberry Pi** 3, 4, or 5 (anything with built-in Bluetooth, or a USB BT adapter)
- **Raspberry Pi OS Bookworm** or newer (uses PipeWire by default)
- **A Bluetooth speaker** paired and connected
- **WiFi** on the same network as your Spotify app
- **Spotify account** (Free or Premium - both work with Spotify Connect)

> **Note:** Older Pi OS (Bullseye and earlier) uses PulseAudio instead of PipeWire. The steps below won't work on those versions. Upgrade to Bookworm first.

---

## Step 1: Install Raspotify

Raspotify is a Debian package that wraps [librespot](https://github.com/librespot-org/librespot), an open-source Spotify Connect client.

```bash
curl -sL https://dtcooper.github.io/raspotify/install.sh | sh
```

Verify it installed and the service is running:

```bash
systemctl status raspotify
```

You should see `active (running)`. It will probably be producing errors about audio at this point - that's fine, we'll fix it.

---

## Step 2: Install the PipeWire-ALSA Bridge

Raspotify outputs audio through ALSA (the low-level Linux sound system). On Bookworm, PipeWire handles all audio routing, including Bluetooth. We need a bridge so ALSA applications can send audio through PipeWire.

```bash
sudo apt install pipewire-alsa
```

**Why this matters:** Without `pipewire-alsa`, raspotify would try to talk directly to ALSA hardware devices and would never reach your Bluetooth speaker. The bridge intercepts ALSA calls and routes them through PipeWire instead.

---

## Step 3: Pair Your Bluetooth Speaker

Turn on your Bluetooth speaker and put it in pairing mode, then:

```bash
bluetoothctl
```

Inside the bluetoothctl prompt:

```
[bluetooth]# scan on
```

Wait for your speaker to appear. Look for its name and MAC address (e.g., `AA:BB:CC:DD:EE:FF`). Then:

```
[bluetooth]# pair AA:BB:CC:DD:EE:FF
[bluetooth]# trust AA:BB:CC:DD:EE:FF
[bluetooth]# connect AA:BB:CC:DD:EE:FF
[bluetooth]# exit
```

> **Tip:** `trust` is important - it tells the Pi to automatically reconnect to this speaker on future boots.

Verify the speaker shows up as a PipeWire audio sink:

```bash
wpctl status
```

Look under **Sinks** for your speaker name. Note the ID number (e.g., `47`). If your speaker is not the default sink, set it:

```bash
wpctl set-default 47
```

(Replace `47` with your speaker's actual ID.)

---

## Step 4: Configure Raspotify

Edit the raspotify config file:

```bash
sudo nano /etc/raspotify/conf
```

Set these values (uncomment and modify existing lines as needed):

```bash
LIBRESPOT_NAME="Living Room Speaker"    # Name shown in Spotify app
LIBRESPOT_BITRATE="320"                 # Audio quality (96, 160, or 320)
LIBRESPOT_BACKEND="alsa"
LIBRESPOT_DEVICE="pipewire"             # <-- THIS IS THE KEY SETTING
```

> **WARNING: `LIBRESPOT_DEVICE` must be `pipewire`, not `default`.**
>
> You'd expect `default` to work, but it doesn't for system services. The ALSA `default` device has a complex configuration chain that breaks when running outside a normal user session. The `pipewire` device is a named ALSA device created by `pipewire-alsa` that always routes to PipeWire reliably.
>
> If you use `default`, `hw:0`, or `plughw:0,0`, audio will either fail silently or you'll get "No such file or directory" errors.

---

## Step 5: Fix Systemd Sandboxing (CRITICAL)

This is the step most guides miss. Raspotify runs as a systemd service with strict sandboxing. It literally cannot reach PipeWire because:

1. It runs as `root` in a private namespace
2. PipeWire runs as your user (e.g., `spinx`) in user-space
3. The sandbox blocks access to user runtime directories

We need to override the systemd unit to run as your user and disable the sandbox:

```bash
sudo systemctl edit raspotify
```

This opens an editor. Paste the following (replace `spinx` with your actual username, and `1000` with your user's UID - run `id` to check):

```ini
[Service]
User=spinx
DynamicUser=false
PrivateUsers=false
PrivateTmp=false
ProtectHome=false
ProtectSystem=false
DevicePolicy=auto

Environment=XDG_RUNTIME_DIR=/run/user/1000
Environment=DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
Environment=PIPEWIRE_RUNTIME_DIR=/run/user/1000
```

Save and exit, then reload and restart:

```bash
sudo systemctl daemon-reload
sudo systemctl restart raspotify
```

**Why every line matters:**
- `User=spinx` - Run as your user instead of root, so we share the PipeWire session
- `DynamicUser=false` - Override the default that creates a transient user
- `PrivateUsers=false` - Allow access to real user namespaces
- `PrivateTmp=false` - Allow access to shared tmp (PipeWire sockets)
- `ProtectHome=false` - Allow access to home directory (PipeWire config)
- `ProtectSystem=false` - Allow write access to system paths if needed
- `DevicePolicy=auto` - Allow access to audio/BT devices
- `XDG_RUNTIME_DIR` - Tells PipeWire where to find its socket
- `DBUS_SESSION_BUS_ADDRESS` - Tells D-Bus where the user session bus is
- `PIPEWIRE_RUNTIME_DIR` - Explicitly points to PipeWire's runtime directory

---

## Step 6: Create the Spotify Admin Directory

Raspotify needs a directory for its runtime state:

```bash
sudo mkdir -p /run/spotify-admin
sudo chown spinx:spinx /run/spotify-admin
```

To make this persist across reboots, create a tmpfiles.d config:

```bash
sudo tee /etc/tmpfiles.d/spotify-admin.conf << 'EOF'
d /run/spotify-admin 0755 spinx spinx -
EOF
```

(Replace `spinx` with your username.)

---

## Step 7: Test It

Restart raspotify one more time to pick up all changes:

```bash
sudo systemctl restart raspotify
```

Check it's running without errors:

```bash
journalctl -u raspotify -f
```

You should see output like:

```
Loading config from /etc/raspotify/conf
Using alsa sink with device: pipewire
```

Now open the **Spotify app** on your phone or computer. Tap the **Connect** icon (speaker icon in the bottom-left). You should see **"Living Room Speaker"** (or whatever you named it) in the device list.

Select it and play a track. Audio should come out of your Bluetooth speaker.

---

## Step 8: Auto-Reconnect Bluetooth on Boot

If you ran `bluetoothctl trust` during pairing (Step 3), the Pi will automatically reconnect to your speaker when both are powered on. PipeWire handles routing audio to reconnected devices automatically.

To verify your speaker is trusted:

```bash
bluetoothctl info AA:BB:CC:DD:EE:FF
```

Look for `Trusted: yes`.

If your speaker doesn't auto-reconnect reliably, you can force it with a simple systemd service. See `scripts/connect-bt.sh` for an example.

---

## Troubleshooting

### "No such file or directory" when raspotify starts
**Cause:** Wrong ALSA device name.
**Fix:** Make sure `LIBRESPOT_DEVICE="pipewire"` in `/etc/raspotify/conf`. Not `default`, not `hw:0`.

### "Host is down" errors in journal
**Cause:** Bluetooth speaker is disconnected or out of range.
**Fix:** Reconnect with `bluetoothctl connect AA:BB:CC:DD:EE:FF`. Check battery.

### Raspotify keeps crash-looping
**Cause:** Spotify has a cached session that tries to auto-play on startup, but audio output is broken. Each restart triggers another play attempt, which fails, causing another restart.
**Fix:** Fix the audio output first (Steps 4-5), then restart. If needed, stop the service (`sudo systemctl stop raspotify`), fix config, then start it again.

### Can't see the device in Spotify app
**Cause:** Usually a network/mDNS issue.
**Fix:**
1. Check `avahi-daemon` is running: `systemctl status avahi-daemon`
2. Make sure Pi and phone are on the **same WiFi network**
3. Try restarting avahi: `sudo systemctl restart avahi-daemon`

### Permission denied on /run/spotify-admin/
**Cause:** Directory owned by wrong user.
**Fix:** `sudo chown spinx:spinx /run/spotify-admin` (use your username)

### `speaker-test -D default` fails but `-D pipewire` works
This is expected behavior. The `default` ALSA device doesn't work properly for services. Always use the explicit `pipewire` device name.

### Audio plays but is choppy or has gaps
**Cause:** Bluetooth bandwidth or interference.
**Fix:**
1. Move Pi closer to speaker
2. Try lowering bitrate: `LIBRESPOT_BITRATE="160"` in config
3. Check for WiFi interference (2.4GHz WiFi and BT share the same band)

---

## Helper Scripts

This repo includes two helper scripts in the `scripts/` directory:

- **`setup.sh`** - Interactive setup that installs everything and walks you through configuration
- **`connect-bt.sh`** - Scan for and connect to Bluetooth speakers

Run the setup script:

```bash
chmod +x scripts/setup.sh
./scripts/setup.sh
```

---

## Tested On

- Raspberry Pi 3 Model B
- Raspberry Pi OS Bookworm (Debian 12)
- PipeWire 1.4.x
- Raspotify 0.43.x

---

## License

MIT - see [LICENSE](LICENSE)
