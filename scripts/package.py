"""Create architecture-specific offline archives with verified upstream DMGs."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VENDOR = json.loads((ROOT / "vendor.json").read_text())
VERSION = (ROOT / "VERSION").read_text().strip()
ARCHIVE_NAMES = {"arm64": "apple-silicon", "x86_64": "intel"}
ROOT_FILES = ("LICENSE", "README.md", "VERSION", "vendor.json", "install.command")


def sha256(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            result.update(block)
    return result.hexdigest()


def obtain_image(asset, folder):
    source = folder / asset["name"]
    if not source.is_file():
        prefix = f"https://github.com/Javis603/token-monitor/releases/download/v{VENDOR['version']}/"
        req = urllib.request.Request(prefix + asset["name"], headers={"User-Agent": "Token-Monitor-Desktop-Packager"})
        with urllib.request.urlopen(req, timeout=90) as response, source.open("wb") as writer:
            shutil.copyfileobj(response, writer)
    if sha256(source) != asset["sha256"]:
        raise RuntimeError(f"Wrong SHA-256 for {asset['name']}")
    return source


def complete_package(arch, image, dest):
    stem = f"token-monitor-desktop-{VERSION}-macos-{ARCHIVE_NAMES[arch]}"
    output = dest / f"{stem}.zip"
    sources = [ROOT / name for name in ROOT_FILES]
    sources += [ROOT / "scripts" / "install.py"]
    sources += sorted(p for p in (ROOT / "panel").iterdir() if p.suffix in (".swift", ".txt"))
    sources += sorted(p for p in (ROOT / "agent").iterdir() if p.suffix in (".js", ".cjs") or p.name == "LICENSE")
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as zipped:
        for source in sources:
            zipped.write(source, f"{stem}/{source.relative_to(ROOT).as_posix()}")
        zipped.write(image, f"{stem}/vendor/{image.name}", compress_type=zipfile.ZIP_STORED)
    return output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--vendor-dir", type=Path, help="use previously downloaded official assets")
    parser.add_argument("--out", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="token-monitor-offline-") as directory:
        source = args.vendor_dir or Path(directory)
        packaged = [complete_package(arch, obtain_image(asset, source), args.out)
                    for arch, asset in VENDOR["assets"].items()]
    (args.out / "SHA256SUMS").write_text("".join(f"{sha256(item)}  {item.name}\n" for item in packaged))
    for item in packaged:
        print(item)


if __name__ == "__main__":
    main()
