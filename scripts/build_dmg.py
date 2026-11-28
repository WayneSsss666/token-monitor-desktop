"""Build consumer disk images. Swift tools are used only on the publishing Mac."""
import argparse
from pathlib import Path
import json
import plistlib
import shutil
import tempfile

from install import ROOT, PRODUCT, VERSION, VENDOR, build_panel, check_vendor, digest, run, sign_application
from package import ARCHIVE_NAMES, obtain_image

INSTALLER_NAME = "安装桌面用量面板"
MIN_MACOS = "14.0"


def build_gui(dst, vendor_image, asset, architecture, signing_identity):
    contents = dst / "Contents"
    executable = contents / "MacOS" / "Installer"
    executable.parent.mkdir(parents=True)
    sources = sorted((ROOT / "installer").glob("*.swift"))
    sdk = run("/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path", capture_output=True, text=True).stdout.strip()
    run("/usr/bin/xcrun", "swiftc", "-sdk", sdk, "-target", f"{architecture}-apple-macosx{MIN_MACOS}",
        "-swift-version", "5", "-parse-as-library", "-O", "-o", executable, *sources)
    info = {
        "CFBundleIdentifier": "io.github.token-monitor-desktop.installer",
        "CFBundleName": INSTALLER_NAME, "CFBundleDisplayName": INSTALLER_NAME,
        "CFBundleShortVersionString": VERSION, "CFBundleVersion": "1",
        "CFBundleExecutable": executable.name, "CFBundlePackageType": "APPL",
        "CFBundleDevelopmentRegion": "zh-Hans", "LSMinimumSystemVersion": MIN_MACOS,
    }
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    resources = contents / "Resources"
    resources.mkdir()
    shutil.copy2(vendor_image, resources / asset["name"])
    (resources / "distribution.json").write_text(json.dumps({
        "version": VENDOR["version"], "team": VENDOR["team"], "path": asset["name"], "sha256": asset["sha256"]
    }))
    shutil.copytree(ROOT / "agent", resources / "agent")


def stage_panel(image, app, architecture, signing_identity):
    plist = plistlib.loads(run("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-plist", image,
                              capture_output=True).stdout)
    volumes = [item for item in plist["system-entities"] if "mount-point" in item]
    try:
        vendor = next(path for path in (Path(item["mount-point"]) / "Token Monitor.app" for item in volumes)
                      if path.is_dir())
        check_vendor(vendor)
        build_panel(vendor, app, architecture, signing_identity)
    finally:
        if volumes:
            run("/usr/bin/hdiutil", "detach", volumes[0]["dev-entry"])


def build_image(arch, vendor_dir, output, identity, profile):
    asset = VENDOR["assets"][arch]
    source = obtain_image(asset, vendor_dir)
    filename = f"token-monitor-desktop-{VERSION}-macos-{ARCHIVE_NAMES[arch]}.dmg"
    image = output / filename
    with tempfile.TemporaryDirectory(prefix="token-monitor-gui-") as directory:
        stage = Path(directory) / "Disk"
        stage.mkdir()
        installer = stage / (INSTALLER_NAME + ".app")
        build_gui(installer, source, asset, arch, identity)
        resources = installer / "Contents" / "Resources"
        stage_panel(source, resources / f"{PRODUCT}.app", arch, identity)
        shutil.copy2(ROOT / "LICENSE", resources / "LICENSE")
        shutil.copy2(ROOT / "INSTALL.txt", stage / "安装说明.txt")
        sign_application(installer, identity)
        run("/usr/bin/hdiutil", "create", "-ov", "-format", "UDZO", "-volname",
            f"Token Monitor 安装 {VERSION}", "-srcfolder", stage, image)
    if identity:
        run("/usr/bin/codesign", "--force", "--sign", identity, "--timestamp", image)
    if profile:
        run("/usr/bin/xcrun", "notarytool", "submit", image, "--keychain-profile", profile, "--wait")
        run("/usr/bin/xcrun", "stapler", "staple", image)
        run("/usr/bin/xcrun", "stapler", "validate", image)
    return image


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--arch", choices=tuple(ARCHIVE_NAMES), action="append")
    parser.add_argument("--vendor-dir", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "dist")
    parser.add_argument("--signing-identity")
    parser.add_argument("--notary-profile")
    args = parser.parse_args()
    if args.notary_profile and not args.signing_identity:
        parser.error("A Developer ID Application identity is required for notarization.")
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="token-monitor-vendor-") as temp:
        folder = args.vendor_dir or Path(temp)
        images = [build_image(arch, folder, args.out, args.signing_identity, args.notary_profile)
                  for arch in (args.arch or ARCHIVE_NAMES)]
    (args.out / "SHA256SUMS").write_text("".join(f"{digest(item)}  {item.name}\n" for item in images))
    for item in images:
        print(item)


if __name__ == "__main__":
    main()
