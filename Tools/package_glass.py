"""Package a local YouTube Music base for subsequent signing in Sideloadly."""
import argparse
import plistlib
import zipfile
from pathlib import Path

from macho_inject import list_dylibs, rewrite
from sanitize_plist import enable_file_access, enable_ipad_icons, install_primary_icon, ICON_DIR, LAUNCH_DIR, launch_resource


def package(base, library, output):
    resources = Path(__file__).resolve().parents[1] / "Resources/YTMGlass.bundle"
    target = "@rpath/YTMGlass.dylib"
    old = "@rpath/YTMACE.dylib"
    module = library.read_bytes()
    if target.encode() not in module:
        raise ValueError("Expected the YTMGlass library")
    with zipfile.ZipFile(base) as src:
        app = next(n[:-10] for n in src.namelist() if n.startswith("Payload/")
                   and n.count("/") == 2 and n.endswith(".app/Info.plist"))
        info = plistlib.loads(src.read(app + "Info.plist"))
        if info.get("CFBundleIdentifier") != "com.google.ios.youtubemusic":
            raise ValueError("Expected YouTube Music")
        enable_file_access(info)
        enable_ipad_icons(info)
        install_primary_icon(info)
        icons = {icon.name: icon for icon in ICON_DIR.glob('*.png')}
        icons.update({item.name: item for item in LAUNCH_DIR.iterdir() if item.is_file()})
        if not {'Glass60@2x.png', 'Glass60@3x.png'} <= icons.keys():
            raise ValueError('Missing app icons')
        exe = app + info["CFBundleExecutable"]
        binary = rewrite(src.read(exe), target, [old])
        if not all(names.count(target) == 1 and old not in names for names in list_dylibs(binary)):
            raise ValueError("Invalid library references")
        with zipfile.ZipFile(output, "x", compression=zipfile.ZIP_DEFLATED) as dst:
            for entry in src.infolist():
                name = entry.filename
                local = name.removeprefix(app)
                if local in icons:
                    continue
                if not name.startswith(app) or local.startswith(("_CodeSignature/", "YTMACE.bundle/",
                        "YTMGlass.bundle/", "Extensions/AppMigrationExtension.appex/")) or local in (
                        "Frameworks/YTMACE.dylib", "Frameworks/YTMGlass.dylib", "embedded.mobileprovision"):
                    continue
                data = binary if name == exe else src.read(entry)
                if local.startswith("Launch.storyboardc/") and local.endswith(".nib"):
                    data = launch_resource(data)
                if local == "Info.plist" or (local.count("/") == 1 and local.endswith(".lproj/InfoPlist.strings")):
                    values = info if local == "Info.plist" else plistlib.loads(data)
                    values.update(CFBundleDisplayName="YTMGlass", CFBundleName="YTMGlass")
                    data = plistlib.dumps(values, sort_keys=False)
                dst.writestr(entry, data)
            for name, icon in sorted(icons.items()):
                dst.write(icon, app + name)
            dst.writestr(app + "Frameworks/YTMGlass.dylib", module)
            for file in sorted(resources.rglob("*")):
                if file.is_file():
                    dst.write(file, app + file.relative_to(resources.parent).as_posix())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("base", "library", "output"):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    package(args.base, args.library, args.output)
