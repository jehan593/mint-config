import ast
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile

desired_raw = sys.argv[1].strip().splitlines()
try:
    current = ast.literal_eval(sys.argv[2])
except (ValueError, SyntaxError):
    if sys.argv[2] != "@as []":
        raise
    current = []

# map uuid -> existing instance id (keep user's instance where possible)
existing = {}
for entry in current:
    parts = entry.split(':')
    if len(parts) >= 5:
        uuid = ':'.join(parts[3:-1])
        existing.setdefault(uuid, parts[-1])

out = []
used = set()
reserved = set(existing.values())
for line in desired_raw:
    line = line.strip()
    if not line:
        continue
    parts = line.split(':')
    panel, zone, pos = parts[0], parts[1], parts[2]
    inst = parts[-1]
    uuid = ':'.join(parts[3:-1])
    # keep existing instance id for this uuid so its config file is preserved
    if uuid in existing and existing[uuid] not in used:
        inst = existing[uuid]
    # avoid accidental duplicate ids
    if inst in used or (inst in reserved and existing.get(uuid) != inst):
        # pick a free numeric id
        n = 100
        while str(n) in used or str(n) in reserved:
            n += 1
        inst = str(n)
    used.add(inst)
    out.append(f"{panel}:{zone}:{pos}:{uuid}:{inst}")

# Stage settings before Cinnamon sees the new layout and creates default files.
home = Path.home()
root = Path(sys.argv[3])
config = Path(os.getenv("XDG_CONFIG_HOME") or home / ".config") / "cinnamon/spices"
applets = Path(os.getenv("XDG_DATA_HOME") or home / ".local/share") / "cinnamon/applets"
terminal = "org.x.velocitty.desktop" if shutil.which("velocitty") else "org.gnome.Terminal.desktop"


def restore(uuid, inst):
    source = next((root / uuid).glob("*.json"), None)
    if source is None:
        return
    multi = source.stem.isdigit()
    for folder in (applets, Path("/usr/share/cinnamon/applets")):
        metadata = folder / uuid / "metadata.json"
        if metadata.is_file():
            multi = int(json.loads(metadata.read_text()).get("max-instances", 1)) != 1
            break
    dest = config / uuid / ((inst if multi else uuid) + ".json")
    template = source.read_text(encoding="utf-8").replace('"$HOME"', json.dumps(str(home)))
    saved = json.loads(template.replace("org.x.velocitty.desktop", terminal))
    live = json.loads(dest.read_text(encoding="utf-8")) if dest.exists() else {}
    original = json.dumps(live, sort_keys=True)
    settings = [v for v in live.values() if isinstance(v, dict) and "value" in v and "default" in v]
    fresh = settings and all(v["value"] == v["default"] for v in settings)
    reset = uuid not in existing or uuid in sys.argv[4:] or fresh or "--restore-applets" in sys.argv[4:]
    if not live:
        live = saved
    elif reset:
        # Keep the installed version's schema, checksum and any new settings.
        for key, item in saved.items():
            target = live.get(key)
            if key == "pinned-apps" and isinstance(target, dict) and target.get("value"):
                continue
            if isinstance(item, dict) and "value" in item and isinstance(target, dict) and "value" in target:
                if item.get("type") == target.get("type"):
                    target["value"] = item["value"]
    if uuid == "grouped-window-list@cinnamon.org":
        pins = live.get("pinned-apps", {}).get("value")
        if isinstance(pins, list):
            for app in (terminal, "nemo.desktop", "org.x.editor.desktop", "org.gnome.Calculator.desktop"):
                if app not in pins:
                    pins.append(app)
    if json.dumps(live, sort_keys=True) == original:
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists():
        backup = dest.with_suffix(".json.bak")
        if not backup.exists():
            shutil.copy2(dest, backup)
    with tempfile.NamedTemporaryFile(dir=dest.parent, mode="w", encoding="utf-8", delete=False) as tmp:
        json.dump(live, tmp, indent=4, ensure_ascii=False)
        tmp.write("\n")
    os.replace(tmp.name, dest)
    print(f"Restored applet settings: {dest}", file=sys.stderr)


for entry in out:
    restore(*entry.split(":")[3:])

print(repr(out))
