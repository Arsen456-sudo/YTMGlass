#!/usr/bin/env python3

import pathlib
import plistlib
import sys
import shutil


def enable_file_access(root: dict) -> None:
    root["UIFileSharingEnabled"] = True
    root["LSSupportsOpeningDocumentsInPlace"] = True
    modes = root.get("UIBackgroundModes")
    if not isinstance(modes, list):
        modes = []
    if "audio" not in modes:
        modes.append("audio")
    root["UIBackgroundModes"] = modes


def enable_ipad_icons(root: dict) -> None:
    # YouTube lists its Premium app icons for iPhone only; give iPad the same set so
    # YTMGlass's App Icon setting works there too.
    phone = root.get("CFBundleIcons")
    ipad = root.get("CFBundleIcons~ipad")
    if not isinstance(phone, dict) or not isinstance(ipad, dict):
        return
    alternates = phone.get("CFBundleAlternateIcons")
    if isinstance(alternates, dict) and "CFBundleAlternateIcons" not in ipad:
        ipad["CFBundleAlternateIcons"] = alternates


ICON_DIR = pathlib.Path(__file__).resolve().parents[1] / "Branding" / "Icons"


LAUNCH_DIR = ICON_DIR.parent / "Launch"


def launch_resource(data: bytes) -> bytes:
    # Both keys are ten bytes, preserving the NIB string table offsets.
    return data.replace(b"LaunchIcon", b"GlassStart")


def install_primary_icon(info: dict) -> None:
    # Use standalone files. A catalog icon name would take precedence over these.
    for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
        files = ["Glass20", "Glass29", "Glass40", "Glass60"]
        if key.endswith("~ipad"):
            files.extend(["Glass76", "Glass83.5"])
        info.setdefault(key, {})["CFBundlePrimaryIcon"] = {"CFBundleIconFiles": files}


def main() -> int:
    if len(sys.argv) != 2:
        return 2
    path = pathlib.Path(sys.argv[1])
    with path.open("rb") as handle:
        root = plistlib.load(handle)
    root.update(CFBundleDisplayName="YTMGlass", CFBundleName="YTMGlass")
    for strings in path.parent.glob("*.lproj/InfoPlist.strings"):
        data = plistlib.loads(strings.read_bytes())
        data.update(CFBundleDisplayName="YTMGlass", CFBundleName="YTMGlass")
        strings.write_bytes(plistlib.dumps(data, sort_keys=False))
    enable_file_access(root)
    enable_ipad_icons(root)
    install_primary_icon(root)
    for icon in ICON_DIR.glob('*.png'):
        shutil.copyfile(icon, path.parent / icon.name)
    for resource in LAUNCH_DIR.iterdir():
        shutil.copyfile(resource, path.parent / resource.name)
    for nib in (path.parent / "Launch.storyboardc").glob("*.nib"):
        nib.write_bytes(launch_resource(nib.read_bytes()))
    with path.open("wb") as handle:
        plistlib.dump(root, handle, fmt=plistlib.FMT_BINARY, sort_keys=False)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
